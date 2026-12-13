import { supabase } from "../../supabase";
import { readActor, type JobActor } from "../../lib/trackIntroDraft";
import { isStopRequested } from "../stopFlag";
import type { Job } from "../registry";
import { draftTrackIntro, liveIntroDeps, type IntroResult } from "./generateTrackIntro";

// ---------------------------------------------------------------------------
// generate_track_intros — FILL-MISSING fan-out over generate_track_intro's core, the same
// orchestration as generate_track_images. It never replaces: "has an intro row" is the state, so
// re-firing a killed batch finishes it. Held tracks have no row either and are re-planned each
// time, which costs nothing for a brief marked HOLD (no AI call).
// ---------------------------------------------------------------------------

export type IntrosBatchResult = {
  status: "running" | "succeeded" | "completed_with_errors" | "stopped";
  total: number;
  done: number;
  failed: number;
  skipped_hold: number;
  current_unit: string | null;
  errors: { unit: string; message: string }[];
  held: { unit: string; reason: string }[];
  stopped_remaining?: number;
};

const CONCURRENCY = parseInt(process.env.BATCH_CONCURRENCY ?? "2", 10);

export type BatchDeps = {
  listTracks(): Promise<string[]>; // non-archived
  listIntroTrackIds(): Promise<string[]>;
  runUnit(trackId: string, actor: JobActor, jobId: string): Promise<IntroResult>;
  writeProgress(jobId: string, result: IntrosBatchResult): Promise<void>;
  stopCheck(jobId: string): Promise<boolean>;
};

const liveBatchDeps: BatchDeps = {
  async listTracks() {
    const { data, error } = await supabase
      .from("tracks").select("id").is("archived_at", null).order("track_name", { ascending: true });
    if (error) throw new Error(`Failed to load tracks: ${error.message}`);
    return (data ?? []).map((t) => t.id);
  },
  async listIntroTrackIds() {
    const { data, error } = await supabase.from("track_intros").select("track_id");
    if (error) throw new Error(`Failed to load track intros: ${error.message}`);
    return (data ?? []).map((i) => i.track_id);
  },
  runUnit: (trackId, actor, jobId) => draftTrackIntro({ trackId, replace: false, actor, jobId }),
  async writeProgress(jobId, result) {
    await supabase.from("jobs").update({ result: { ...result } as never }).eq("id", jobId);
  },
  stopCheck: isStopRequested,
};

export async function planTrackIntros(deps: Pick<BatchDeps, "listTracks" | "listIntroTrackIds">): Promise<string[]> {
  const [tracks, have] = await Promise.all([deps.listTracks(), deps.listIntroTrackIds()]);
  const done = new Set(have);
  return tracks.filter((id) => !done.has(id));
}

export async function runTrackIntros(jobId: string, actor: JobActor, deps: BatchDeps = liveBatchDeps): Promise<IntrosBatchResult> {
  const queue = await planTrackIntros(deps);
  const result: IntrosBatchResult = {
    status: "running", total: queue.length, done: 0, failed: 0, skipped_hold: 0,
    current_unit: null, errors: [], held: [],
  };
  await deps.writeProgress(jobId, result);

  let stopped = false;
  const worker = async () => {
    while (!stopped && queue.length > 0) {
      if (await deps.stopCheck(jobId)) { stopped = true; return; }
      const trackId = queue.shift();
      if (!trackId) return;
      const unit = `intro:${trackId}`;
      result.current_unit = unit;
      await deps.writeProgress(jobId, result);
      try {
        const r = await deps.runUnit(trackId, actor, jobId);
        if (r.status === "skipped_hold") {
          result.skipped_hold++;
          result.held.push({ unit, reason: r.reason });
        } else {
          result.done++;
        }
      } catch (e) {
        result.failed++;
        result.errors.push({ unit, message: e instanceof Error ? e.message : String(e) });
      }
      await deps.writeProgress(jobId, result);
    }
  };
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, queue.length) }, worker));

  result.current_unit = null;
  if (stopped) {
    result.status = "stopped";
    result.stopped_remaining = queue.length;
  } else {
    result.status = result.failed > 0 ? "completed_with_errors" : "succeeded";
  }
  await deps.writeProgress(jobId, result);
  return result;
}

export async function generateTrackIntrosHandler(job: Job): Promise<unknown> {
  const actor = readActor(job.input);
  // Every unit needs the prompt: say it is missing once, instead of once per track.
  await liveIntroDeps.loadPrompt();
  return runTrackIntros(job.id, actor);
}
