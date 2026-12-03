// Mapping migration 141's three unique violations to the right API answer.
//
// WHY THESE EXIST. An index that only raises 23505 turns a race into a 500 and a stack trace,
// which reads worse than the duplicate it prevented. Each index is mapped by NAME, so these
// tests are also what catches a rename in 141 that was not mirrored in importConflicts.ts.
// ⚠ `_stubEnv` MUST be the first import. `jobPreconditions` reaches `src/supabase.ts`
// transitively, which calls process.exit(1) when SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are
// unset — so the stubs have to be in place before that module loads, and import order is load
// order. The precondition under test injects its deps, so no request ever leaves the process.
import "../../routes/__tests__/_stubEnv";
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  uniqueViolationIndex,
  isLessonDuplicateViolation,
  isTrackNameViolation,
  isActivePipelineViolation,
  UNIQUE_INDEX,
  LEGACY_LESSON_INTERNAL_NAME_INDEX,
  LESSON_NAME_INDEX,
} from "../importConflicts";
import { pipelineInProgressError, ACTIVE_PIPELINE_STATUSES } from "../activePipeline";
import { checkJobPrecondition, type PreconditionDeps } from "../jobPreconditions";

/** A unique violation as supabase-js surfaces it. */
const violation = (index: string) => ({
  code: "23505",
  message: `duplicate key value violates unique constraint "${index}"`,
  details: `Key (track_id, lower(...))=(..., ...) already exists.`,
  hint: null,
});

// --- extracting the index name ------------------------------------------------------------

test("uniqueViolationIndex reads the constraint name out of a 23505", () => {
  assert.equal(uniqueViolationIndex(violation("some_index")), "some_index");
});

test("uniqueViolationIndex recognises the violation from the MESSAGE when code is lost", () => {
  // A fetch-level wrapper can drop `code` while keeping the server's sentence — the same
  // asymmetry describeDbError exists for.
  assert.equal(
    uniqueViolationIndex({ message: 'duplicate key value violates unique constraint "x_uq"' }),
    "x_uq"
  );
});

test("uniqueViolationIndex returns null for anything that is not a unique violation", () => {
  assert.equal(uniqueViolationIndex(null), null);
  assert.equal(uniqueViolationIndex(undefined), null);
  assert.equal(uniqueViolationIndex({ code: "23503", message: "FK violation" }), null);
  assert.equal(uniqueViolationIndex({ code: "23514", message: "check violation" }), null);
  assert.equal(uniqueViolationIndex({ message: "" }), null);
});

test("uniqueViolationIndex returns '' for a 23505 whose name did not survive", () => {
  // Distinguishable from null: it IS a unique violation, we just cannot say which. No predicate
  // below matches "", so an unnamed one falls through to the generic 500 rather than being
  // mapped to a wrong, friendly answer.
  assert.equal(uniqueViolationIndex({ code: "23505", message: "duplicate key" }), "");
  assert.equal(isTrackNameViolation({ code: "23505", message: "duplicate key" }), false);
  assert.equal(isActivePipelineViolation({ code: "23505", message: "duplicate key" }), false);
});

// --- each index to its meaning ------------------------------------------------------------

test("the lesson-handle indexes all mean 'duplicate lesson', old and new", () => {
  assert.ok(isLessonDuplicateViolation(violation(UNIQUE_INDEX.lessonInternalName)));
  assert.ok(isLessonDuplicateViolation(violation(LEGACY_LESSON_INTERNAL_NAME_INDEX)), "134's raw index");
  assert.ok(isLessonDuplicateViolation(violation(LESSON_NAME_INDEX)), "061's lesson_name index");
});

test("the three predicates do not overlap", () => {
  const cases = [
    [UNIQUE_INDEX.lessonInternalName, isLessonDuplicateViolation],
    [UNIQUE_INDEX.trackNameGroup, isTrackNameViolation],
    [UNIQUE_INDEX.activePipeline, isActivePipelineViolation],
  ] as const;
  for (const [idx, predicate] of cases) {
    assert.ok(predicate(violation(idx)), `${idx} should match its own predicate`);
    for (const [other, otherPredicate] of cases) {
      if (other === idx) continue;
      assert.equal(otherPredicate(violation(idx)), false, `${idx} must NOT match ${other}'s predicate`);
    }
  }
});

