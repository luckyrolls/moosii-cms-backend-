// Slice A2 — the plan-preview route's input handling, and the per-lesson report the two
// executors write into jobs.result. No database: _stubEnv points the Supabase client at a
// socket that answers 503 instantly, so every query fails cleanly and nothing real is touched.
// The assembly logic itself is covered pure in src/lib/__tests__/batchReport.test.ts.
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import "./_stubEnv";
import express from "express";
import { parsePreviewQuery } from "../trackBuildout";

type Json = { status: number; json: any };

async function withServer(fn: (base: string) => Promise<void>): Promise<void> {
  const { trackBuildoutRouter } = await import("../trackBuildout");
  const app = express();
  app.use(express.json());
  // The admin gate is jwtAuthMiddleware's job and is covered by capabilityGates.test.ts; what
  // is under test here is the ROUTE's own parsing.
  app.use((req, _res, next) => {
    (req as any).user = { id: "11111111-1111-4111-8111-111111111111", role: "admin" };
    next();
  });
  app.use("/tracks", trackBuildoutRouter);

  const server = http.createServer(app);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  const { port } = server.address() as { port: number };
  try {
    await fn(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}

/** The stop flag, stubbed off. Injected everywhere so the suite does not pay for a per-unit
 *  read against the 503 stub server — and so the stop PATH can be driven deliberately below. */
const NO_STOP = async () => false;

const get = async (base: string, path: string): Promise<Json> => {
  const res = await fetch(`${base}${path}`);
  return { status: res.status, json: await res.json().catch(() => null) };
};

const TRACK = "2076eb8c-4d5b-4b52-86c9-6b22ecc47192";

// ── parsing (pure: no round trip, so the whole matrix is cheap) ─────────────────────────

test("preview query: mode accepts the two batch modes and nothing else", () => {
  for (const mode of ["fill_missing", "replace"]) {
    const r = parsePreviewQuery({ mode });
    assert.equal(r.ok && r.query.mode, mode);
  }
  assert.equal(parsePreviewQuery({}).ok && parsePreviewQuery({}).query.mode, "fill_missing");
  for (const bad of ["replace_all", "REPLACE", "fill", "1"]) {
    const r = parsePreviewQuery({ mode: bad });
    assert.deepEqual(r.ok, false);
    if (!r.ok) assert.equal(r.code, "bad_mode");
  }
});

test("preview query: the two booleans accept true/false/1/0 and refuse anything else", () => {
  for (const key of ["quizzes", "only_editorially_approved"] as const) {
    for (const [v, want] of [["true", true], ["1", true], ["false", false], ["0", false]] as const) {
      const r = parsePreviewQuery({ [key]: v });
      assert.equal(r.ok && r.query[key], want, `${key}=${v}`);
    }
    for (const bad of ["yes", "2", "maybe", "TRUE"]) {
      const r = parsePreviewQuery({ [key]: bad });
      assert.deepEqual(r.ok, false, `${key}=${bad}`);
      if (!r.ok) assert.equal(r.code, "bad_request");
    }
    // absent means false — the default for both (images do NOT require editorial approval)
    assert.equal(parsePreviewQuery({}).ok && parsePreviewQuery({}).query[key], false);
  }
});

test("preview query: window_days is bounded, and defaults to 90 days", () => {
  assert.equal(parsePreviewQuery({}).ok && parsePreviewQuery({}).query.window_days, 90);
  assert.equal(parsePreviewQuery({ window_days: "30" }).ok && parsePreviewQuery({ window_days: "30" }).query.window_days, 30);
  // "" is Number("") === 0, i.e. out of range — refused rather than silently defaulted.
  for (const bad of ["0", "-5", "4000", "abc", ""]) {
    assert.deepEqual(parsePreviewQuery({ window_days: bad }).ok, false, JSON.stringify(bad));
  }
});

// ── the route itself: one refusal, one pass-through (each DB-less call costs ~7s) ─────────

test("preview: a bad query is 400 before any query runs", async () => {
  await withServer(async (base) => {
    const r = await get(base, `/tracks/${TRACK}/plan-preview?mode=replace_all`);
    assert.equal(r.status, 400);
    assert.equal(r.json.error.code, "bad_mode");
  });
});

test("preview: a valid query reaches the planners, and a dead database is a clean error", async () => {
  await withServer(async (base) => {
    const r = await get(base, `/tracks/${TRACK}/plan-preview?mode=replace&quizzes=true`);
    assert.notEqual(r.status, 400);
    assert.equal(r.status, 500);
    assert.match(r.json.error.code, /plan_failed|db_error/);
    assert.equal(r.json.per_lesson, undefined);   // never a half-answer
  });
});

// ---------------------------------------------------------------------------
// The executors' per-lesson report, driven with an injected runUnit (no LLM, no images).
// jobs.result writes go to the 503 stub and are ignored, exactly as the progress writer
// already tolerates; what is asserted is the RETURNED result.
// ---------------------------------------------------------------------------

test("content run: per_lesson carries planned/done/failed and the errors, per lesson", async () => {
  const { executeTrackContent, pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const planned = {
    plan: [
      { type: "content" as const, seg_id: "s1", ref: "content:s1", lesson_id: "L1" },
      { type: "quiz" as const, seg_id: "s1", ref: "quiz:s1", lesson_id: "L1" },
      { type: "content" as const, seg_id: "s2", ref: "content:s2", lesson_id: "L2" },
    ],
    skipped_approved: 1,
    skipped_by_reason: {
      published: 0, archived: 0, approved_images: 1, approved_content: 0,
      resume: 0, no_content: 0, activity: 1, not_editorially_approved: 0, content_failed: 0,
    },
    lessons: [
      { lesson_id: "L1", lesson_name: "One", kind: "lesson" as const, is_published: false, archived: false },
      { lesson_id: "L2", lesson_name: "Two", kind: "lesson" as const, is_published: false, archived: false },
      { lesson_id: "L3", lesson_name: "An activity", kind: "activity" as const, is_published: false, archived: false },
    ],
    skipped: [
      { kind: "content" as const, ref: "content:s9", lesson_id: "L3", reason: "approved_images" as const },
      { kind: "quiz" as const, ref: "quiz:s9", lesson_id: "L3", reason: "activity" as const },
    ],
    // s1 needs BOTH, so it is ONE sequential task (2026-11-30 fix); s2 is content only.
    tasks: [] as ReturnType<typeof pairUnits>,
  };
  planned.tasks = pairUnits(planned.plan);

  const result = await executeTrackContent("job-1", planned, "tone-1", async (unit) => {
    if (unit.ref === "content:s2") throw new Error("model said no");
  }, NO_STOP);

  assert.equal(result.total, 3);
  assert.equal(result.done, 2);
  assert.equal(result.failed, 1);
  assert.equal(result.status, "completed_with_errors");

  const byId = new Map(result.per_lesson.map((r) => [r.lesson_id, r]));
  assert.deepEqual(byId.get("L1")!.planned_by_kind, { content: 1, quiz: 1, image: 0 });
  assert.equal(byId.get("L1")!.done, 2);
  assert.equal(byId.get("L1")!.failed, 0);
  assert.equal(byId.get("L2")!.failed, 1);
  assert.deepEqual(byId.get("L2")!.errors, [{ unit: "content:s2", message: "model said no" }]);
  // The refused lesson is reported WITH its reasons, not merely absent.
  assert.deepEqual(byId.get("L3")!.skipped, { approved_images: 1, activity: 1 });
  assert.equal(byId.get("L3")!.planned, 0);
  // findings_count is slice B's field and stays null; tokens resolve to 0 with no log reachable.
  assert.equal(byId.get("L1")!.findings_count, null);
  assert.equal(byId.get("L1")!.tokens, 0);
  // The pre-A2 fields are untouched (backwards compatible).
  assert.equal(result.skipped_approved, 1);
  assert.equal(result.skipped_by_reason.activity, 1);
  assert.equal(result.current_unit, null);
});

test("image run: per_lesson reports image_calls, and tokens stay null on this batch", async () => {
  const { executeTrackImages } = await import("../../jobs/handlers/generateTrackImages");
  const planned = {
    plan: [
      { sub_segment_id: "c1", ref: "image:c1", lesson_id: "L1" },
      { sub_segment_id: "c2", ref: "image:c2", lesson_id: "L1" },
    ],
    skipped_no_content: 1,
    skipped_by_reason: {
      published: 0, archived: 0, approved_images: 0, approved_content: 0,
      resume: 0, no_content: 1, activity: 0, not_editorially_approved: 2, content_failed: 0,
    },
    lessons: [
      { lesson_id: "L1", lesson_name: "One", kind: "lesson" as const, is_published: false, archived: false },
      { lesson_id: "L2", lesson_name: "Two", kind: "lesson" as const, is_published: false, archived: false },
    ],
    skipped: [
      { kind: "image" as const, ref: "image:c3", lesson_id: "L1", reason: "no_content" as const },
      { kind: "image" as const, ref: "image:c4", lesson_id: "L2", reason: "not_editorially_approved" as const },
      { kind: "image" as const, ref: "image:c5", lesson_id: "L2", reason: "not_editorially_approved" as const },
    ],
    editorial: { lessons_eligible: 2, lessons_without_editorial_approval: 1 },
  };

  const result = await executeTrackImages("job-2", planned, async () => {}, NO_STOP);

  assert.equal(result.total, 2);
  assert.equal(result.done, 2);
  assert.equal(result.status, "succeeded");
  const byId = new Map(result.per_lesson.map((r) => [r.lesson_id, r]));
  assert.deepEqual(byId.get("L1")!.planned_by_kind, { content: 0, quiz: 0, image: 2 });
  assert.deepEqual(byId.get("L2")!.skipped, { not_editorially_approved: 2 });
  // No log reachable -> 0 calls attributed; tokens stay null because the prompt-writer call
  // logs no entity, so per-lesson tokens would never be honest on this batch.
  assert.equal(byId.get("L1")!.image_calls, 0);
  assert.equal(byId.get("L1")!.tokens, null);
  // Pre-A2 fields unchanged.
  assert.equal(result.skipped_no_content, 1);
  assert.equal(result.skipped_by_reason.not_editorially_approved, 2);
});

test("image handler: only_editorially_approved must be a boolean", async () => {
  const { generateTrackImagesHandler } = await import("../../jobs/handlers/generateTrackImages");
  await assert.rejects(
    () =>
      generateTrackImagesHandler({
        id: "job-3",
        input: { track_id: TRACK, only_editorially_approved: "yes" },
        created_at: new Date().toISOString(),
      } as never),
    /only_editorially_approved must be a boolean/
  );
});

// ---------------------------------------------------------------------------
// The 2026-11-30 ordering defect: a greenfield segment's quiz ran before its cards existed.
// ---------------------------------------------------------------------------

const unit = (type: "content" | "quiz", seg: string, lesson = "L1") => ({
  type,
  seg_id: seg,
  ref: `${type}:${seg}`,
  lesson_id: lesson,
});

test("pairUnits: a segment needing BOTH becomes ONE sequential task", async () => {
  const { pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const tasks = pairUnits([unit("content", "s1"), unit("quiz", "s1")]);
  assert.equal(tasks.length, 1);
  assert.equal(tasks[0].kind, "content_then_quiz");
  if (tasks[0].kind === "content_then_quiz") {
    assert.equal(tasks[0].content.ref, "content:s1");
    assert.equal(tasks[0].quiz.ref, "quiz:s1");
  }
});

test("pairUnits: a quiz-only segment stays its own task (it already has cards)", async () => {
  const { pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const tasks = pairUnits([unit("quiz", "s2")]);
  assert.deepEqual(tasks.map((x) => x.kind), ["quiz"]);
});

test("pairUnits: content-only, paired and quiz-only mix, paired first", async () => {
  const { pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const tasks = pairUnits([
    unit("content", "s1"), unit("quiz", "s1"),   // greenfield: paired
    unit("content", "s2"),                        // content only
    unit("quiz", "s3"),                           // has cards already
  ]);
  assert.deepEqual(tasks.map((x) => x.kind), ["content_then_quiz", "content", "quiz"]);
  // every planned unit is scheduled exactly once
  const refs = tasks.flatMap((x) => (x.kind === "content_then_quiz" ? [x.content.ref, x.quiz.ref] : [x.unit.ref]));
  assert.deepEqual(refs.sort(), ["content:s1", "content:s2", "quiz:s1", "quiz:s3"]);
});

// A greenfield plan: every segment needs content AND a quiz. The fake runUnit refuses a quiz
// whose content has not run yet — exactly what generateQuiz does when a segment has no cards —
// so if the scheduling regressed, these tests fail the way the live batch did.
const greenfieldPlan = (segs: string[]) => ({
  plan: segs.flatMap((s) => [unit("content", s, `L-${s}`), unit("quiz", s, `L-${s}`)]),
  skipped_approved: 0,
  skipped_by_reason: {
    published: 0, archived: 0, approved_images: 0, approved_content: 0, resume: 0,
    no_content: 0, activity: 0, not_editorially_approved: 0, content_failed: 0,
  },
  lessons: segs.map((s) => ({
    lesson_id: `L-${s}`, lesson_name: `Lesson ${s}`, kind: "lesson" as const,
    is_published: false, archived: false,
  })),
  skipped: [],
  tasks: [] as any[],
});

test("greenfield track, quizzes on, concurrency >= 2: EVERY quiz succeeds", async () => {
  const { executeTrackContent, pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const segs = ["s1", "s2", "s3", "s4", "s5", "s6", "s7"];   // the Adoption shape: 7 lessons
  const planned = greenfieldPlan(segs);
  planned.tasks = pairUnits(planned.plan);

  const cards = new Set<string>();
  const order: string[] = [];
  const result = await executeTrackContent("job-green", planned as never, "tone-1", async (u) => {
    order.push(u.ref);
    // interleave, so a racing scheduler really would hit the bug
    await new Promise((r) => setTimeout(r, u.type === "content" ? 4 : 1));
    if (u.type === "content") { cards.add(u.seg_id); return; }
    if (!cards.has(u.seg_id)) {
      throw new Error("This segment has no content cards yet, so there is nothing to write a quiz about.");
    }
  }, NO_STOP);

  assert.equal(result.total, 14, "7 content + 7 quiz units are still counted separately");
  assert.equal(result.done, 14);
  assert.equal(result.failed, 0, `quizzes must not race their content: ${JSON.stringify(result.errors)}`);
  assert.equal(result.status, "succeeded");
  // and the order proves it: each quiz comes after ITS content
  for (const s of segs) {
    assert.ok(order.indexOf(`content:${s}`) < order.indexOf(`quiz:${s}`), `quiz:${s} ran too early`);
  }
  // both halves are visible per lesson
  const row = result.per_lesson.find((r) => r.lesson_id === "L-s1")!;
  assert.deepEqual(row.planned_by_kind, { content: 1, quiz: 1, image: 0 });
  assert.equal(row.done, 2);
});

test("a content failure SKIPS that segment's quiz with reason content_failed", async () => {
  const { executeTrackContent, pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const planned = greenfieldPlan(["s1", "s2"]);
  planned.tasks = pairUnits(planned.plan);

  const attempted: string[] = [];
  const result = await executeTrackContent("job-fail", planned as never, "tone-1", async (u) => {
    attempted.push(u.ref);
    if (u.ref === "content:s1") throw new Error("the model refused");
  }, NO_STOP);

  // s1: content failed, quiz never attempted. s2: both ran.
  assert.deepEqual(attempted.sort(), ["content:s1", "content:s2", "quiz:s2"]);
  assert.equal(result.failed, 1);
  assert.equal(result.done, 2);
  assert.equal(result.skipped_by_reason.content_failed, 1);
  assert.equal(result.status, "completed_with_errors");

  // the ONE error is the real one — no second, misleading "no cards" failure
  assert.deepEqual(result.errors, [{ unit: "content:s1", message: "the model refused" }]);

  const s1 = result.per_lesson.find((r) => r.lesson_id === "L-s1")!;
  assert.equal(s1.failed, 1);
  assert.deepEqual(s1.skipped, { content_failed: 1 });
  // done + failed + runtime skips account for every planned unit
  assert.equal(result.done + result.failed + result.skipped_by_reason.content_failed, result.total);
});

test("a quiz-only segment is unaffected by another segment's content failure", async () => {
  const { executeTrackContent, pairUnits } = await import("../../jobs/handlers/generateTrackContent");
  const planned = greenfieldPlan(["s1"]);
  planned.plan.push(unit("quiz", "s9", "L-s9"));
  planned.lessons.push({
    lesson_id: "L-s9", lesson_name: "Lesson s9", kind: "lesson" as const,
    is_published: false, archived: false,
  });
  planned.tasks = pairUnits(planned.plan);

  const result = await executeTrackContent("job-mixed", planned as never, "tone-1", async (u) => {
    if (u.ref === "content:s1") throw new Error("boom");
  }, NO_STOP);
  assert.equal(result.done, 1, "quiz:s9 still ran");
  assert.equal(result.failed, 1);
  assert.equal(result.skipped_by_reason.content_failed, 1);
});

// --- STOP, mid-stage (migration 136) -----------------------------------------------------

test("content: a stop between units finishes the unit in flight and ends 'stopped'", async () => {
  const { planTrackContent, executeTrackContent } = await import(
    "../../jobs/handlers/generateTrackContent"
  );
  void planTrackContent;

  // Seven content-only units; stop is requested once the second has run.
  const planned = {
    plan: Array.from({ length: 7 }, (_, i) => ({
      type: "content" as const, seg_id: `s${i}`, ref: `content:s${i}`, lesson_id: `l${i}`,
    })),
    skipped_approved: 0,
    skipped_by_reason: { published: 0, archived: 0, approved_content: 0, approved_images: 0, resume: 0, activity: 0, not_editorially_approved: 0, no_content: 0, content_failed: 0 },
    lessons: Array.from({ length: 7 }, (_, i) => ({ lesson_id: `l${i}`, lesson_name: `L${i}` })),
    skipped: [],
  };
  const withTasks = { ...planned, tasks: planned.plan.map((u) => ({ kind: "content" as const, unit: u })) };

  let ran = 0;
  const result = await executeTrackContent(
    "job-stop", withTasks as never, "tone-1",
    async () => { ran += 1; },
    // Stop requested after two units have completed.
    async () => ran >= 2
  );

  assert.equal(result.status, "stopped", "a stop is not a failure and not a success");
  assert.ok(result.done >= 1 && result.done < 7, `expected a partial run, got ${result.done}/7`);
  assert.equal(result.failed, 0, "abandoned units are NOT failures");
  assert.ok((result.stopped_remaining ?? 0) > 0, "it should report how much was left");
  assert.equal(result.done + (result.stopped_remaining ?? 0), 7, "done + remaining accounts for the plan");
});

test("content: no stop means the whole plan runs, as before", async () => {
  const { executeTrackContent } = await import("../../jobs/handlers/generateTrackContent");
  const plan = Array.from({ length: 4 }, (_, i) => ({
    type: "content" as const, seg_id: `t${i}`, ref: `content:t${i}`, lesson_id: `m${i}`,
  }));
  const planned = {
    plan,
    skipped_approved: 0,
    skipped_by_reason: { published: 0, archived: 0, approved_content: 0, approved_images: 0, resume: 0, activity: 0, not_editorially_approved: 0, no_content: 0, content_failed: 0 },
    lessons: plan.map((u) => ({ lesson_id: u.lesson_id, lesson_name: u.lesson_id })),
    skipped: [],
    tasks: plan.map((u) => ({ kind: "content" as const, unit: u })),
  };
  const result = await executeTrackContent("job-nostop", planned as never, "tone-1", async () => {}, NO_STOP);
  assert.equal(result.status, "succeeded");
  assert.equal(result.done, 4);
  assert.equal(result.stopped_remaining, undefined, "no stop, no remaining count");
});

test("images: a stop between slots ends 'stopped' with its partial results", async () => {
  const { executeTrackImages } = await import("../../jobs/handlers/generateTrackImages");
  const plan = Array.from({ length: 6 }, (_, i) => ({
    sub_segment_id: `ss${i}`, ref: `image:ss${i}`, lesson_id: `l${i % 2}`,
  }));
  const planned = {
    plan,
    skipped_no_content: 0,
    skipped_by_reason: { published: 0, archived: 0, approved_content: 0, approved_images: 0, resume: 0, activity: 0, not_editorially_approved: 0, no_content: 0, content_failed: 0 },
    lessons: [{ lesson_id: "l0", lesson_name: "A" }, { lesson_id: "l1", lesson_name: "B" }],
    skipped: [],
    editorial: null,
  };

  let ran = 0;
  const result = await executeTrackImages(
    "job-stop-img", planned as never,
    async () => { ran += 1; },
    async () => ran >= 3
  );

  assert.equal(result.status, "stopped");
  assert.ok(result.done >= 1 && result.done < 6, `expected a partial run, got ${result.done}/6`);
  assert.equal(result.failed, 0);
  assert.equal(result.done + (result.stopped_remaining ?? 0), 6);
});
