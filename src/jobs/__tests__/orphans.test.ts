import { test } from "node:test";
import assert from "node:assert/strict";
import {
  orphanVerdict,
  selectOrphans,
  orphanError,
  HEARTBEAT_INTERVAL_MS,
  SWEEP_INTERVAL_MS,
  ORPHAN_AFTER_MS,
  LEGACY_ORPHAN_AFTER_MS,
  type SweepCandidate,
} from "../orphans";

const NOW = new Date("2026-12-01T15:00:00.000Z");
const ago = (ms: number) => new Date(NOW.getTime() - ms).toISOString();

const job = (over: Partial<SweepCandidate> = {}): SweepCandidate => ({
  id: "j-1",
  status: "running",
  heartbeat_at: ago(5_000),
  started_at: ago(60_000),
  instance_id: "inst-a",
  ...over,
});

// --- only running jobs are candidates ----------------------------------------------------

test("a job that is not running is never orphaned, however old", () => {
  for (const status of ["queued", "succeeded", "failed"]) {
    const v = orphanVerdict(job({ status, heartbeat_at: ago(99 * 60_000), started_at: ago(99 * 60_000) }), NOW);
    assert.equal(v.orphaned, false, status);
  }
});

// --- the heartbeat branch ----------------------------------------------------------------

test("a fresh heartbeat is alive", () => {
  assert.equal(orphanVerdict(job({ heartbeat_at: ago(0) }), NOW).orphaned, false);
  assert.equal(orphanVerdict(job({ heartbeat_at: ago(HEARTBEAT_INTERVAL_MS) }), NOW).orphaned, false);
});

test("a heartbeat stale past the threshold is orphaned, and reports how stale", () => {
  const v = orphanVerdict(job({ heartbeat_at: ago(ORPHAN_AFTER_MS + 1_000) }), NOW);
  assert.equal(v.orphaned, true);
  if (!v.orphaned) return;
  assert.equal(v.reason, "heartbeat_stale");
  assert.equal(v.last_heartbeat, ago(ORPHAN_AFTER_MS + 1_000));
  assert.equal(v.stale_for_ms, ORPHAN_AFTER_MS + 1_000);
});

test("the boundary is EXCLUSIVE — exactly at the threshold is still alive", () => {
  assert.equal(orphanVerdict(job({ heartbeat_at: ago(ORPHAN_AFTER_MS) }), NOW).orphaned, false);
  assert.equal(orphanVerdict(job({ heartbeat_at: ago(ORPHAN_AFTER_MS - 1) }), NOW).orphaned, false);
  assert.equal(orphanVerdict(job({ heartbeat_at: ago(ORPHAN_AFTER_MS + 1) }), NOW).orphaned, true);
});

test("THE CASE THAT BROKE THE OLD RULE: a 21-minute job with a fresh heartbeat is healthy", () => {
  // generate_sub_segment_image has really run for 1245s. The old reaper failed anything
  // `running` for more than 10 minutes, so a periodic version of it would have killed this.
  const longRunner = job({ started_at: ago(1_245_000), heartbeat_at: ago(4_000) });
  assert.equal(orphanVerdict(longRunner, NOW).orphaned, false);
});

test("the heartbeat, not the age, decides — a YOUNG job whose process died is orphaned", () => {
  // The other half of the old rule's failure: killed at minute 4, younger than the 10-minute
  // cutoff, so it was never reaped and sat `running` for ever.
  const youngButDead = job({ started_at: ago(4 * 60_000), heartbeat_at: ago(4 * 60_000) });
  const v = orphanVerdict(youngButDead, NOW);
  assert.equal(v.orphaned, true);
  if (v.orphaned) assert.equal(v.reason, "heartbeat_stale");
});

test("six missed beats is the threshold, so a slow beat or two is never read as death", () => {
  assert.equal(ORPHAN_AFTER_MS / HEARTBEAT_INTERVAL_MS, 6);
  for (const missed of [1, 2, 3, 4, 5]) {
    assert.equal(
      orphanVerdict(job({ heartbeat_at: ago(missed * HEARTBEAT_INTERVAL_MS) }), NOW).orphaned,
      false,
      `${missed} missed beat(s) must not be fatal`
    );
  }
});

// --- the legacy branch (pre-135 rows, no heartbeat) --------------------------------------

test("a pre-135 row with no heartbeat falls back to started_at, with a far longer threshold", () => {
  assert.equal(orphanVerdict(job({ heartbeat_at: null, started_at: ago(30 * 60_000) }), NOW).orphaned, false);
  assert.equal(orphanVerdict(job({ heartbeat_at: null, started_at: ago(LEGACY_ORPHAN_AFTER_MS) }), NOW).orphaned, false);

  const v = orphanVerdict(job({ heartbeat_at: null, started_at: ago(LEGACY_ORPHAN_AFTER_MS + 1_000) }), NOW);
  assert.equal(v.orphaned, true);
  if (!v.orphaned) return;
  assert.equal(v.reason, "legacy_no_heartbeat");
  assert.equal(v.last_heartbeat, null);
});

