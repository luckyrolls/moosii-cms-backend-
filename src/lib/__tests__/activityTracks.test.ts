// Activity tracks (A1/A2, 2026-12-04) — the pure half.
//
// Covers the three decisions that must agree across generate_lessons, POST /lessons/coverage-accept
// and POST /tracks/import: which prompt_type writes the stubs, which lessons.kind the rows are
// stamped with, and what POST /tracks/import accepts. The refusals that need a database read
// (the coverage audit's one remaining activity refusal, quizzes on an activity) are in
// src/routes/__tests__/jobPreconditions.test.ts, where the deps are injectable.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  ACTIVITY_PROMPT_TYPE,
  activityCoverageRead,
  activityProposalsFromStubs,
  isActivityTrack,
  lessonKindForTrack,
  missingActivityPromptMessage,
  stubPromptTypeFor,
} from "../activityTracks";
import { validateImportPayload, type ImportPayload } from "../trackImport";
import { quizSkipReason, lessonGateFor } from "../approvalSafety";

// ---------------------------------------------------------------- the flag → prompt + kind

test("only a literally true flag makes a track an activity track", () => {
  assert.equal(isActivityTrack(true), true);
  for (const v of [false, null, undefined]) assert.equal(isActivityTrack(v), false);
});

test("an activity track reads the activity_set prompt; everything else reads lesson", () => {
  assert.equal(stubPromptTypeFor(true), "activity_set");
  assert.equal(ACTIVITY_PROMPT_TYPE, "activity_set");
  for (const v of [false, null, undefined]) assert.equal(stubPromptTypeFor(v), "lesson");
});

test("the kind follows the same rule — a project without migration 142 still generates lessons", () => {
  assert.equal(lessonKindForTrack(true), "activity");
  // null/undefined is the pre-142 shape (the column does not exist, so the read yields nothing).
  for (const v of [false, null, undefined]) assert.equal(lessonKindForTrack(v), "lesson");
});

test("the missing-prompt message says the sentence a domain needs to act on", () => {
  const m = missingActivityPromptMessage("PGRST116");
  assert.match(m, /^no activity_set prompt for this domain/);
  assert.match(m, /prompt_type = 'activity_set'/);
  assert.match(m, /clear tracks\.is_activity_track/);
  assert.match(m, /\(PGRST116\)$/);
  // and it still reads correctly with no detail to append
  assert.doesNotMatch(missingActivityPromptMessage(), /\(\)/);
});

// ---------------------------------------------------------------- A4: never a quiz

test("A4: an activity segment is never planned a quiz, whatever its state", () => {
  const lesson = lessonGateFor({ is_published: false, archived_at: null, kind: "activity" },
    { archived_at: null, mode_archived: null, test_group: "live" });
  for (const mode of ["fill_missing", "replace"] as const) {
    const d = quizSkipReason(
      { seg_id: "s", lesson, question_count: 0, quiz_approved: false, regenerated_since_cutoff: false },
      mode
    );
    assert.equal(d.plan, false, `mode ${mode} must not plan a quiz`);
    assert.equal(d.skip, "activity");
  }
});

test("A4: an ordinary lesson is unaffected", () => {
  const lesson = lessonGateFor({ is_published: false, archived_at: null, kind: "lesson" },
    { archived_at: null, mode_archived: null, test_group: "live" });
  const d = quizSkipReason(
    { seg_id: "s", lesson, question_count: 0, quiz_approved: false, regenerated_since_cutoff: false },
    "fill_missing"
  );
  assert.equal(d.plan, true);
  assert.equal(d.skip, null);
});

// ---------------------------------------------------------------- POST /tracks/import

const base = (track: ImportPayload["track"]): ImportPayload => ({
  track,
  topic_name: "sleep",
  lessons: [{ lesson_name: "A row", priority: 300 }],
} as ImportPayload);

const fieldsOf = (p: ImportPayload) => validateImportPayload(p).map((e) => e.field);

test("import: is_activity_track is accepted on the CREATING form", () => {
  // Asserted on the FIELDS at fault, not an empty list: the one-row `lessons` stub here is
  // deliberately minimal, so the per-row rules have their own complaints and those are not
  // what this test is about.
  for (const v of [true, false, undefined]) {
    const fields = fieldsOf(base({ name: "Activities", ...(v !== undefined && { is_activity_track: v }) }));
    assert.ok(!fields.includes("track.is_activity_track"), `flag ${String(v)} must be accepted`);
    assert.ok(!fields.includes("track"), `flag ${String(v)} must not upset the track rule`);
  }
});

