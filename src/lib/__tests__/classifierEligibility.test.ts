// tracks.classifier_eligible (migration 143) — the classifier's single door.
// Pure: `classifierEligibility.ts` imports nothing with a side effect, so this needs no database.
// Run: `npm test`.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import {
  CLASSIFIER_ELIGIBLE_COLUMN,
  MISSING_COLUMN_CODES,
  isMissingClassifierEligibleColumn,
  loadCatalogTracks,
  type CatalogTrackRow,
  type TrackFetch,
} from "../classifierEligibility";

const ROWS: CatalogTrackRow[] = [
  { id: "t1", track_name: "Rebuilding Energy", description: "d1" },
  { id: "t2", track_name: "Sleeping Better", description: "d2" },
];
const HELD: CatalogTrackRow = { id: "t18", track_name: "When Mood Is Low", description: "HOLD: …" };

function recorder(behaviour: (opts: { eligibleOnly: boolean }) => Awaited<ReturnType<TrackFetch>>) {
  const calls: boolean[] = [];
  const fetch: TrackFetch = async (opts) => {
    calls.push(opts.eligibleOnly);
    return behaviour(opts);
  };
  return { fetch, calls };
}

test("the column name is the one migration 143 adds", () => {
  assert.equal(CLASSIFIER_ELIGIBLE_COLUMN, "classifier_eligible");
});

// ---- the happy path: filtered, once ----------------------------------------------------------
test("asks for ELIGIBLE tracks only, and does not ask twice", async () => {
  const { fetch, calls } = recorder(({ eligibleOnly }) => ({
    data: eligibleOnly ? ROWS : [...ROWS, HELD],
    error: null,
  }));
  const warnings: string[] = [];
  const out = await loadCatalogTracks(fetch, (m) => warnings.push(m));

  assert.deepEqual(calls, [true], "exactly one call, with the filter on");
  assert.deepEqual(out.map((t) => t.id), ["t1", "t2"]);
  assert.ok(!out.some((t) => t.id === "t18"), "an ineligible track never reaches the catalogue");
  assert.deepEqual(warnings, [], "no warning when the column exists");
});

test("null data is an empty catalogue, not a crash", async () => {
  const { fetch } = recorder(() => ({ data: null, error: null }));
  assert.deepEqual(await loadCatalogTracks(fetch, () => {}), []);
});

// ---- the degraded path: 143 not applied yet ---------------------------------------------------
for (const code of MISSING_COLUMN_CODES) {
  test(`${code} (column absent) → warns LOUDLY and retries unfiltered`, async () => {
    const { fetch, calls } = recorder(({ eligibleOnly }) =>
      eligibleOnly
        ? { data: null, error: { code, message: `column tracks.classifier_eligible does not exist` } }
        : { data: [...ROWS, HELD], error: null }
    );
    const warnings: string[] = [];
    const out = await loadCatalogTracks(fetch, (m) => warnings.push(m));

    assert.deepEqual(calls, [true, false], "filtered first, then unfiltered");
    assert.equal(out.length, 3, "unfiltered means every unarchived track, held ones included");
    assert.equal(warnings.length, 1);
    assert.match(warnings[0], /migration 143 not applied/);
    assert.match(warnings[0], /EVERY unarchived track is proposable/,
      "the warning must say what is NOT guarded, not just that something was skipped");
  });
}

test("a codeless error naming the column as missing also degrades", async () => {
  const { fetch, calls } = recorder(({ eligibleOnly }) =>
    eligibleOnly
      ? { data: null, error: { message: 'column "classifier_eligible" does not exist' } }
      : { data: ROWS, error: null }
  );
  const out = await loadCatalogTracks(fetch, () => {});
  assert.deepEqual(calls, [true, false]);
  assert.equal(out.length, 2);
});

// ---- anything else must PROPAGATE, never silently drop the guard -----------------------------
test("an unrelated error THROWS — it must not be mistaken for a missing column", async () => {
  for (const error of [
    { code: "PGRST301", message: "JWT expired" },
    { code: "42501", message: "permission denied for table tracks" },
    { message: "fetch failed" },
    { code: "08006", message: "connection failure" },
  ]) {
    const { fetch, calls } = recorder(() => ({ data: null, error }));
    await assert.rejects(
      () => loadCatalogTracks(fetch, () => {}),
      /Failed to load tracks/,
      `must not degrade on ${JSON.stringify(error)}`
    );
    assert.deepEqual(calls, [true], "and must not retry unfiltered");
  }
});

test("a failure on the RETRY also throws rather than returning an empty catalogue", async () => {
  const { fetch } = recorder(({ eligibleOnly }) =>
    eligibleOnly
      ? { data: null, error: { code: "42703", message: "classifier_eligible does not exist" } }
      : { data: null, error: { code: "08006", message: "connection failure" } }
  );
  await assert.rejects(() => loadCatalogTracks(fetch, () => {}), /Failed to load tracks/);
});

test("isMissingClassifierEligibleColumn: narrow by construction", () => {
  assert.equal(isMissingClassifierEligibleColumn(null), false);
  assert.equal(isMissingClassifierEligibleColumn(undefined), false);
  assert.equal(isMissingClassifierEligibleColumn({ code: "42703" }), true);
  assert.equal(isMissingClassifierEligibleColumn({ code: "PGRST204" }), true);
  // a DIFFERENT code is a different problem, whatever the message says
  assert.equal(
    isMissingClassifierEligibleColumn({ code: "42501", message: "classifier_eligible does not exist" }),
    false
  );
  // a codeless error about some OTHER column is not ours
  assert.equal(isMissingClassifierEligibleColumn({ message: 'column "weight" does not exist' }), false);
  assert.equal(isMissingClassifierEligibleColumn({ message: "" }), false);
});

// ---- wiring guard: the filter must actually be in the catalogue query ------------------------
test("assembleCatalog loads tracks through the single door, with both exclusions", () => {
  const src = readFileSync(path.join(__dirname, "..", "classifyCatalog.ts"), "utf8");
  assert.match(src, /loadCatalogTracks\(/, "the track query goes through loadCatalogTracks");
  assert.match(src, /eq\(CLASSIFIER_ELIGIBLE_COLUMN, true\)/, "the eligible filter is applied");
  assert.match(src, /is\("archived_at", null\)/, "archival exclusion is still there");
  // SINGLE door: exactly one tracks query in the whole module, so there is no unfiltered
  // sibling a held track could come back through.
  const trackQueries = src.match(/[.]from[(]"tracks"[)]/g) ?? [];
  assert.equal(trackQueries.length, 1, `expected ONE tracks query, found ${trackQueries.length}`);
});
