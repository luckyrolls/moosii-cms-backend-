import { test } from "node:test";
import assert from "node:assert/strict";
import {
  PIPELINES,
  isPipelineName,
  stagesFor,
  initialStages,
  judgeStage,
  stageSummary,
  resumeFrom,
  stagesToResume,
  pipelineState,
  pipelineUnitCounts,
  JOB_TYPE_FOR_STAGE,
  type StageRecord,
  stopRequested,
  type ChildOutcome,
} from "../pipelineStages";

// --- the pipeline names ------------------------------------------------------------------

test("the three pipelines are titles / titles+content / full", () => {
  assert.deepEqual(stagesFor("titles"), ["titles"]);
  assert.deepEqual(stagesFor("titles_content"), ["titles", "content"]);
  assert.deepEqual(stagesFor("full"), ["titles", "content", "images"]);
  assert.deepEqual(Object.keys(PIPELINES), ["titles", "titles_content", "full"]);
});

test("isPipelineName accepts only the three, and nothing truthy-but-wrong", () => {
  for (const ok of ["titles", "titles_content", "full"]) assert.equal(isPipelineName(ok), true, ok);
  for (const bad of ["images", "content", "FULL", "", null, undefined, 1, {}, ["full"]]) {
    assert.equal(isPipelineName(bad), false, JSON.stringify(bad));
  }
});

test("each stage maps to the EXISTING job type — the pipeline reimplements nothing", () => {
  assert.deepEqual(JOB_TYPE_FOR_STAGE, {
    titles: "generate_lesson_titles",
    content: "generate_track_content",
    images: "generate_track_images",
  });
});

test("initialStages starts every stage waiting, in order", () => {
  const s = initialStages("full");
  assert.deepEqual(s.map((x) => x.stage), ["titles", "content", "images"]);
  assert.ok(s.every((x) => x.state === "waiting" && x.job_id === null && x.reason === null));
});

// --- titles: must fully succeed ----------------------------------------------------------

const ok = (result: Record<string, unknown>): ChildOutcome => ({ status: "succeeded", result, error: null });

test("titles: a clean pass advances", () => {
  const v = judgeStage("titles", ok({ lessons_titled: 16, lessons_failed: 0 }));
  assert.equal(v.state, "done");
  assert.equal(v.advance, true);
  assert.deepEqual(v.summary, { lessons_titled: 16, lessons_failed: 0 });
});

test("titles: NOTHING to title is not a failure — it advances", () => {
  // A re-run after a successful pass legitimately titles zero.
  const v = judgeStage("titles", ok({ lessons_titled: 0, lessons_failed: 0 }));
  assert.equal(v.state, "done");
  assert.equal(v.advance, true);
});

test("titles: ANY failure stops the pipeline, and the reason says why that matters", () => {
  const v = judgeStage("titles", ok({ lessons_titled: 15, lessons_failed: 1 }));
  assert.equal(v.state, "failed");
  assert.equal(v.advance, false);
  assert.match(v.reason!, /1 lesson\(s\) were not titled/);
  // The point is not the count, it is the consequence: content would be generated from a bare
  // Short Title for exactly those lessons.
  assert.match(v.reason!, /generates from the lesson title and description/);
});

test("titles: a failed job stops, carrying the job's own message", () => {
  const v = judgeStage("titles", { status: "failed", result: null, error: { message: "boom" } });
  assert.equal(v.state, "failed");
  assert.equal(v.advance, false);
  assert.match(v.reason!, /titles: boom/);
});

// --- content: total failure stops, partial continues -------------------------------------

test("content: a clean pass advances", () => {
  const v = judgeStage("content", ok({ total: 16, done: 16, failed: 0 }));
  assert.equal(v.state, "done");
  assert.equal(v.advance, true);
});

test("content: PARTIAL failure advances — the lessons that worked deserve their images", () => {
  const v = judgeStage("content", ok({ total: 16, done: 15, failed: 1 }));
  assert.equal(v.state, "done");
  assert.equal(v.advance, true);
  assert.equal(v.reason, null);
});

test("content: TOTAL failure stops, because that is systemic not per-unit", () => {
  const v = judgeStage("content", ok({ total: 16, done: 0, failed: 16 }));
  assert.equal(v.state, "failed");
  assert.equal(v.advance, false);
  assert.match(v.reason!, /every one of the 16 unit\(s\) failed/);
  assert.match(v.reason!, /check the tone and the provider/);
});

