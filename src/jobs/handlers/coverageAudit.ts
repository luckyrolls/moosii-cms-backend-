import { randomUUID } from "crypto";
import { supabase } from "../../supabase";
import { getLLMClient } from "../../llm";
import { logAiCall, formatLlmPrompt } from "../../lib/aiLog";
import type { Job } from "../registry";
import { DOMAIN } from "../../lib/domain";
import { domainHasAgeAxis, resolveCoverageAgeSpan } from "../../lib/ageAxis";
import { describeDbError } from "../../lib/dbError";
import {
  ACTIVITY_PROMPT_TYPE,
  activityCoverageRead,
  activityProposalsFromStubs,
  isActivityTrack,
  lessonKindForTrack,
  missingActivityPromptMessage,
  type LessonKind,
  type StubPromptType,
} from "../../lib/activityTracks";

// Untyped alias for the prompts row (this prompt_type postdates database.types),
// matching generateLessons.ts.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// Track coverage audit: analyze a track's EXISTING lessons (as stubs — pre-content)
// against its topic + age span, and PROPOSE gap-filler lesson stubs. Splits the comparative
// gap-fill that generate_lessons already does — but returns proposals and WRITES NOTHING;
// a human picks, and the sync accept endpoint inserts via the same atomic RPC. The track
// load (Step 1) and existing-lessons load (Step 3) are reused verbatim from generateLessons.
//
// ON AN ACTIVITY TRACK it reads `activity_set` instead of `coverage_audit` (A2 REVERSED, Mark
// 2026-12-05 — the earlier decision refused the track, which left activity tracks with NO
// generation path, since this audit is the CMS's only generate door). Both shapes of the job are
// covered: generate-on-empty and the gap audit. Three things differ on that path and nothing else:
// which prompt row loads, two headers in the user message (the gap-fill wording contradicts the
// activity prompt's inverted anti-redundancy rule), and the translation of `{classes[]}` into the
// `{coverage_read, proposals[]}` the CMS reads (src/lib/activityTracks.ts). Accept is unchanged —
// POST /lessons/coverage-accept already stamps kind from the track (A1).

type Input = {
  track_id: string;
  // Age span override. When supplied, it WINS over the derived span (operator override); when
  // omitted, the span is derived from existing lessons. REQUIRED only when the track has ZERO
  // existing lessons (nothing to derive from). IGNORED on a domain with no age axis (financial):
  // the audit runs without a span (src/lib/ageAxis.ts).
  min_child_age?: number;
  max_child_age?: number;
  // Authoritative per-run guidance, injected as an AUTHOR INSTRUCTIONS block — same framing,
  // position, and semantics as generate_lessons (the prompt's AUTHOR INSTRUCTIONS section,
  // carried verbatim from the lesson prompt, treats it as overriding). Absent/blank → no block
  // injected, output byte-identical to before.
  author_instructions?: string;
};

type CoverageAuditPromptRow = {
  id: string;
  system_message: string;
  output_schema: Record<string, unknown>;
  model: string;
  temperature: number | null;
  max_tokens: number | null;
};

// Each proposal carries the fields the accept tail needs (topic + priority included) PLUS
// display-only fills_gap/rationale — so accept lands identically to an ideation stub.
type Proposal = {
  lesson_name: string;
  internal_name?: string;   // curator catalog handle (0008) — passes through to jobs.result;
                            // the accept endpoint forwards it, the RPC coalesces to lesson_name
  description: string;
  min_child_age: number | null;   // null on a domain with no age axis (financial, D-C1)
  max_child_age: number | null;
  topic: string;
  priority: number;
  fills_gap: string;
  rationale?: string;
};
type CoverageResult = {
  coverage_read: { summary: string; thin_areas?: Array<{ topic?: string; age_band?: string; note: string }> };
  proposals: Proposal[];
};

async function loadAuditPromptRow(promptType: StubPromptType | "coverage_audit"): Promise<CoverageAuditPromptRow> {
  const { data, error } = await db
    .from("prompts")
    .select("id, system_message, output_schema, model, temperature, max_tokens")
    .eq("prompt_type", promptType)
    .eq("is_active", true)
    .single();
  // A domain that flagged a track but never seeded its activity prompt gets THAT sentence — the
  // same one generate_lessons gives, because the fix is the same: seed the row or clear the flag.
  // POST /jobs already refuses this with a 400; this is the second line of defence.
  if (error || !data) {
    if (promptType === ACTIVITY_PROMPT_TYPE) {
      throw new Error(missingActivityPromptMessage(describeDbError(error)));
    }
    throw new Error(`No active ${promptType} prompt row found: ${describeDbError(error)}`);
  }
  const row = data as CoverageAuditPromptRow;
  if (!row.system_message) throw new Error(`${promptType} prompt row has no system_message`);
  if (!row.output_schema) throw new Error(`${promptType} prompt row has no output_schema`);
  if (!row.model) throw new Error(`${promptType} prompt row has no model`);
  return row;
}

