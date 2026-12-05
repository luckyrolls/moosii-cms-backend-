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
