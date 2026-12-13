import { Router, Request, Response } from "express";
import { supabase } from "../supabase";
import { createAndStartJob } from "../jobs/runner";
import { apiError } from "../lib/errors";
import { checkJobPrecondition } from "../lib/jobPreconditions";
import { isActivePipelineViolation } from "../lib/importConflicts";
import { ACTOR_JOB_TYPES, stampActor } from "../lib/trackIntroDraft";
import { findActivePipelineJob, pipelineInProgressError } from "../lib/activePipeline";

const router = Router();

router.post("/", async (req: Request, res: Response): Promise<void> => {
  const { type, input: sent = {} } = req.body as { type?: string; input?: Record<string, unknown> };
  let input = sent;

  if (!type) {
    res.status(400).json({ error: "type is required" });
    return;
  }

  // Jobs that write on a person's behalf carry that person, from the verified token only.
  if (ACTOR_JOB_TYPES.has(type)) {
    const stamped = stampActor(sent, req.user);
    if (!stamped) {
      apiError(res, 403, "track_intro_actor_required",
        "This job must be started by a signed-in admin; the internal key names no person.");
      return;
    }
    input = stamped;
  }

  try {
    // SLICE A1 — type-aware precondition, BEFORE the job row exists, so a refusal is an HTTP
    // error the CMS can show rather than a 202 followed by a failed job (src/lib/jobPreconditions.ts).
    const pre = await checkJobPrecondition(type, input);
    if (!pre.ok) {
      // `details` carries fields the CMS acts on (today: the pipeline job holding a track), so a
      // refusal that has them keeps the same `{ error: { code, message, ... } }` envelope with
      // the extras merged in. Without them this is exactly apiError's output.
      if (pre.details) {
        res.status(pre.status).json({ error: { code: pre.code, message: pre.message, ...pre.details } });
        return;
      }
      apiError(res, pre.status, pre.code, pre.message);
      return;
    }

    let jobId: string;
    try {
      jobId = await createAndStartJob(type, input);
    } catch (e) {
      // THE GENUINE RACE: two enqueues both passed the precondition above, and 141's index
      // refused the second insert. The precondition handles the common case; this handles the
      // microseconds it cannot. Same code and shape either way, so the caller sees one answer.
      const asDbError = e as { message?: string; code?: string; details?: string; hint?: string };
      const trackId = typeof input.track_id === "string" ? input.track_id : null;
      if (trackId && isActivePipelineViolation(asDbError)) {
        const active = await findActivePipelineJob(supabase, trackId);
        res.status(409).json(pipelineInProgressError(trackId, active));
        return;
      }
      throw e;
    }
    res.status(202).json({ job_id: jobId });
  } catch (err) {
    console.error("Failed to create job:", err);
    res.status(500).json({ error: "Failed to create job" });
  }
});

router.get("/:id", async (req: Request, res: Response): Promise<void> => {
  const { data, error } = await supabase
    .from("jobs")
    .select("*")
    .eq("id", req.params.id)
    .single();

  if (error || !data) {
    res.status(404).json({ error: "Job not found" });
    return;
  }

  res.json(data);
});

export default router;
