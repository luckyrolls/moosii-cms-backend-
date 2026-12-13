// Migrations 148 + 149 — track intros against a REAL Postgres, with the REAL router on top.
//
// Needs TRACK_INTRO_TEST_DB_URL → the throwaway local database built by
// docs/drafts/148-track-intros/run.sh. Without it every test SKIPS. Refuses any non-local host.
// Every test runs inside BEGIN … ROLLBACK.
import "../../routes/__tests__/_stubEnv";
import { test } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import http from "node:http";
import express from "express";
import { Client } from "pg";
import { createTrackIntrosRouter, type TrackIntroDb } from "../../routes/trackIntros";

const URL_ = process.env.TRACK_INTRO_TEST_DB_URL;
const skip = !URL_ ? "TRACK_INTRO_TEST_DB_URL not set (local 148/149 test DB)" : false;

type PgErr = { code?: string; hint?: string; message: string };
type F = { parent: string; other: string; admin: string; active: string; archived: string; notMine: string };

async function tx(fn: (db: Client, f: F) => Promise<void>): Promise<void> {
  const host = new URL(URL_!).hostname;
  if (!["localhost", "127.0.0.1", "[::1]"].includes(host)) {
    throw new Error(`TRACK_INTRO_TEST_DB_URL must point at a local throwaway database, not ${host}`);
  }
  const db = new Client({ connectionString: URL_ });
  await db.connect();
  try {
    await db.query("BEGIN");
    await fn(db, await fixture(db));
  } finally {
    await db.query("ROLLBACK").catch(() => undefined);
    await db.end();
  }
}

// `parent` holds `active` and `archived` through user_mlp_mods; `notMine` is nobody's.
async function fixture(db: Client): Promise<F> {
  const f: F = {
    parent: randomUUID(), other: randomUUID(), admin: randomUUID(),
    active: randomUUID(), archived: randomUUID(), notMine: randomUUID(),
  };
  for (const [id, role] of [[f.parent, "user"], [f.other, "user"], [f.admin, "admin"]]) {
    await db.query(`INSERT INTO auth.users (id) VALUES ($1)`, [id]);
    await db.query(
      `INSERT INTO public."user" (id, role, daily_reminder_time, onboarding_complete, is_test_account)
       VALUES ($1, $2, '09:00', true, $3)`, [id, role, id === f.parent]);
  }
  for (const [id, name] of [[f.active, "Sleep"], [f.archived, "Old"], [f.notMine, "Elsewhere"]]) {
    await db.query(`INSERT INTO public.tracks (id, track_name, test_group) VALUES ($1, $2, 'live')`, [id, name]);
  }
  for (const id of [f.active, f.archived]) {
    await db.query(`INSERT INTO public.user_mlp_mods (user_id, track_id, action) VALUES ($1, $2, 'add')`, [f.parent, id]);
  }
  return f;
}

// Run one statement in a savepoint, so an expected failure does not abort the test's transaction.
async function attempt(db: Client, sql: string, args: unknown[] = []): Promise<{ rows: any[]; error: PgErr | null }> {
  await db.query("SAVEPOINT s");
  try {
    const { rows } = await db.query(sql, args);
    await db.query("RELEASE SAVEPOINT s");
    return { rows, error: null };
  } catch (e) {
    await db.query("ROLLBACK TO SAVEPOINT s");
    return { rows: [], error: e as PgErr };
  }
}

// As the app does it: the authenticated role with a JWT subject.
async function as(db: Client, uid: string | null, sql: string, args: unknown[] = [], role = "authenticated") {
  await db.query(`SELECT set_config('request.jwt.claims', $1, true)`, [JSON.stringify(uid ? { sub: uid, role } : { role })]);
  await db.query(`SET LOCAL ROLE ${role}`);
  const r = await attempt(db, sql, args);
  await db.query("RESET ROLE");
  await db.query(`SELECT set_config('request.jwt.claims', '', true)`);
  return r;
}

