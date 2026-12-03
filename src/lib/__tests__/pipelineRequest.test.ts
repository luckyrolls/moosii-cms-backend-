// The rules for STARTING a pipeline, now that there are two ways to do it:
//   POST /tracks/import       { …, pipeline?, … }   — a new sheet
//   POST /tracks/:id/pipeline { pipeline,    … }    — a track that already exists
//
// WHY THESE EXIST. The two paths share one handler, and must share one set of rules; a second
// copy drifts inside a slice (that is how the two MLP rebuild triggers diverged — CLAUDE.md,
// 2026-11-11). These tests pin BOTH callers against the shared module, including the one rule
// that is genuinely allowed to differ: `pipeline` is optional on import (absent = today's
// standalone titles job) and required on the new route.
//
// ⚠ `_stubEnv` MUST be the first import. `pipelineRequest` reaches `activePipeline` and
// `approvalSafety`, which reach `src/supabase.ts` transitively, and that module calls
// process.exit(1) when SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are unset. Import order is
// load order. Nothing here makes a request: every function under test is pure.
import "../../routes/__tests__/_stubEnv";
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  pipelineRequestProblems,
  pipelineQuizzes,
  pipelineTrackRefusal,
  type PipelineTrackRow,
} from "../pipelineRequest";
import { pipelineUnitCountsFromPlan, stagesFor } from "../../jobs/pipelineStages";
import { validateImportPayload, type ImportPayload } from "../trackImport";

const fields = (f: string[]) => f.sort();

// --- which names are legal, and the one rule that differs --------------------------------

test("an ABSENT pipeline is fine on import and refused on the standalone route", () => {
  assert.deepEqual(pipelineRequestProblems({}, { pipelineRequired: false }), []);

  const required = pipelineRequestProblems({}, { pipelineRequired: true });
  assert.equal(required.length, 1, "one problem, not three — the rest cannot be judged yet");
  assert.equal(required[0]!.field, "pipeline");
  assert.match(required[0]!.message, /required/);
});

test("an EMPTY or null pipeline counts as absent, not as an unknown name", () => {
  for (const v of ["", null, undefined]) {
    const probs = pipelineRequestProblems({ pipeline: v }, { pipelineRequired: true });
    assert.equal(probs.length, 1);
    assert.match(probs[0]!.message, /required/, `${JSON.stringify(v)} should read as missing`);
  }
});

test("an unknown pipeline name is refused on both paths, and only import mentions the old behaviour", () => {
  const onImport = pipelineRequestProblems({ pipeline: "everything" }, { pipelineRequired: false });
  assert.equal(onImport.length, 1);
  assert.match(onImport[0]!.message, /titles \| titles_content \| full/);
  assert.match(onImport[0]!.message, /omit it to run the titles job alone/, "import's legacy hint");

  const onRoute = pipelineRequestProblems({ pipeline: "everything" }, { pipelineRequired: true });
  assert.equal(onRoute.length, 1);
  assert.doesNotMatch(onRoute[0]!.message, /omit it/, "omitting it is not an option on this route");
});

test("every legal name passes (with a tone where the content stage needs one)", () => {
  assert.deepEqual(pipelineRequestProblems({ pipeline: "titles" }, { pipelineRequired: true }), []);
  for (const p of ["titles_content", "full"]) {
    assert.deepEqual(
      pipelineRequestProblems({ pipeline: p, tone_id: "tone-1" }, { pipelineRequired: true }),
      [],
      p
    );
  }
});

// --- the tone the content stage cannot run without ---------------------------------------

test("a pipeline WITH the content stage needs tone_id; titles alone does not", () => {
  for (const p of ["titles_content", "full"]) {
    const probs = pipelineRequestProblems({ pipeline: p }, { pipelineRequired: true });
    assert.deepEqual(fields(probs.map((x) => x.field)), ["tone_id"], p);
    assert.match(probs[0]!.message, /content stage/);
  }
  assert.deepEqual(pipelineRequestProblems({ pipeline: "titles" }, { pipelineRequired: true }), []);
});

test("a blank or non-string tone_id does not satisfy the content stage", () => {
  for (const t of ["", "   ", 42, null, {}]) {
    const probs = pipelineRequestProblems({ pipeline: "full", tone_id: t }, { pipelineRequired: true });
    assert.deepEqual(fields(probs.map((x) => x.field)), ["tone_id"], JSON.stringify(t));
  }
});

// --- quizzes: the type check, and the default --------------------------------------------

