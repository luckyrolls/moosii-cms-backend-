import { Router, type Request, type Response } from "express";
import { supabase } from "../supabase";
import { apiError } from "../lib/errors";
import { createAndStartJob } from "../jobs/runner";
import { requestStop } from "../jobs/stopFlag";
import { isActivePipelineViolation } from "../lib/importConflicts";
import { findActivePipelineJob, pipelineInProgressError } from "../lib/activePipeline";
import { extractUsage } from "../lib/aiUsage";
import {
  stagesToResume,
  resumeFrom,
  type StageName,
  type StageRecord,
} from "../jobs/pipelineStages";

const router = Router();

// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// ---------------------------------------------------------------------------
// The track pipeline's control surface: status, stop, resume. Admin JWT (mounted behind the
// same gate as /lessons and /tracks).
//
// WHY THESE ARE BACKEND ROUTES AND NOT CMS QUERIES. The CMS can already read `jobs`
// (`admin read jobs`), so stage states are in reach — but the live CALL and TOKEN counts are in
// `ai_generation_log`, which is RLS-on with NO policy, i.e. backend-only, and must stay that
// way: it holds full prompts and model responses. So the one thing the CMS cannot compute for
// itself is exactly what these routes add.
// ---------------------------------------------------------------------------

type PipelineResultShape = {
  track_id?: string;
  track_name?: string | null;
  pipeline?: string;
  state?: string;
  stages?: StageRecord[];
  stopped_before?: StageName | null;
  resumed_from?: string;
};

/** Live calls + tokens for one child job, summed from ai_generation_log by correlation_id —
 *  the convention every handler already follows (`correlation_id` = the job's own id). */
async function usageForJob(jobId: string): Promise<{ ai_calls: number; tokens_total: number }> {
  // ⚠ THE TWO JSON PATHS, NOT THE `response` COLUMN. An image provider's raw response carries
  // the base64 image, so those rows average 1.3 MB and one image run's log came to 86 MB.
  // Selecting the column here would pull all of it on EVERY POLL of this endpoint — the same
  // read that OOM-killed a live batch on 2026-12-01, except on a path the CMS hits every few
  // seconds. `batchEstimate` and `batchUsage` select it this way too.
  const { data, error } = await db
    .from("ai_generation_log")
    .select("usage:response->usage, um:response->usageMetadata")
    .eq("correlation_id", jobId);
  if (error || !data) return { ai_calls: 0, tokens_total: 0 };

  let tokens = 0;
  for (const row of data as Array<{ usage: unknown; um: unknown }>) {
    const u = extractUsage({ usage: row.usage, usageMetadata: row.um });
    if (u) tokens += u.tokens_total;
  }
  return { ai_calls: data.length, tokens_total: tokens };
}

/** DB-derived item counts per stage — what the TRACK actually looks like now, independent of
 *  what any job reported. A stage's own child result can be stale (a killed process never
 *  wrote its last progress), and these numbers cannot be. */
async function itemCounts(trackId: string): Promise<Record<string, number>> {
  const { data: lessons } = await db
    .from("lessons")
    .select("id, description, lesson_name, internal_name")
    .eq("track_id", trackId)
    .is("archived_at", null);
  const rows = (lessons ?? []) as Array<{ id: string; description: string | null; lesson_name: string; internal_name: string | null }>;
  const lessonIds = rows.map((l) => l.id);

  // Titled = the titles job's own scope, inverted: it takes lessons whose description is NULL
  // and whose name still equals the handle, so anything outside that scope has been titled.
  const titled = rows.filter((l) => l.description !== null || l.lesson_name !== l.internal_name).length;

  let segments = 0;
  let segmentsWithCards = 0;
  let imageCandidates = 0;
  if (lessonIds.length > 0) {
    const { data: segs } = await db.from("segments").select("id, lesson_id").in("lesson_id", lessonIds);
    const segRows = (segs ?? []) as Array<{ id: string }>;
    segments = segRows.length;
    const segIds = segRows.map((s) => s.id);
    if (segIds.length > 0) {
      const { data: cards } = await db.from("sub_segments").select("id, seg_id").in("seg_id", segIds);
      const cardRows = (cards ?? []) as Array<{ id: string; seg_id: string }>;
      segmentsWithCards = new Set(cardRows.map((c) => c.seg_id)).size;
      const cardIds = cardRows.map((c) => c.id);
      if (cardIds.length > 0) {
        const { data: imgs } = await db
          .from("content_images")
          .select("sub_segment_id")
          .in("sub_segment_id", cardIds);
        imageCandidates = new Set(((imgs ?? []) as Array<{ sub_segment_id: string }>).map((i) => i.sub_segment_id)).size;
      }
    }
  }

  return {
    lessons: rows.length,
    lessons_titled: titled,
    segments,
    segments_with_content: segmentsWithCards,
    cards_with_an_image: imageCandidates,
  };
}