// The router's database surface over this transaction, as service_role.
function store(db: Client): TrackIntroDb {
  const one = async (sql: string, args: unknown[]) => {
    const r = await as(db, null, sql, args, "service_role");
    return { data: r.rows[0] ?? null, error: r.error };
  };
  return {
    trackExists: async (id) => {
      const r = await one(`SELECT id FROM public.tracks WHERE id = $1`, [id]);
      return { data: !!r.data, error: r.error };
    },
    getIntro: (id) => one(`SELECT * FROM public.track_intros WHERE track_id = $1`, [id]),
    rpc: (fn, args) => {
      const keys = Object.keys(args);
      return one(`SELECT * FROM public.${fn}(${keys.map((k, i) => `${k} => $${i + 1}`).join(", ")})`, Object.values(args));
    },
  };
}

async function withRoutes(db: Client, actor: string, fn: (call: (m: string, p: string, b?: unknown) => Promise<{ status: number; json: any }>) => Promise<void>) {
  const app = express();
  app.use(express.json());
  app.use((req, _res, next) => { (req as any).user = { id: actor, role: "admin" }; next(); });
  app.use("/tracks", createTrackIntrosRouter(store(db)));
  const server = http.createServer(app);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  const { port } = server.address() as { port: number };
  try {
    await fn(async (method, path, body) => {
      const res = await fetch(`http://127.0.0.1:${port}/tracks/${path}`, {
        method, headers: { "content-type": "application/json" },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
      return { status: res.status, json: await res.json() };
    });
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}

const audit = async (db: Client, track: string) =>
  (await db.query(
    `SELECT action, actor_id, actor_role FROM public.content_approvals
      WHERE entity_type = 'track_intro' AND entity_id = $1 ORDER BY action`, [track])).rows;

const publish = async (db: Client, f: F, track: string, title = "Why this") => {
  await db.query(`SELECT public.save_track_intro($1, $2, 'Body', $3, 'admin')`, [track, title, f.admin]);
  await db.query(`SELECT public.approve_track_intro($1, $2, 'admin')`, [track, f.admin]);
};

test("save → approve → edit: the edit reverts to draft and writes an 'unapprove' audit row", { skip }, async () => {
  await tx(async (db, f) => withRoutes(db, f.admin, async (call) => {
    const path = `${f.active}/intro`;
    assert.deepEqual((await call("GET", path)).json, { intro: null });

    const saved = await call("PUT", path, { title: "Why sleep", body: "Because." });
    assert.equal(saved.status, 200);
    assert.equal(saved.json.intro.status, "draft");
    assert.equal(saved.json.intro.updated_by, f.admin);
    assert.deepEqual(await audit(db, f.active), [], "saving a draft is not an approval event");

    const approved = await call("POST", `${path}/approve`);
    assert.equal(approved.status, 200);
    assert.equal(approved.json.intro.status, "approved");
    assert.equal(approved.json.intro.approved_by, f.admin);
    assert.ok(approved.json.intro.approved_at);

    const edited = await call("PUT", path, { title: "Why sleep matters", body: "Because." });
    assert.equal(edited.status, 200);
    assert.deepEqual(
      [edited.json.intro.title, edited.json.intro.status, edited.json.intro.approved_by, edited.json.intro.approved_at],
      ["Why sleep matters", "draft", null, null]);
    assert.deepEqual(await audit(db, f.active), [
      { action: "approve", actor_id: f.admin, actor_role: "admin" },
      { action: "unapprove", actor_id: f.admin, actor_role: "admin" },
    ]);

    await call("PUT", path, { title: "Again", body: "Because." });
    assert.equal((await audit(db, f.active)).length, 2, "editing a draft adds no audit row");
  }));
});

test("approving a missing intro and approving twice are 409; an unknown track is 404", { skip }, async () => {
  await tx(async (db, f) => withRoutes(db, f.admin, async (call) => {
    const missing = await call("POST", `${f.active}/intro/approve`);
    assert.deepEqual([missing.status, missing.json.error.code], [409, "track_intro_missing"]);

    await call("PUT", `${f.active}/intro`, { title: "T", body: "B" });
    assert.equal((await call("POST", `${f.active}/intro/approve`)).status, 200);
    const twice = await call("POST", `${f.active}/intro/approve`);
    assert.deepEqual([twice.status, twice.json.error.code], [409, "track_intro_already_approved"]);
    assert.equal((await audit(db, f.active)).length, 1, "the refused approve wrote no audit row");

    const ghost = randomUUID();
    assert.equal((await call("GET", `${ghost}/intro`)).status, 404);
    assert.equal((await call("PUT", `${ghost}/intro`, { title: "T", body: "B" })).status, 404);
    assert.equal((await call("POST", `${ghost}/intro/approve`)).status, 404);
  }));
});

test("if the audit insert fails, neither the approval nor the edit happens", { skip }, async () => {
  await tx(async (db, f) => {
    await publish(db, f, f.notMine, "Original");
    await db.query(`SELECT public.save_track_intro($1, 'T', 'B', $2, 'admin')`, [f.active, f.admin]);
    // 126's list: exactly the state between applying 148 and 149. NOT VALID: the row above stays.
    await db.query(`ALTER TABLE public.content_approvals DROP CONSTRAINT content_approvals_entity_type_check`);
    await db.query(`ALTER TABLE public.content_approvals ADD CONSTRAINT content_approvals_entity_type_check
                    CHECK (entity_type <> 'track_intro') NOT VALID`);
    await withRoutes(db, f.admin, async (call) => {
      const r = await call("POST", `${f.active}/intro/approve`);
      assert.deepEqual([r.status, r.json.error.code], [503, "track_intros_not_available"]);
      assert.equal((await call("GET", `${f.active}/intro`)).json.intro.status, "draft");

      assert.equal((await call("PUT", `${f.notMine}/intro`, { title: "Changed", body: "B" })).status, 503);
      const kept = (await call("GET", `${f.notMine}/intro`)).json.intro;
      assert.deepEqual([kept.title, kept.status], ["Original", "approved"]);
    });
  });
});

test("a parent gets approved intros of their own active, unarchived tracks and nothing else", { skip }, async () => {
  await tx(async (db, f) => {
    for (const t of [f.active, f.archived, f.notMine]) await publish(db, f, t);
    await db.query(`UPDATE public.tracks SET archived_at = now() WHERE id = $1`, [f.archived]);

    const ids = await as(db, f.parent, `SELECT * FROM public.my_active_track_ids() AS id`);
    assert.deepEqual(ids.rows.map((r) => r.id), [f.active]);

    const all = await as(db, f.parent, `SELECT * FROM public.my_track_intros()`);
    assert.equal(all.error, null);
    assert.deepEqual(all.rows, [{ track_id: f.active, track_name: "Sleep", title: "Why this", body: "Body", seen: false }]);

    const asked = await as(db, f.parent, `SELECT track_id FROM public.my_track_intros($1)`, [[f.active, f.archived, f.notMine]]);
    assert.deepEqual(asked.rows.map((r) => r.track_id), [f.active], "naming a track does not widen the set");
    assert.equal((await as(db, f.parent, `SELECT * FROM public.my_track_intros($1)`, [[f.notMine]])).rows.length, 0);
    assert.equal((await as(db, f.other, `SELECT * FROM public.my_track_intros()`)).rows.length, 0);

    await db.query(`SELECT public.save_track_intro($1, 'Edited', 'B', $2, 'admin')`, [f.active, f.admin]);
    assert.equal((await as(db, f.parent, `SELECT * FROM public.my_track_intros()`)).rows.length, 0, "a draft is never served");
  });
});

test("marking seen is per parent and idempotent", { skip }, async () => {
  await tx(async (db, f) => {
    await publish(db, f, f.active);
    for (let i = 0; i < 2; i++) {
      assert.equal((await as(db, f.parent, `SELECT public.mark_track_intro_seen($1)`, [f.active])).error, null);
    }
    const { rows } = await db.query(`SELECT user_id, track_id FROM public.user_track_intro_seen`);
    assert.deepEqual(rows, [{ user_id: f.parent, track_id: f.active }]);
    assert.equal((await as(db, f.parent, `SELECT seen FROM public.my_track_intros()`)).rows[0].seen, true);
  });
});

test("no caller is 28000; anon and authenticated are refused what is not theirs", { skip }, async () => {
  await tx(async (db, f) => {
    await publish(db, f, f.active);
    const app = [`SELECT * FROM public.my_active_track_ids()`, `SELECT * FROM public.my_track_intros()`,
      `SELECT public.mark_track_intro_seen('${f.active}')`];
    const cms = [`SELECT public.save_track_intro('${f.active}', 'T', 'B', '${f.admin}', 'admin')`,
      `SELECT public.approve_track_intro('${f.active}', '${f.admin}', 'admin')`];
    for (const sql of app) {
      assert.equal((await as(db, null, sql)).error?.code, "28000", sql);
      assert.equal((await as(db, null, sql, [], "anon")).error?.code, "42501", sql);
    }
    for (const sql of cms) {
      assert.equal((await as(db, f.admin, sql)).error?.code, "42501", `even an admin's own JWT: ${sql}`);
      assert.equal((await as(db, null, sql, [], "anon")).error?.code, "42501", sql);
    }
    const read = `SELECT * FROM public.track_intros`;
    assert.equal((await as(db, f.admin, read)).rows.length, 1);
    assert.equal((await as(db, f.parent, read)).rows.length, 0, "RLS hides the table from a parent");
    assert.equal((await as(db, null, read, [], "anon")).error?.code, "42501");
    assert.equal((await as(db, f.admin, `UPDATE public.track_intros SET title = 'x'`)).error?.code, "42501");
    assert.equal((await as(db, f.parent, `SELECT * FROM public.user_track_intro_seen`)).error?.code, "42501");
  });
});

test("the table refuses bad lengths and half-approved rows, and blocks deleting its track", { skip }, async () => {
  await tx(async (db, f) => {
    const save = (title: string, body: string) =>
      attempt(db, `SELECT public.save_track_intro($1, $2, $3, $4, 'admin')`, [f.active, title, body, f.admin]);
    assert.equal((await save("x".repeat(81), "B")).error?.code, "23514");
    assert.equal((await save("T", "x".repeat(1501))).error?.code, "23514");
    assert.equal((await save("", "B")).error?.code, "23514");
    assert.equal((await save("x".repeat(80), "x".repeat(1500))).error, null);
    for (const set of [`status = 'approved'`, `approved_at = now()`, `approved_by = '${f.admin}'`,
      `status = 'approved', approved_at = now()`]) {
      assert.equal((await attempt(db, `UPDATE public.track_intros SET ${set}`)).error?.code, "23514", set);
    }
    assert.equal((await attempt(db, `SELECT public.approve_track_intro($1, NULL, NULL)`, [f.active])).error?.hint, "track_intro_actor_required");
    assert.equal((await attempt(db, `DELETE FROM public.tracks WHERE id = $1`, [f.active])).error?.code, "23503");
  });
});

test("reset_test_account clears the parent's seen rows at BOTH depths, and nobody else's", { skip }, async () => {
  for (const depth of ["activity", "full"]) {
    await tx(async (db, f) => {
      for (const u of [f.parent, f.other]) await as(db, u, `SELECT public.mark_track_intro_seen($1)`, [f.active]);
      const { rows } = await db.query(`SELECT public.reset_test_account($1, $2, NULL) AS r`, [f.parent, depth]);
      assert.equal(rows[0].r.deleted.user_track_intro_seen, 1, depth);
      const left = await db.query(`SELECT user_id FROM public.user_track_intro_seen`);
      assert.deepEqual(left.rows, [{ user_id: f.other }], depth);
    });
  }
});
