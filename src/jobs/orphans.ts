// ---------------------------------------------------------------------------
// Is a `running` job actually alive? — PURE, so the one decision that can wrongly kill live
// work is unit-testable without a database, a clock or a process.
//
// WHY LIVENESS AND NOT AGE. The old rule failed `running` jobs older than 10 minutes, once, at
// startup. Measured against real runs that is wrong twice over: a single
// `generate_sub_segment_image` has taken 1245 s (20.8 min), so a 10-minute age rule would kill
// healthy work; and a job killed at minute 4 was younger than the cutoff, so nothing ever
// cleaned it up and it stayed `running` for ever.
//
// A heartbeat separates the two questions. A 21-minute job refreshing every 30 s is obviously
// alive. A 4-minute job whose process died is obviously not. So the sweep can run often (60 s)
// with a short threshold (3 min) and still never race a long job.
//
// WHY NOT "EVERYTHING RUNNING AT BOOT IS DEAD" — the simpler rule this replaces. Render deploys
// OVERLAP: "your original instance continues to receive all incoming traffic while the new
// instance is spinning up", and SIGTERM reaches the old instance only "After 60 seconds"
// (render.com/docs/deploys). At the moment a new instance boots, the old one is still running
// jobs, so a blanket boot sweep would kill them.
// ---------------------------------------------------------------------------

/** The process refreshes a running job's heartbeat this often. */
export const HEARTBEAT_INTERVAL_MS = 30_000;

/** The sweep runs this often. */
export const SWEEP_INTERVAL_MS = 60_000;

/**
 * A heartbeat older than this means the process stopped refreshing it, i.e. it died.
 * SIX missed beats. Deliberately generous: a GC pause, a slow DB write or a busy event loop
 * must never be read as death, because the cost of a false positive is a job reported failed
 * while it is still writing content.
 */
export const ORPHAN_AFTER_MS = 3 * 60_000;

/**
 * For LEGACY rows only — jobs that started before migration 135 and so have no heartbeat at
 * all. There is no liveness signal for them, so this falls back to age, and the threshold is
 * far above the longest observed job (1245 s) precisely because age is a bad proxy. Any such
 * row is from before the deploy that added heartbeats, so in practice it is already dead.
 */
export const LEGACY_ORPHAN_AFTER_MS = 60 * 60_000;

export type SweepCandidate = {
  id: string;
  status: string;
  heartbeat_at: string | null;
  started_at: string | null;
  instance_id: string | null;
};

export type OrphanVerdict =
  | { orphaned: false }
  | { orphaned: true; reason: "heartbeat_stale" | "legacy_no_heartbeat"; last_heartbeat: string | null; stale_for_ms: number };

/**
 * PURE. Should this job be marked orphaned, as of `now`?
 *
 * Only `running` jobs are ever candidates: a queued job has no process to die, and a finished
 * one is finished. Everything else is a question of which signal exists:
 *
 *   heartbeat_at present → stale after ORPHAN_AFTER_MS
 *   heartbeat_at NULL    → a pre-135 row; fall back to started_at, LEGACY_ORPHAN_AFTER_MS
 *   neither              → NOT orphaned. A `running` row with no heartbeat and no started_at
 *                          is incoherent, and guessing is how live work gets killed. It will
 *                          be caught by the SIGTERM handler or by its own instance.
 *
 * Boundaries are EXCLUSIVE: exactly at the threshold is still alive. One arbitrary direction,
 * chosen so the test can pin it, and the safe one.
 */
export function orphanVerdict(job: SweepCandidate, now: Date): OrphanVerdict {
  if (job.status !== "running") return { orphaned: false };

  const nowMs = now.getTime();

  if (job.heartbeat_at) {
    const beat = Date.parse(job.heartbeat_at);
    if (Number.isNaN(beat)) return { orphaned: false };   // unparseable: never guess
    const staleFor = nowMs - beat;
    if (staleFor > ORPHAN_AFTER_MS) {
      return { orphaned: true, reason: "heartbeat_stale", last_heartbeat: job.heartbeat_at, stale_for_ms: staleFor };
    }
    return { orphaned: false };
  }

  if (job.started_at) {
    const started = Date.parse(job.started_at);
    if (Number.isNaN(started)) return { orphaned: false };
    const age = nowMs - started;
    if (age > LEGACY_ORPHAN_AFTER_MS) {
      return { orphaned: true, reason: "legacy_no_heartbeat", last_heartbeat: null, stale_for_ms: age };
    }
    return { orphaned: false };
  }

  return { orphaned: false };
}

/** PURE. The orphans among a batch of candidates, each with its verdict. */
export function selectOrphans(
  jobs: readonly SweepCandidate[],
  now: Date
): Array<{ job: SweepCandidate; verdict: Extract<OrphanVerdict, { orphaned: true }> }> {
  const out: Array<{ job: SweepCandidate; verdict: Extract<OrphanVerdict, { orphaned: true }> }> = [];
  for (const job of jobs) {
    const verdict = orphanVerdict(job, now);
    if (verdict.orphaned) out.push({ job, verdict });
  }
  return out;
}

/** The `jobs.error` written for a swept job. Shaped so "why did this fail?" is answerable
 *  without reading a log: the code, when it was last known alive, and which process owned it. */
export function orphanError(
  verdict: Extract<OrphanVerdict, { orphaned: true }>,
  job: SweepCandidate
): Record<string, unknown> {
  return {
    code: "orphaned",
    message:
      verdict.reason === "heartbeat_stale"
        ? `No heartbeat for ${Math.round(verdict.stale_for_ms / 1000)}s — the process running this job stopped reporting (restart, redeploy or crash).`
        : `Left running with no heartbeat for ${Math.round(verdict.stale_for_ms / 60_000)} minutes — a pre-135 row with no liveness signal.`,
    reason: verdict.reason,
    last_heartbeat: verdict.last_heartbeat,
    instance_id: job.instance_id,
    started_at: job.started_at,
  };
}
