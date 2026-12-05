// Activity tracks (A1/A2, 2026-12-04) — the pure half.
//
// Covers the three decisions that must agree across generate_lessons, POST /lessons/coverage-accept
// and POST /tracks/import: which prompt_type writes the stubs, which lessons.kind the rows are
// stamped with, and what POST /tracks/import accepts. The refusals that need a database read
// (coverage audit on an activity track, quizzes on an activity) are in
// src/routes/__tests__/jobPreconditions.test.ts, where the deps are injectable.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  ACTIVITY_PROMPT_TYPE,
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
