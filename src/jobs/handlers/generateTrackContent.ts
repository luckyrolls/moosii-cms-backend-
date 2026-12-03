import { supabase } from "../../supabase";
import type { Job } from "../registry";
import { generateSegmentContent } from "./generateSegmentContent";
import { generateQuiz } from "./generateQuiz";
import { recomputeSegStatus } from "../../lib/cardReview";
import {
  contentSkipReason,
  lessonGateFor,
  quizSkipReason,
  tallySkips,
  type LessonGate,
  type SkipReason,
  type TrackGate,
} from "../../lib/approvalSafety";
import {
  buildPerLesson,
  attachTokens,
  type LessonRow,
  type PerLesson,
  type PlannedUnit,
  type SkippedUnit,
  type UnitOutcome,
} from "../../lib/batchReport";
import { lessonTokensForRun } from "../../lib/batchUsage";
import { isStopRequested } from "../stopFlag";

// ---------------------------------------------------------------------------
// generate_track_content — ORCHESTRATOR over the existing per-unit generators.
// Given a track, fan out content (+ optional quiz) generation across all its
// lessons/segments. No new generation logic: each unit calls the extracted core
// (generateSegmentContent / generateQuiz) with the BATCH's correlationId (= job.id)
// so a whole run is one provenance thread in ai_generation_log.
//
// SURVIVAL: no per-unit state table. The CONTENT tables are the resume checkpoint —
// a killed batch (reaper marks it failed after 10min, last progress snapshot kept in
// jobs.result) is completed by re-running fill_missing, which re-derives remaining
// work from what content now exists. One source of truth, no reconcile.
//
// One unit failing NEVER fails the batch: record in errors[], continue. jobs.status
// stays succeeded/failed (CHECK constraint); the succeeded-vs-completed_with_errors
// distinction lives in result.status.
// ---------------------------------------------------------------------------

export type Mode = "fill_missing" | "replace";
type Input = {
  track_id: string;
  mode?: Mode;              // default 'fill_missing' (also the resume mode)
  quizzes?: boolean;        // also generate/replace quizzes; default false
  tone_id: string;          // prompts.id of the segment tone (per-unit content requires it)
  // SLICE A1: `include_approved` is GONE. It was the one way a batch could destroy a human
  // sign-off (and, with it, approved images). POST /jobs refuses it with 400
  // `include_approved_removed` before the job row exists; the handler below refuses it again
  // in case a job row is created another way. Accepted here only so that refusal can be typed.
  include_approved?: never;
};

export type Unit = { type: "content" | "quiz"; seg_id: string; ref: string; lesson_id: string };

// ---------------------------------------------------------------------------
// SCHEDULING (2026-11-30 defect fix). A unit is still a unit for reporting, but the QUEUE
// holds TASKS, and a segment that needs BOTH content and a quiz is ONE task that runs them in
// sequence.
//
// THE BUG: content and quiz were independent queue entries, so with BATCH_CONCURRENCY >= 2 the
// quiz for a greenfield segment could start before its cards existed and died with
// "No cards found for segment … — generate content first". First real batch (Adoption, 7
// lessons, quizzes on): 7/7 content succeeded, 5/7 quizzes failed exactly that way.
//
// Pairing them is a SCHEDULING change only — the same two runUnit calls, adjacent and
// sequential instead of racing. Nothing about generation changes, and both halves still
// succeed or fail visibly in their own right (the brief's requirement), which is why this is
// not expressed as `generate_segment_content`'s `generate_quiz: true`: that path awaits the
// quiz bare inside the content call (generateSegmentContent.ts:344-346), so a quiz failure
// would be reported as a CONTENT failure, and it passes `isRegen: false` where the batch's
// quiz units use `isRegen: true`.
// ---------------------------------------------------------------------------

export type Task =
  | { kind: "content"; unit: Unit }
  | { kind: "quiz"; unit: Unit }
  | { kind: "content_then_quiz"; content: Unit; quiz: Unit };

/**
 * PURE. Pair each segment's content unit with its quiz unit; leave quiz-only units (segments
 * that already have cards) and content-only units alone. Paired tasks come first, then the
 * quiz-only ones, so a greenfield track does its writing before its testing.
 */