test("a non-boolean quizzes is refused — it used to be silently read as TRUE", () => {
  // The contract already promised this refusal (api-contract.md) but the import validator
  // never made it: `quizzes: "no"` fell through to `payload.quizzes !== false` and generated
  // quizzes. Sharing the rules is what fixed it, so this is the regression pin.
  const probs = pipelineRequestProblems(
    { pipeline: "full", tone_id: "t", quizzes: "no" },
    { pipelineRequired: true }
  );
  assert.deepEqual(fields(probs.map((x) => x.field)), ["quizzes"]);

  const onImport = validateImportPayload({
    track: { id: "t1" },
    topic_name: "development",
    pipeline: "full",
    tone_id: "tone-1",
    quizzes: "no",
    lessons: [{ internal_name: "A", min_age_months: 0, priority: 300 }],
  } as unknown as ImportPayload);
  assert.ok(
    onImport.some((e) => e.field === "quizzes"),
    "the import path refuses it too, through the same shared rule"
  );
});

test("quizzes DEFAULTS TRUE when the content stage runs, and false when it does not", () => {
  assert.equal(pipelineQuizzes("full", undefined), true);
  assert.equal(pipelineQuizzes("titles_content", undefined), true);
  assert.equal(pipelineQuizzes("full", false), false, "an explicit false wins");
  assert.equal(pipelineQuizzes("full", true), true);

  // No content stage: there is nothing to attach a quiz to, so it must be asked for and is
  // otherwise off. Asked for explicitly it stays true rather than being silently dropped.
  assert.equal(pipelineQuizzes("titles", undefined), false);
  assert.equal(pipelineQuizzes("titles", true), true);
  assert.equal(pipelineQuizzes(undefined, undefined), false, "import with no pipeline at all");
});

// --- the track-side refusals, in order ----------------------------------------------------

const TRACK = "2076eb8c-4d5b-4b52-86c9-6b22ecc47192";
const live = (over: Partial<PipelineTrackRow> = {}): PipelineTrackRow => ({
  id: TRACK,
  track_name: "Fine Motor | Typical Dev",
  archived_at: null,
  mode_archived: false,
  test_group: "a",
  ...over,
});
const JOB = { id: "job-7", status: "running", created_at: null };

test("a healthy track with lessons and no active pipeline is NOT refused", () => {
  assert.equal(
    pipelineTrackRefusal({ trackId: TRACK, track: live(), liveLessons: 16, active: null }),
    null
  );
});

test("a missing track is 404 track_not_found, and outranks the other two", () => {
  const r = pipelineTrackRefusal({ trackId: TRACK, track: null, liveLessons: 0, active: JOB });
  assert.equal(r?.status, 404);
  assert.equal(r?.code, "track_not_found");
});

test("a MANUALLY archived track is refused — the pipeline would plan nothing and 'succeed'", () => {
  const r = pipelineTrackRefusal({
    trackId: TRACK,
    track: live({ archived_at: "2026-11-01T00:00:00Z", mode_archived: false }),
    liveLessons: 16,
    active: null,
  });
  assert.equal(r?.status, 409);
  assert.equal(r?.code, "track_excluded");
  assert.match(r!.message, /Unarchive/);
});

test("a MODE-HIDDEN track is still buildable — it is another catalog's, not shelved", () => {
  // The same distinction nameClash and the two planners make (migration 128). Refusing it
  // would make a mode switch look like data loss.
  assert.equal(
    pipelineTrackRefusal({
      trackId: TRACK,
      track: live({ archived_at: "2026-11-01T00:00:00Z", mode_archived: true }),
      liveLessons: 16,
      active: null,
    }),
    null
  );
});

test("the legacy group is excluded, like the batches exclude it", () => {
  const r = pipelineTrackRefusal({
    trackId: TRACK,
    track: live({ test_group: "legacy" }),
    liveLessons: 16,
    active: null,
  });
  assert.equal(r?.code, "track_excluded");
});

test("an empty track is 409 track_has_no_lessons — importing is what populates it", () => {
  const r = pipelineTrackRefusal({ trackId: TRACK, track: live(), liveLessons: 0, active: null });
  assert.equal(r?.status, 409);
  assert.equal(r?.code, "track_has_no_lessons");
  assert.match(r!.message, /Import the sheet first/);
});