test("the index names are exactly the ones migration 141 creates", () => {
  // If 141 is renamed without renaming these, a friendly 409 silently becomes a 500. 141's own
  // VERIFY asserts the same three names from the other side.
  assert.equal(UNIQUE_INDEX.lessonInternalName, "lessons_track_internal_name_norm_uq");
  assert.equal(UNIQUE_INDEX.trackNameGroup, "tracks_name_group_active_uq");
  assert.equal(UNIQUE_INDEX.activePipeline, "jobs_one_active_pipeline_per_track_uq");
});

test("the active statuses match 141's index predicate", () => {
  assert.deepEqual([...ACTIVE_PIPELINE_STATUSES], ["queued", "running"]);
});

// --- the 409 body -------------------------------------------------------------------------

test("pipelineInProgressError names the job that holds the track", () => {
  const body = pipelineInProgressError("track-1", {
    id: "job-9",
    status: "running",
    created_at: null,
  });
  assert.equal(body.error.code, "pipeline_in_progress");
  assert.equal(body.error.track_id, "track-1");
  assert.equal(body.error.pipeline_job_id, "job-9");
  assert.equal(body.error.pipeline_job_status, "running");
  assert.match(body.error.message, /job-9/);
  assert.match(body.error.message, /running/);
});

test("pipelineInProgressError still answers when the blocking job cannot be found", () => {
  // findActivePipelineJob never throws and may return null; the refusal must still be a sentence.
  const body = pipelineInProgressError("track-1", null);
  assert.equal(body.error.code, "pipeline_in_progress");
  assert.equal(body.error.track_id, "track-1");
  assert.ok(!("pipeline_job_id" in body.error));
  assert.match(body.error.message, /queued or running pipeline/);
});

// --- the precondition: a second pipeline gives a 409 --------------------------------------

const deps = (active: { id: string; status: string } | null): PreconditionDeps => ({
  approvedImageCardIds: async () => [],
  trackGroupRefs: async () => new Map(),
  tagTrackRefs: async () => [],
  existingIds: async () => new Set(),
  activePipelineJob: async () => (active ? { ...active, created_at: null } : null),
});

test("a second pipeline on the same track is refused 409 pipeline_in_progress", () => {
  return checkJobPrecondition(
    "track_pipeline",
    { track_id: "track-1", pipeline: "full" },
    deps({ id: "job-7", status: "running" })
  ).then((pre) => {
    assert.equal(pre.ok, false);
    if (pre.ok) return;
    assert.equal(pre.status, 409);
    assert.equal(pre.code, "pipeline_in_progress");
    // Destructured from pipelineInProgressError's body, so the precondition's 409 and the
    // index-race 409 cannot carry different fields. `blocking_pipeline_job_id` is the same
    // value under the name the IMPORT's 200 uses (src/lib/activePipeline.ts says why).
    assert.deepEqual(pre.details, {
      track_id: "track-1",
      pipeline_job_id: "job-7",
      blocking_pipeline_job_id: "job-7",
      pipeline_job_status: "running",
    });
  });
});

test("a QUEUED pipeline blocks too, not just a running one", async () => {
  const pre = await checkJobPrecondition(
    "track_pipeline",
    { track_id: "track-1" },
    deps({ id: "job-8", status: "queued" })
  );
  assert.equal(pre.ok, false);
});

test("the FIRST pipeline on an idle track is allowed", async () => {
  const pre = await checkJobPrecondition("track_pipeline", { track_id: "track-1" }, deps(null));
  assert.deepEqual(pre, { ok: true });
});

test("a pipeline job with no track_id is not blocked — NULLs do not conflict in the index", async () => {
  const pre = await checkJobPrecondition("track_pipeline", {}, deps({ id: "job-7", status: "running" }));
  assert.deepEqual(pre, { ok: true }, "the index does not constrain it, so neither does the check");
});

test("another job type on a track with a running pipeline is NOT blocked by this rule", async () => {
  // 141's index is scoped to type='track_pipeline'. generate_lesson_titles also carries
  // track_id, and blocking it here would refuse work the database happily allows.
  const pre = await checkJobPrecondition(
    "generate_lesson_titles",
    { track_id: "track-1" },
    deps({ id: "job-7", status: "running" })
  );
  assert.deepEqual(pre, { ok: true });
});