export function pairUnits(plan: Unit[]): Task[] {
  const quizBySeg = new Map<string, Unit>();
  for (const u of plan) if (u.type === "quiz") quizBySeg.set(u.seg_id, u);

  const paired = new Set<string>();
  const tasks: Task[] = [];
  for (const u of plan) {
    if (u.type !== "content") continue;
    const quiz = quizBySeg.get(u.seg_id);
    if (quiz) {
      tasks.push({ kind: "content_then_quiz", content: u, quiz });
      paired.add(u.seg_id);
    } else {
      tasks.push({ kind: "content", unit: u });
    }
  }
  for (const u of plan) {
    if (u.type === "quiz" && !paired.has(u.seg_id)) tasks.push({ kind: "quiz", unit: u });
  }
  return tasks;
}

export type BatchResult = {
  status: "running" | "succeeded" | "completed_with_errors" | "stopped";
  total: number;
  done: number;
  failed: number;
  skipped_approved: number;
  // SLICE A1 — every skip, named. `skipped_approved` stays what it was (approved units the
  // sweep left alone) and is now the sum of approved_content + approved_images, so a CMS
  // reading only that field still sees every approval the batch respected.
  skipped_by_reason: Record<SkipReason, number>;
  current_unit: string | null;
  errors: { unit: string; message: string }[];
  // SLICE A2 — the per-lesson report the CMS renders directly (one row per lesson the plan
  // touched or refused). Written live as units complete; `tokens` is filled by one
  // ai_generation_log read once the run is over. ADDITIVE: every field above keeps its meaning.
  per_lesson: PerLesson[];
  // SLICE A2 — run totals from ai_generation_log for this job's correlation id. `null` until
  // the post-run pass; `unattributed_calls` are logged calls with no entity to map to a lesson.
  usage: {
    ai_calls: number;
    tokens_in: number;
    tokens_out: number;
    tokens_total: number;
    unattributed_calls: number;
  } | null;
  // Migration 136: set only when a stop was requested — how many tasks were abandoned, so a
  // resume can say what is left rather than re-planning to find out.
  stopped_remaining?: number;
};

const CONCURRENCY = parseInt(process.env.BATCH_CONCURRENCY ?? "2", 10);

// Enumerate the work plan for a track+mode from the CONTENT tables (the resume
// checkpoint). Pure read — no generation. Exported so the DoD proofs can assert the
// plan directly without firing the LLM, and so re-planning after partial completion
// (the resume story) is inspectable.
export type ContentPlan = {
  plan: Unit[];
  /**
   * Units the gate reported as ALREADY DONE (`plan:false, skip:null, done:true` —
   * approvalSafety.ts) rather than refused: in fill_missing, a segment that already has cards
   * or questions. Recorded here so a dry run can say "40 lessons left alone" without the
   * caller re-deriving it from the content tables; it is NOT in `skipped_by_reason`, which
   * counts refusals only, and the executor ignores it.
   */
  already_done: PlannedUnit[];
  skipped_approved: number;
  skipped_by_reason: Record<SkipReason, number>;
  // SLICE A2 — the records the per-lesson report and the preview are built from.
  lessons: LessonRow[];
  skipped: SkippedUnit[];
  /** The queue the executor runs: content+quiz for one segment is ONE sequential task. */
  tasks: Task[];
};