test("the legacy threshold is well above the longest observed job", () => {
  // The longest real job measured is 1245s. A legacy row is judged on age alone, which is a
  // bad proxy, so the threshold must leave no doubt.
  assert.ok(LEGACY_ORPHAN_AFTER_MS > 1_245_000 * 2, "60 minutes must dwarf the 20.8-minute record");
});

// --- the refusals: never guess -----------------------------------------------------------

test("a running job with NEITHER heartbeat nor started_at is left alone", () => {
  // Incoherent, and guessing is how live work gets killed. The SIGTERM handler or its own
  // instance will deal with it.
  assert.equal(orphanVerdict(job({ heartbeat_at: null, started_at: null }), NOW).orphaned, false);
});

test("an unparseable timestamp is left alone, not treated as ancient", () => {
  assert.equal(orphanVerdict(job({ heartbeat_at: "not a date" }), NOW).orphaned, false);
  assert.equal(orphanVerdict(job({ heartbeat_at: null, started_at: "nonsense" }), NOW).orphaned, false);
});

test("a heartbeat in the FUTURE (clock skew) is alive, not stale", () => {
  assert.equal(orphanVerdict(job({ heartbeat_at: ago(-60_000) }), NOW).orphaned, false);
});

// --- selecting across a batch ------------------------------------------------------------

test("selectOrphans picks exactly the dead ones, keeping their verdicts", () => {
  const jobs = [
    job({ id: "alive-fresh", heartbeat_at: ago(1_000) }),
    job({ id: "alive-long", started_at: ago(1_200_000), heartbeat_at: ago(10_000) }),
    job({ id: "dead-stale", heartbeat_at: ago(10 * 60_000) }),
    job({ id: "alive-queued", status: "queued", heartbeat_at: ago(99 * 60_000) }),
    job({ id: "dead-legacy", heartbeat_at: null, started_at: ago(120 * 60_000) }),
  ];
  const picked = selectOrphans(jobs, NOW);
  assert.deepEqual(picked.map((p) => p.job.id), ["dead-stale", "dead-legacy"]);
  assert.deepEqual(picked.map((p) => p.verdict.reason), ["heartbeat_stale", "legacy_no_heartbeat"]);
});

test("selectOrphans on an empty or all-healthy list returns nothing", () => {
  assert.deepEqual(selectOrphans([], NOW), []);
  assert.deepEqual(selectOrphans([job(), job({ id: "j-2" })], NOW), []);
});

// --- the error written onto the row ------------------------------------------------------

test("the orphan error answers why, when it was last alive, and whose it was", () => {
  const j = job({ heartbeat_at: ago(4 * 60_000), instance_id: "inst-xyz" });
  const v = orphanVerdict(j, NOW);
  assert.equal(v.orphaned, true);
  if (!v.orphaned) return;

  const err = orphanError(v, j) as Record<string, unknown>;
  assert.equal(err.code, "orphaned");
  assert.equal(err.reason, "heartbeat_stale");
  assert.equal(err.last_heartbeat, ago(4 * 60_000));
  assert.equal(err.instance_id, "inst-xyz");
  assert.equal(err.started_at, j.started_at);
  assert.match(String(err.message), /No heartbeat for 240s/);
  assert.match(String(err.message), /restart, redeploy or crash/);
});

test("a legacy orphan's error says so, and carries a null last_heartbeat", () => {
  const j = job({ heartbeat_at: null, started_at: ago(90 * 60_000) });
  const v = orphanVerdict(j, NOW);
  assert.equal(v.orphaned, true);
  if (!v.orphaned) return;
  const err = orphanError(v, j) as Record<string, unknown>;
  assert.equal(err.reason, "legacy_no_heartbeat");
  assert.equal(err.last_heartbeat, null);
  assert.match(String(err.message), /90 minutes/);
  assert.match(String(err.message), /pre-135 row/);
});

// --- the constants hold the design together ----------------------------------------------

test("the sweep runs more often than the threshold it enforces", () => {
  // Otherwise a dead job could wait nearly two intervals to be noticed.
  assert.ok(SWEEP_INTERVAL_MS < ORPHAN_AFTER_MS, "a 60s sweep against a 3min threshold");
  assert.equal(SWEEP_INTERVAL_MS, 60_000);
  assert.equal(HEARTBEAT_INTERVAL_MS, 30_000);
  assert.equal(ORPHAN_AFTER_MS, 180_000);
  assert.equal(LEGACY_ORPHAN_AFTER_MS, 3_600_000);
});
