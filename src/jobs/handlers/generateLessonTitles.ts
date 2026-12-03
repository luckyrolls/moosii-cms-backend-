import { randomUUID } from "crypto";
import { supabase } from "../../supabase";
import { getLLMClient } from "../../llm";
import { logAiCall, formatLlmPrompt } from "../../lib/aiLog";
import { loadPromptBanInstruction } from "../../lib/voiceLint";
import {
  validateTitlesAtom,
  type TitlesGenAtom,
  type TitlesRequest,
  type TitlesSummary,
} from "../../lib/lessonTitles";
import type { Job } from "../registry";
import {
  titlesLessonOutcome,
  tallyTitlesLessons,
  type TitlesLesson,
  type TitlesLessonTally,
} from "../../lib/titlesScope";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// ---------------------------------------------------------------------------
// generate_lesson_titles — give a freshly imported track's lessons parent-facing titles and
// descriptions, in ONE call for the whole track.
//
// WHY ONE CALL. The titles have to work as a SET: sixteen independently-generated titles
// repeat each other's openings and their descriptions overlap, because each one is written
// without knowing what the others cover. One call sees every Short Title at once and can
// divide the ground.
//
// WHY IT MATTERS AT ALL. The content batch's entire topical brief is `Lesson title:` and
// `Description:` (contentContext.ts:13-27), and the import deliberately leaves the title as
// the sheet's Short Title and the description NULL. Without this step the batch would generate
// a lesson's cards from the words "Midline Breakthrough" and nothing else.
//
// ⚠ IT WRITES THREE PLACES, NOT ONE. `create_lessons_with_segments` COPIES the lesson's name
// and description onto its segment at creation time, and the content prompt reads the
// SEGMENT's (generateSegmentContent.ts:280-284). So updating only `lessons` would leave the
// batch generating from the placeholder for ever:
//   lessons.lesson_name   — the parent-facing title
//   lessons.description   — the brief
//   segments.segment_name + segments.description — the copies the content batch actually reads
// The segment name matters too, not just the description: the prompt adds a `Lesson part:`
// line only when the segment name DIFFERS from the lesson title, so leaving the old Short
// Title there would make every card prompt carry a spurious "Lesson part: Midline
// Breakthrough".
// ---------------------------------------------------------------------------

type Input = {
  track_id: string;
  /** Optional: title only these internal_names (the CMS's per-lesson retry). Default = every
   *  untitled lesson on the track. */
  internal_names?: string[];
};

type TitlesPromptRow = {
  id: string;
  system_message: string;
  output_schema: Record<string, unknown>;
  model: string | null;
  temperature: number | null;
  max_tokens: number | null;
};

const MAX_GEN_ATTEMPTS = 3;

function resolveProvider(): "openai" | "gemini" {
  const p = (process.env.QUESTIONNAIRE_WRITER || "openai").toLowerCase();
  if (p !== "openai" && p !== "gemini") {
    throw new Error(`Invalid QUESTIONNAIRE_WRITER="${p}" (expected "openai" or "gemini")`);
  }
  return p;
}

type ScopedLesson = {
  id: string;
  internal_name: string;
  lesson_name: string;
  min_child_age: number | null;
  max_child_age: number | null;
  priority: number | null;
};

// THE SCOPE. The brief's clause arrived truncated ("lessons on the track where"), so this is
// the reading that cannot damage anything a human has touched:
//
//   archived_at IS NULL          — an archived lesson is not part of the catalog
//   is_published = false         — never rewrite what parents are already reading
//   description IS NULL          — the import's marker. Only the import writes NULL here;
//                                  every other path writes a real description (ideation) or
//                                  inherits the column default string. Measured 2026-12-01:
//                                  exactly 1 Moosii lesson has a NULL description.
//   lesson_name = internal_name  — belt and braces. If someone has already written a title by
//                                  hand, these differ and the lesson is left alone, even
//                                  though its description is still empty.
//
// Anything outside that is reported as skipped rather than silently dropped.
//
// ⚠ THE RULE NOW LIVES IN `titlesLessonOutcome` (src/lib/titlesScope.ts) and the filtering is
// done in code rather than as PostgREST predicates. The `planned` set is IDENTICAL — the pure
// function applies the same five conditions in the same order, and its tests pin that. It moved
// because the pipeline's dry run has to count lessons by outcome (planned / already titled /
// out of scope), and a second query shaped like this one by hand would drift from it.
//
// The read is now "every lesson on the track" instead of a pre-filtered set. That is one
// unfiltered select over a few hundred rows at most, and it is what lets ONE read answer both
// the scope and the tally.
async function loadAllForTitles(
  track_id: string,
  only?: string[]
): Promise<Array<ScopedLesson & TitlesLesson>> {
  let q = db
    .from("lessons")
    .select(
      "id, internal_name, lesson_name, description, archived_at, is_published, " +
        "min_child_age, max_child_age, priority"
    )
    .eq("track_id", track_id)
    .order("priority", { ascending: true });
  if (only && only.length > 0) q = q.in("internal_name", only);

  const { data, error } = await q;
  if (error) throw new Error(`Failed to load the track's lessons: ${error.message}`);
  return (data ?? []) as Array<ScopedLesson & TitlesLesson>;
}