export async function planTrackContent(
  track_id: string,
  opts: { mode: Mode; quizzes: boolean; batchCreatedAt: string }
): Promise<ContentPlan> {
  const { mode, quizzes, batchCreatedAt } = opts;

  // The TRACK's own archival (invariant 6: a lesson is archived if its own archived_at is set
  // OR its track's — archival is DERIVED, never stamped down). An archived track therefore
  // excludes every lesson under it, which the report will say in so many words. But only a
  // HUMAN archival counts: a track the mode switcher put away (mode_archived, migration 128)
  // is simply another mode's catalog and stays buildable — trackExcludedFromBatch owns that
  // rule, and lessonGateFor applies it.
  const { data: track, error: tErr } = await supabase
    .from("tracks").select("archived_at, mode_archived, test_group").eq("id", track_id).maybeSingle();
  if (tErr) throw new Error(`Failed to load track ${track_id}: ${tErr.message}`);
  const trackGate: TrackGate = {
    archived_at: track?.archived_at ?? null,
    mode_archived: track?.mode_archived ?? null,
    test_group: track?.test_group ?? null,
  };

  // tracks <- lessons <- segments. SLICE A1: carry the publish/archive gate down.
  const { data: lessons, error: lErr } = await supabase
    .from("lessons").select("id, lesson_name, is_published, archived_at, kind").eq("track_id", track_id);
  if (lErr) throw new Error(`Failed to load lessons for track ${track_id}: ${lErr.message}`);
  const lessonGate = new Map<string, LessonGate>();
  const lessonRows: LessonRow[] = [];
  for (const l of lessons ?? []) {
    const gate = lessonGateFor(l, trackGate);
    lessonGate.set(l.id, gate);
    lessonRows.push({
      lesson_id: l.id,
      lesson_name: l.lesson_name ?? null,
      kind: gate.kind,
      is_published: gate.published,
      archived: gate.archived,
    });
  }
  const lessonIds = [...lessonGate.keys()];

  const segments: { id: string; lesson_id: string; seg_status: string | null }[] = [];
  if (lessonIds.length > 0) {
    const { data: segs, error: sErr } = await supabase
      .from("segments").select("id, lesson_id, seg_status").in("lesson_id", lessonIds);
    if (sErr) throw new Error(`Failed to load segments for track ${track_id}: ${sErr.message}`);
    for (const s of segs ?? []) {
      if (!s.lesson_id) continue;   // an orphan segment has no lesson gate to read; not ours
      segments.push({ id: s.id, lesson_id: s.lesson_id, seg_status: s.seg_status ?? null });
    }
  }
  const segIds = segments.map((s) => s.id);

  // Current content + quiz state per segment. contentLatest/quizLatest hold the MAX
  // created_at — which IS the (re)generation time, because the write path delete+inserts
  // (no updated_at needed; verified). Used for replace-mode resume below.
  const hasContent = new Set<string>();       // segment has >=1 non-empty card
  const contentLatest = new Map<string, string>();
  const quizCount = new Map<string, number>();
  const quizHasUnapproved = new Set<string>();
  const quizLatest = new Map<string, string>();
  // SLICE A1 — segments carrying an APPROVED image. generateSegmentContent purges every
  // card's images before delete+insert (generateSegmentContent.ts:314-318), so a content
  // (re)generation over such a segment destroys an approved picture outright. Never planned.
  const segHasApprovedImage = new Set<string>();
  if (segIds.length > 0) {
    const { data: subs } = await supabase
      .from("sub_segments").select("id, seg_id, content, created_at").in("seg_id", segIds);
    const cardSeg = new Map<string, string>();
    for (const r of subs ?? []) {
      if (!r.seg_id) continue;
      cardSeg.set(r.id, r.seg_id);
      if (!r.content || !r.content.trim()) continue;
      hasContent.add(r.seg_id);
      const prev = contentLatest.get(r.seg_id);
      if (!prev || r.created_at > prev) contentLatest.set(r.seg_id, r.created_at);
    }
    const cardIds = [...cardSeg.keys()];
    if (cardIds.length > 0) {
      const { data: imgs } = await supabase
        .from("content_images").select("sub_segment_id")
        .in("sub_segment_id", cardIds).eq("status", "approved");
      for (const i of imgs ?? []) {
        const seg = i.sub_segment_id ? cardSeg.get(i.sub_segment_id) : undefined;
        if (seg) segHasApprovedImage.add(seg);
      }
    }
    if (quizzes) {
      const { data: qs } = await supabase.from("quiz_questions").select("segment_id, answer_status, created_at").in("segment_id", segIds);
      for (const q of qs ?? []) {
        if (!q.segment_id) continue;
        quizCount.set(q.segment_id, (quizCount.get(q.segment_id) ?? 0) + 1);
        if (q.answer_status !== "approved") quizHasUnapproved.add(q.segment_id);
        const prev = quizLatest.get(q.segment_id);
        if (!prev || q.created_at > prev) quizLatest.set(q.segment_id, q.created_at);
      }
    }
  }

  // REPLACE-MODE RESUME (derived, no new state): a replace killed mid-run must not
  // redo units the dead run already regenerated (duplicate spend + mixed vintage). The
  // cutoff is the start of the current failed/running batch lineage for this track
  // (since the last success) — units whose content/quiz was (re)generated at-or-after
  // the cutoff are skipped as already-done. Fresh replace -> cutoff = now, skips nothing.
  const cutoff = mode === "replace" ? await resumeCutoff(track_id, batchCreatedAt) : null;
  const regeneratedSince = (m: Map<string, string>, segId: string) => {
    const t = m.get(segId);
    return !!cutoff && !!t && t >= cutoff;
  };

  // Build the plan. Every decision is in src/lib/approvalSafety.ts (unit-tested); this loop
  // only supplies the facts. There is no include_approved escape any more — the route refuses
  // it with 400 before the job row exists (src/lib/jobPreconditions.ts).
  const plan: Unit[] = [];
  const reasons: (SkipReason | null)[] = [];
  const skippedUnits: SkippedUnit[] = [];
  const doneUnits: PlannedUnit[] = [];   // ALREADY DONE, not refused — see ContentPlan.already_done
  const OPEN: LessonGate = {
    published: false, archived: false, kind: "lesson", editorially_approved: false,
  };
  for (const seg of segments) {
    const lesson = lessonGate.get(seg.lesson_id) ?? OPEN;
    // seg_status is a two-state model in this DB: 'complete' = approved (regen resets to
    // 'pending'). Accept a future 'approved' too. This is the "human-approved" gate.
    const content_approved = seg.seg_status === "complete" || seg.seg_status === "approved";

    const c = contentSkipReason(
      {
        seg_id: seg.id,
        lesson,
        has_content: hasContent.has(seg.id),
        content_approved,
        has_approved_image: segHasApprovedImage.has(seg.id),
        regenerated_since_cutoff: regeneratedSince(contentLatest, seg.id),
      },
      mode
    );
    const contentRef = `content:${seg.id}`;
    if (c.plan) plan.push({ type: "content", seg_id: seg.id, ref: contentRef, lesson_id: seg.lesson_id });
    reasons.push(c.skip);
    if (c.skip) {
      skippedUnits.push({ kind: "content", ref: contentRef, lesson_id: seg.lesson_id, reason: c.skip });
    }
    if (c.done) doneUnits.push({ kind: "content", ref: contentRef, lesson_id: seg.lesson_id });

    if (quizzes) {
      const count = quizCount.get(seg.id) ?? 0;
      const q = quizSkipReason(
        {
          seg_id: seg.id,
          lesson,
          question_count: count,
          quiz_approved: count > 0 && !quizHasUnapproved.has(seg.id),
          regenerated_since_cutoff: regeneratedSince(quizLatest, seg.id),
        },
        mode
      );
      const quizRef = `quiz:${seg.id}`;
      if (q.plan) plan.push({ type: "quiz", seg_id: seg.id, ref: quizRef, lesson_id: seg.lesson_id });
      reasons.push(q.skip);
      if (q.skip) {
        skippedUnits.push({ kind: "quiz", ref: quizRef, lesson_id: seg.lesson_id, reason: q.skip });
      }
      if (q.done) doneUnits.push({ kind: "quiz", ref: quizRef, lesson_id: seg.lesson_id });
    }
  }
  const skipped_by_reason = tallySkips(reasons);
  return {
    plan,
    already_done: doneUnits,
    skipped_approved: skipped_by_reason.approved_content + skipped_by_reason.approved_images,
    skipped_by_reason,
    lessons: lessonRows,
    skipped: skippedUnits,
    tasks: pairUnits(plan),
  };
}

