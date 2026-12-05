// Slice A1: the POST /jobs preconditions — the 409 that stops a content regenerate destroying an
// approved image, and the 400 that retires include_approved.
//
// The DB read is injected, so the refusals are exact rather than "whatever the stub origin does".
// The last two tests drive the REAL router over HTTP, so the wiring (apiError shape, status, and
// "a job with no precondition still gets its 202 attempt") is proven and not just the predicate.
import { stubServer } from "./_stubEnv";
import { test, after } from "node:test";
import assert from "node:assert/strict";
import express from "express";
import type { AddressInfo } from "net";
import { checkJobPrecondition, type PreconditionDeps } from "../../lib/jobPreconditions";
import jobs from "../jobs";

const SEG = "11111111-1111-4111-8111-111111111111";
const C1 = "aaaaaaaa-1111-4111-8111-111111111111";
const C2 = "bbbbbbbb-1111-4111-8111-111111111111";

const deps = (ids: string[]): PreconditionDeps => ({
  approvedImageCardIds: async () => ids,
  trackGroupRefs: async () => new Map(),
  tagTrackRefs: async () => [],
  existingIds: async () => new Set(),
});

// --- the questionnaire same-group refusal (2026-11-30) -----------------------------------
const HOST = "cccccccc-1111-4111-8111-111111111111";
const TARGET = "dddddddd-1111-4111-8111-111111111111";

const groupDeps = (
  host: { test_group: string | null; track_name?: string } | null,
  target: { test_group: string | null; track_name?: string } | null
): PreconditionDeps => ({
  approvedImageCardIds: async () => [],
  trackGroupRefs: async () => {
    const m = new Map();
    if (host) m.set(HOST, { id: HOST, track_name: host.track_name ?? "New Parents", test_group: host.test_group });
    if (target) m.set(TARGET, { id: TARGET, track_name: target.track_name ?? "Adoption", test_group: target.test_group });
    return m;
  },
  tagTrackRefs: async () => [],
  existingIds: async () => new Set(),
});

const qInput = { host_track_id: HOST, target_track_id: TARGET, age_months: 12 };

// ---------------------------------------------------------------- include_approved

test("generate_track_content with include_approved is a 400 and reads no database", async () => {
  let called = false;
  const r = await checkJobPrecondition(
    "generate_track_content",
    { track_id: "t", tone_id: "x", mode: "replace", include_approved: true },
    { approvedImageCardIds: async () => { called = true; return []; } }
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 400);
  assert.equal(r.code, "include_approved_removed");
  assert.equal(called, false, "the 400 must not need a query");
});

test("generate_track_content without include_approved passes", async () => {
  const r = await checkJobPrecondition("generate_track_content", { track_id: "t", tone_id: "x" }, deps([C1]));
  assert.equal(r.ok, true, "the batch's own plan does the skipping; the route only kills the override");
});

test("include_approved: false is not a refusal", async () => {
  const r = await checkJobPrecondition(
    "generate_track_content",
    { track_id: "t", tone_id: "x", include_approved: false },
    deps([])
  );
  assert.equal(r.ok, true);
});

// ---------------------------------------------------------------- the approved-image 409

test("regen whole_segment over an approved image is 409 segment_has_approved_images", async () => {
  const r = await checkJobPrecondition(
    "regen_segment_content",
    { seg_id: SEG, tone_id: "x", scope: "whole_segment" },
    deps([C1, C2])
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 409);
  assert.equal(r.code, "segment_has_approved_images");
  assert.match(r.message, /2 card\(s\)/);
  assert.match(r.message, new RegExp(C1));
});

test("regen whole_segment with no approved image passes", async () => {
  const r = await checkJobPrecondition(
    "regen_segment_content",
    { seg_id: SEG, tone_id: "x", scope: "whole_segment" },
    deps([])
  );
  assert.equal(r.ok, true);
});