// ---------------------------------------------------------------------------
// GET /jobs/:id/pipeline — the live status payload the CMS polls.
// ---------------------------------------------------------------------------
router.get("/:id/pipeline", async (req: Request, res: Response): Promise<void> => {
  const { id } = req.params;

  const { data: parent, error } = await db
    .from("jobs")
    .select("id, type, status, input, result, error, created_at, started_at, finished_at, heartbeat_at, stop_requested_at")
    .eq("id", id)
    .maybeSingle();
  if (error) { apiError(res, 500, "db_error", error.message); return; }
  if (!parent) { apiError(res, 404, "not_found", `No job with id ${id}.`); return; }
  if (parent.type !== "track_pipeline") {
    apiError(res, 400, "not_a_pipeline", `Job ${id} is a '${parent.type}', not a track_pipeline.`);
    return;
  }

  const pr = (parent.result ?? {}) as PipelineResultShape;
  const stages = Array.isArray(pr.stages) ? pr.stages : [];
  const trackId = pr.track_id ?? (parent.input as { track_id?: string })?.track_id ?? null;

  // Each stage's child row, live — a running batch writes its own progress into `result` as
  // units complete (generateTrackContent/Images `writeProgress`), so `done`/`failed`/`total`
  // here are current, not final.
  const childIds = stages.map((s) => s.job_id).filter((x): x is string => !!x);
  const children = new Map<string, { status: string; result: Record<string, unknown> | null; error: Record<string, unknown> | null }>();
  if (childIds.length > 0) {
    const { data: rows } = await db.from("jobs").select("id, status, result, error").in("id", childIds);
    for (const r of (rows ?? []) as Array<{ id: string; status: string; result: unknown; error: unknown }>) {
      children.set(r.id, {
        status: r.status,
        result: (r.result ?? null) as Record<string, unknown> | null,
        error: (r.error ?? null) as Record<string, unknown> | null,
      });
    }
  }

  const usage = new Map<string, { ai_calls: number; tokens_total: number }>();
  for (const cid of childIds) usage.set(cid, await usageForJob(cid));

  const stagePayload = stages.map((s) => {
    const child = s.job_id ? children.get(s.job_id) : undefined;
    const cr = child?.result ?? null;
    const u = s.job_id ? usage.get(s.job_id) : undefined;
    return {
      stage: s.stage,
      state: s.state,
      job_id: s.job_id,
      job_status: child?.status ?? null,
      started_at: s.started_at,
      finished_at: s.finished_at,
      elapsed_seconds: elapsed(s.started_at, s.finished_at),
      items:
        s.stage === "titles"
          ? {
              titled: numOf(cr?.lessons_titled),
              failed: numOf(cr?.lessons_failed),
            }
          : {
              planned: numOf(cr?.total),
              done: numOf(cr?.done),
              failed: numOf(cr?.failed),
              current_unit: (cr?.current_unit as string | null) ?? null,
              skipped_by_reason: (cr?.skipped_by_reason as Record<string, number>) ?? {},
            },
      calls: u?.ai_calls ?? 0,
      tokens: u?.tokens_total ?? 0,
      // PER-LESSON FAILURES, for every stage. The batches report `errors[{unit, message}]`;
      // the titles job reports `failures[{internal_name, error}]`. Both are normalised to one
      // shape here so the CMS renders one list and does not branch on the stage — a count and
      // a reason were not enough to tell anyone WHICH lesson to look at.
      failures: normaliseFailures(s.stage, cr),
      reason: s.reason,
    };
  });

  const totals = stagePayload.reduce(
    (a, s) => ({ ai_calls: a.ai_calls + s.calls, tokens_total: a.tokens_total + s.tokens }),
    { ai_calls: 0, tokens_total: 0 }
  );

  res.json({
    pipeline_job_id: parent.id,
    track_id: trackId,
    track_name: pr.track_name ?? null,
    pipeline: pr.pipeline ?? (parent.input as { pipeline?: string })?.pipeline ?? null,
    state: parent.status === "running" ? (pr.state ?? "running") : parent.status,
    job_status: parent.status,
    created_at: parent.created_at,
    started_at: parent.started_at,
    finished_at: parent.finished_at,
    elapsed_seconds: elapsed(parent.started_at, parent.finished_at),
    heartbeat_at: parent.heartbeat_at,
    stop_requested_at: parent.stop_requested_at,
    stopped_before: pr.stopped_before ?? null,
    resumed_from: pr.resumed_from ?? null,
    stages: stagePayload,
    totals,
    // The estimate the import recorded, so "so far vs estimate" is one subtraction. Absent on a
    // pipeline started any other way, and `null` rather than a guess.
    estimate: (parent.input as { estimate?: unknown })?.estimate ?? null,
    track_now: trackId ? await itemCounts(trackId) : null,
    resume_from: resumeFrom(stages),
  });
});

