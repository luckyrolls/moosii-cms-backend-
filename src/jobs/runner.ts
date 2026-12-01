import { randomUUID } from "crypto";
import { supabase } from "../supabase";
import { getHandler } from "./registry";
import {
  selectOrphans,
  orphanError,
  HEARTBEAT_INTERVAL_MS,
  SWEEP_INTERVAL_MS,
  type SweepCandidate,
} from "./orphans";
import { describeDbError } from "../lib/dbError";
import {
  enqueueRebuildIfIdle,
  type EnqueueResult,
  type RebuildJobRow,
  type RebuildScope,
  type RebuildTriggerDeps,
} from "./rebuildTrigger";

// ---------------------------------------------------------------------------
// THIS PROCESS. A fresh uuid per boot, stamped on every job this process starts.
//
// It exists because Render deploys OVERLAP: "your original instance continues to receive all
// incoming traffic while the new instance is spinning up", and SIGTERM reaches the old instance
// only "After 60 seconds" (render.com/docs/deploys). So two processes can be running jobs at
// the same time, and a shutdown handler must be able to fail exactly ITS OWN work and leave the
// other instance's alone. Without this id, a graceful shutdown would be indistinguishable from
// killing a healthy deploy's jobs.
// ---------------------------------------------------------------------------
export const INSTANCE_ID = randomUUID();

// Insert a queued job row and return its id — does NOT start execution.
// Used by batch endpoints that want to collect all IDs before running.
export async function createJob(
  type: string,
  input: Record<string, unknown>
): Promise<string> {
  const { data, error } = await supabase
    .from("jobs")
    .insert({ type, input: input as never, status: "queued" })
    .select("id")
    .single();

  if (error || !data) {
    throw new Error(`Failed to create job: ${describeDbError(error)}`);
  }

  return data.id;
}

// Convenience: create + start immediately. Used by POST /jobs.
export async function createAndStartJob(
  type: string,
  input: Record<string, unknown>
): Promise<string> {
  const id = await createJob(type, input);
  startJob(id);
  return id;
}

// Enqueue a `rebuild_mlp scope:all` unless one is already QUEUED (coalescing — ONE check, not a
// debounce). Used by the publish-state triggers (lesson + questionnaire publish/unpublish/delete,
// POST /mlp/rebuild-all). NEVER throws — safe to await from a request handler; a publish must never
// be blocked or failed by this. `reason` + `correlationId` are stamped into the job input so "why did
// this rebuild run" is answerable from the `jobs` row.
//
// It does NOT fold into a RUNNING rebuild: that run may already have passed the users this change
// affects. The rule, and why a duplicate is harmless while a miss is not, lives in rebuildTrigger.ts.
export async function enqueueRebuildAllIfIdle(
  ctx: { reason: string; correlationId?: string }
): Promise<EnqueueResult> {
  return enqueueRebuildIfIdle({ kind: "all" }, ctx, supabaseRebuildDeps);
}

// Enqueue a single-user `rebuild_mlp { user_id }` unless one for that user is already QUEUED.
// Used by POST /facts. Same contract and same guard as the scope:all trigger above.
export async function enqueueRebuildUserIfIdle(
  userId: string,
  ctx: { reason: string; correlationId?: string }
): Promise<EnqueueResult> {
  return enqueueRebuildIfIdle({ kind: "user", userId }, ctx, supabaseRebuildDeps);
}

// The real deps: open rebuilds of this scope (queued AND running — rebuildTrigger decides), and
// create+start. A scope filter uses `contains` on the jsonb input, so `{scope:"all"}` and a
// per-user job never match each other.
const supabaseRebuildDeps: RebuildTriggerDeps = {
  async listOpenRebuilds(scope: RebuildScope): Promise<RebuildJobRow[]> {
    const { data, error } = await supabase
      .from("jobs")
      .select("id, status")
      .eq("type", "rebuild_mlp")
      .in("status", ["queued", "running"])
      .contains("input", scope.kind === "all" ? { scope: "all" } : { user_id: scope.userId })
      .limit(10);
    if (error) throw new Error(error.message);
    return ((data ?? []) as Array<{ id: string; status: string }>).map((r) => ({ id: r.id, status: r.status }));
  },
  createAndStart: (input) => createAndStartJob("rebuild_mlp", input),
};

// Run a list of job IDs through a worker pool capped at `concurrency`.
// Spawns min(concurrency, n) workers; each drains the shared queue until empty.
// Fire-and-forget: errors per job are already caught inside runJob.
export function startJobsBatch(jobIds: string[], concurrency: number): void {
  const queue = [...jobIds];

  async function worker() {
    while (queue.length > 0) {
      const id = queue.shift();
      if (id) await runJob(id);
    }
  }

  const numWorkers = Math.min(concurrency, jobIds.length);
  Promise.all(Array.from({ length: numWorkers }, worker)).catch((err) =>
    console.error("[batch] Worker pool error:", err)
  );
}

