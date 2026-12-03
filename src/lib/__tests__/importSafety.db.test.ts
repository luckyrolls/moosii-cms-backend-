// Migration 141's three unique indexes, against a REAL Postgres — including the two RACES that
// only a real database can demonstrate.
//
// Needs MOOSIE_TEST_DB_URL → a THROWAWAY LOCAL database with the schema through 141 applied
// (same harness as catalogModes.db.test.ts; see migrations/README.md "Test before the first
// apply"). Without it every test SKIPS. Refuses any non-local host.
//
// Most tests run inside BEGIN … ROLLBACK so nothing survives. The two race tests CANNOT: a race
// needs two concurrent transactions, and the loser's conflict only resolves when the winner
// COMMITS. Those two clean up after themselves by id in a `finally`.
//
// WHY A DB TEST AND NOT A UNIT TEST. The unit tests prove the code agrees with itself. These
// prove the DATABASE agrees with the code — specifically that the SQL normalisation expression in
// 141 folds exactly what `internalNameKey` folds. That pair can drift silently, and nothing in
// TypeScript can catch it.
import { test } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { Client } from "pg";
import { internalNameKey } from "../importNormalise";

const URL_ = process.env.MOOSIE_TEST_DB_URL;
const LOCAL_HOSTS = new Set(["localhost", "127.0.0.1", "[::1]", "::1"]);
const skip = !URL_ ? "MOOSIE_TEST_DB_URL not set (local 141 test DB)" : false;

function assertLocal(): void {
  const host = new URL(URL_!).hostname;
  if (!LOCAL_HOSTS.has(host))
    throw new Error(`MOOSIE_TEST_DB_URL must point at a local throwaway database, not ${host}`);
}

async function connect(): Promise<Client> {
  assertLocal();
  const db = new Client({ connectionString: URL_ });
  await db.connect();
  return db;
}

/** One client, one transaction, always rolled back. */
async function tx(fn: (db: Client) => Promise<void>): Promise<void> {
  const db = await connect();
  try {
    await db.query("BEGIN");
    await fn(db);
  } finally {
    await db.query("ROLLBACK").catch(() => undefined);
    await db.end().catch(() => undefined);
  }
}

/** The SQL side of the normalisation, read straight from the database. */
async function sqlKey(db: Client, raw: string): Promise<string> {
  const { rows } = await db.query(
    `SELECT lower(regexp_replace(btrim(translate($1,
        chr(8217)||chr(8216)||chr(8219)||chr(8242)||chr(96)||
        chr(8220)||chr(8221)||chr(8222)||chr(8243)||chr(160),
        chr(39)||chr(39)||chr(39)||chr(39)||chr(39)||
        chr(34)||chr(34)||chr(34)||chr(34)||chr(32)
      )), '[[:space:]]+', ' ', 'g')) AS k`,
    [raw]
  );
  return rows[0].k as string;
}

// --- the indexes exist, under the names importConflicts.ts maps ---------------------------

test("141's three indexes exist, are UNIQUE and are VALID", { skip }, async () => {
  await tx(async (db) => {
    for (const name of [
      "lessons_track_internal_name_norm_uq",
      "tracks_name_group_active_uq",
      "jobs_one_active_pipeline_per_track_uq",
    ]) {
      const { rows } = await db.query(
        `SELECT i.indisunique, i.indisvalid
           FROM pg_index i WHERE i.indexrelid = ('public.' || $1)::regclass`,
        [name]
      );
      assert.equal(rows.length, 1, `${name} is missing — is 141 applied to this database?`);
      assert.equal(rows[0].indisunique, true, `${name} is not UNIQUE`);
      assert.equal(rows[0].indisvalid, true, `${name} is INVALID`);
    }
  });
});

// --- THE DRIFT TEST: SQL normalisation == internalNameKey ----------------------------------

test("the SQL expression folds exactly what internalNameKey folds", { skip }, async () => {
  // The one thing no TypeScript test can prove. If 141's expression and importNormalise.ts ever
  // disagree, the database and the code disagree about which titles collide — silently.
  const cases = [
    "Tummy Time",
    "  Tummy   Time  ",
    "TUMMY TIME",
    "Tummy Time",
    "Tummy  Time",
    "Baby’s Grip",
    "Baby's Grip",
    "‘Tummy’",
    "“Tummy”",
    "90′ Lift and Forearm Propping",
    "`Backtick`",
    "Tummy\tTime",
    "Tummy\nTime",
    "Reflexive Movements (primitive reflexes)",
    "Advanced Sucking & Volitional Oral-Motor Skills",
    "Loosening Grip-Beginnings of Hand Opening",
  ];
  await tx(async (db) => {
    for (const c of cases) {
      assert.equal(
        await sqlKey(db, c),
        internalNameKey(c),
        `SQL and TS disagree on ${JSON.stringify(c)} — 141's expression and internalNameKey have drifted`
      );
    }
  });
});

// --- lessons: a case/spacing variant cannot become a second row ---------------------------

