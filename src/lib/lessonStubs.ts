// ---------------------------------------------------------------------------
// Creating lesson STUBS — the one path every caller shares.
//
// Three callers write lesson stubs: the `generate_lessons` job (ideation), `POST
// /lessons/coverage-accept` (accepting audit proposals), and `POST /tracks/import` (a
// spreadsheet sheet). They disagree about where the rows come from and agree about everything
// after that, so everything after that lives here:
//
//   • topic NAME -> topic_id, resolved against the closed `topics` vocabulary, FAILING LOUD
//     with every offender named. The model (or the human) supplies a name, never an id: an id
//     invites a hallucinated uuid that surfaces as an opaque FK error, while a bad name is
//     caught here with the allowed set in the message.
//   • the atomic insert, via create_lessons_with_segments — one transaction, insert-or-select
//     per (track_id, lesson_name) since 062, one segment per NEW lesson only.
//
// This was written twice before (generateLessons.ts step 8 and the coverage-accept route, each
// with its own copy of `normalize` and its own phrasing of the same error). The import would
// have been the third. One definition, one message.
// ---------------------------------------------------------------------------

import { summarizeLessonCreate, type LessonCreateRow } from "./lessonCreateResult";

export type TopicRef = { id: string; name: string | null };

/** PURE. The same normalisation both previous copies used: trimmed, lower-cased. */
export function normalizeTopicName(s: string | null | undefined): string {
  return (s ?? "").trim().toLowerCase();
}

/** PURE. A lookup from the topics table, built once per request.
 *
 *  A topic whose own name normalises to "" is LEFT OUT. `topics.name` is NOT NULL today, so
 *  this cannot happen live — but if it ever did, that row would sit under the empty-string key
 *  and then every caller that supplied NO topic would resolve straight to it. A resolver whose
 *  failure mode is "silently picks a topic" is the wrong shape regardless of whether the data
 *  currently allows it. */
export function topicIndex(topics: readonly TopicRef[]): Map<string, string> {
  const m = new Map<string, string>();
  for (const t of topics) {
    const key = normalizeTopicName(t.name);
    if (key === "") continue;
    m.set(key, t.id);
  }
  return m;
}

/** PURE. The resolution itself: the id, or null when the name is outside the vocabulary.
 *  An absent or blank name is a MISS, never a match — see topicIndex. */
export function resolveTopicId(topicName: string | null | undefined, index: ReadonlyMap<string, string>): string | null {
  const key = normalizeTopicName(topicName);
  if (key === "") return null;
  return index.get(key) ?? null;
}

/**
 * PURE. The one message shape for an unresolved topic: what was asked for, against what is
 * allowed, and the fact that nothing was written. `misses` is a list of "<what> → <topic>"
 * fragments so a caller can describe the offender in its own terms (a lesson name, a row
 * number) without this module knowing what a caller's rows are.
 */
export function topicMissMessage(misses: readonly string[], topics: readonly TopicRef[]): string {
  return (
    `${misses.length} item(s) name a topic outside the allowed set: ${misses.join("; ")}. ` +
    `Allowed: ${topics.map((t) => t.name).join(", ")}. Nothing inserted.`
  );
}

/** A row as `create_lessons_with_segments` wants it. `track_id` is REQUIRED here on purpose —
 *  `lessons.track_id` is nullable with a DEFAULT of the New Parents uuid, so a row that omits
 *  it lands in a real, wrong track with no error at all. Making it non-optional in the type is
 *  the cheapest possible guard against that. */
export type LessonStubRow = {
  track_id: string;
  lesson_name: string;
  description: string | null;
  min_child_age: number;
  max_child_age: number;
  priority: number;
  topic_id: string | null;
  internal_name?: string;
  curator_note?: string | null;
  band_rationale?: string | null;
  safety_sensitive?: boolean;
  created_by?: string;
  /** 'activity' ONLY for a track whose `is_activity_track` is true (decision A1, migration 142).
   *  The TRACK decides it; no model and no caller-supplied field ever does, and the stub output
   *  schemas have no kind field. Absent → the RPC coalesces to 'lesson' (migration 107), so every
   *  caller that does not set it behaves exactly as before. `with_quiz` is still NOT settable
   *  here (invariant 10) — an activity simply never gets a quiz planned (quizSkipReason). */
  kind?: "lesson" | "activity";
};

export type LessonStubResult = {
  created: number;
  existing: number;
  rows: ReturnType<typeof summarizeLessonCreate>["rows"];
  ids: string[];
};

/**
 * Insert lesson stubs through the shared atomic RPC.
 *
 * ONE transaction for the whole batch (PostgREST runs one per request, and the function is the
 * transaction). Idempotent per (track_id, lesson_name) against 061's partial unique index, so
 * a row whose name is already live comes back as the EXISTING row with `created = false`
 * rather than being inserted twice — which is why the result separates `created` from
 * `existing` instead of reporting a single count that would mean neither.
 *
 * `with_quiz` is NOT settable here and must never be added: it is DERIVED (invariant 10,
 * migration 063) and a BEFORE trigger overwrites anything supplied.
 */
export async function createLessonStubs(
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  db: any,
  rows: readonly LessonStubRow[]
): Promise<LessonStubResult> {
  if (rows.length === 0) return { created: 0, existing: 0, rows: [], ids: [] };

  const { data, error } = await db.rpc("create_lessons_with_segments", { p_lessons: rows });
  if (error || !data) {
    throw new Error(`Lesson+segment insert failed: ${error?.message ?? "no result"}`);
  }
  const summary = summarizeLessonCreate(data as LessonCreateRow[]);
  return {
    created: summary.createdCount,
    existing: summary.reusedCount,
    rows: summary.rows,
    ids: summary.ids,
  };
}