test("an active pipeline is 409 pipeline_in_progress, carrying the job id under BOTH names", () => {
  const r = pipelineTrackRefusal({ trackId: TRACK, track: live(), liveLessons: 16, active: JOB });
  assert.equal(r?.status, 409);
  assert.equal(r?.code, "pipeline_in_progress");
  const err = (r!.body as any).error;
  assert.equal(err.pipeline_job_id, "job-7", "matches the 200's pipeline_job_id");
  assert.equal(err.blocking_pipeline_job_id, "job-7", "matches the import 200's field name");
  assert.equal(err.pipeline_job_status, "running");
  assert.equal(err.track_id, TRACK);
});

test("no-lessons outranks pipeline_in_progress — the emptier fact is the more useful one", () => {
  const r = pipelineTrackRefusal({ trackId: TRACK, track: live(), liveLessons: 0, active: JOB });
  assert.equal(r?.code, "track_has_no_lessons");
});

// --- the estimate, from the planners rather than a multiplication -------------------------

test("a half-built track estimates the REMAINING work, not every lesson", () => {
  // The whole reason this route does not reuse the import's estimate. 47 lessons, 40 already
  // with content: the honest content figure is 7.
  const u = pipelineUnitCountsFromPlan({
    stages: stagesFor("full"),
    contentUnits: 7,
    quizUnits: 7,
    imageKnown: 240,
    untitledLessons: 0,
    cardsPerSegmentAvg: 6,
  });
  assert.equal(u.content, 7);
  assert.equal(u.quiz, 7);
  assert.equal(u.titles_calls, 0, "nothing untitled, so the titles stage makes NO call");
  assert.equal(u.image_known, 240);
  assert.equal(u.image_projected, 42, "7 new segments x 6 cards");
  assert.equal(u.image, 282);
  assert.equal(u.image_is_estimated, true);
});

test("the titles stage is ONE call for the whole track, or none at all", () => {
  const some = pipelineUnitCountsFromPlan({
    stages: stagesFor("titles"),
    contentUnits: 0, quizUnits: 0, imageKnown: 0, untitledLessons: 16, cardsPerSegmentAvg: 6,
  });
  assert.equal(some.titles_calls, 1, "16 untitled lessons are still ONE call");
  const none = pipelineUnitCountsFromPlan({
    stages: stagesFor("titles"),
    contentUnits: 0, quizUnits: 0, imageKnown: 0, untitledLessons: 0, cardsPerSegmentAvg: 6,
  });
  assert.equal(none.titles_calls, 0, "loadScope empty means no AI call, so no call is estimated");
});

test("a stage not in the pipeline contributes nothing, whatever the planners said", () => {
  const u = pipelineUnitCountsFromPlan({
    stages: stagesFor("titles_content"),
    contentUnits: 7, quizUnits: 7, imageKnown: 240, untitledLessons: 3, cardsPerSegmentAvg: 6,
  });
  assert.equal(u.content, 7);
  assert.equal(u.image, 0, "no images stage");
  assert.equal(u.image_known, 0);
  assert.equal(u.image_projected, 0);
});

test("quizzes off is the PLANNER's answer, not a second decision here", () => {
  // planTrackContent is asked with `quizzes`, so it returns 0 quiz units when they are off.
  // This function must not re-apply the flag — doing so twice is how a count silently halves.
  const u = pipelineUnitCountsFromPlan({
    stages: stagesFor("full"),
    contentUnits: 7, quizUnits: 0, imageKnown: 0, untitledLessons: 0, cardsPerSegmentAvg: 6,
  });
  assert.equal(u.quiz, 0);
  assert.equal(u.content, 7);
});

test("no measured cards-per-segment average means NO projected images, not a zero-cost lie", () => {
  const u = pipelineUnitCountsFromPlan({
    stages: stagesFor("full"),
    contentUnits: 7, quizUnits: 7, imageKnown: 12, untitledLessons: 0, cardsPerSegmentAvg: null,
  });
  assert.equal(u.image_projected, 0);
  assert.equal(u.image, 12, "the known slots still count; the unknowable part is simply absent");
});

test("a finished track estimates ZERO of everything — a 'full' re-run is a no-op", () => {
  const u = pipelineUnitCountsFromPlan({
    stages: stagesFor("full"),
    contentUnits: 0, quizUnits: 0, imageKnown: 0, untitledLessons: 0, cardsPerSegmentAvg: 6,
  });
  assert.deepEqual(
    { t: u.titles_calls, c: u.content, q: u.quiz, i: u.image },
    { t: 0, c: 0, q: 0, i: 0 },
    "every stage already skips work that is done, and the estimate must say so"
  );
});