test("content: nothing planned is not a failure", () => {
  // Every segment already had approved content, so the batch planned zero units.
  const v = judgeStage("content", ok({ total: 0, done: 0, failed: 0 }));
  assert.equal(v.state, "done");
  assert.equal(v.advance, true);
});

test("content: one unit planned and failed IS total failure", () => {
  const v = judgeStage("content", ok({ total: 1, done: 0, failed: 1 }));
  assert.equal(v.state, "failed");
  assert.equal(v.advance, false);
});

// --- images: best effort, and last -------------------------------------------------------

test("images: success and partial failure both end done", () => {
  assert.equal(judgeStage("images", ok({ total: 94, done: 94, failed: 0 })).state, "done");
  assert.equal(judgeStage("images", ok({ total: 94, done: 80, failed: 14 })).state, "done");
  // Even a total failure of the LAST stage is reported as the job's own failure, not a pipeline
  // decision — there is nothing after it to protect.
  assert.equal(judgeStage("images", ok({ total: 94, done: 0, failed: 94 })).state, "done");
});

test("images: a failed JOB is a failed stage", () => {
  const v = judgeStage("images", { status: "failed", result: null, error: { message: "storage down" } });
  assert.equal(v.state, "failed");
  assert.match(v.reason!, /images: storage down/);
});

// --- stop beats every stage rule ---------------------------------------------------------

test("a child that ended STOPPED stops the pipeline, whatever the stage", () => {
  for (const stage of ["titles", "content", "images"] as const) {
    const v = judgeStage(stage, { status: "stopped", result: { done: 3, failed: 0 }, error: null });
    assert.equal(v.state, "stopped", stage);
    assert.equal(v.advance, false, stage);
    assert.match(v.reason!, /A stop was requested/);
  }
});

test("an unexpected status is treated as a failure, never advanced past", () => {
  for (const status of ["queued", "running", "weird", ""]) {
    const v = judgeStage("content", { status, result: null, error: null });
    assert.equal(v.state, "failed", status);
    assert.equal(v.advance, false, status);
    assert.match(v.reason!, /unexpected status/);
  }
});

test("a succeeded child with a NULL result is still judged, not crashed on", () => {
  const v = judgeStage("content", { status: "succeeded", result: null, error: null });
  assert.equal(v.state, "done");   // 0 done, 0 failed = nothing planned
  assert.deepEqual(v.summary, { total: 0, done: 0, failed: 0, skipped_by_reason: {} });
});

test("stageSummary keeps the skip tally for the batch stages and the counts for titles", () => {
  assert.deepEqual(stageSummary("titles", { lessons_titled: 4, lessons_failed: 1, extra: "ignored" }),
    { lessons_titled: 4, lessons_failed: 1 });
  assert.deepEqual(
    stageSummary("images", { total: 9, done: 8, failed: 1, skipped_by_reason: { approved_images: 2 } }),
    { total: 9, done: 8, failed: 1, skipped_by_reason: { approved_images: 2 } }
  );
});

// --- resume ------------------------------------------------------------------------------

const rec = (stage: StageRecord["stage"], state: StageRecord["state"]): StageRecord => ({
  stage, state, job_id: null, started_at: null, finished_at: null, summary: null, reason: null,
});

test("resume starts at the FIRST stage that did not succeed", () => {
  assert.equal(resumeFrom([rec("titles", "done"), rec("content", "failed"), rec("images", "waiting")]), "content");
  assert.equal(resumeFrom([rec("titles", "failed"), rec("content", "waiting"), rec("images", "waiting")]), "titles");
  assert.equal(resumeFrom([rec("titles", "done"), rec("content", "done"), rec("images", "stopped")]), "images");
});

test("resume is null when every stage is done", () => {
  assert.equal(resumeFrom([rec("titles", "done"), rec("content", "done"), rec("images", "done")]), null);
  assert.deepEqual(stagesToResume([rec("titles", "done"), rec("content", "done")]), []);
});

test("a resume runs that stage AND everything after it", () => {
  assert.deepEqual(
    stagesToResume([rec("titles", "done"), rec("content", "stopped"), rec("images", "waiting")]),
    ["content", "images"]
  );
  assert.deepEqual(
    stagesToResume([rec("titles", "failed"), rec("content", "waiting"), rec("images", "waiting")]),
    ["titles", "content", "images"]
  );
});