async function loadScope(track_id: string, only?: string[]): Promise<ScopedLesson[]> {
  const all = await loadAllForTitles(track_id, only);
  return all.filter((l) => titlesLessonOutcome(l) === "planned");
}

/**
 * How many lessons the titles stage would actually title on this track, right now.
 *
 * EXPORTED SO THE PIPELINE'S DRY RUN CANNOT DISAGREE WITH THE RUN. 0 means the stage reports
 * "No untitled lessons on this track" and makes no AI call at all, which is what the estimate
 * must show.
 */
export async function untitledLessonCount(track_id: string): Promise<number> {
  return (await loadScope(track_id)).length;
}

/**
 * The titles stage's lessons, tallied by outcome, from the SAME read and the SAME rule the run
 * uses. This is the titles half of the pipeline dry run's per-stage lesson block.
 *
 * Unlike the content and image stages, the three buckets here always sum to `lessons_in_track`:
 * a lesson is one lesson, so it lands in exactly one bucket, whereas a lesson can hold a mix of
 * planned and already-done UNITS.
 */
export async function titlesLessonTally(track_id: string): Promise<TitlesLessonTally> {
  return tallyTitlesLessons(await loadAllForTitles(track_id));
}

async function loadTitlesPromptRow(): Promise<TitlesPromptRow> {
  const { data, error } = await db
    .from("prompts")
    .select("id, system_message, output_schema, model, temperature, max_tokens")
    .eq("prompt_type", "lesson_titles")
    .eq("is_active", true)
    .single();
  if (error || !data) {
    throw new Error(`No active lesson_titles prompt row found: ${error?.message ?? "not found"}`);
  }
  const row = data as TitlesPromptRow;
  if (!row.system_message) throw new Error("lesson_titles prompt row has no system_message");
  if (!row.output_schema) throw new Error("lesson_titles prompt row has no output_schema");
  return row;
}