// The resume cutoff for a replace re-fire: the created_at of the EARLIEST failed/running
// generate_track_content batch for this track since the last succeeded one (the start of
// the current resume lineage). Derived from the jobs table — no new state. If there is no
// such prior run, the cutoff is this batch's own created_at (a fresh replace skips nothing).
async function resumeCutoff(track_id: string, batchCreatedAt: string): Promise<string> {
  const { data: priors } = await supabase
    .from("jobs")
    .select("created_at, status, input")
    .eq("type", "generate_track_content")
    .lt("created_at", batchCreatedAt)
    .order("created_at", { ascending: false });
  let cutoff = batchCreatedAt;
  for (const r of priors ?? []) {
    if ((r.input as { track_id?: string } | null)?.track_id !== track_id) continue;
    if (r.status === "succeeded") break;   // everything before the last success is a done lineage
    cutoff = r.created_at;                  // failed/running → push the cutoff earlier
  }
  return cutoff;
}

// One unit's work. tone_id feeds content units; quiz units use the single active quiz
// prompt. Throws on failure (the executor records it and continues).
export type RunUnit = (unit: Unit, tone_id: string, correlationId: string) => Promise<void>;

// Content units opt in to the activity rule exactly like the generate_segment_content job: an activity gets the
// activity_v1 structure block, a lesson its tone's default (src/lib/structureChoice.ts; api-contract §2b, §2f).
export const TRACK_CONTENT_GENERATE_OPTS = { activityStructure: true } as const;

