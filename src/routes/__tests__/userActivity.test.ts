// GET /users/:user_id/activity — the admin gate and the ?limit validation over real HTTP against
// the REAL router (api-contract §14a). Not a copy of the gate expression: re-implementing it in a
// test is the drift trap that produced the 118/115 regression.
//
// The router imports src/supabase.ts, which process.exit(1)s on missing env, so ./_stubEnv is
// imported FIRST and points it at a local origin that answers instantly. A non-admin and a bad
// limit are refused BEFORE any query runs, so those statuses are exact. An admin with a good limit
// passes both checks and then fails to reach a real database — so "not 403 and not 400" is the
// assertion that matters there, and it proves the request got through.
//
// The data shaping (events, completions, active days, truncation) is fixture-tested against
// assembleActivity in src/users/__tests__/activity.test.ts.
//
// Run: `npm test`.
import { stubServer } from "./_stubEnv";
import { test, after } from "node:test";
import assert from "node:assert/strict";
import express from "express";
import type { AddressInfo } from "net";
import type { CmsUser } from "../../middleware/jwtAuth";
import users from "../users";

const ID = "55555555-5555-4555-8555-555555555555";

const asUser = (role: string | null): CmsUser => ({
  id: "66666666-6666-4666-8666-666666666666",
  email: null,
  role: role as CmsUser["role"],
  can_review_editorial: false,
  can_approve_clinical: false,
  can_publish: false,
});

const app = express();
app.use(express.json());
app.use((req, _res, next) => {
  // Stands in for jwtAuthMiddleware, which /users is really mounted with (src/index.ts). The
  // header serves the concurrent cases, where a module-level variable would race.
  const hdr = req.headers["x-test-role"];
  (req as unknown as { user?: CmsUser }).user =
    typeof hdr === "string" && hdr !== "none" ? asUser(hdr) : undefined;
  next();
});
app.use("/users", users);

const server = app.listen(0);
const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
after(() => {
  server.close();
  stubServer.close();
});

type Res = { status: number; body: { error?: { code?: string; message?: string } } };

async function get(path: string, role: string): Promise<Res> {
  const r = await fetch(base + path, { headers: { "x-test-role": role } });
  let parsed: Res["body"] = {};
  try {
    parsed = (await r.json()) as Res["body"];
  } catch {
    /* non-JSON body on the pass-through path */
  }
  return { status: r.status, body: parsed };
}

test("a non-admin is refused 403 forbidden — no role, and a plain app user", async () => {
  for (const role of ["none", "user", "viewer"]) {
    const r = await get(`/users/${ID}/activity`, role);
    assert.equal(r.status, 403, `${role} must be 403, got ${r.status}`);
    assert.equal(r.body.error?.code, "forbidden", role);
  }
});

test("both admin roles pass the gate (and then fail to reach a database, which is the proof)", async () => {
  for (const role of ["admin", "super_admin"]) {
    const r = await get(`/users/${ID}/activity`, role);
    assert.notEqual(r.status, 403, `${role} must not be refused by the gate`);
    assert.notEqual(r.status, 400, `${role} with no limit must not be a bad request`);
  }
});

// Checked AFTER the role gate, so a non-admin probing with a malformed limit still learns only
// that they are forbidden.
test("a bad limit is 400 bad_request for an admin, and still 403 for everyone else", async () => {
  for (const bad of ["0", "501", "-5", "abc", "12.5", ""]) {
    const r = await get(`/users/${ID}/activity?limit=${bad}`, "admin");
    assert.equal(r.status, 400, `limit=${bad} must be 400, got ${r.status}`);
    assert.equal(r.body.error?.code, "bad_request");
    assert.equal(r.body.error?.message, "limit must be an integer between 1 and 500");

    const refused = await get(`/users/${ID}/activity?limit=${bad}`, "user");
    assert.equal(refused.status, 403, `limit=${bad} as a non-admin must still be 403`);
  }
});

test("a limit at either end of the range passes validation", async () => {
  for (const ok of ["1", "100", "500"]) {
    const r = await get(`/users/${ID}/activity?limit=${ok}`, "admin");
    assert.notEqual(r.status, 400, `limit=${ok} must be accepted, got ${r.status}`);
    assert.notEqual(r.status, 403);
  }
});

// /users/test-accounts is declared before any /:user_id route, so the list is never read as a
// user id — and nothing about the new route changes that.
test("the test-accounts list is still its own route, not a user id", async () => {
  const r = await get("/users/test-accounts", "admin");
  assert.equal(r.status, 403, "that list is super_admin only");
  assert.equal(r.body.error?.code, "test_account_not_permitted", "reached the list route, not /:user_id/activity");
});
