// The per-stage LESSON counts in the pipeline dry run, and the titles stage's scope rule.
//
// WHY THESE EXIST. `skipped.*.by_reason` counts refused UNITS, so three published lessons with
// quizzes on read as 6 and an already-built lesson reads as 0 — the CMS's "Left alone" line
// could not be built from it (documented in api-contract.md §2a-pipe2). These tests pin the
// three things that had to change together: the gate now NAMES the already-done outcome, the
// planners record it, and the roll-up turns units into lessons with a defined precedence.
import { test } from "node:test";
import assert from "node:assert/strict";
import { stageLessonCounts } from "../pipelineLessonCounts";
import { titlesLessonOutcome, tallyTitlesLessons, type TitlesLesson } from "../titlesScope";
import { contentSkipReason, quizSkipReason, imageSkipReason } from "../approvalSafety";

const u = (lesson_id: string | null) => ({ lesson_id });

// --- the gate's third outcome, which did not exist before ---------------------------------

const GATE = { published: false, archived: false, kind: "lesson" as const, editorially_approved: true };

test("a segment that already has content is ALREADY DONE, not refused", () => {
  const d = contentSkipReason(
    {
      seg_id: "s1", lesson: GATE, has_content: true, content_approved: false,
      has_approved_image: false, regenerated_since_cutoff: false,
    },
    "fill_missing"
  );
  assert.deepEqual(d, { plan: false, skip: null, done: true });
});

test("a segment with no content is planned, and carries no done flag", () => {
  const d = contentSkipReason(
    {
      seg_id: "s1", lesson: GATE, has_content: false, content_approved: false,
      has_approved_image: false, regenerated_since_cutoff: false,
    },
    "fill_missing"
  );
  assert.deepEqual(d, { plan: true, skip: null });
});

test("a REFUSAL is still a refusal and never also 'done'", () => {
  // The tallies must not change: a refused unit contributes a reason, a done unit does not,
  // and nothing contributes both.
  const refused = contentSkipReason(
    {
      seg_id: "s1", lesson: { ...GATE, published: true }, has_content: true,
      content_approved: false, has_approved_image: false, regenerated_since_cutoff: false,
    },
    "fill_missing"
  );
  assert.equal(refused.skip, "published");
  assert.ok(!refused.done, "a published lesson's segment is refused, not 'left alone'");
});

test("an already-imaged slot is ALREADY DONE; a quiz that already has questions too", () => {
  const img = imageSkipReason({
    sub_segment_id: "c1", lesson: GATE, has_image: true, segment_has_content: true,
  });
  assert.deepEqual(img, { plan: false, skip: null, done: true });

  const quiz = quizSkipReason(
    { seg_id: "s1", lesson: GATE, question_count: 4, quiz_approved: false, regenerated_since_cutoff: false },
    "fill_missing"
  );
  assert.deepEqual(quiz, { plan: false, skip: null, done: true });
});

test("REPLACE mode has no 'already done' — everything is planned or refused", () => {
  const d = contentSkipReason(
    {
      seg_id: "s1", lesson: GATE, has_content: true, content_approved: false,
      has_approved_image: false, regenerated_since_cutoff: false,
    },
    "replace"
  );
  assert.deepEqual(d, { plan: true, skip: null }, "replace rewrites existing content by design");
});

// --- units to lessons: the precedence ------------------------------------------------------

test("the half-built track from the brief: 2 planned, 4 already done", () => {
  // Moosii 34d08003 ("Feeding: Bottle Feeding"), verified live 2026-12-03: 6 live lessons, 4
  // with content. Content plans 2 segments and 2 quizzes; the other 4 lessons' units are done.
  const counts = stageLessonCounts({
    lessonsInTrack: 6,
    planned: [u("l5"), u("l6"), u("l5"), u("l6")],              // content + quiz for two lessons
    alreadyDone: [u("l1"), u("l2"), u("l3"), u("l4"), u("l1"), u("l2"), u("l3"), u("l4")],
    refused: [],
  });
  assert.deepEqual(counts, {
    lessons_in_track: 6,
    lessons_planned: 2,
    lessons_already_done: 4,
    lessons_refused: 0,
  });
});

test("PLANNED WINS: a lesson with one planned unit is planned, whatever else is true of it", () => {
  // One card imaged and the next not: the stage IS going to touch this lesson, and a confirm
  // dialog must say so rather than filing it under "left alone".
  const counts = stageLessonCounts({
    lessonsInTrack: 1,
    planned: [u("l1")],
    alreadyDone: [u("l1"), u("l1")],
    refused: [u("l1")],
  });
  assert.equal(counts.lessons_planned, 1);
  assert.equal(counts.lessons_already_done, 0);
  assert.equal(counts.lessons_refused, 0);
});

test("REFUSED means EVERY unit refused — the brief's definition, and the strong one", () => {
  const counts = stageLessonCounts({
    lessonsInTrack: 2,
    planned: [],
    refused: [u("l1"), u("l1"), u("l2")],
    alreadyDone: [],
  });
  assert.equal(counts.lessons_refused, 2);
  assert.equal(counts.lessons_already_done, 0);
});

