// The track-intro routes over real HTTP against the REAL router, with a fake database: what is
// refused before the database is called, what is sent to it, and how its answers are mapped.
// The functions' own behaviour (draft/approved transitions, audit rows, grants) needs a real
// Postgres and lives in src/lib/__tests__/trackIntros.db.test.ts.
import "./_stubEnv";
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import express from "express";
import { jwtAuthMiddleware } from "../../middleware/jwtAuth";
import { mapTrackIntroError, parseIntroBody } from "../../lib/trackIntros";
import { createTrackIntrosRouter, type TrackIntroDb } from "../trackIntros";

const TRACK = "2076eb8c-4d5b-4b52-86c9-6b22ecc47192";
const ACTOR = "11111111-1111-4111-8111-111111111111";
const INTRO = { track_id: TRACK, title: "T", body: "B", status: "draft" };

type Call = { fn: string; args: Record<string, string | null> };

function fake(over: Partial<TrackIntroDb> = {}): { db: TrackIntroDb; calls: Call[] } {
  const calls: Call[] = [];
  return {
    calls,
    db: {
      trackExists: async () => ({ data: true, error: null }),
      getIntro: async () => ({ data: null, error: null }),
      rpc: async (fn, args) => { calls.push({ fn, args }); return { data: INTRO, error: null }; },
      ...over,
    },
  };
}

const refuse = (error: { code?: string; hint?: string; message?: string }): Partial<TrackIntroDb> => ({
  rpc: async () => ({ data: null, error }),
});

async function call(db: TrackIntroDb, method: string, path: string, body?: unknown, auth = false) {
  const app = express();
  app.use(express.json());
  if (auth) app.use(jwtAuthMiddleware);
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  else app.use((req, _res, next) => { (req as any).user = { id: ACTOR, role: "admin" }; next(); });
  app.use("/tracks", createTrackIntrosRouter(db));
  const server = http.createServer(app);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  const { port } = server.address() as { port: number };
  try {
    const res = await fetch(`http://127.0.0.1:${port}/tracks/${path}`, {
      method,
      headers: { "content-type": "application/json" },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    return { status: res.status, json: (await res.json()) as any };
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}

test("GET returns the intro, null when none is written, and 404 for an unknown track", async () => {
  const has = await call(fake({ getIntro: async () => ({ data: INTRO, error: null }) }).db, "GET", `${TRACK}/intro`);
  assert.deepEqual([has.status, has.json], [200, { intro: INTRO }]);

  const none = await call(fake().db, "GET", `${TRACK}/intro`);
  assert.deepEqual([none.status, none.json], [200, { intro: null }]);

  const missing = await call(fake({ trackExists: async () => ({ data: false, error: null }) }).db, "GET", `${TRACK}/intro`);
  assert.deepEqual([missing.status, missing.json.error.code], [404, "track_not_found"]);

  const malformed = await call(fake().db, "GET", "not-a-uuid/intro");
  assert.equal(malformed.status, 404);
});

test("PUT sends trimmed text and the JWT actor — an actor in the body is ignored", async () => {
  const f = fake();
  const r = await call(f.db, "PUT", `${TRACK}/intro`, {
    title: "  Why sleep  ", body: "Because.\n", actor_id: "someone-else", p_actor_id: "someone-else", status: "approved",
  });
  assert.equal(r.status, 200);
  assert.deepEqual(f.calls, [{
    fn: "save_track_intro",
    args: { p_track_id: TRACK, p_title: "Why sleep", p_body: "Because.", p_actor_id: ACTOR, p_actor_role: "admin" },
  }]);
});

test("PUT refuses bad lengths with 400 and never calls the database", async () => {
  const f = fake();
  for (const body of [
    {}, { title: "T" }, { title: "", body: "B" }, { title: "   ", body: "B" }, { title: 5, body: "B" },
    { title: "x".repeat(81), body: "B" }, { title: "T", body: "" }, { title: "T", body: "x".repeat(1501) },
  ]) {
    const r = await call(f.db, "PUT", `${TRACK}/intro`, body);
    assert.deepEqual([r.status, r.json.error.code], [400, "invalid_intro"], JSON.stringify(body).slice(0, 60));
  }
  assert.equal(f.calls.length, 0);
});

test("the limits are inclusive and count characters as Postgres does", () => {
  assert.equal(parseIntroBody({ title: "x".repeat(80), body: "x".repeat(1500) }).ok, true);
  assert.equal(parseIntroBody({ title: "👶".repeat(80), body: "B" }).ok, true, "80 emoji are 80 characters, not 160");
  assert.equal(parseIntroBody({ title: "👶".repeat(81), body: "B" }).ok, false);
});

test("POST approve sends the JWT actor, whatever the body says", async () => {
  const f = fake();
  const r = await call(f.db, "POST", `${TRACK}/intro/approve`, { p_actor_id: "someone-else", actor_role: "super_admin" });
  assert.equal(r.status, 200);
  assert.deepEqual(f.calls, [{
    fn: "approve_track_intro", args: { p_track_id: TRACK, p_actor_id: ACTOR, p_actor_role: "admin" },
  }]);
});

test("the database's refusals map to 404 / 409 with the HINT as the code", async () => {
  for (const [hint, status] of [
    ["track_not_found", 404], ["track_intro_missing", 409], ["track_intro_already_approved", 409],
  ] as const) {
    const r = await call(fake(refuse({ code: "23514", hint })).db, "POST", `${TRACK}/intro/approve`);
    assert.deepEqual([r.status, r.json.error.code], [status, hint]);
  }
  const put = await call(fake(refuse({ code: "23514", hint: "track_not_found" })).db, "PUT", `${TRACK}/intro`, { title: "T", body: "B" });
  assert.equal(put.status, 404);
});

test("an unapplied migration is 503, and any other database error stays a 500", async () => {
  for (const code of ["PGRST205", "PGRST202", "42P01", "42883"]) assert.equal(mapTrackIntroError({ code })?.status, 503, code);
  const between = { code: "23514", message: 'new row for relation "content_approvals" violates check constraint "content_approvals_entity_type_check"' };
  assert.equal((await call(fake(refuse(between)).db, "POST", `${TRACK}/intro/approve`)).status, 503);
  assert.equal((await call(fake(refuse({ code: "57014", message: "canceled" })).db, "POST", `${TRACK}/intro/approve`)).status, 500);
  assert.equal(mapTrackIntroError({ code: "23514", message: "some other check" }), null);
});

test("behind the admin gate, no token is 401 on all three routes", async () => {
  const f = fake();
  for (const [m, p] of [["GET", "intro"], ["PUT", "intro"], ["POST", "intro/approve"]]) {
    const r = await call(f.db, m, `${TRACK}/${p}`, m === "GET" ? undefined : { title: "T", body: "B" }, true);
    assert.equal(r.status, 401, `${m} ${p}`);
  }
  assert.equal(f.calls.length, 0);
});
