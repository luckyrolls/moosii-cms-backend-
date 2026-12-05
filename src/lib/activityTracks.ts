// Activity tracks (decision A1/A2, Mark 2026-12-04; docs/FINDINGS-activity-tracks.md).
//
// A track carries `is_activity_track` (migration 142) and EVERYTHING generated on it is stamped
// lessons.kind = 'activity' at insert. Two consequences live here, as pure functions, because
// three call sites need the same answer and none of them should re-derive it:
//
//   1. which `prompts` row writes the stubs — an activity track has its OWN prompt_type;
//   2. which `lessons.kind` the rows are stamped with.
//
// THE TRACK DECIDES, never the model and never a caller-supplied field: the stub output schemas
// have no `kind` property and deliberately never will (A2). `create_lessons_with_segments` has
// accepted `kind` since migration 107 and coalesces an absent one to 'lesson', so adding it is
// additive for every existing caller.

/** The prompt_type an ACTIVITY track's stub generation reads. It must be its own type rather than
 *  a second active `lesson` row: the loader is `.single()`, so two active rows of one prompt_type
 *  fail every run instead of picking one. Same stub output schema as `lesson`. */
export const ACTIVITY_PROMPT_TYPE = "activity_set" as const;

export type StubPromptType = "lesson" | typeof ACTIVITY_PROMPT_TYPE;
export type LessonKind = "lesson" | "activity";

/** `true` only ever means the flag is literally true — a null, undefined or absent column (any
 *  project where 142 has not been applied yet) reads as an ordinary lesson track. */
export function isActivityTrack(flag: boolean | null | undefined): boolean {
  return flag === true;
}

export function stubPromptTypeFor(flag: boolean | null | undefined): StubPromptType {
  return isActivityTrack(flag) ? ACTIVITY_PROMPT_TYPE : "lesson";
}

export function lessonKindForTrack(flag: boolean | null | undefined): LessonKind {
  return isActivityTrack(flag) ? "activity" : "lesson";
}

/** The message a domain gets when it has flagged a track but never seeded the prompt. Kept here
 *  so the handler and its test agree on the sentence Mark asked for. */
export function missingActivityPromptMessage(detail?: string): string {
  return (
    `no activity_set prompt for this domain: this is an activity track, so generation needs an ` +
    `active prompts row with prompt_type = '${ACTIVITY_PROMPT_TYPE}'. Seed one for this ` +
    `deployment, or clear tracks.is_activity_track.` + (detail ? ` (${detail})` : "")
  );
}

// ---------------------------------------------------------------------------------------------
// THE COVERAGE AUDIT ON AN ACTIVITY TRACK (A2 REVERSED, Mark 2026-12-05)
//
// A2 originally had the audit REFUSE an activity track. That left activity tracks with no
// generation path at all, because the coverage audit is the CMS's only generate door — the CMS
// does not call `generate_lessons` directly. So the audit now runs on an activity track, reading
// `activity_set` instead of `coverage_audit`, for BOTH shapes of the job: generate-on-empty (no
// existing items) and the gap audit (some already there). Proposals are accepted through the
// unchanged `POST /lessons/coverage-accept`, which already stamps `kind` from the track (A1).
//
// The two prompt rows return DIFFERENT shapes, and the response the CMS reads must not change:
//   coverage_audit → { coverage_read, proposals[] }  (a proposal = a stub + `fills_gap`)
//   activity_set   → { classes[] }                   (a stub, no `fills_gap`)
// The two helpers below are that translation. They are pure so the mapping is unit-tested rather
// than inferred from a live model run.
// ---------------------------------------------------------------------------------------------

/** One stub as the shared output schema defines it (`lesson_stubs`, which `activity_set` reuses
 *  byte-identically). Only the fields the translation touches are named; everything else on the
 *  object is carried through untouched. */
export type ActivityStub = Record<string, unknown> & { coverage_rationale?: unknown };

/** `activity_set`'s `classes[]` → the audit's `proposals[]`.
 *
 *  Every field passes through VERBATIM — the two schemas are the same stub, so `lesson_name`,
 *  `description`, `topic`, `priority`, `min_child_age`, `max_child_age`, `internal_name`,
 *  `band_rationale`, `safety_sensitive` and `coverage_rationale` all land exactly as the model
 *  wrote them, and `POST /lessons/coverage-accept` persists the ones it already persisted.
 *
 *  The ONE added field is `fills_gap`, which the audit's schema requires and the stub schema does
 *  not have. It is filled from `coverage_rationale` rather than invented: on the activity prompt
 *  that field is defined as "why this activity belongs AND how it DIFFERS IN KIND from the others",
 *  which is the same one-line justification the CMS renders in that slot. `fills_gap` is
 *  display-only (the accept path never sends it), and `coverage_rationale` is kept alongside it, so
 *  nothing is lost or duplicated into a persisted column. */
export function activityProposalsFromStubs(classes: unknown): ActivityStub[] {
  if (!Array.isArray(classes)) return [];
  return classes.map((c) => {
    const stub = (c ?? {}) as ActivityStub;
    const why = typeof stub.coverage_rationale === "string" ? stub.coverage_rationale : "";
    return { ...stub, fills_gap: why };
  });
}

/** The audit's `coverage_read`, WRITTEN BY THE BACKEND on an activity track — the `activity_set`
 *  schema has no such field, and the response shape only grows (API conventions), so the key
 *  cannot simply go missing.
 *
 *  It is deliberately a statement of fact and nothing more: no model wrote it, so it must not read
 *  like a model's reading of the track. `thin_areas` is empty because an activity track HAS no thin
 *  areas — the quality bar is variety of KIND, not topic coverage, which is exactly the rule the
 *  activity prompt inverts. The per-proposal `coverage_rationale` carries how each one differs. */
export function activityCoverageRead(
  existingCount: number,
  proposedCount: number
): { summary: string; thin_areas: never[] } {
  const items = existingCount === 1 ? "1 activity" : `${existingCount} activities`;
  const props = proposedCount === 1 ? "1 new one" : `${proposedCount} new ones`;
  return {
    summary:
      `This is an activity track, so there is no coverage map: ${items} already on it, and the ` +
      `activity prompt proposed ${props}. An activity set is judged on variety of KIND (what the ` +
      `reader DOES), not on topic coverage — two activities about the same thing are fine, the ` +
      `same action twice is not. Each proposal's coverage_rationale says how it differs. ` +
      `This summary is written by the backend, not by the model.`,
    thin_areas: [],
  };
}