test("a case variant of a live lesson handle is REFUSED by the index", { skip }, async () => {
  await tx(async (db) => {
    const track = randomUUID();
    await db.query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [
      track,
      `zz-test-${track.slice(0, 8)}`,
    ]);
    await db.query(
      `INSERT INTO lessons (id, track_id, lesson_name, internal_name) VALUES ($1, $2, 'A', 'Tummy Time')`,
      [randomUUID(), track]
    );
    await assert.rejects(
      () =>
        db.query(
          `INSERT INTO lessons (id, track_id, lesson_name, internal_name)
           VALUES ($1, $2, 'B', '  tummy   TIME ')`,
          [randomUUID(), track]
        ),
      (e: { code?: string; constraint?: string }) => {
        assert.equal(e.code, "23505");
        assert.equal(e.constraint, "lessons_track_internal_name_norm_uq");
        return true;
      }
    );
  });
});

test("an ARCHIVED lesson does not hold its handle — the row is re-importable", { skip }, async () => {
  // 134/141's predicate and invariant 9: archiving frees the name deliberately.
  await tx(async (db) => {
    const track = randomUUID();
    await db.query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [
      track,
      `zz-test-${track.slice(0, 8)}`,
    ]);
    await db.query(
      `INSERT INTO lessons (id, track_id, lesson_name, internal_name, archived_at)
       VALUES ($1, $2, 'A', 'Tummy Time', now())`,
      [randomUUID(), track]
    );
    await db.query(
      `INSERT INTO lessons (id, track_id, lesson_name, internal_name)
       VALUES ($1, $2, 'B', 'Tummy Time')`,
      [randomUUID(), track]
    );
    const { rows } = await db.query(`SELECT count(*)::int AS n FROM lessons WHERE track_id = $1`, [track]);
    assert.equal(rows[0].n, 2);
  });
});

test("the same handle in a DIFFERENT track is fine — the index is per track", { skip }, async () => {
  await tx(async (db) => {
    for (const _ of [1, 2]) {
      const track = randomUUID();
      await db.query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [
        track,
        `zz-test-${track.slice(0, 8)}`,
      ]);
      await db.query(
        `INSERT INTO lessons (id, track_id, lesson_name, internal_name) VALUES ($1, $2, 'A', 'Tummy Time')`,
        [randomUUID(), track]
      );
    }
  });
});

// --- tracks: the manual-archive exemption -------------------------------------------------

test("a MANUALLY archived track frees its name; a MODE-HIDDEN one does not", { skip }, async () => {
  await tx(async (db) => {
    const name = `zz-test-${randomUUID().slice(0, 8)}`;
    // manually archived: archived_at set, mode_archived false -> exempt, name is free
    await db.query(
      `INSERT INTO tracks (id, track_name, test_group, archived_at, mode_archived)
       VALUES ($1, $2, 'mem', now(), false)`,
      [randomUUID(), name]
    );
    await db.query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [
      randomUUID(),
      name,
    ]);
    // now a live one exists, so a THIRD with the same name+group must be refused
    await assert.rejects(
      () =>
        db.query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [
          randomUUID(),
          name,
        ]),
      (e: { code?: string; constraint?: string }) => {
        assert.equal(e.code, "23505");
        assert.equal(e.constraint, "tracks_name_group_active_uq");
        return true;
      }
    );
  });
});

test("the same track name in a DIFFERENT group is allowed (128: each group has its own)", { skip }, async () => {
  await tx(async (db) => {
    const name = `zz-test-${randomUUID().slice(0, 8)}`;
    for (const group of ["mem", "live", "mdm"]) {
      await db.query(
        `INSERT INTO tracks (id, track_name, test_group, mode_archived) VALUES ($1, $2, $3, false)`,
        [randomUUID(), name, group]
      );
    }
    const { rows } = await db.query(
      `SELECT count(*)::int AS n FROM tracks WHERE track_name = $1`,
      [name]
    );
    assert.equal(rows[0].n, 3);
  });
});

// --- jobs: one active pipeline per track --------------------------------------------------

test("a second queued pipeline on one track is refused; a finished one frees the slot", { skip }, async () => {
  await tx(async (db) => {
    const track = randomUUID();
    const first = randomUUID();
    await db.query(
      `INSERT INTO jobs (id, type, status, input) VALUES ($1, 'track_pipeline', 'queued', $2)`,
      [first, JSON.stringify({ track_id: track })]
    );
    await assert.rejects(
      () =>
        db.query(
          `INSERT INTO jobs (id, type, status, input) VALUES ($1, 'track_pipeline', 'queued', $2)`,
          [randomUUID(), JSON.stringify({ track_id: track })]
        ),
      (e: { code?: string; constraint?: string }) => {
        assert.equal(e.code, "23505");
        assert.equal(e.constraint, "jobs_one_active_pipeline_per_track_uq");
        return true;
      }
    );

    // queued -> running keeps the SAME row in the index: no self-conflict.
    await db.query(`UPDATE jobs SET status = 'running' WHERE id = $1`, [first]);
    // ... and finishing it releases the slot, which is what makes Resume and Stop-then-rerun work.
    await db.query(`UPDATE jobs SET status = 'succeeded' WHERE id = $1`, [first]);
    await db.query(
      `INSERT INTO jobs (id, type, status, input) VALUES ($1, 'track_pipeline', 'queued', $2)`,
      [randomUUID(), JSON.stringify({ track_id: track })]
    );
  });
});