export type RunUnitDeps = {
  generate: typeof generateSegmentContent;
  recompute: typeof recomputeSegStatus;
  quiz: typeof generateQuiz;
};

// Built from injected deps so the wiring is unit-tested (src/jobs/handlers/__tests__/generateTrackContent.test.ts).
export function makeRunUnit(deps: RunUnitDeps): RunUnit {
  return async (unit, tone_id, correlationId) => {
    if (unit.type === "content") {
      await deps.generate({ seg_id: unit.seg_id, tone_id, generate_quiz: false, correlationId }, TRACK_CONTENT_GENERATE_OPTS);
      // Freshly-(re)generated cards default to review_state='draft' (migration 056); recompute
      // derives seg_status='pending' so an include_approved regen can never stay approved.
      // seg_status is never written directly.
      await deps.recompute(unit.seg_id);
    } else {
      await deps.quiz({ seg_id: unit.seg_id, correlationId, isRegen: true });
    }
  };
}

const realRunUnit: RunUnit = makeRunUnit({ generate: generateSegmentContent, recompute: recomputeSegStatus, quiz: generateQuiz });

// Execute a plan with bounded concurrency, writing live progress into jobs.result.
// One unit failing is recorded, never fatal. runUnit is injectable so proofs can drive
// orchestration (progress shape, resume, poisoned unit) without the LLM. Returns the
// final result (the runner then persists it + flips jobs.status).
export async function executeTrackContent(
  jobId: string, planned: ContentPlan,
  tone_id: string,
  runUnit: RunUnit = realRunUnit,
  // Injected for the same reason runUnit is: a test must be able to drive the stop path, and
  // the default read is a per-unit round trip the stub server would otherwise answer slowly.
  // In production this is one indexed read by primary key against a unit that takes seconds.
  stopCheck: (jobId: string) => Promise<boolean> = isStopRequested
): Promise<BatchResult> {
  const plan = planned.plan;
  // SLICE A2 — per-lesson rows, rebuilt from the plan + outcomes on every progress write. The
  // plan is tens of units, so rebuilding is cheaper than keeping two sources of truth in step.
  const outcomes = new Map<string, UnitOutcome>();
  const plannedUnits: PlannedUnit[] = plan.map((u) => ({
    kind: u.type, ref: u.ref, lesson_id: u.lesson_id,
  }));
  const result: BatchResult = {
    status: "running", total: plan.length, done: 0, failed: 0,
    skipped_approved: planned.skipped_approved,
    skipped_by_reason: planned.skipped_by_reason,
    current_unit: null, errors: [],
    per_lesson: [], usage: null,
  };
  // Skips the RUN adds, as opposed to the plan: today only a quiz whose content failed.
  const runtimeSkips: SkippedUnit[] = [];
  const rebuildPerLesson = () => {
    result.per_lesson = buildPerLesson({
      lessons: planned.lessons,
      planned: plannedUnits,
      skipped: [...planned.skipped, ...runtimeSkips],
      outcomes,
      errors: result.errors,
    });
  };
  rebuildPerLesson();
  // Mutations are safe between awaits (single-threaded). Live progress for CMS polling.
  const writeProgress = async () => {
    await supabase.from("jobs").update({ result: { ...result } as never }).eq("id", jobId);
  };
  await writeProgress();

  // ONE logical unit: run it, record its own outcome, report progress. Returns whether it
  // succeeded, which is what decides a paired quiz's fate.
  const runOne = async (unit: Unit): Promise<boolean> => {
    result.current_unit = unit.ref;
    await writeProgress();
    let ok = false;
    try {
      await runUnit(unit, tone_id, jobId);
      result.done++;
      outcomes.set(unit.ref, "done");
      ok = true;
    } catch (e) {
      result.failed++;
      outcomes.set(unit.ref, "failed");
      result.errors.push({ unit: unit.ref, message: e instanceof Error ? e.message : String(e) });
    }
    rebuildPerLesson();
    await writeProgress();
    return ok;
  };

  const queue = [...planned.tasks];
  // STOP (migration 136): checked BETWEEN tasks, never mid-unit. A unit is seconds, and killing
  // one mid-way would leave exactly the half-written state this batch exists to avoid — a
  // segment with some cards, a quiz with no questions. So the task in flight finishes and the
  // queue is abandoned; everything already done keeps its result and its per-lesson row.
  let stopped = false;
  const worker = async () => {
    for (;;) {
      if (stopped) return;
      if (await stopCheck(jobId)) {
        stopped = true;
        return;
      }

      const task = queue.shift();
      if (!task) return;

      if (task.kind === "content_then_quiz") {
        // SEQUENTIAL, in this order, in one task: the cards must exist before the quiz reads
        // them. Both halves are reported separately.
        const contentOk = await runOne(task.content);
        if (contentOk) {
          await runOne(task.quiz);
        } else {
          // The quiz is NOT attempted: it would fail with "no cards" and bury the real error.
          // Recorded as a SKIP with its own reason, so the report says why rather than showing
          // a second, misleading failure.
          runtimeSkips.push({
            kind: "quiz",
            ref: task.quiz.ref,
            lesson_id: task.quiz.lesson_id,
            reason: "content_failed",
          });
          result.skipped_by_reason.content_failed++;
          rebuildPerLesson();
          await writeProgress();
        }
        continue;
      }

      await runOne(task.unit);
    }
  };
  await Promise.all(
    Array.from({ length: Math.min(CONCURRENCY, planned.tasks.length) }, worker)
  );

  result.current_unit = null;
  // A STOPPED run is not a failed one and must not be reported as either `succeeded` or
  // `completed_with_errors`: the units it never reached are not errors, they were abandoned on
  // purpose. `stopped_remaining` says how much was left so a resume has a number to show.
  if (stopped) {
    result.status = "stopped";
    result.stopped_remaining = queue.length;
  } else {
    result.status = result.failed > 0 ? "completed_with_errors" : "succeeded";
  }

  // SLICE A2 — what it cost, read back from ai_generation_log by this job's correlation id.
  // A failure here is logged and leaves `usage` null / tokens 0: a report must never turn a
  // finished run into a failed one.
  const segToLesson = new Map(plan.map((u) => [u.seg_id, u.lesson_id]));
  const { byLesson, usage } = await lessonTokensForRun(jobId, segToLesson);
  rebuildPerLesson();
  attachTokens(result.per_lesson, byLesson);
  result.usage = usage;

  await writeProgress();
  return result;
}

export async function generateTrackContentHandler(job: Job): Promise<unknown> {
  const { track_id, mode = "fill_missing", quizzes = false, tone_id } = job.input as Input;
  if (!track_id) throw new Error("input.track_id is required");
  if (!tone_id)  throw new Error("input.tone_id is required");
  if (mode !== "fill_missing" && mode !== "replace") {
    throw new Error(`input.mode must be 'fill_missing' | 'replace' (got "${mode}")`);
  }
  // Second line of defence behind the route's 400 (slice A1): fail the job loudly rather than
  // silently ignoring a flag whose whole purpose was to override approvals.
  if ((job.input as Record<string, unknown>).include_approved) {
    throw new Error(
      "input.include_approved was removed (slice A1): a batch never overwrites approved content " +
      "or approved images. Unapprove the segments you really mean to replace."
    );
  }
  const planned = await planTrackContent(track_id, { mode, quizzes, batchCreatedAt: job.created_at });
  return executeTrackContent(job.id, planned, tone_id);
}