test("a MIXED done+refused lesson counts as already done, not refused", () => {
  // Its content was already written and only its quiz was refused (an activity, say). Nothing
  // will run, and "left alone" is the truthful summary — it is not a locked lesson.
  const counts = stageLessonCounts({
    lessonsInTrack: 1,
    planned: [],
    alreadyDone: [u("l1")],
    refused: [u("l1")],
  });
  assert.equal(counts.lessons_already_done, 1);
  assert.equal(counts.lessons_refused, 0, "not wholly refused, so not refused");
});

test("the three buckets need NOT sum to lessons_in_track — a lesson with no units is in none", () => {
  // Real: Moosii 34d08003's image stage is 3 planned + 1 done of 6, because the two lessons
  // with no content have no cards and therefore no image slots at all. Forcing the sum would
  // hide that those lessons get nothing from the stage either way.
  const counts = stageLessonCounts({
    lessonsInTrack: 6,
    planned: [u("l1"), u("l2"), u("l3")],
    alreadyDone: [u("l4")],
    refused: [],
  });
  assert.equal(counts.lessons_planned + counts.lessons_already_done + counts.lessons_refused, 4);
  assert.equal(counts.lessons_in_track, 6);
});

test("duplicate units never double-count a lesson", () => {
  const counts = stageLessonCounts({
    lessonsInTrack: 1,
    planned: [u("l1"), u("l1"), u("l1")],
    alreadyDone: [],
    refused: [],
  });
  assert.equal(counts.lessons_planned, 1);
});

test("a unit with no lesson_id is dropped, not blamed on some other lesson", () => {
  // The image planner can see an orphan segment; it already excludes those from `plan`.
  const counts = stageLessonCounts({
    lessonsInTrack: 1,
    planned: [u(null)],
    alreadyDone: [u(null)],
    refused: [u(null)],
  });
  assert.deepEqual(counts, {
    lessons_in_track: 1, lessons_planned: 0, lessons_already_done: 0, lessons_refused: 0,
  });
});

test("an empty track is all zeros, not a crash", () => {
  assert.deepEqual(
    stageLessonCounts({ lessonsInTrack: 0, planned: [], alreadyDone: [], refused: [] }),
    { lessons_in_track: 0, lessons_planned: 0, lessons_already_done: 0, lessons_refused: 0 }
  );
});

// --- the titles stage's own rule -----------------------------------------------------------

const lesson = (over: Partial<TitlesLesson> = {}): TitlesLesson => ({
  archived_at: null,
  is_published: false,
  description: null,
  internal_name: "Palmer Grasp",
  lesson_name: "Palmer Grasp",
  ...over,
});

test("titlesLessonOutcome reproduces loadScope's five conditions exactly", () => {
  // The SQL it replaced: archived_at IS NULL, is_published = false, description IS NULL,
  // internal_name IS NOT NULL, and (in code) lesson_name = internal_name.
  assert.equal(titlesLessonOutcome(lesson()), "planned");
  assert.equal(titlesLessonOutcome(lesson({ archived_at: "2026-01-01T00:00:00Z" })), "refused");
  assert.equal(titlesLessonOutcome(lesson({ is_published: true })), "refused");
  assert.equal(titlesLessonOutcome(lesson({ internal_name: null })), "refused");
  assert.equal(titlesLessonOutcome(lesson({ internal_name: "   " })), "refused", "blank is no handle");
  assert.equal(titlesLessonOutcome(lesson({ description: "Already written." })), "already_done");
  assert.equal(
    titlesLessonOutcome(lesson({ lesson_name: "Spotting the Baby Grip" })),
    "already_done",
    "a hand-written title, even with the description still empty"
  );
});

test("the lesson-level exclusions outrank 'already titled'", () => {
  // Same precedence as everywhere else: a published lesson is out of scope, and saying
  // "already done" about it would imply the stage considered and skipped it benignly.
  assert.equal(
    titlesLessonOutcome(lesson({ is_published: true, description: "Written." })),
    "refused"
  );
  assert.equal(
    titlesLessonOutcome(lesson({ archived_at: "2026-01-01T00:00:00Z", description: "Written." })),
    "refused"
  );
});

test("the titles buckets ALWAYS sum to lessons_in_track — a lesson is itself the unit", () => {
  const t = tallyTitlesLessons([
    lesson(),
    lesson(),
    lesson({ description: "Written." }),
    lesson({ is_published: true }),
    lesson({ archived_at: "2026-01-01T00:00:00Z" }),
  ]);
  assert.deepEqual(t, {
    lessons_in_track: 5,
    lessons_planned: 2,
    lessons_already_done: 1,
    lessons_refused: 2,
  });
  assert.equal(
    t.lessons_planned + t.lessons_already_done + t.lessons_refused,
    t.lessons_in_track,
    "unlike content/images, this one must balance"
  );
});

test("a fully-titled track plans nothing, which is what makes titles_calls 0", () => {
  const t = tallyTitlesLessons([lesson({ description: "a" }), lesson({ description: "b" })]);
  assert.equal(t.lessons_planned, 0);
  assert.equal(t.lessons_already_done, 2);
});