export function startJob(jobId: string): void {
  runJob(jobId).catch((err) =>
    console.error(`Unhandled error in job ${jobId}:`, err)
  );
}

// The jobs this process currently has in flight. The SIGTERM handler fails exactly these, and
// nothing else — see INSTANCE_ID.
const inFlight = new Set<string>();

export async function runJob(jobId: string): Promise<void> {
  const startedAt = new Date().toISOString();
  await supabase
    .from("jobs")
    .update({
      status: "running",
      started_at: startedAt,
      // The first beat is set WITH the status, not after it: a job that is `running` with no
      // heartbeat is exactly the incoherent state the sweep refuses to judge.
      heartbeat_at: startedAt,
      instance_id: INSTANCE_ID,
    })
    .eq("id", jobId);

  const { data: job, error: fetchError } = await supabase
    .from("jobs")
    .select("*")
    .eq("id", jobId)
    .single();

  if (fetchError || !job) {
    console.error(`Failed to load job ${jobId}:`, fetchError);
    return;
  }

  // Refresh the beat while the handler runs. `unref()` so a pending timer can never hold the
  // process open, and cleared in `finally` so it cannot outlive the job.
  inFlight.add(jobId);
  const heartbeat = setInterval(() => {
    // ⚠ THE try/catch HERE IS LOAD-BEARING, and its absence killed a live pipeline on
    // 2026-12-01 (image stage dead at 16 of 104 slots).
    //
    // supabase-js RESOLVES with an `error` object for anything the server answered, so that
    // branch covers the ordinary cases. But a FETCH-LEVEL failure — a dropped socket, a DNS
    // blip, an aborted request — REJECTS. Node terminates the process on an unhandled
    // rejection, and this fires every 30s for every running job, which made it the most
    // frequent unguarded promise in the service.
    //
    // Written as a voided async IIFE rather than a .then() chain because the query builder
    // returns a PromiseLike: it has no .catch(), so the obvious-looking fix does not compile
    // and the obvious-looking chain cannot be guarded. Nothing can escape this body.
    //
    // Swallowing is right: a missed beat is harmless — the next is 30s away and the sweep
    // tolerates six (ORPHAN_AFTER_MS).
    void (async () => {
      try {
        const { error } = await supabase
          .from("jobs")
          .update({ heartbeat_at: new Date().toISOString() })
          .eq("id", jobId);
        if (error) console.warn(`[heartbeat] job ${jobId}: ${error.message}`);
      } catch (e) {
        console.warn(
          `[heartbeat] job ${jobId}: write threw (${e instanceof Error ? e.message : String(e)}); ` +
          `ignored — the next beat is ${HEARTBEAT_INTERVAL_MS / 1000}s away`
        );
      }
    })();
  }, HEARTBEAT_INTERVAL_MS);
  heartbeat.unref?.();

  try {
    const handler = getHandler(job.type);
    const result = await handler(job as never);
    await finishJob(jobId, { status: "succeeded", result: result as never });
  } catch (err) {
    const error =
      err instanceof Error
        ? { message: err.message, stack: err.stack }
        : { message: String(err) };
    await finishJob(jobId, { status: "failed", error: error as never });
  } finally {
    clearInterval(heartbeat);
    inFlight.delete(jobId);
  }
}

// Write the job's REAL final status — unconditionally.
//
// A job the sweep already called `orphaned` can still finish: the sweep decides from a stale
// heartbeat, and a process that was merely wedged (a long GC pause, a stalled socket) may come
// back and complete the work. When that happens the truth is what the handler returned, so it
// REPLACES the sweep's verdict rather than being discarded. The write is therefore not
// conditional on the current status — making it conditional would mean throwing away a
// finished job's real result to preserve a guess.
//
// It is still worth knowing about, so the prior status is read first and a replacement is
// logged loudly: it means the sweep's threshold fired on something that was alive, which is
// the signal that ORPHAN_AFTER_MS is too tight.
async function finishJob(
  jobId: string,
  outcome: { status: "succeeded" | "failed"; result?: never; error?: never }
): Promise<void> {
  const { data: prior } = await supabase
    .from("jobs")
    .select("status, error")
    .eq("id", jobId)
    .maybeSingle();

  const priorError = prior?.error as { code?: string } | null;
  if (prior && prior.status !== "running" && priorError?.code === "orphaned") {
    console.warn(
      `[runJob] job ${jobId} was swept as orphaned but then finished for real (${outcome.status}). ` +
      `Replacing the orphan verdict with the true outcome. If this recurs, ORPHAN_AFTER_MS is too tight.`
    );
  }

  await supabase
    .from("jobs")
    .update({ ...outcome, finished_at: new Date().toISOString() } as never)
    .eq("id", jobId);
}

