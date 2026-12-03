// ---------------------------------------------------------------------------
// PER-STAGE LESSON COUNTS for the pipeline dry run — the unit→lesson roll-up, pure.
//
// WHY THIS EXISTS. `estimate.skipped.*.by_reason` counts UNITS and counts only REFUSALS, so it
// answers "what did the planner refuse" and nothing else. The CMS's Run-pipeline dialog needs a
// different question answered: of the lessons in this track, how many will this stage touch,
// how many are already done, and how many will it refuse? Three problems made that un-derivable:
//
//   1. "already done" was not recorded anywhere — the gate returned a bare
//      `{ plan: false, skip: null }` and the planner dropped it. It is now
//      `{ ..., done: true }` and the planners collect it (`already_done`).
//   2. the numbers were units, not lessons: 3 published lessons with quizzes on read as 6.
//   3. one lesson can hold a MIX of outcomes — a content unit planned and its quiz refused as
//      an `activity`, or one card imaged and the next not.
//
// (3) is why this is a function and not an addition. A lesson is classified by the strongest
// thing true of it, and the order is the point:
//
//   PLANNED      — at least one unit will run. It does not matter what else is true: the stage
//                  IS going to touch this lesson, and a dialog must say so.
//   REFUSED      — nothing will run and EVERY unit was refused. This is the brief's definition
//                  ("lessons whose units all appear in by_reason") and the strong one: it means
//                  the whole lesson is locked, not merely partly.
//   ALREADY DONE — nothing will run, and it was not wholly refused: at least one unit was
//                  already in place. The mixed done+refused lesson lands here deliberately,
//                  because "left alone" is the truthful summary of it.
//
// ⚠ THE THREE NEED NOT SUM TO `lessons_in_track`. A lesson with NO units at all — no segment
// yet, so the content planner never saw a segment for it — is in none of them. That is real and
// is documented rather than papered over: inventing a fourth bucket, or forcing the sum, would
// hide the fact that such a lesson gets nothing from this stage either way. (The TITLES stage
// is different and does sum — see tallyTitlesLessons in titlesScope.ts, where a lesson is
// itself the unit.)
//
// PURE. Unit-tested in src/lib/__tests__/pipelineLessonCounts.test.ts.
// ---------------------------------------------------------------------------

/** Anything carrying the lesson it belongs to. Both planners' unit records satisfy this. */
export type LessonScopedUnit = { lesson_id: string | null };

export type StageLessonCounts = {
  /** Lessons the planner enumerated for this track (its own `lessons` list). */
  lessons_in_track: number;
  /** At least one unit will run. */
  lessons_planned: number;
  /** Nothing will run; at least one unit was already in place, and not every unit was refused. */
  lessons_already_done: number;
  /** Nothing will run and EVERY unit was refused — the lesson is wholly locked. */
  lessons_refused: number;
};

const idsOf = (units: readonly LessonScopedUnit[]): Set<string> => {
  const s = new Set<string>();
  // A unit with no lesson_id cannot be attributed to a lesson and is dropped rather than
  // counted against some arbitrary one. The image planner can produce these (an orphan
  // segment); it already excludes them from `plan` for the same reason.
  for (const u of units) if (u.lesson_id) s.add(u.lesson_id);
  return s;
};

export function stageLessonCounts(args: {
  lessonsInTrack: number;
  planned: readonly LessonScopedUnit[];
  alreadyDone: readonly LessonScopedUnit[];
  refused: readonly LessonScopedUnit[];
}): StageLessonCounts {
  const planned = idsOf(args.planned);
  const done = idsOf(args.alreadyDone);
  const refused = idsOf(args.refused);

  let already_done = 0;
  let wholly_refused = 0;
  // Every lesson that appeared at all, minus the planned ones: those are settled already.
  for (const id of new Set([...done, ...refused])) {
    if (planned.has(id)) continue;
    if (refused.has(id) && !done.has(id)) wholly_refused++;
    else already_done++;
  }

  return {
    lessons_in_track: args.lessonsInTrack,
    lessons_planned: planned.size,
    lessons_already_done: already_done,
    lessons_refused: wholly_refused,
  };
}