test("regen single_card is refused only when THAT card holds the approved image", async () => {
  const blocked = await checkJobPrecondition(
    "regen_segment_content",
    { seg_id: SEG, tone_id: "x", scope: "single_card", card_id: C1 },
    deps([C1, C2])
  );
  assert.equal(blocked.ok, false);
  if (!blocked.ok) assert.equal(blocked.code, "segment_has_approved_images");

  const allowed = await checkJobPrecondition(
    "regen_segment_content",
    { seg_id: SEG, tone_id: "x", scope: "single_card", card_id: "cccccccc-1111-4111-8111-111111111111" },
    deps([C1, C2])
  );
  assert.equal(allowed.ok, true, "a sibling's approved image is not this card's problem");
});

test("regen with no scope is treated as whole_segment (the destructive default)", async () => {
  const r = await checkJobPrecondition("regen_segment_content", { seg_id: SEG, tone_id: "x" }, deps([C1]));
  assert.equal(r.ok, false, "an absent scope must not be the permissive case");
});

test("generate_segment_content is guarded too — it replaces the whole segment and purges first", async () => {
  const r = await checkJobPrecondition("generate_segment_content", { seg_id: SEG, tone_id: "x" }, deps([C1]));
  assert.equal(r.ok, false);
  if (!r.ok) assert.equal(r.code, "segment_has_approved_images");
});

test("generate_segment_content ignores scope/card_id — it is always the whole segment", async () => {
  // A caller cannot narrow this job type's blast radius by passing single_card.
  const r = await checkJobPrecondition(
    "generate_segment_content",
    { seg_id: SEG, tone_id: "x", scope: "single_card", card_id: "zzzzzzzz-1111-4111-8111-111111111111" },
    deps([C1])
  );
  assert.equal(r.ok, false, "generate_segment_content must not honour a narrowing scope");
});

test("a regen with no seg_id is left to the handler's own validation", async () => {
  const r = await checkJobPrecondition("regen_segment_content", { tone_id: "x" }, deps([C1]));
  assert.equal(r.ok, true);
});

test("unrelated job types are never blocked", async () => {
  for (const type of ["generate_sub_segment_image", "generate_track_images", "rebuild_mlp", "review_lesson", "dummy"]) {
    const r = await checkJobPrecondition(type, { seg_id: SEG, include_approved: true }, deps([C1, C2]));
    assert.equal(r.ok, true, `${type} must pass`);
  }
});

// ---------------------------------------------------------------- over real HTTP

const app = express();
app.use(express.json());
app.use("/jobs", jobs);
// Port captured eagerly, exactly as capabilityGates.test.ts does: libuv binds synchronously for
// port 0, and a lazy `address()` read came back null once the suite's `after` had fired.
const server = app.listen(0);
const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
after(() => { server.close(); stubServer.close(); });

test("POST /jobs refuses include_approved with the standard error shape", async () => {
  const res = await fetch(`${base}/jobs`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ type: "generate_track_content", input: { track_id: "t", tone_id: "x", include_approved: true } }),
  });
  assert.equal(res.status, 400);
  const body = (await res.json()) as { error?: { code?: string; message?: string } };
  assert.equal(body.error?.code, "include_approved_removed");
  assert.match(body.error?.message ?? "", /Unapprove the segments/);
});

test("POST /jobs still creates a job that has no precondition (it fails at the stub DB, not at the gate)", async () => {
  const res = await fetch(`${base}/jobs`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ type: "dummy", input: {} }),
  });
  // No database here, so the insert fails and the route 500s. The point is that it got PAST the
  // precondition — a 400/409 would mean the gate had caught something it should not.
  assert.notEqual(res.status, 400);
  assert.notEqual(res.status, 409);
});

test("POST /jobs still requires a type", async () => {
  const res = await fetch(`${base}/jobs`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ input: {} }),
  });
  assert.equal(res.status, 400);
});

// ---------------------------------------------------------------- the same-group rule

test("generate_questionnaire: a cross-group link is 409 cross_group_link, naming both tracks", async () => {
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    qInput,
    groupDeps({ test_group: "mem", track_name: "New Parents" }, { test_group: "live", track_name: "Adoption" })
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 409);
  assert.equal(r.code, "cross_group_link");
  // the message must name BOTH tracks AND both groups — this is what the CMS shows
  assert.match(r.message, /New Parents/);
  assert.match(r.message, /mem/);
  assert.match(r.message, /Adoption/);
  assert.match(r.message, /live/);
});