// ---------------------------------------------------------------------------
// THE ORPHAN SWEEP — replaces the startup-only 10-minute reaper.
//
// Every running job is fetched (there are never many) and the PURE predicate in orphans.ts
// decides. Fetch-then-decide rather than one clever UPDATE … WHERE: the rule has two branches
// (a stale heartbeat, and a pre-135 row with no heartbeat at all) and it is the one decision
// that can wrongly kill live work, so it belongs somewhere it can be unit-tested rather than
// in a query predicate.
//
// Each orphan is updated INDIVIDUALLY and only while still `running` — if it finished in the
// moment between the read and the write, the eq() guard means the sweep misses rather than
// overwrites a real result. That is the right direction to be wrong in.
// ---------------------------------------------------------------------------
export async function sweepOrphanedJobs(now: Date = new Date()): Promise<number> {
  const { data, error } = await supabase
    .from("jobs")
    .select("id, status, heartbeat_at, started_at, instance_id")
    .eq("status", "running");

  if (error) {
    console.error("[sweep] could not load running jobs:", error.message);
    return 0;
  }

  const orphans = selectOrphans((data ?? []) as SweepCandidate[], now);
  if (orphans.length === 0) return 0;

  let swept = 0;
  for (const { job, verdict } of orphans) {
    const { error: upErr, data: updated } = await supabase
      .from("jobs")
      .update({
        status: "failed",
        error: orphanError(verdict, job) as never,
        finished_at: new Date().toISOString(),
      })
      .eq("id", job.id)
      .eq("status", "running")   // it may have finished since the read; then leave it alone
      .select("id");
    if (upErr) {
      console.error(`[sweep] could not mark job ${job.id} orphaned: ${upErr.message}`);
      continue;
    }
    if ((updated ?? []).length > 0) {
      swept += 1;
      console.warn(
        `[sweep] job ${job.id} marked orphaned (${verdict.reason}, stale ${Math.round(verdict.stale_for_ms / 1000)}s, instance ${job.instance_id ?? "unknown"})`
      );
    }
  }
  return swept;
}

/** Start the periodic sweep. Returns a stop function (used by the tests and the shutdown path).
 *  `unref()` so the timer can never be the reason the process stays alive. */
export function startOrphanSweep(intervalMs: number = SWEEP_INTERVAL_MS): () => void {
  const timer = setInterval(() => {
    void sweepOrphanedJobs().catch((err) => console.error("[sweep] failed:", err));
  }, intervalMs);
  timer.unref?.();
  // One pass immediately, so a restart cleans up the previous process's dead jobs without
  // waiting a full interval — and safely, because the predicate is about liveness: a job the
  // OTHER (still-serving) instance is actively heartbeating is not stale and is not touched.
  void sweepOrphanedJobs().catch((err) => console.error("[sweep] failed:", err));
  return () => clearInterval(timer);
}

// ---------------------------------------------------------------------------
// SHUTDOWN. SIGTERM means this process is going away — Render sends it ~60s after cutover and
// SIGKILLs 30s later by default (render.com/docs/deploys), so there is time for one small write
// but nowhere near enough for a 20-minute job to finish.
//
// So the honest thing is to say so immediately: mark THIS INSTANCE's in-flight jobs failed with
// `interrupted`, which turns a job that would otherwise sit `running` until the sweep notices
// into an explicit failure the CMS can show and a human can retry. Scoped to `inFlight` — the
// other instance's jobs are not ours to touch, which is the whole reason INSTANCE_ID exists.
// ---------------------------------------------------------------------------
export async function markInterruptedOnShutdown(
  signal: string,
  // 'interrupted' = an orderly shutdown (SIGTERM from a deploy). 'crashed' = this process is
  // dying of its own accord. Kept DISTINCT on purpose: a crash that reports itself as a deploy
  // is a crash nobody investigates, and on 2026-12-01 the difference between the two was the
  // whole diagnosis.
  code: "interrupted" | "crashed" = "interrupted"
): Promise<number> {
  const ids = [...inFlight];
  if (ids.length === 0) return 0;

  const message =
    code === "crashed"
      ? `The service CRASHED (${signal}) while this job was running — this was not a deploy. Nothing was rolled back; re-run it, as every batch resumes rather than redoing finished work.`
      : `The service shut down (${signal}) while this job was running. Nothing was rolled back — re-run it; every batch resumes rather than redoing finished work.`;

  const { data, error } = await supabase
    .from("jobs")
    .update({
      status: "failed",
      error: { code, message, signal, instance_id: INSTANCE_ID } as never,
      finished_at: new Date().toISOString(),
    })
    .in("id", ids)
    .eq("status", "running")
    .select("id");

  if (error) {
    console.error(`[shutdown] could not mark ${ids.length} in-flight job(s) ${code}: ${error.message}`);
    return 0;
  }
  const n = (data ?? []).length;
  if (n > 0) console.warn(`[shutdown] marked ${n} in-flight job(s) ${code} on ${signal}:`, (data ?? []).map((j) => j.id));
  return n;
}