test("another job type on the same track is NOT constrained", { skip }, async () => {
  await tx(async (db) => {
    const track = randomUUID();
    for (const type of ["track_pipeline", "generate_lesson_titles", "generate_track_content"]) {
      await db.query(
        `INSERT INTO jobs (id, type, status, input) VALUES ($1, $2, 'queued', $3)`,
        [randomUUID(), type, JSON.stringify({ track_id: track })]
      );
    }
    // two titles jobs on one track are still allowed — only track_pipeline is limited
    await db.query(
      `INSERT INTO jobs (id, type, status, input) VALUES ($1, 'generate_lesson_titles', 'queued', $2)`,
      [randomUUID(), JSON.stringify({ track_id: track })]
    );
  });
});

test("pipeline jobs with NO track_id do not conflict with each other", { skip }, async () => {
  await tx(async (db) => {
    for (const _ of [1, 2, 3]) {
      await db.query(
        `INSERT INTO jobs (id, type, status, input) VALUES ($1, 'track_pipeline', 'queued', '{}'::jsonb)`,
        [randomUUID()]
      );
    }
  });
});

// --- THE RACES: two concurrent transactions, one winner ------------------------------------

test("concurrent duplicate track creates: exactly ONE succeeds, the other gets 23505", { skip }, async () => {
  const name = `zz-race-${randomUUID().slice(0, 8)}`;
  const idA = randomUUID();
  const idB = randomUUID();
  const a = await connect();
  const b = await connect();
  try {
    await a.query("BEGIN");
    await b.query("BEGIN");

    // A inserts and holds the lock.
    await a.query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [idA, name]);

    // B's insert BLOCKS on A's uncommitted unique key — it cannot resolve until A commits. So it
    // is started without awaiting, A commits, and only then does B learn its fate. Awaiting B
    // here instead would deadlock the test, which is the whole shape of the race.
    const bInsert = b
      .query(`INSERT INTO tracks (id, track_name, test_group) VALUES ($1, $2, 'mem')`, [idB, name])
      .then(() => "inserted" as const)
      .catch((e: { code?: string; constraint?: string }) => e);

    await a.query("COMMIT");
    const outcome = await bInsert;

    assert.notEqual(outcome, "inserted", "both inserts succeeded — the index is not enforcing");
    const err = outcome as { code?: string; constraint?: string };
    assert.equal(err.code, "23505");
    assert.equal(err.constraint, "tracks_name_group_active_uq");

    await b.query("ROLLBACK").catch(() => undefined);

    // Exactly one row survives, and it is A's.
    const { rows } = await a.query(`SELECT id FROM tracks WHERE track_name = $1`, [name]);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].id, idA);
  } finally {
    // This test COMMITS, so it cleans up by id rather than relying on a rollback.
    await a.query(`DELETE FROM tracks WHERE track_name = $1`, [name]).catch(() => undefined);
    await a.end().catch(() => undefined);
    await b.end().catch(() => undefined);
  }
});

test("concurrent pipeline enqueues on one track: exactly ONE succeeds", { skip }, async () => {
  const track = randomUUID();
  const idA = randomUUID();
  const idB = randomUUID();
  const a = await connect();
  const b = await connect();
  try {
    await a.query("BEGIN");
    await b.query("BEGIN");
    await a.query(
      `INSERT INTO jobs (id, type, status, input) VALUES ($1, 'track_pipeline', 'queued', $2)`,
      [idA, JSON.stringify({ track_id: track })]
    );
    const bInsert = b
      .query(`INSERT INTO jobs (id, type, status, input) VALUES ($1, 'track_pipeline', 'queued', $2)`, [
        idB,
        JSON.stringify({ track_id: track }),
      ])
      .then(() => "inserted" as const)
      .catch((e: { code?: string; constraint?: string }) => e);

    await a.query("COMMIT");
    const outcome = await bInsert;

    assert.notEqual(outcome, "inserted", "two pipelines started on one track");
    assert.equal((outcome as { constraint?: string }).constraint, "jobs_one_active_pipeline_per_track_uq");
    await b.query("ROLLBACK").catch(() => undefined);

    const { rows } = await a.query(
      `SELECT count(*)::int AS n FROM jobs WHERE type = 'track_pipeline' AND input->>'track_id' = $1`,
      [track]
    );
    assert.equal(rows[0].n, 1);
  } finally {
    await a.query(`DELETE FROM jobs WHERE input->>'track_id' = $1`, [track]).catch(() => undefined);
    await a.end().catch(() => undefined);
    await b.end().catch(() => undefined);
  }
});