test("generate_questionnaire: same group passes", async () => {
  const r = await checkJobPrecondition("generate_questionnaire", qInput,
    groupDeps({ test_group: "mem" }, { test_group: "mem" }));
  assert.deepEqual(r, { ok: true });
});

test("generate_questionnaire: legacy to legacy passes; legacy to mem does not", async () => {
  assert.deepEqual(
    await checkJobPrecondition("generate_questionnaire", qInput,
      groupDeps({ test_group: "legacy" }, { test_group: "legacy" })),
    { ok: true }
  );
  const bad = await checkJobPrecondition("generate_questionnaire", qInput,
    groupDeps({ test_group: "legacy" }, { test_group: "mem" }));
  assert.equal(bad.ok, false);
});

test("generate_questionnaire: a missing track is left to the handler, not refused here", async () => {
  // The handler names WHICH track is missing; a precondition that guessed would report the
  // wrong problem.
  assert.deepEqual(
    await checkJobPrecondition("generate_questionnaire", qInput, groupDeps(null, { test_group: "mem" })),
    { ok: true }
  );
  assert.deepEqual(
    await checkJobPrecondition("generate_questionnaire", qInput, groupDeps({ test_group: "mem" }, null)),
    { ok: true }
  );
});

test("generate_questionnaire: missing input ids are the handler's to validate", async () => {
  let read = false;
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    { age_months: 12 },
    {
      approvedImageCardIds: async () => [],
      trackGroupRefs: async () => { read = true; return new Map(); },
      tagTrackRefs: async () => { read = true; return []; },
      existingIds: async () => { read = true; return new Set(); },
    }
  );
  assert.deepEqual(r, { ok: true });
  assert.equal(read, false, "no query should be made without both ids");
});

test("crossGroupLink: an unknown group never counts as a match", async () => {
  const { crossGroupLink } = await import("../../lib/catalogModes");
  // 128 made test_group NOT NULL, so a null here means the row was not loaded. Treating that
  // as "same group" would hide the very error this check exists to surface.
  assert.deepEqual(crossGroupLink({ id: "a", test_group: null }, { id: "b", test_group: null }),
    { host_group: "(unknown)", target_group: "(unknown)" });
  assert.deepEqual(crossGroupLink({ id: "a", test_group: "mem" }, { id: "b", test_group: null }),
    { host_group: "mem", target_group: "(unknown)" });
  assert.equal(crossGroupLink({ id: "a", test_group: "mem" }, { id: "b", test_group: "mem" }), null);
});

// ---------------------------------------------------------------- check-in generation
// A check-in's routing IS its per-answer actions, so every id the model may act on is
// resolved and gated BEFORE the LLM call. These cover each refusal and, importantly, the
// cases that must NOT be refused.

const TGT2 = "eeeeeeee-1111-4111-8111-111111111111";
const TAG1 = "ffffffff-1111-4111-8111-111111111111";
const MS1 = "a1a1a1a1-1111-4111-8111-111111111111";

type FakeTrack = {
  id: string;
  track_name?: string;
  test_group: string | null;
  archived_at?: string | null;
  mode_archived?: boolean | null;
};

/** Deps for the check-in branch: the tracks that exist, the tracks each tag expands to, and
 *  which tag/milestone ids are real. */
const ckDeps = (opts: {
  tracks: FakeTrack[];
  tagTracks?: Array<FakeTrack & { via_tag: string }>;
  realTags?: string[];
  realMilestones?: string[];
  onTagExpand?: () => void;
}): PreconditionDeps => ({
  approvedImageCardIds: async () => [],
  trackGroupRefs: async (ids) => {
    const m = new Map();
    for (const t of opts.tracks) if (ids.includes(t.id)) m.set(t.id, t);
    return m;
  },
  tagTrackRefs: async (tagIds) => {
    opts.onTagExpand?.();
    return (opts.tagTracks ?? []).filter((t) => tagIds.includes(t.via_tag));
  },
  existingIds: async (table, ids) => {
    const real = table === "tags" ? (opts.realTags ?? []) : (opts.realMilestones ?? []);
    return new Set(ids.filter((id) => real.includes(id)));
  },
});

