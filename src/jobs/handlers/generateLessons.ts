import { randomUUID } from "crypto";
import { supabase } from "../../supabase";
import { summarizeLessonCreate, type LessonCreateRow } from "../../lib/lessonCreateResult";
import { getLLMClient } from "../../llm";
import { logAiCall, formatLlmPrompt } from "../../lib/aiLog";
import { loadPromptBanInstruction } from "../../lib/voiceLint";
import type { Job } from "../registry";
import { describeDbError } from "../../lib/dbError";
import {
  ACTIVITY_PROMPT_TYPE,
  lessonKindForTrack,
  missingActivityPromptMessage,
  stubPromptTypeFor,
  type LessonKind,
  type StubPromptType,
} from "../../lib/activityTracks";

// Untyped alias for prompts + RPC (database.types.ts predates 0001/0004/010/011),
// matching generateQuiz.ts.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

type Input = {
  track_id: string;          // required — looked up in tracks for name + description
  min_child_age: number;     // required — developmental window lower bound (months)
  max_child_age: number;     // required — developmental window upper bound (months)
  max_lessons: number;       // required — HARD CAP. The model derives the count from
                             //   coverage (max is a ceiling, not a target); code enforces it.
  additional_info?: string;  // optional — author instructions (authoritative override)
  created_by?: string;       // optional — stamped on inserted rows
};

type LessonPromptRow = {
  id: string;
  system_message: string;
  output_schema: Record<string, unknown>;
  model: string;
  temperature: number | null;
  max_tokens: number | null;
};

type GeneratedLesson = {
  lesson_name: string;
  internal_name?: string;   // curator catalog handle (0008); RPC coalesces absent → lesson_name
  description: string;
  topic: string;
  min_child_age: number;
  max_child_age: number;
  priority: number;
  band_rationale: string;
  safety_sensitive: boolean;
  coverage_rationale: string;   // one-sentence existence rationale (migration 028)
};

const normalizeTopic = (s: string): string => s.trim().toLowerCase();

async function loadLessonPromptRow(promptType: StubPromptType): Promise<LessonPromptRow> {
  const { data, error } = await db
    .from("prompts")
    .select("id, system_message, output_schema, model, temperature, max_tokens")
    .eq("prompt_type", promptType)
    .eq("is_active", true)
    .single();
  // A1/A2: a domain that has not seeded its activity prompt yet must fail with THAT sentence, not
  // a generic "no prompt row" — seeding activity_set is a separate per-domain step on purpose.
  if (error || !data) {
    if (promptType === ACTIVITY_PROMPT_TYPE) {
      throw new Error(missingActivityPromptMessage(describeDbError(error)));
    }
    throw new Error(`No active lesson prompt row found: ${describeDbError(error)}`);
  }
  const row = data as LessonPromptRow;
  if (!row.system_message) throw new Error(`${promptType} prompt row has no system_message`);
  if (!row.output_schema)  throw new Error(`${promptType} prompt row has no output_schema`);
  if (!row.model)          throw new Error(`${promptType} prompt row has no model`);
  return row;
}

// Build the runtime user message: bare section headers (code literals) + data.
// All instructional content lives in system_message (the 0004 prompt row).
// NOTE: max_lessons is DELIBERATELY not shown to the model. It is coverage-driven
// and cap-blind — the model enumerates full genuine coverage; the CODE enforces the
// cap (an anchored "maximum: N" makes the model self-limit no matter the instruction).
function buildUserMessage(opts: {
  trackName: string;
  trackDescription: string;
  minChildAge: number;
  maxChildAge: number;
  topicNames: string[];
  existing: unknown[];
  usedPriorities: number[];
  additionalInfo?: string;
  avoid?: string;            // error-severity voice-lint bans (same prevention layer as segment content)
}): string {
  const parts: string[] = [];

  parts.push(
    `TRACK\n` +
    `Name: ${opts.trackName}\n` +
    `Description: ${opts.trackDescription}\n` +
    `Developmental window: ${opts.minChildAge}–${opts.maxChildAge} months`
  );

  parts.push(`AVAILABLE TOPICS\n${opts.topicNames.join("\n")}`);

  if (opts.existing.length > 0) {
    parts.push(
      `EXISTING LESSONS IN THIS TRACK — ALREADY COVERED; enumerate only missing topics, ` +
      `do not duplicate or closely overlap these:\n${JSON.stringify(opts.existing, null, 2)}\n` +
      `Priority values already in use: ${opts.usedPriorities.join(", ")}`
    );
  } else {
    parts.push(`EXISTING LESSONS IN THIS TRACK\nNone yet — enumerate full coverage for the track.`);
  }

  if (opts.avoid) parts.push(`AVOID\n${opts.avoid}`);

  if (opts.additionalInfo && opts.additionalInfo.trim()) {
    parts.push(`AUTHOR INSTRUCTIONS\n${opts.additionalInfo.trim()}`);
  }

  return parts.join("\n\n");
}