test("a stage that merely half-succeeded still counts as done for resume purposes", () => {
  // The batch rules already decided that a partial content stage advances, so a resume must not
  // redo it — and if it did, fill_missing would skip the finished work anyway.
  assert.deepEqual(stagesToResume([rec("titles", "done"), rec("content", "done"), rec("images", "failed")]), ["images"]);
});

// --- the pipeline's own state ------------------------------------------------------------

test("pipelineState: stopped beats failed beats running beats succeeded", () => {
  assert.equal(pipelineState([rec("titles", "done"), rec("content", "stopped")]), "stopped");
  assert.equal(pipelineState([rec("titles", "done"), rec("content", "failed")]), "failed");
  assert.equal(pipelineState([rec("titles", "done"), rec("content", "running")]), "running");
  assert.equal(pipelineState([rec("titles", "done"), rec("content", "waiting")]), "running");
  assert.equal(pipelineState([rec("titles", "done"), rec("content", "done")]), "succeeded");
  // A stop during one stage and a failure in another: the stop is what the human did, so it wins.
  assert.equal(pipelineState([rec("titles", "failed"), rec("content", "stopped")]), "stopped");
});

// --- the estimate ------------------------------------------------------------------------

test("the estimate: one titles call per track, one content unit per lesson", () => {
  const c = pipelineUnitCounts({ stages: ["titles", "content", "images"], lessons: 16, quizzes: false, cardsPerSegmentAvg: 6 });
  assert.equal(c.titles_calls, 1, "ONE call for the whole set, not one per lesson");
  assert.equal(c.content, 16);
  assert.equal(c.quiz, 0);
  assert.equal(c.image, 96);
  assert.equal(c.image_is_estimated, true);
});

test("the estimate: quizzes add one unit per lesson when asked for", () => {
  const c = pipelineUnitCounts({ stages: ["titles", "content"], lessons: 16, quizzes: true, cardsPerSegmentAvg: 6 });
  assert.equal(c.quiz, 16);
  assert.equal(c.image, 0, "no images stage, no image units");
});

test("the estimate: a shorter pipeline estimates only its own stages", () => {
  const c = pipelineUnitCounts({ stages: ["titles"], lessons: 16, quizzes: true, cardsPerSegmentAvg: 6 });
  assert.deepEqual([c.titles_calls, c.content, c.quiz, c.image], [1, 0, 0, 0]);
});

test("the estimate: with no measured cards-per-segment, images estimate to 0 rather than guessing", () => {
  const c = pipelineUnitCounts({ stages: ["titles", "content", "images"], lessons: 16, quizzes: false, cardsPerSegmentAvg: null });
  assert.equal(c.image, 0);
  assert.equal(c.image_is_estimated, true, "still labelled an estimate, so a 0 is not read as a count");
});

test("the estimate rounds the image figure rather than carrying a fraction", () => {
  const c = pipelineUnitCounts({ stages: ["images"], lessons: 7, quizzes: false, cardsPerSegmentAvg: 6.43 });
  assert.equal(c.image, 45);
});

// --- the stop flag predicate -------------------------------------------------------------

test("stopRequested is true only for a real timestamp", () => {
  assert.equal(stopRequested({ stop_requested_at: "2026-12-01T15:00:00Z" }), true);
  assert.equal(stopRequested({ stop_requested_at: null }), false);
  assert.equal(stopRequested({}), false);
  assert.equal(stopRequested(null), false);
  assert.equal(stopRequested(undefined), false);
});

// --- quizzes in the estimate -------------------------------------------------------------

test("quizzes add a unit per lesson to the pipeline's counts", () => {
  const on = pipelineUnitCounts({ stages: ["titles", "content", "images"], lessons: 16, quizzes: true, cardsPerSegmentAvg: 7.42 });
  const off = pipelineUnitCounts({ stages: ["titles", "content", "images"], lessons: 16, quizzes: false, cardsPerSegmentAvg: 7.42 });
  assert.equal(on.quiz, 16);
  assert.equal(off.quiz, 0);
  // Quizzes do not change how many cards get made, so the image estimate is identical.
  assert.equal(on.image, off.image);
});

test("quizzes are only ever counted when the content stage runs", () => {
  const c = pipelineUnitCounts({ stages: ["titles"], lessons: 16, quizzes: true, cardsPerSegmentAvg: 7.42 });
  assert.equal(c.quiz, 0, "no content stage, no quiz units — a quiz needs cards");
});
