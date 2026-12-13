// AI track-intro drafts: the single core and the fill-missing batch, with fakes. No database, no model.
// The real save_track_intro behaviour is covered in src/lib/__tests__/trackIntroDraft.db.test.ts.
import { stubServer } from "../../../routes/__tests__/_stubEnv";
import { after, test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { readFileSync } from "node:fs";
import express from "express";
import { draftTrackIntro, type IntroDeps } from "../generateTrackIntro";
import { runTrackIntros, type BatchDeps, type IntrosBatchResult } from "../generateTrackIntros";
import { briefHoldReason, draftUserPrompt, parseDraftReply, readActor, stampActor } from "../../../lib/trackIntroDraft";
import type { AiLogInput } from "../../../lib/aiLog";

after(() => stubServer.close());

const TRACK = "2076eb8c-4d5b-4b52-86c9-6b22ecc47192";
const ACTOR = { id: "11111111-1111-4111-8111-111111111111", role: "admin" };
const reply = (o: unknown) => JSON.stringify({ hold_reason: "", ...(o as object) });
const GOOD = reply({ title: "Sleep in the early weeks", body: "For the long nights." });

type Opts = { description?: string | null; intro?: { updated_at: string } | null; replies?: string[]; during?: { updated_at: string } };

function fakes(o: Opts = {}) {
  let intro = o.intro ?? null;
  const replies = [...(o.replies ?? [GOOD])];
  const seen = { prompts: [] as string[], saves: [] as unknown[][], stamps: [] as unknown[][], logs: [] as AiLogInput[] };
  const deps: IntroDeps = {
    loadTrack: async () => ({ track_name: "Sleep", description: o.description ?? "About sleep.", lesson_titles: ["Naps"] }),
    loadIntro: async () => intro,
    loadPrompt: async () => ({ id: "p1", instructions: "SYS", output_schema: {}, model: "gpt-4o", temperature: 0.7, max_tokens: 1200, blocks: {} }),
    loadAvoid: async () => "",
    generate: async (_m, a) => {
      seen.prompts.push(a.userPrompt);
      if (o.during) intro = o.during; // someone saves while the model is writing
      return { text: replies.shift()!, model: "gpt-4o-x", version: "x", raw: { ok: 1 }, finishReason: "stop" };
    },
    save: async (...a) => { seen.saves.push(a); return { updated_at: "t2" }; },
    stampJob: async (...a) => { seen.stamps.push(a); return true; },
    log: async (e) => { seen.logs.push(e); },
  };
  return { deps, seen };
}
const run = (deps: IntroDeps, replace = false) => draftTrackIntro({ trackId: TRACK, replace, actor: ACTOR, jobId: "job-1" }, deps);

test("a draft is saved for the admin who asked, stamped with the job, and logged under the job id", async () => {
  const { deps, seen } = fakes();
  const r = await run(deps);
  assert.deepEqual(r, { status: "drafted", track_id: TRACK, title: "Sleep in the early weeks", replaced: false, attempts: 1, model: "gpt-4o-x", provenance_recorded: true });
  assert.deepEqual(seen.saves, [[TRACK, "Sleep in the early weeks", "For the long nights.", ACTOR]]);
  assert.deepEqual(seen.stamps, [[TRACK, "t2", "job-1"]]);
  assert.equal(seen.logs.length, 1);
  assert.deepEqual([seen.logs[0].correlationId, seen.logs[0].relatedEntityId, seen.logs[0].operation], ["job-1", TRACK, "track_intro_generate"]);
});

test("an existing intro without replace fails with intro_exists and makes no AI call", async () => {
  const { deps, seen } = fakes({ intro: { updated_at: "t1" } });
  await assert.rejects(run(deps), /^Error: intro_exists:/);
  assert.deepEqual([seen.prompts.length, seen.logs.length, seen.saves.length], [0, 0, 0]);
});

test("replace overwrites through save_track_intro", async () => {
  const { deps, seen } = fakes({ intro: { updated_at: "t1" } });
  const r = await run(deps, true);
  assert.equal(r.status === "drafted" && r.replaced, true);
  assert.equal(seen.saves.length, 1);
});

test("text a person saves while the model is writing is never overwritten", async () => {
  const fresh = fakes({ during: { updated_at: "t9" } });
  await assert.rejects(run(fresh.deps), /^Error: intro_exists:/);
  const replacing = fakes({ intro: { updated_at: "t1" }, during: { updated_at: "t9" } });
  await assert.rejects(run(replacing.deps, true), /^Error: intro_changed:/);
  assert.equal(fresh.seen.saves.length + replacing.seen.saves.length, 0);
});

test("a HOLD brief is skipped with its reason: no AI call, no write", async () => {
  const brief = "HOLD: do not generate content for this track until distress handling is clinically signed off.";
  const { deps, seen } = fakes({ description: brief });
  assert.deepEqual(await run(deps), { status: "skipped_hold", track_id: TRACK, reason: brief });
  assert.deepEqual([seen.prompts.length, seen.saves.length], [0, 0]);
});

test("a hold worded another way, reported by the model, also writes nothing", async () => {
  const { deps, seen } = fakes({ replies: [JSON.stringify({ hold_reason: "The brief says to wait.", title: "T", body: "B" })] });
  assert.deepEqual(await run(deps), { status: "skipped_hold", track_id: TRACK, reason: "The brief says to wait." });
  assert.deepEqual([seen.logs.length, seen.saves.length], [1, 0]);
});

test("briefHoldReason: the marker holds; limits and ordinary sentences do not", () => {
  for (const held of ["HOLD: wait", "Text. HOLD until review", "Do not generate content for this track yet."]) assert.ok(briefHoldReason(held), held);
  for (const open of [null, "", "Hold your baby close.", "Never predict results.", "Household bills", "Do not describe what the app does."]) {
    assert.equal(briefHoldReason(open), null, String(open));
  }
});

test("a too-long title is retried once with the reason, and the second reply is used", async () => {
  const { deps, seen } = fakes({ replies: [reply({ title: "x".repeat(81), body: "B" }), GOOD] });
  const r = await run(deps);
  assert.equal(r.status === "drafted" && r.attempts, 2);
  assert.match(seen.prompts[1], /rejected: title must be 1-80 characters \(got 81\)/);
  assert.equal(seen.logs.length, 2, "one log row per AI call");
});

test("two unusable replies fail the job with the reason, after exactly two calls", async () => {
  const long = reply({ title: "T", body: "x".repeat(1501) });
  const { deps, seen } = fakes({ replies: [long, long, GOOD] });
  await assert.rejects(run(deps), /invalid_draft: .*body must be 1-1500 characters \(got 1501\)/);
  assert.deepEqual([seen.prompts.length, seen.saves.length], [2, 0]);
});

test("parseDraftReply refuses non-JSON, a truncated reply and missing fields; the prompt caps titles at 25", () => {
  assert.throws(() => parseDraftReply("nope"), /not valid JSON/);
  assert.throws(() => parseDraftReply(GOOD, "length"), /finish_reason="length"/);
  assert.throws(() => parseDraftReply("null"), /title is required/);
  const titles = Array.from({ length: 30 }, (_, i) => `L${i}`);
  assert.equal(JSON.parse(draftUserPrompt({ track_name: "T", description: null, lesson_titles: titles }, "", null)).lesson_titles.length, 25);
});

test("the actor comes from the token: a client-supplied one is discarded, and no user is refused", async () => {
  assert.deepEqual(stampActor({ track_id: TRACK, requested_by: { id: "someone-else" } }, ACTOR), { track_id: TRACK, requested_by: ACTOR });
  assert.equal(stampActor({}, undefined), null);
  assert.throws(() => readActor({}), /track_intro_actor_required/);

  const { default: jobsRouter } = await import("../../../routes/jobs");
  const app = express().use(express.json()).use("/jobs", jobsRouter); // no req.user: the shared-secret caller
  const server = http.createServer(app);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  try {
    const { port } = server.address() as { port: number };
    for (const type of ["generate_track_intro", "generate_track_intros"]) {
      const res = await fetch(`http://127.0.0.1:${port}/jobs`, {
        method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ type, input: { track_id: TRACK, requested_by: ACTOR } }),
      });
      assert.equal(res.status, 403);
      assert.equal(((await res.json()) as any).error.code, "track_intro_actor_required");
    }
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
});