const LIVE_HOST: FakeTrack = { id: HOST, track_name: "New Parents", test_group: "live" };
const ckInput = (over: Record<string, unknown> = {}) => ({
  type: "checkin",
  host_track_id: HOST,
  age_months: 6,
  ...over,
});

test("check-in with all three allow-lists empty is a 400 and reads no database", async () => {
  let read = false;
  const r = await checkJobPrecondition("generate_questionnaire", ckInput(), {
    approvedImageCardIds: async () => [],
    trackGroupRefs: async () => { read = true; return new Map(); },
    tagTrackRefs: async () => { read = true; return []; },
    existingIds: async () => { read = true; return new Set(); },
  });
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 400);
  assert.equal(r.code, "empty_action_targets");
  assert.match(r.message, /at least one of target_track_ids, tag_ids or milestone_id/);
  assert.equal(read, false, "nothing to act on is decidable from the input alone");
});

test("a check-in with one target track in the host's group passes", async () => {
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET] }),
    ckDeps({ tracks: [LIVE_HOST, { id: TARGET, track_name: "Adoption", test_group: "live" }] })
  );
  assert.deepEqual(r, { ok: true });
});

test("a milestone-only check-in passes — no tracks or tags needed", async () => {
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ milestone_id: MS1 }),
    ckDeps({ tracks: [LIVE_HOST], realMilestones: [MS1] })
  );
  assert.deepEqual(r, { ok: true });
});

test("a target track that is not a track is a 400 naming the id", async () => {
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET, TGT2] }),
    ckDeps({ tracks: [LIVE_HOST, { id: TARGET, test_group: "live" }] })
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 400);
  assert.equal(r.code, "unknown_target");
  assert.match(r.message, new RegExp(TGT2));
});

test("a tag or milestone that does not exist is a 400 naming it", async () => {
  const rt = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ tag_ids: [TAG1] }),
    ckDeps({ tracks: [LIVE_HOST], realTags: [] })
  );
  assert.equal(rt.ok, false);
  if (!rt.ok) {
    assert.equal(rt.code, "unknown_target");
    assert.match(rt.message, new RegExp(`tag_ids are not tags: ${TAG1}`));
  }

  const rm = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ milestone_id: MS1 }),
    ckDeps({ tracks: [LIVE_HOST], realMilestones: [] })
  );
  assert.equal(rm.ok, false);
  if (!rm.ok) {
    assert.equal(rm.code, "unknown_target");
    assert.match(rm.message, /records a PERMANENT fact/);
  }
});

test("an archived target is refused, and a MODE-hidden one says how to get it back", async () => {
  const archived = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET] }),
    ckDeps({
      tracks: [LIVE_HOST, { id: TARGET, track_name: "Shelved", test_group: "live", archived_at: "2026-01-01T00:00:00Z", mode_archived: false }],
    })
  );
  assert.equal(archived.ok, false);
  if (!archived.ok) {
    assert.equal(archived.status, 400);
    assert.equal(archived.code, "unusable_track");
    assert.match(archived.message, /Target track "Shelved" is archived/);
  }

  const hidden = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET] }),
    ckDeps({
      tracks: [LIVE_HOST, { id: TARGET, track_name: "Baby Is Crawling", test_group: "live", archived_at: "2026-01-01T00:00:00Z", mode_archived: true }],
    })
  );
  assert.equal(hidden.ok, false);
  if (!hidden.ok) assert.match(hidden.message, /hidden by the current catalog mode — switch to its mode/);
});

test("a Legacy target is refused even when the host is Legacy too", async () => {
  // Unlike the scored path, where legacy->legacy is a legal same-group link: a NEW check-in
  // may never point into Legacy, which is the CMS picker's rule for any new link.
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET] }),
    ckDeps({
      tracks: [
        { id: HOST, track_name: "Old Host", test_group: "legacy" },
        { id: TARGET, track_name: "Old Target", test_group: "legacy" },
      ],
    })
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.code, "unusable_track");
  assert.match(r.message, /Legacy group/);
});

