import { supabase } from "../../supabase";
import { createJob, runJob } from "../runner";
import { isStopRequested } from "../stopFlag";
import {
  initialStages,
  judgeStage,
  isPipelineName,
  stagesFor,
  pipelineState,
  JOB_TYPE_FOR_STAGE,
  type PipelineName,
  type StageName,
  type StageRecord,
  type ChildOutcome,
} from "../pipelineStages";
import type { Job } from "../registry";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// ---------------------------------------------------------------------------
// track_pipeline — run titles -> content -> images for one track, in order, automatically.
//
// IT RUNS THE EXISTING JOBS. Per stage it creates a child `jobs` row of the existing type and
// awaits `runJob` on it, which is the exact code path the CMS's own buttons invoke. No batch
// logic is reimplemented here, and because each stage is a real job row it keeps its own
// result, its own heartbeat (135) and its own stop flag (136) — so a stage can be inspected,
// stopped or re-run on its own.
//
// TWO THINGS ABOUT `runJob` THAT SHAPE THIS FILE:
//   • it NEVER THROWS — it catches and writes `failed` — so a stage's outcome has to be READ
//     BACK from the child row rather than caught;
//   • it sets the child to `running` itself, so the parent must not pre-set it.
//
// The parent writes `result.stages` as each stage starts and ends, so the CMS can poll one row
// and see where the pipeline is. The stage DECISIONS live in pipelineStages.ts, pure and tested.
// ---------------------------------------------------------------------------

type Input = {
  track_id: string;
  pipeline?: PipelineName;
  /** The stages to run. Set by a RESUME to start part-way; absent = the whole pipeline. */
  stages?: StageName[];
  /** Required by the content stage (prompts.id of the segment tone). */
  tone_id?: string;
  quizzes?: boolean;
  only_editorially_approved?: boolean;
  /** Carried for provenance when a resume descends from an earlier run. */
  resumed_from?: string;
};

export type PipelineResult = {
  track_id: string;
  track_name: string | null;
  pipeline: PipelineName;
  state: "running" | "succeeded" | "failed" | "stopped";
  stages: StageRecord[];
  stopped_before: StageName | null;
  resumed_from?: string;
};

export async function trackPipelineHandler(job: Job): Promise<unknown> {
  const input = job.input as Input;
  const { track_id, tone_id } = input;
  if (!track_id) throw new Error("input.track_id is required");

  const pipeline: PipelineName = isPipelineName(input.pipeline) ? input.pipeline : "full";
  // A resume passes an explicit, shorter list; otherwise run the whole pipeline. Either way the
  // records below are what the CMS reads, so a resumed run shows only the stages it will run.
  const stageNames: StageName[] =
    Array.isArray(input.stages) && input.stages.length > 0 ? input.stages : stagesFor(pipeline);

  const { data: track } = await db
    .from("tracks").select("id, track_name").eq("id", track_id).maybeSingle();
  if (!track) throw new Error(`Track not found: ${track_id}`);

  // The content stage cannot run without a tone, and discovering that three minutes into the
  // titles stage would waste a whole stage's work. Refuse before anything starts.
  if (stageNames.includes("content") && !tone_id) {
    throw new Error(
      "input.tone_id is required for the content stage (prompts.id of the segment tone). " +
      "Pass it, or run pipeline 'titles'."
    );
  }

  const stages: StageRecord[] = initialStages(pipeline).filter((s) => stageNames.includes(s.stage));
  const result: PipelineResult = {
    track_id,
    track_name: track.track_name ?? null,
    pipeline,
    state: "running",
    stages,
    stopped_before: null,
    ...(input.resumed_from && { resumed_from: input.resumed_from }),
  };

  const write = async () => {
    await db.from("jobs").update({ result: { ...result } }).eq("id", job.id);
  };
  await write();

  for (const record of stages) {
    // STOP, checked before each stage. The stages already done keep their results; the ones
    // not reached stay `waiting`, which is the truth — they were not skipped for a reason of
    // their own, they were never started.
    if (await isStopRequested(job.id)) {
      record.reason = "A stop was requested before this stage started.";
      result.stopped_before = record.stage;
      result.state = "stopped";
      await write();
      return result;
    }

    record.state = "running";
    record.started_at = new Date().toISOString();
    await write();

    const childInput = inputForStage(record.stage, input);
    let outcome: ChildOutcome;
    try {
      const childId = await createJob(JOB_TYPE_FOR_STAGE[record.stage], childInput);
      record.job_id = childId;
      await write();

      // runJob sets `running`, awaits the handler and writes the final status itself. It does
      // not throw, so the outcome is read back below.
      await runJob(childId);

      const { data: child } = await db
        .from("jobs").select("status, result, error").eq("id", childId).maybeSingle();
      outcome = child
        ? { status: String(child.status), result: child.result ?? null, error: child.error ?? null }
        : { status: "failed", result: null, error: { message: "the stage's job row disappeared" } };
    } catch (e) {
      // Only reachable if creating the row or reading it back failed — runJob itself does not
      // throw. Treated as a stage failure so the pipeline stops rather than advancing blind.
      outcome = {
        status: "failed",
        result: null,
        error: { message: e instanceof Error ? e.message : String(e) },
      };
    }

    const verdict = judgeStage(record.stage, outcome);
    record.state = verdict.state;
    record.finished_at = new Date().toISOString();
    record.summary = verdict.summary;
    record.reason = verdict.reason;
    await write();

    if (!verdict.advance) {
      result.state = verdict.state === "stopped" ? "stopped" : "failed";
      await write();
      return result;
    }
  }

  result.state = pipelineState(stages);
  await write();
  return result;
}

/** The input each stage's existing job type expects. The pipeline passes through what it was
 *  given and nothing else — every default belongs to the handler that owns it. */
function inputForStage(stage: StageName, input: Input): Record<string, unknown> {
  if (stage === "titles") return { track_id: input.track_id };
  if (stage === "content") {
    return {
      track_id: input.track_id,
      tone_id: input.tone_id,
      // 'fill_missing' is the batch's own default AND its resume mode, so a re-run after a
      // partial stage does only what is missing. Named rather than omitted so the job row says
      // which mode it ran in.
      mode: "fill_missing",
      ...(input.quizzes !== undefined && { quizzes: input.quizzes }),
    };
  }
  return {
    track_id: input.track_id,
    ...(input.only_editorially_approved !== undefined && {
      only_editorially_approved: input.only_editorially_approved,
    }),
  };
}