test("import: is_activity_track on an EXISTING track is refused, not ignored", () => {
  const errs = validateImportPayload(
    base({ id: "11111111-1111-4111-8111-111111111111", is_activity_track: true } as never)
  );
  assert.ok(errs.some((e) => e.field === "track.is_activity_track"));
  assert.match(
    errs.find((e) => e.field === "track.is_activity_track")!.message,
    /only applies to a track this import CREATES/
  );
});

test("import: a non-boolean is_activity_track is a payload error", () => {
  assert.ok(fieldsOf(base({ name: "Activities", is_activity_track: "yes" } as never))
    .includes("track.is_activity_track"));
  assert.ok(fieldsOf(base({ name: "Activities", is_activity_track: 1 } as never))
    .includes("track.is_activity_track"));
});

// ------------------------------------------- the coverage audit's shape translation (A2 reversed)
// activity_set answers { classes[] }; the CMS reads { coverage_read, proposals[] }. These two
// functions are that translation, and they are the reason an activity track has a generate door.

/** One stub exactly as the shared `lesson_stubs` schema requires it. */
const stub = (over: Record<string, unknown> = {}) => ({
  lesson_name: "Put the kettle on and sit down with it",
  internal_name: "Rest ritual: a deliberate pause with a hot drink",
  description: "If you feel like it, make a drink and sit with it, doing nothing else.",
  topic: "Rest and energy",
  priority: 110,
  min_child_age: null,
  max_child_age: null,
  band_rationale: "For a reader whose days have no shape now that appointments have stopped.",
  safety_sensitive: false,
  coverage_rationale: "Same ground as the stretching one, but this is resting on purpose.",
  ...over,
});

test("audit translation: every stub field passes through VERBATIM", () => {
  const input = stub();
  const [out] = activityProposalsFromStubs([input]);
  for (const [k, v] of Object.entries(input)) {
    assert.deepEqual(out[k], v, `field ${k} was not carried through unchanged`);
  }
});

test("audit translation: fills_gap is filled FROM coverage_rationale, which is also kept", () => {
  const [out] = activityProposalsFromStubs([stub()]);
  assert.equal(out.fills_gap, "Same ground as the stretching one, but this is resting on purpose.");
  assert.equal(out.coverage_rationale, out.fills_gap, "coverage_rationale must survive alongside it");
});

test("audit translation: the fields coverage-accept persists are all present", () => {
  // The accept route forwards exactly these; a missing one would silently default.
  const [out] = activityProposalsFromStubs([stub({ safety_sensitive: true })]);
  for (const f of ["lesson_name", "description", "topic", "priority", "min_child_age",
                   "max_child_age", "safety_sensitive", "band_rationale", "internal_name"]) {
    assert.ok(f in out, `accept needs ${f}`);
  }
  assert.equal(out.safety_sensitive, true, "a flagged activity must stay flagged through the accept");
});

test("audit translation: a missing or non-string coverage_rationale gives an empty fills_gap, never undefined", () => {
  const [a] = activityProposalsFromStubs([stub({ coverage_rationale: undefined })]);
  assert.equal(a.fills_gap, "");
  const [b] = activityProposalsFromStubs([stub({ coverage_rationale: 42 })]);
  assert.equal(b.fills_gap, "");
});

test("audit translation: a malformed or absent classes array is an empty list, not a throw", () => {
  for (const bad of [undefined, null, {}, "classes", 7]) {
    assert.deepEqual(activityProposalsFromStubs(bad as never), []);
  }
  assert.deepEqual(activityProposalsFromStubs([]), []);
});

test("coverage_read on an activity track is backend-written, says so, and has no thin areas", () => {
  const read = activityCoverageRead(3, 2);
  assert.deepEqual(read.thin_areas, [], "an activity track has no thin areas by definition");
  assert.match(read.summary, /3 activities already on it/);
  assert.match(read.summary, /2 new ones/);
  assert.match(read.summary, /variety of KIND/);
  // It must never read as if a model wrote it.
  assert.match(read.summary, /written by the backend, not by the model/);
});

test("coverage_read counts read naturally at one, and at zero (generate-on-empty)", () => {
  assert.match(activityCoverageRead(1, 1).summary, /1 activity already on it/);
  assert.ok(activityCoverageRead(1, 1).summary.includes("proposed 1 new one."));
  assert.match(activityCoverageRead(0, 5).summary, /0 activities already on it/);
  assert.match(activityCoverageRead(0, 5).summary, /5 new ones/);
});