test("a cross-group target is a 409 naming every offender and its group", async () => {
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET, TGT2] }),
    ckDeps({
      tracks: [
        LIVE_HOST,
        { id: TARGET, track_name: "Adoption", test_group: "live" },
        { id: TGT2, track_name: "Baby Is Crawling", test_group: "mem" },
      ],
    })
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 409);
  assert.equal(r.code, "cross_group_link");
  assert.match(r.message, /Host track "New Parents" is live/);
  assert.match(r.message, /"Baby Is Crawling" \(mem\)/);
  assert.doesNotMatch(r.message, /Adoption/, "a target in the right group must not be blamed");
});

test("a cross-group track reached THROUGH A TAG is refused, and the tag is named", async () => {
  // 128's guard expands a tag through track_tag_map, so the precondition must too — otherwise
  // it would pass exactly the link the database then refuses.
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ tag_ids: [TAG1] }),
    ckDeps({
      tracks: [LIVE_HOST],
      realTags: [TAG1],
      tagTracks: [{ id: TGT2, track_name: "Mem Thing", test_group: "mem", via_tag: TAG1 }],
    })
  );
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.equal(r.status, 409);
  assert.match(r.message, new RegExp(`via tag ${TAG1}`));
});

test("a tag that maps to NO track cannot violate anything", async () => {
  let expanded = false;
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ tag_ids: [TAG1] }),
    ckDeps({ tracks: [LIVE_HOST], realTags: [TAG1], tagTracks: [], onTagExpand: () => { expanded = true; } })
  );
  assert.deepEqual(r, { ok: true });
  assert.equal(expanded, true, "the expansion must still be attempted");
});

test("a missing host track is left to the handler, which names it", async () => {
  const r = await checkJobPrecondition(
    "generate_questionnaire",
    ckInput({ target_track_ids: [TARGET] }),
    ckDeps({ tracks: [{ id: TARGET, test_group: "live" }] })
  );
  assert.deepEqual(r, { ok: true });
});

test("type: 'scored' and a missing type both take the scored branch", async () => {
  // The scored branch reads target_track_id (singular) and ignores the check-in keys, so a
  // scored input with no target_track_id falls straight through — proving the dispatch.
  for (const input of [{ ...qInput, type: "scored" }, qInput]) {
    const r = await checkJobPrecondition(
      "generate_questionnaire",
      input,
      groupDeps({ test_group: "mem" }, { test_group: "mem" })
    );
    assert.deepEqual(r, { ok: true });
  }
  // and the same input WITH type:'checkin' is refused for having no allow-lists at all,
  // which only the check-in branch does.
  const ck = await checkJobPrecondition(
    "generate_questionnaire",
    { ...qInput, type: "checkin" },
    groupDeps({ test_group: "mem" }, { test_group: "mem" })
  );
  assert.equal(ck.ok, false);
  if (!ck.ok) assert.equal(ck.code, "empty_action_targets");
});

// --- A1/A2/A4 (2026-12-04; A2 revised 2026-12-05): activity tracks ---------------------
// Refusals that need a DB read, so the deps are injected and the decisions are exact.
const ATRACK = "eeeeeeee-1111-4111-8111-111111111111";
const ASEG = "ffffffff-1111-4111-8111-111111111111";

const activityDeps = (opts: {
  track?: { is_activity_track: boolean; track_name?: string | null } | null;
  segKind?: "lesson" | "activity" | null;
  /** Has this deployment seeded the activity_set prompt row? Default YES — the normal case. */
  activitySetSeeded?: boolean;
  onRead?: (what: string) => void;
}): PreconditionDeps => ({
  approvedImageCardIds: async () => [],
  trackGroupRefs: async () => new Map(),
  tagTrackRefs: async () => [],
  existingIds: async () => new Set(),
  activePipelineJob: async () => null,
  activityTrackRef: async (id) => {
    opts.onRead?.("track");
    if (!opts.track) return null;
    return { id, track_name: opts.track.track_name ?? "Weekly Actions", is_activity_track: opts.track.is_activity_track };
  },
  hasActivePrompt: async (promptType) => {
    opts.onRead?.(`prompt:${promptType}`);
    return opts.activitySetSeeded ?? true;
  },
  segmentLessonKind: async () => {
    opts.onRead?.("segment");
    return opts.segKind ?? null;
  },
});

