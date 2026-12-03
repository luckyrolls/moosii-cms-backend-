// ---------------------------------------------------------------------------
// Turning a database unique-violation into the right API answer. PURE.
//
// WHY THIS EXISTS. Migration 141 adds three unique indexes that make three races impossible:
// two imports creating the same track, two imports duplicating a lesson, and two pipelines
// running on one track. An index that merely raises 23505 turns a race into a 500 and a stack
// trace, which is worse to read than the duplicate it prevented. So each index is mapped, by
// name, to the answer that route already gives when it loses the race politely.
//
// The pairing of index name to meaning lives HERE, in one place, next to the names the migration
// creates — not spread across three catch blocks.
//
// ⚠ THE NAMES ARE A CONTRACT WITH MIGRATION 141. Renaming an index there without renaming it
// here turns its friendly 409 back into a 500. The migration's VERIFY asserts all three exist
// under exactly these names, so a rename fails loudly at apply time rather than quietly at
// request time.
// ---------------------------------------------------------------------------

import type { DbErrorLike } from "./dbError";

/** The three indexes 141 creates, by the name the migration uses. */
export const UNIQUE_INDEX = {
  /** (track_id, normalised internal_name) among live lessons — a duplicate lesson in a track. */
  lessonInternalName: "lessons_track_internal_name_norm_uq",
  /** (lower(trim(track_name)), test_group) among tracks not manually archived — a duplicate track. */
  trackNameGroup: "tracks_name_group_active_uq",
  /** ((input->>'track_id')) among queued/running track_pipeline jobs — a second pipeline. */
  activePipeline: "jobs_one_active_pipeline_per_track_uq",
} as const;

/** 134's older, RAW-string index. Still present (141 is additive), so it can still be the one
 *  that fires on an exactly-equal title. Mapped to the same answer as the normalised one. */
export const LEGACY_LESSON_INTERNAL_NAME_INDEX = "lessons_track_internal_name_active_uq";

/** 061's index on (track_id, lesson_name) — a different key, same friendly meaning. */
export const LESSON_NAME_INDEX = "lessons_track_name_active_uq";

/**
 * PURE. The index or constraint name a unique violation names, or null if the error is not a
 * unique violation at all.
 *
 * Reads `code` when it is there (23505 is the only unique-violation code) and otherwise falls
 * back to the message text, because a fetch-level wrapper can lose `code` while keeping the
 * server's sentence — the exact asymmetry `describeDbError` exists for.
 */
export function uniqueViolationIndex(err: DbErrorLike): string | null {
  if (!err) return null;
  const message = typeof err.message === "string" ? err.message : "";
  const details = typeof err.details === "string" ? err.details : "";
  const code = typeof err.code === "string" ? err.code : "";

  const looksUnique =
    code === "23505" || /duplicate key value violates unique constraint/i.test(message);
  if (!looksUnique) return null;

  // Postgres: duplicate key value violates unique constraint "the_name"
  const quoted = /unique constraint "([^"]+)"/i.exec(message) ?? /unique constraint "([^"]+)"/i.exec(details);
  return quoted ? quoted[1] : "";
}

/** PURE. Is this the error for two rows claiming one lesson handle in a track? */
export function isLessonDuplicateViolation(err: DbErrorLike): boolean {
  const idx = uniqueViolationIndex(err);
  return (
    idx === UNIQUE_INDEX.lessonInternalName ||
    idx === LEGACY_LESSON_INTERNAL_NAME_INDEX ||
    idx === LESSON_NAME_INDEX
  );
}

/** PURE. Is this the error for two tracks claiming one name in a group? */
export function isTrackNameViolation(err: DbErrorLike): boolean {
  return uniqueViolationIndex(err) === UNIQUE_INDEX.trackNameGroup;
}

/** PURE. Is this the error for a second active pipeline on one track? */
export function isActivePipelineViolation(err: DbErrorLike): boolean {
  return uniqueViolationIndex(err) === UNIQUE_INDEX.activePipeline;
}
