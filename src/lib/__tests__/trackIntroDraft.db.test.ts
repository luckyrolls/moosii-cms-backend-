// The drafting core against the REAL save_track_intro, as service_role, with a fake model.
//
// Needs TRACK_INTRO_TEST_DB_URL → the throwaway local database built by
// docs/drafts/150-track-intro-draft/run.sh. Without it every test SKIPS. Refuses any non-local host.
import { stubServer } from "../../routes/__tests__/_stubEnv";
import { after, test } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { Client } from "pg";
import { draftTrackIntro, type IntroDeps } from "../../jobs/handlers/generateTrackIntro";

after(() => stubServer.close());

const URL_ = process.env.TRACK_INTRO_TEST_DB_URL;
const skip = !URL_ ? "TRACK_INTRO_TEST_DB_URL not set (local track-intro test DB)" : false;

async function tx(fn: (db: Client, track: string, admin: string) => Promise<void>): Promise<void> {
  if (!["localhost", "127.0.0.1", "[::1]"].includes(new URL(URL_!).hostname)) {
    throw new Error("TRACK_INTRO_TEST_DB_URL must point at a local throwaway database");
  }
  const db = new Client({ connectionString: URL_ });
  await db.connect();
  try {
    await db.query("BEGIN");
    const [track, admin] = [randomUUID(), randomUUID()];
    await db.query(`INSERT INTO auth.users (id) VALUES ($1)`, [admin]);
    await db.query(
      `INSERT INTO public."user" (id, role, daily_reminder_time, onboarding_complete) VALUES ($1, 'admin', '09:00', true)`, [admin]);
    await db.query(`INSERT INTO public.tracks (id, track_name, test_group) VALUES ($1, 'Sleep', 'live')`, [track]);
    await db.query(`SET LOCAL ROLE service_role`);
    await fn(db, track, admin);
  } finally {
    await db.query("ROLLBACK").catch(() => undefined);
    await db.end();
  }
}

// updated_at as text: a JavaScript Date would drop the microseconds the stamp compares on.
function deps(db: Client, description = "About sleep."): IntroDeps {
  return {
    loadTrack: async () => ({ track_name: "Sleep", description, lesson_titles: [] }),
    loadIntro: async (id) =>
      (await db.query(`SELECT updated_at::text FROM public.track_intros WHERE track_id = $1`, [id])).rows[0] ?? null,
    loadPrompt: async () => ({ id: "p", instructions: "S", output_schema: {}, model: null, temperature: null, max_tokens: null, blocks: {} }),
    loadAvoid: async () => "",
    generate: async () => ({ text: JSON.stringify({ hold_reason: "", title: "Drafted", body: "By the model." }), model: "m", version: "m", raw: {} }),
    save: async (id, title, body, actor) =>
      (await db.query(`SELECT updated_at::text FROM public.save_track_intro($1, $2, $3, $4, $5)`, [id, title, body, actor.id, actor.role])).rows[0],
    stampJob: async (id, at, job) =>
      (await db.query(`UPDATE public.track_intros SET generated_job_id = $3 WHERE track_id = $1 AND updated_at = $2::timestamptz`, [id, at, job])).rowCount === 1,
    log: async () => undefined,
  };
}

test("replacing an APPROVED intro returns it to draft, with an 'unapprove' row naming the admin", { skip }, async () => {
  await tx(async (db, track, admin) => {
    await db.query(`SELECT public.save_track_intro($1, 'Human', 'Text', $2, 'admin')`, [track, admin]);
    await db.query(`SELECT public.approve_track_intro($1, $2, 'admin')`, [track, admin]);
    const jobId = randomUUID();
    const req = { trackId: track, actor: { id: admin, role: "admin" }, jobId };

    await assert.rejects(draftTrackIntro({ ...req, replace: false }, deps(db)), /intro_exists/);
    const r = await draftTrackIntro({ ...req, replace: true }, deps(db));
    assert.equal(r.status === "drafted" && r.replaced && r.provenance_recorded, true);

    const { rows } = await db.query(
      `SELECT title, status, approved_by, approved_at, generated_job_id, updated_by FROM public.track_intros WHERE track_id = $1`, [track]);
    assert.deepEqual(rows, [{ title: "Drafted", status: "draft", approved_by: null, approved_at: null, generated_job_id: jobId, updated_by: admin }]);
    const audit = await db.query(
      `SELECT action, actor_id, actor_role FROM public.content_approvals WHERE entity_type = 'track_intro' AND entity_id = $1 ORDER BY action`, [track]);
    assert.deepEqual(audit.rows, [
      { action: "approve", actor_id: admin, actor_role: "admin" },
      { action: "unapprove", actor_id: admin, actor_role: "admin" },
    ]);
  });
});

test("a first draft writes no approval row; a HOLD brief leaves no intro at all", { skip }, async () => {
  await tx(async (db, track, admin) => {
    const req = { trackId: track, replace: false, actor: { id: admin, role: "admin" }, jobId: randomUUID() };
    assert.equal((await draftTrackIntro(req, deps(db, "HOLD: not yet."))).status, "skipped_hold");
    assert.equal((await db.query(`SELECT 1 FROM public.track_intros WHERE track_id = $1`, [track])).rowCount, 0);

    assert.equal((await draftTrackIntro(req, deps(db))).status, "drafted");
    assert.equal((await db.query(`SELECT 1 FROM public.track_intros WHERE track_id = $1 AND status = 'draft'`, [track])).rowCount, 1);
    assert.equal((await db.query(`SELECT 1 FROM public.content_approvals WHERE entity_id = $1`, [track])).rowCount, 0);
  });
});