// A2 REVERSED (2026-12-05). The audit is the CMS's only generate door, so refusing it left an
// activity track with no generation path at all. It now RUNS and reads activity_set. The old
// `activity_track_not_auditable` is gone — this test exists to keep it gone.
test("coverage_audit on an ACTIVITY track now PASSES (it reads activity_set, it is not refused)", async () => {
  const pre = await checkJobPrecondition(
    "coverage_audit",
    { track_id: ATRACK },
    activityDeps({ track: { is_activity_track: true, track_name: "Weekly Actions" } })
  );
  assert.equal(pre.ok, true, "an activity track must no longer be refused by the coverage audit");
});

test("coverage_audit on an activity track IS refused when the domain never seeded activity_set", async () => {
  const pre = await checkJobPrecondition(
    "coverage_audit",
    { track_id: ATRACK },
    activityDeps({
      track: { is_activity_track: true, track_name: "Weekly Actions" },
      activitySetSeeded: false,
    })
  );
  assert.equal(pre.ok, false);
  if (pre.ok) return;
  assert.equal(pre.status, 400);
  assert.equal(pre.code, "activity_set_prompt_missing");
  assert.match(pre.message, /"Weekly Actions"/);
  // The SAME sentence generate_lessons gives, because the fix is the same.
  assert.match(pre.message, /no activity_set prompt for this domain/);
  assert.match(pre.message, /Seed one for this deployment, or clear tracks\.is_activity_track/);
});

test("coverage_audit on a LESSON track passes WITHOUT looking the prompt up at all", async () => {
  for (const track of [{ is_activity_track: false }, null]) {
    const reads: string[] = [];
    const pre = await checkJobPrecondition(
      "coverage_audit",
      { track_id: ATRACK },
      // activity_set deliberately NOT seeded: a lesson track must not care.
      activityDeps({ track, activitySetSeeded: false, onRead: (w) => reads.push(w) })
    );
    assert.equal(pre.ok, true);
    assert.ok(!reads.some((r) => r.startsWith("prompt:")), `prompt looked up for ${JSON.stringify(track)}`);
  }
});

test("coverage_audit with no track_id reads no database (the handler validates input)", async () => {
  let read = false;
  const pre = await checkJobPrecondition("coverage_audit", {}, activityDeps({ onRead: () => { read = true; } }));
  assert.equal(pre.ok, true);
  assert.equal(read, false);
});

test("A4: generate_quiz on an activity segment is a 400, not a job that writes a quiz", async () => {
  const pre = await checkJobPrecondition("generate_quiz", { seg_id: ASEG }, activityDeps({ segKind: "activity" }));
  assert.equal(pre.ok, false);
  if (pre.ok) return;
  assert.equal(pre.status, 400);
  assert.equal(pre.code, "activity_has_no_quiz");
  assert.match(pre.message, /nothing to test/i);
});

test("A4: regen_segment_content is refused only when it ALSO asks for a quiz", async () => {
  const withQuiz = await checkJobPrecondition(
    "regen_segment_content",
    { seg_id: ASEG, generate_quiz: true },
    activityDeps({ segKind: "activity" })
  );
  assert.equal(withQuiz.ok, false);
  if (!withQuiz.ok) {
    assert.equal(withQuiz.code, "activity_has_no_quiz");
    assert.match(withQuiz.message, /without generate_quiz/);
  }

  // Content-only regeneration of an activity is legitimate and must NOT be refused.
  const contentOnly = await checkJobPrecondition(
    "regen_segment_content",
    { seg_id: ASEG },
    activityDeps({ segKind: "activity" })
  );
  assert.equal(contentOnly.ok, true);
});

test("A4: a quiz on an ordinary lesson is untouched", async () => {
  for (const kind of ["lesson", null] as const) {
    const pre = await checkJobPrecondition("generate_quiz", { seg_id: ASEG }, activityDeps({ segKind: kind }));
    assert.equal(pre.ok, true, `kind ${String(kind)} must pass`);
  }
});