// Bare section headers + data; all instructional content lives in system_message (the DB
// prompt row), same discipline as generateLessons.
function buildUserMessage(opts: {
  trackName: string;
  trackDescription: string;
  minAge: number | null;   // null = no age axis (financial): no span line, no age bands
  maxAge: number | null;
  topicNames: string[];
  existing: unknown[];
  usedPriorities: number[];
  additionalInfo?: string;
  // 'activity' rewrites exactly two headers. The lesson wording ("map coverage across subtopic
  // … propose ONLY gap-fillers; do not duplicate or closely overlap these") is the opposite of
  // what the activity prompt is told to do — it allows two activities about the same thing and
  // rejects the same ACTION twice — so leaving it would have the runtime message fight the
  // seeded prompt. Everything else, AUTHOR INSTRUCTIONS included, is byte-identical.
  kind: LessonKind;
}): string {
  const parts: string[] = [];
  const hasSpan = opts.minAge !== null && opts.maxAge !== null;
  parts.push(
    `TRACK\n` +
    `Name: ${opts.trackName}\n` +
    `Description: ${opts.trackDescription}` +
    (hasSpan ? `\nAge span to cover: ${opts.minAge}–${opts.maxAge} months` : "")
  );
  parts.push(`AVAILABLE TOPICS\n${opts.topicNames.join("\n")}`);
  const isActivity = opts.kind === "activity";
  if (opts.existing.length > 0) {
    // The trailing priority line is REQUIRED: the (verbatim) PRIORITY rule says "you will
    // be given the priority values already used in this track" and forbids collisions —
    // without this line that rule is dead text. Format matches generate_lessons exactly.
    parts.push(
      (isActivity
        ? `EXISTING ACTIVITIES IN THIS TRACK — do not propose an activity whose ACTION is already ` +
          `here; a similar subject is fine, the same gesture is not:\n`
        : `EXISTING LESSONS IN THIS TRACK — map coverage across subtopic${hasSpan ? " AND age band" : ""}, then propose ` +
          `ONLY gap-fillers; do not duplicate or closely overlap these:\n`) +
      `${JSON.stringify(opts.existing, null, 2)}\n` +
      `Priority values already in use: ${opts.usedPriorities.join(", ")}`
    );
  } else if (isActivity) {
    parts.push(
      `EXISTING ACTIVITIES IN THIS TRACK\nNone yet — propose a starting set for this track.`
    );
  } else {
    parts.push(
      hasSpan
        ? `EXISTING LESSONS IN THIS TRACK\nNone yet — the audit degenerates to full age-aware ideation across the span.`
        : `EXISTING LESSONS IN THIS TRACK\nNone yet — the audit degenerates to full ideation across the track.`
    );
  }
  // AUTHOR INSTRUCTIONS — mirrored verbatim from generate_lessons (same header, same trim,
  // same trailing position). The prompt's AUTHOR INSTRUCTIONS section makes this authoritative.
  if (opts.additionalInfo && opts.additionalInfo.trim()) {
    parts.push(`AUTHOR INSTRUCTIONS\n${opts.additionalInfo.trim()}`);
  }
  return parts.join("\n\n");
}