export async function generateLessonsHandler(job: Job): Promise<unknown> {
  const { track_id, min_child_age, max_child_age, max_lessons, additional_info, created_by } =
    job.input as Input;

  if (!track_id) throw new Error("input.track_id is required");
  if (typeof min_child_age !== "number" || typeof max_child_age !== "number")
    throw new Error("input.min_child_age and input.max_child_age are required (developmental window, months)");
  if (typeof max_lessons !== "number" || max_lessons < 1)
    throw new Error("input.max_lessons is required and must be >= 1");

  // Step 1 — track (name + description for the TRACK section)
  // 142 bridge: tracks.is_activity_track lands with migration 142, so this one read goes through
  // the untyped `db` alias. After the Moosii apply + npm run gen:types, switch it back to
  // `supabase` and drop the cast at the read below.
  const { data: track, error: trackErr } = await db
    .from("tracks")
    .select("track_name, description, is_activity_track")
    .eq("id", track_id)
    .single();
  if (trackErr || !track) throw new Error(`Track not found: ${track_id} (${describeDbError(trackErr)})`);

  // Step 2 — topics (allowed set, injected verbatim + used for resolution)
  const { data: topics, error: topicsErr } = await supabase
    .from("topics")
    .select("id, name")
    .order("sort_order", { ascending: true });
  if (topicsErr || !topics || topics.length === 0)
    throw new Error(`Failed to load topics: ${topicsErr?.message ?? "none found"}`);
  const topicIdByName = new Map(topics.map((t) => [normalizeTopic(t.name ?? ""), t.id]));
  const topicNameById = new Map(topics.map((t) => [t.id, t.name]));

  // Step 3 — existing lessons (dedup + arc/age/topic context)
  const { data: existing, error: fetchErr } = await supabase
    .from("lessons")
    .select("lesson_name, description, min_child_age, max_child_age, priority, topic_id")
    .eq("track_id", track_id);
  if (fetchErr) throw new Error(`Failed to load existing lessons: ${fetchErr.message}`);
  const existingForPrompt = (existing ?? []).map((l) => ({
    lesson_name: l.lesson_name,
    description: l.description,
    min_child_age: l.min_child_age,
    max_child_age: l.max_child_age,
    priority: l.priority,
    topic: l.topic_id ? topicNameById.get(l.topic_id) ?? null : null,
  }));
  const usedPriorities = (existing ?? []).map((l) => l.priority).filter(Boolean) as number[];

  // Step 4 — prompt row + messages. An activity track reads its OWN prompt_type (A2).
  // 142 bridge: drop the cast once gen:types knows tracks.is_activity_track.
  const activityFlag = (track as { is_activity_track?: boolean | null }).is_activity_track;
  const promptType = stubPromptTypeFor(activityFlag);
  const lessonKind: LessonKind = lessonKindForTrack(activityFlag);
  const promptRow = await loadLessonPromptRow(promptType);
  const systemMessage = promptRow.system_message;
  const userMessage = buildUserMessage({
    trackName: track.track_name ?? "",
    trackDescription: track.description ?? "",
    minChildAge: min_child_age,
    maxChildAge: max_child_age,
    topicNames: topics.map((t) => t.name ?? "").filter(Boolean),
    existing: existingForPrompt,
    usedPriorities,
    additionalInfo: additional_info,
    avoid: await loadPromptBanInstruction(),
  });

  // Step 5 — generate (params + schema all from the DB row)
  const correlationId = randomUUID();
  const client = getLLMClient("openai");
  const llmStart = Date.now();
  const result = await client.generate({
    instructions:  systemMessage,
    userPrompt:    userMessage,
    rawJsonSchema: promptRow.output_schema,
    model:         promptRow.model,
    temperature:   promptRow.temperature ?? undefined,
    maxTokens:     promptRow.max_tokens  ?? undefined,
  });

  const usedAuthorInstructions = !!(additional_info && additional_info.trim());
  await logAiCall({
    correlationId,
    operation: "lesson_generate",
    prompt: formatLlmPrompt(systemMessage, userMessage),
    response: result.raw,
    model: result.model,
    latencyMs: Date.now() - llmStart,
    relatedEntityType: null,
    relatedEntityId: null,
    notes: `track_id: ${track_id}; max_lessons: ${max_lessons}; author_instructions: ${
      usedAuthorInstructions ? JSON.stringify(additional_info) : "none"
    }`,
  });

  // Step 6 — truncation/refusal guard (matches generateQuiz)
  if (result.finishReason === "length" || result.finishReason === "content_filter") {
    throw new Error(
      `OpenAI stopped with finish_reason="${result.finishReason}" for lesson_generate on track ${track_id} — not parseable. Retry the job.`
    );
  }

  // Step 7 — parse
  let classes: GeneratedLesson[];
  try {
    classes = (JSON.parse(result.text) as { classes: GeneratedLesson[] }).classes ?? [];
  } catch {
    throw new Error(`OpenAI returned non-JSON for lesson_generate.\nRaw: ${result.text}`);
  }
  if (classes.length === 0) throw new Error("OpenAI returned no lessons");

  // Step 7b — CAP ENFORCEMENT (code, not prompt-trust). The model derives the count
  // from coverage; max_lessons is a hard cap. If coverage exceeded the cap, keep the
  // most-essential (lowest priority values) and SURFACE the rest — the human sees the
  // track wanted more than the cap allowed (a signal to re-run higher, not a silent trim).
  let coverage_truncated = false;
  let topics_dropped: string[] = [];
  if (classes.length > max_lessons) {
    coverage_truncated = true;
    const byEssential = [...classes].sort((a, b) => (a.priority ?? 9999) - (b.priority ?? 9999));
    topics_dropped = byEssential.slice(max_lessons).map((c) => c.lesson_name);
    classes = byEssential.slice(0, max_lessons);
  }

  // Step 8 — resolve topic name -> topic_id; FAIL LOUDLY on any miss (no insert)
  const unresolved: { lesson_name: string; topic: string }[] = [];
  const resolved = classes.map((c) => {
    const topic_id = topicIdByName.get(normalizeTopic(c.topic ?? ""));
    if (!topic_id) unresolved.push({ lesson_name: c.lesson_name, topic: c.topic });
    return { c, topic_id };
  });
  if (unresolved.length > 0) {
    const detail = unresolved.map((u) => `"${u.lesson_name}" → topic "${u.topic}"`).join("; ");
    throw new Error(
      `Lesson generation returned ${unresolved.length} lesson(s) with a topic outside the allowed set: ${detail}. ` +
      `Allowed: ${topics.map((t) => t.name).join(", ")}. No lessons inserted.`
    );
  }

  // Step 9 — full per-lesson rows (the nine-field stub contract). internal_name is forwarded
  // as-is; the RPC coalesces absent/empty → lesson_name (migration 047), so no row is left null.
  const lessonsToInsert = resolved.map(({ c, topic_id }) => ({
    lesson_name:      c.lesson_name,
    description:      c.description,
    min_child_age:    c.min_child_age,
    max_child_age:    c.max_child_age,
    priority:         c.priority,
    track_id,
    topic_id,
    band_rationale:   c.band_rationale,
    safety_sensitive: c.safety_sensitive,
    // A1: the TRACK decides the kind, never the model — the stub schema has no kind field and
    // must not get one. create_lessons_with_segments has taken `kind` since migration 107 and
    // coalesces an absent one to 'lesson', so this is additive for every existing caller.
    kind:             lessonKind,
    ...(c.internal_name?.trim() && { internal_name: c.internal_name.trim() }),
    ...(created_by && { created_by }),
  }));

  // Step 10 — atomic lessons+segments insert (proven 010/011 function; not redefined).
  // Since migration 062 this is INSERT-OR-SELECT: a proposal whose name is already live in
  // this track is NOT inserted again — the RPC returns the existing row with created=false.
  // So the returned count is "rows resolved", not "rows created"; summarize to tell them
  // apart (and to stay correct against the pre-062 RPC, which sends no flag).
  const { data: createdLessons, error: rpcErr } = (await db
    .rpc("create_lessons_with_segments", { p_lessons: lessonsToInsert })) as {
    data: LessonCreateRow[] | null;
    error: { message: string } | null;
  };
  if (rpcErr || !createdLessons) throw new Error(`Lesson+segment insert failed: ${describeDbError(rpcErr)}`);
  const summary = summarizeLessonCreate(createdLessons);

  return {
    lessons_inserted:  summary.createdCount,
    // One segment is created per NEW lesson only — a reused lesson already has its segment.
    segments_inserted: summary.createdCount,
    // Lessons the model re-proposed that already existed in this track (062). Non-zero here
    // is normal on a re-run, not an error.
    lessons_reused:    summary.reusedCount,
    // Every id, created and reused alike, so nothing downstream holds a dangling reference.
    lesson_ids:        summary.ids,
    // Coverage-driven count: true when the model wanted MORE than the cap allowed.
    // topics_dropped names the dropped (least-essential) lessons — re-run with a
    // higher cap to include them, not a silent trim.
    coverage_truncated,
    topics_dropped,
    lessons:           createdLessons.map((l) => {
      const o = classes.find((c) => c.lesson_name === l.lesson_name);
      return {
        id: l.id, lesson_name: l.lesson_name, priority: o?.priority,
        topic: o?.topic, band_rationale: o?.band_rationale, safety_sensitive: o?.safety_sensitive,
        coverage_rationale: o?.coverage_rationale,
      };
    }),
    author_instructions_used: usedAuthorInstructions,
    // A1/A2 provenance: which prompt wrote these stubs and what kind they were stamped.
    prompt_type:       promptType,
    kind:              lessonKind,
    model: result.model,
  };
}