function batch(over: Partial<BatchDeps>) {
  const ran: string[] = [];
  const progress: IntrosBatchResult[] = [];
  const deps: BatchDeps = {
    listTracks: async () => ["a", "b", "c", "d"],
    listIntroTrackIds: async () => ["b"],
    runUnit: async (id) => {
      ran.push(id);
      if (id === "c") return { status: "skipped_hold", track_id: id, reason: "HOLD" };
      if (id === "d") throw new Error("boom");
      return { status: "drafted", track_id: id, title: "T", replaced: false, attempts: 1, model: "m", provenance_recorded: true };
    },
    writeProgress: async (_id, r) => { progress.push(structuredClone(r)); },
    stopCheck: async () => false,
    ...over,
  };
  return { deps, ran, progress };
}

test("the batch skips tracks that have an intro, records a failure and a hold, and carries on", async () => {
  const { deps, ran, progress } = batch({});
  const r = await runTrackIntros("job-2", ACTOR, deps);
  assert.deepEqual(ran.sort(), ["a", "c", "d"]);
  assert.deepEqual(r, {
    status: "completed_with_errors", total: 3, done: 1, failed: 1, skipped_hold: 1, current_unit: null,
    errors: [{ unit: "intro:d", message: "boom" }], held: [{ unit: "intro:c", reason: "HOLD" }],
  });
  assert.equal(progress[0].status, "running");
  assert.deepEqual(progress.at(-1), r);
});

test("the batch ends 'succeeded' with nothing to do, and 'stopped' when asked to stop", async () => {
  const none = batch({ listIntroTrackIds: async () => ["a", "b", "c", "d"] });
  assert.deepEqual([(await runTrackIntros("j", ACTOR, none.deps)).status, none.ran.length], ["succeeded", 0]);
  const halted = batch({ stopCheck: async () => true });
  const r = await runTrackIntros("j", ACTOR, halted.deps);
  assert.deepEqual([r.status, r.stopped_remaining, halted.ran.length], ["stopped", 3, 0]);
});

test("150 and onward/012 carry the same prompt and the same rules, word for word", () => {
  const texts = (f: string) =>
    [...readFileSync(f, "utf8").replace(/\r\n/g, "\n").matchAll(/\$txt\$([\s\S]*?)\$txt\$/g)].map((m) => m[1]);
  const shared = texts("migrations/150_track_intro_draft_prompt.sql"); // moosii voice, financial voice, system, rules
  const onward = texts("migrations/onward/012_track_intro_draft_prompt.sql"); // system, onward voice, rules
  assert.deepEqual([shared.length, onward.length], [4, 3]);
  assert.equal(onward[0], shared[2]);
  assert.equal(onward[2], shared[3]);
});