export async function generateLessonTitlesHandler(job: Job): Promise<unknown> {
  const { track_id, internal_names } = job.input as Input;
  if (!track_id) throw new Error("input.track_id is required");

  const correlationId = randomUUID();
  const provider = resolveProvider();

  const { data: track, error: tErr } = await db
    .from("tracks")
    .select("id, track_name, description")
    .eq("id", track_id)
    .single();
  if (tErr || !track) throw new Error(`Track not found: ${track_id} (${tErr?.message ?? "no row"})`);

  const scope = await loadScope(track_id, internal_names);
  if (scope.length === 0) {
    // Not an error: a re-run after a successful pass lands here, and so does a track whose
    // lessons were all titled by hand.
    return {
      track_id,
      track_name: track.track_name,
      lessons_titled: 0,
      note:
        "No untitled lessons on this track. Scope is: not archived, not published, " +
        "description IS NULL, and lesson_name still equal to internal_name.",
      correlation_id: correlationId,
    };
  }

  const promptRow = await loadTitlesPromptRow();
  const avoid = await loadPromptBanInstruction();

  // ⚠ EACH LESSON GETS A SHORT ID, AND THE NAME AND AGE ARE SEPARATE FIELDS (fixed 2026-12-01).
  // The first version printed `- <name> (from N months)` on one line and asked the model to
  // echo the name back as the key. A real run failed 3/3 attempts because the model echoed the
  // WHOLE LINE, age label included — nothing in that line said where the name ended. A JSON
  // object per lesson removes the adjacency entirely, and the key is now a token (L1..Ln, in
  // priority order) that the model has no reason to embellish.
  const requested: TitlesRequest[] = scope.map((l, i) => ({
    id: `L${i + 1}`,
    internal_name: l.internal_name,
  }));
  const lessonJson = JSON.stringify(
    scope.map((l, i) => ({
      id: `L${i + 1}`,
      internal_name: l.internal_name,
      age_months: l.min_child_age,
    })),
    null,
    2
  );

  const userPrompt =
    `Track: "${track.track_name}"\n` +
    (track.description?.trim() ? `Track description: ${track.description.trim()}\n` : "") +
    `\nThese ${scope.length} lessons need a parent-facing title and a description. They are in ` +
    `teaching order.\n\n` +
    "Key your reply by `id`. `internal_name` is the curriculum's internal shorthand — a parent " +
    "must never see it, and it is NOT the title. `age_months` is when the lesson first appears; " +
    "it is context only and must never appear in the id or in the title.\n\n" +
    `${lessonJson}\n` +
    (avoid ? `\nAvoid: ${avoid}\n` : "") +
    `\nReturn one entry per id — all ${scope.length}, as a set.`;

  const client = getLLMClient(provider);
  const llmStart = Date.now();

  let lastErr: Error | null = null;
  let written: TitlesSummary | null = null;
  let model = "";
  let raw: unknown = null;
  let attempts = 0;

  for (let attempt = 1; attempt <= MAX_GEN_ATTEMPTS; attempt++) {
    attempts = attempt;
    const result = await client.generate({
      instructions: promptRow.system_message,
      userPrompt,
      responseSchema: promptRow.output_schema,
      ...(promptRow.model && { model: promptRow.model }),
      ...(promptRow.temperature !== null && { temperature: promptRow.temperature }),
      ...(promptRow.max_tokens !== null && { maxTokens: promptRow.max_tokens }),
    });
    model = result.model;
    raw = result.raw;

    if (result.finishReason === "length" || result.finishReason === "content_filter") {
      lastErr = new Error(`LLM stopped with finish_reason="${result.finishReason}"`);
      console.warn(`[generate_lesson_titles] attempt ${attempt}: ${lastErr.message}`);
      continue;
    }
    try {
      written = validateTitlesAtom(JSON.parse(result.text) as TitlesGenAtom, requested);
      break;
    } catch (err) {
      lastErr = err instanceof Error ? err : new Error(String(err));
      console.warn(`[generate_lesson_titles] attempt ${attempt}: ${lastErr.message}`);
    }
  }

  if (!written) {
    await logAiCall({
      correlationId,
      operation: "lesson_titles_generate",
      prompt: formatLlmPrompt(promptRow.system_message, userPrompt),
      response: raw,
      model,
      latencyMs: Date.now() - llmStart,
      relatedEntityType: "track",
      relatedEntityId: track_id,
      notes: `FAILED after ${MAX_GEN_ATTEMPTS} attempts: ${lastErr?.message}`,
    });
    throw new Error(
      `Lesson titles failed after ${MAX_GEN_ATTEMPTS} attempts. Last error: ${lastErr?.message}`
    );
  }

  // Write per lesson: the row, then its segment's name AND description (see the header).
  // Deliberately NOT one transaction — each lesson is independent, and a failure part-way
  // leaves earlier lessons correctly titled rather than rolling good work back. A re-run
  // picks up exactly the ones still untitled, because the scope is "description IS NULL".
  const titled: Array<{ lesson_id: string; internal_name: string; lesson_name: string }> = [];
  const failures: Array<{ internal_name: string; error: string }> = [];

  // Map ids back to lessons by construction: requested[i] was built from scope[i], so the id
  // is this call's handle for that lesson and nothing else is consulted.
  for (const [i, lesson] of scope.entries()) {
    const spec = written.byId.get(requested[i]!.id)!;
    try {
      const { error: lErr } = await db
        .from("lessons")
        .update({ lesson_name: spec.lesson_name, description: spec.description })
        .eq("id", lesson.id);
      if (lErr) throw new Error(`lessons update failed: ${lErr.message}`);

      const { error: sErr } = await db
        .from("segments")
        .update({ segment_name: spec.lesson_name, description: spec.description })
        .eq("lesson_id", lesson.id);
      if (sErr) throw new Error(`segments update failed: ${sErr.message}`);

      titled.push({
        lesson_id: lesson.id,
        internal_name: lesson.internal_name,
        lesson_name: spec.lesson_name,
      });
    } catch (e) {
      failures.push({
        internal_name: lesson.internal_name,
        error: e instanceof Error ? e.message : String(e),
      });
    }
  }

  await logAiCall({
    correlationId,
    operation: "lesson_titles_generate",
    prompt: formatLlmPrompt(promptRow.system_message, userPrompt),
    response: raw,
    model,
    latencyMs: Date.now() - llmStart,
    relatedEntityType: "track",
    relatedEntityId: track_id,
    notes: `provider=${provider}, attempts=${attempts}, requested=${requested.length}, titled=${titled.length}, failed=${failures.length}`,
  });

  return {
    track_id,
    track_name: track.track_name,
    lessons_titled: titled.length,
    lessons_failed: failures.length,
    titled,
    failures,
    provider,
    model,
    attempts,
    correlation_id: correlationId,
  };
}