// ---------------------------------------------------------------------------
// POST /jobs/:id/stop — request a stop on the pipeline AND its running child.
//
// Both, because the parent only checks between stages: a batch three minutes into its units
// would otherwise run to completion before the parent noticed. The child reads its own flag
// between units (stopFlag.ts), finishes the unit in flight and ends `stopped` with its partial
// results.
// ---------------------------------------------------------------------------
router.post("/:id/stop", async (req: Request, res: Response): Promise<void> => {
  const { id } = req.params;

  const { data: parent, error } = await db
    .from("jobs").select("id, type, status, result").eq("id", id).maybeSingle();
  if (error) { apiError(res, 500, "db_error", error.message); return; }
  if (!parent) { apiError(res, 404, "not_found", `No job with id ${id}.`); return; }

  if (parent.status !== "running" && parent.status !== "queued") {
    apiError(res, 409, "not_running",
      `Job ${id} is '${parent.status}', so there is nothing to stop.`);
    return;
  }

  const parentStop = await requestStop(id);
  if (!parentStop.ok) { apiError(res, 500, "stop_failed", `Could not set the stop flag on job ${id}.`); return; }

  // Its running child, if any — found from the parent's own stage records.
  const pr = (parent.result ?? {}) as PipelineResultShape;
  const stages = Array.isArray(pr.stages) ? pr.stages : [];
  const runningStage = stages.find((s) => s.state === "running" && s.job_id);
  let child: { job_id: string; stage: StageName; already: boolean } | null = null;
  if (runningStage?.job_id) {
    const r = await requestStop(runningStage.job_id);
    if (r.ok) child = { job_id: runningStage.job_id, stage: runningStage.stage, already: r.already };
  }

  res.json({
    ok: true,
    job_id: id,
    stop_requested_at: parentStop.at,
    already_requested: parentStop.already,
    child_stopped: child,
    note:
      "The unit in flight finishes, then the stage ends 'stopped' with its partial results. " +
      "Nothing is rolled back — resume picks up from the first stage that did not succeed.",
  });
});

