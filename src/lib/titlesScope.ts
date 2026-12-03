// ---------------------------------------------------------------------------
// WHICH LESSONS THE TITLES STAGE WOULD TITLE — the one definition, pure.
//
// `generateLessonTitles.loadScope` used to encode this as five PostgREST filters plus one
// in-code comparison, and its "No untitled lessons on this track" note spelled the rule out in
// prose. That was fine while nothing else needed to know. The pipeline's dry run now has to
// report, per stage, how many lessons are planned / already done / refused — and a second
// query shaped like loadScope's by hand is exactly the drift this module exists to prevent.
// loadScope now FILTERS ON THIS FUNCTION, so the scope and the count cannot disagree.
//
// WHY NOT `SkipReason`. The titles stage is not a per-unit batch: it makes ONE call for the
// whole track, there is no `by_reason` tally for it in any response, and two of its outcomes
// ("no internal_name", "already titled") have no SkipReason member. Adding members for them
// would widen SKIP_REASONS and therefore the content and image tallies, which must not change.
// So titles gets its own three-valued outcome and nothing else is touched.
// ---------------------------------------------------------------------------

export type TitlesLesson = {
  archived_at: string | null;
  is_published: boolean | null;
  description: string | null;
  internal_name: string | null;
  lesson_name: string | null;
};

export type TitlesOutcome =
  /** In scope: the stage will write a lesson_name and a description for it. */
  | "planned"
  /** Already titled — by an earlier run or by hand. Nothing to do, nothing withheld. */
  | "already_done"
  /** Out of scope: published, archived, or with no `internal_name` to title from. */
  | "refused";

/**
 * PURE. The titles stage's scope rule, in the order the stage applies it.
 *
 * ⚠ THIS IS `loadScope`'s FILTER. The SQL it replaced was:
 *   archived_at IS NULL, is_published = false, description IS NULL,
 *   internal_name IS NOT NULL   (+ in code: lesson_name === internal_name)
 * Every one of those is below and produces the same `planned` set. The two outcomes it did not
 * distinguish — refused vs already done — are what the dry run needed.
 */
export function titlesLessonOutcome(l: TitlesLesson): TitlesOutcome {
  // Lesson-level exclusions first, as everywhere else: they are absolute and say nothing about
  // whether a title exists.
  if (l.archived_at !== null) return "refused";
  if (l.is_published) return "refused";
  // The stage keys its reply by `internal_name` (prompt 0012 keys by id, but the handle is what
  // identifies the lesson to a human and what the import matched on). Without one there is
  // nothing to title from.
  if (l.internal_name === null || l.internal_name.trim() === "") return "refused";

  // A description means a title was already written — by a previous run, or by hand.
  if (l.description !== null) return "already_done";
  // Belt and braces, and loadScope's one in-code filter: an untitled lesson still carries its
  // handle as its lesson_name (the import seeds it that way). If they differ, someone has
  // written a real title even though the description is still empty.
  if (l.lesson_name !== l.internal_name) return "already_done";

  return "planned";
}

/** Tally of a track's lessons by titles outcome. Shaped like the per-stage lesson block. */
export type TitlesLessonTally = {
  lessons_in_track: number;
  lessons_planned: number;
  lessons_already_done: number;
  lessons_refused: number;
};

/** PURE. Roll a track's lessons up by outcome. The three always sum to `lessons_in_track`:
 *  every lesson lands in exactly one bucket, unlike the unit-based stages where a lesson can
 *  hold a mix. */
export function tallyTitlesLessons(lessons: TitlesLesson[]): TitlesLessonTally {
  const t: TitlesLessonTally = {
    lessons_in_track: lessons.length,
    lessons_planned: 0,
    lessons_already_done: 0,
    lessons_refused: 0,
  };
  for (const l of lessons) {
    const o = titlesLessonOutcome(l);
    if (o === "planned") t.lessons_planned++;
    else if (o === "already_done") t.lessons_already_done++;
    else t.lessons_refused++;
  }
  return t;
}