export async function coverageAuditHandler(job: Job): Promise<unknown> {
  const { track_id, min_child_age, max_child_age, author_instructions } = job.input as Input;
  if (!track_id) throw new Error("input.track_id is required");

  // Step 1 (VERBATIM from generate_lessons) — track name + description.
  const { data: track, error: trackErr } = await supabase
    .from("tracks").select("track_name, description, is_activity_track").eq("id", track_id).single();
  if (trackErr || !track) throw new Error(`Track not found: ${track_id} (${describeDbError(trackErr)})`);
  // THE TRACK decides which prompt writes the proposals, and it is the only thing that does.
  const activityTrack = isActivityTrack(track.is_activity_track);
  const promptType: StubPromptType | "coverage_audit" = activityTrack ? ACTIVITY_PROMPT_TYPE : "coverage_audit";
  const kind: LessonKind = lessonKindForTrack(track.is_activity_track);

  // Topics allow-set — injected verbatim; the accept endpoint resolves against the same set.
  const { data: topics, error: topicsErr } = await supabase
    .from("topics").select("id, name").order("sort_order", { ascending: true });
  if (topicsErr || !topics || topics.length === 0)
    throw new Error(`Failed to load topics: ${topicsErr?.message ?? "none found"}`);
  const topicNameById = new Map(topics.map((t) => [t.id, t.name]));

  // Step 3 (VERBATIM from generate_lessons) — existing lessons for comparison.
  const { data: existing, error: fetchErr } = await supabase
    .from("lessons")
    .select("lesson_name, description, min_child_age, max_child_age, priority, topic_id")
    .eq("track_id", track_id);
  if (fetchErr) throw new Error(`Failed to load existing lessons: ${fetchErr.message}`);
  const existingRows = existing ?? [];
  const existingForPrompt = existingRows.map((l) => ({
    lesson_name: l.lesson_name,
    description: l.description,
    min_child_age: l.min_child_age,
    max_child_age: l.max_child_age,
    priority: l.priority,
    topic: l.topic_id ? topicNameById.get(l.topic_id) ?? null : null,
  }));
  // Reference anchors for the PRIORITY rule (never collide with a value in use).
  const usedPriorities = existingRows.map((l) => l.priority).filter(Boolean) as number[];

  // Age span precedence: SUPPLIED span always wins (operator override — the CMS sends it when
  // the author narrows/widens the audit window); DERIVE [min,max] from existing lessons only
  // when the input omits it; REQUIRE it as input on a zero-lesson track (tracks carry no age
  // range column, so there is nothing to derive from). age_span_used reports the outcome.
  // A domain with no age axis (financial) runs with NO span and ignores a supplied one.
  const mins = existingRows.map((l) => l.min_child_age).filter((v): v is number => typeof v === "number");
  const maxs = existingRows.map((l) => l.max_child_age).filter((v): v is number => typeof v === "number");
  const span = resolveCoverageAgeSpan({
    hasAgeAxis: domainHasAgeAxis(DOMAIN),
    suppliedMin: min_child_age,
    suppliedMax: max_child_age,
    existingMins: mins,
    existingMaxs: maxs,
  });
  if (span.kind === "error") throw new Error(span.message);
  const minAge: number | null = span.kind === "span" ? span.min : null;
  const maxAge: number | null = span.kind === "span" ? span.max : null;

  // Prompt + LLM (params + schema from the DB row, like generate_lessons).
  const promptRow = await loadAuditPromptRow(promptType);
  const userMessage = buildUserMessage({
    trackName: track.track_name ?? "",
    trackDescription: track.description ?? "",
    minAge,
    maxAge,
    topicNames: topics.map((t) => t.name ?? "").filter(Boolean),
    existing: existingForPrompt,
    usedPriorities,
    additionalInfo: author_instructions,
    kind,
  });

  const correlationId = randomUUID();
  const client = getLLMClient("openai");
  const llmStart = Date.now();
  const result = await client.generate({
    instructions: promptRow.system_message,
    userPrompt: userMessage,
    rawJsonSchema: promptRow.output_schema,
    model: promptRow.model,
    temperature: promptRow.temperature ?? undefined,
    maxTokens: promptRow.max_tokens ?? undefined,
  });
  await logAiCall({
    correlationId,
    operation: activityTrack ? "activity_set_audit" : "coverage_audit",
    prompt: formatLlmPrompt(promptRow.system_message, userMessage),
    response: result.raw,
    model: result.model,
    latencyMs: Date.now() - llmStart,
    relatedEntityType: null,
    relatedEntityId: null,
    notes: `track_id: ${track_id}; prompt_type: ${promptType}; kind: ${kind}; age_span: ${span.kind === "span" ? `${minAge}-${maxAge}` : "none (no age axis)"}; existing_lessons: ${existingRows.length}; author_instructions: ${
      author_instructions && author_instructions.trim() ? JSON.stringify(author_instructions) : "none"
    }`,
  });
  if (result.finishReason === "length" || result.finishReason === "content_filter") {
    throw new Error(
      `OpenAI stopped with finish_reason="${result.finishReason}" for coverage_audit on track ${track_id} — not parseable. Retry the job.`
    );
  }

  let raw: unknown;
  try {
    raw = JSON.parse(result.text);
  } catch {
    throw new Error(`OpenAI returned non-JSON for ${promptType}.\nRaw: ${result.text}`);
  }

  // The two prompt rows answer in DIFFERENT shapes; the response below is one shape either way.
  //   coverage_audit → { coverage_read, proposals[] }   — used as-is
  //   activity_set   → { classes[] }                    — translated (activityTracks.ts): every
  //     stub field passes through verbatim, `fills_gap` is filled from the stub's own
  //     coverage_rationale, and `coverage_read` is written by the BACKEND because the stub schema
  //     has no such field and the response shape only grows (API conventions).
  let parsed: CoverageResult;
  if (activityTrack) {
    const proposals = activityProposalsFromStubs((raw as { classes?: unknown })?.classes);
    parsed = {
      coverage_read: activityCoverageRead(existingRows.length, proposals.length),
      proposals: proposals as unknown as Proposal[],
    };
  } else {
    parsed = raw as CoverageResult;
  }

  // Everything the CMS needs for current-vs-proposed side-by-side. WRITES NOTHING — proposals
  // are ephemeral (this result payload) until the human accepts them.
  return {
    track: { id: track_id, name: track.track_name, description: track.description, min_age: minAge, max_age: maxAge },
    // null when the domain has no age axis — the CMS renders the span only when present.
    age_span_used: span.kind === "span" ? { min: minAge, max: maxAge } : null,
    coverage_read: parsed.coverage_read,
    existing_lessons: existingForPrompt, // echoed for the CMS side-by-side — the track's existing
                                         // ITEMS, which are activities on an activity track
    proposals: parsed.proposals ?? [],
    model: result.model,
    // ADDITIVE (A2 reversed): which door this run used. 'coverage_audit' / 'lesson' on an ordinary
    // track, 'activity_set' / 'activity' on a flagged one — the same two fields generate_lessons
    // reports, so a CMS or a log can tell without re-reading the track.
    prompt_type: promptType,
    kind,
  };
}