// ---------------------------------------------------------------------------
// POST /jobs/:id/resume — start a NEW pipeline from the first stage that did not succeed.
//
// A new job rather than reviving the old one: the stopped run is a record of what happened and
// should stay that way, and every stage is already resume-shaped, so re-running one that partly
// succeeded costs only the work that is actually missing (titles scope, content fill_missing,
// images skip approved).
// ---------------------------------------------------------------------------
router.post("/:id/resume", async (req: Request, res: Response): Promise<void> => {
  const { id } = req.params;

  const { data: parent, error } = await db
    .from("jobs").select("id, type, status, input, result").eq("id", id).maybeSingle();
  if (error) { apiError(res, 500, "db_error", error.message); return; }
  if (!parent) { apiError(res, 404, "not_found", `No job with id ${id}.`); return; }
  if (parent.type !== "track_pipeline") {
    apiError(res, 400, "not_a_pipeline", `Job ${id} is a '${parent.type}', not a track_pipeline.`);
    return;
  }
  if (parent.status === "running" || parent.status === "queued") {
    apiError(res, 409, "still_running",
      `Job ${id} is '${parent.status}'. Stop it before resuming, or wait for it to finish.`);
    return;
  }

  const pr = (parent.result ?? {}) as PipelineResultShape;
  const stages = Array.isArray(pr.stages) ? pr.stages : [];
  const todo = stagesToResume(stages);
  if (todo.length === 0) {
    apiError(res, 409, "nothing_to_resume",
      `Every stage of job ${id} succeeded; there is nothing to resume.`);
    return;
  }

  const prevInput = (parent.input ?? {}) as Record<string, unknown>;

  // RESUME IS AN ENQUEUE, so 141's one-active-pipeline-per-track index applies to it too. The
  // check above only proved the PARENT is finished; a DIFFERENT pipeline may have been started on
  // the same track since. Nothing has been written at this point, so a 409 is the whole answer
  // — unlike the import, which answers 200 because its lessons are already committed.
  const resumeTrackId = typeof prevInput.track_id === "string" ? prevInput.track_id : null;
  let newJobId: string;
  try {
    newJobId = await createAndStartJob("track_pipeline", {
      ...prevInput,
      stages: todo,
      resumed_from: id,
    });
  } catch (e) {
    const asDbError = e as { message?: string; code?: string; details?: string; hint?: string };
    if (resumeTrackId && isActivePipelineViolation(asDbError)) {
      const active = await findActivePipelineJob(db, resumeTrackId);
      res.status(409).json(pipelineInProgressError(resumeTrackId, active));
      return;
    }
    throw e;
  }

  res.json({
    ok: true,
    resumed_from: id,
    pipeline_job_id: newJobId,
    stages: todo,
    note:
      "A new pipeline job, starting at the first stage that did not succeed. Every stage resumes " +
      "rather than redoing finished work: titles skip already-titled lessons, content runs " +
      "fill_missing, images skip approved slots.",
  });
});


/** One failure shape across all three stages. The batches key by UNIT (`content:<seg_id>`),
 *  the titles job by the lesson's internal_name — both are "which item, and what went wrong". */
function normaliseFailures(
  stage: StageName,
  result: Record<string, unknown> | null
): Array<{ item: string; message: string }> {
  if (!result) return [];
  if (stage === "titles") {
    const rows = (result.failures as Array<{ internal_name?: string; error?: string }>) ?? [];
    return rows.map((f) => ({ item: f.internal_name ?? "(unknown lesson)", message: f.error ?? "" }));
  }
  const rows = (result.errors as Array<{ unit?: string; message?: string }>) ?? [];
  return rows.map((f) => ({ item: f.unit ?? "(unknown unit)", message: f.message ?? "" }));
}

function elapsed(from: string | null | undefined, to: string | null | undefined): number | null {
  if (!from) return null;
  const a = Date.parse(from);
  const b = to ? Date.parse(to) : Date.now();
  if (Number.isNaN(a) || Number.isNaN(b)) return null;
  return Math.round((b - a) / 1000);
}

function numOf(v: unknown): number {
  return typeof v === "number" && Number.isFinite(v) ? v : 0;
}

export default router;
