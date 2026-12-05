import { Router, Request, Response } from "express";
import { supabase } from "../supabase";
import { createAndStartJob, enqueueRebuildAllIfIdle } from "../jobs/runner";
import { describeRebuild } from "../jobs/rebuildTrigger";
import { apiError } from "../lib/errors";
import { lessonKindForTrack } from "../lib/activityTracks";
import {
  createLessonStubs,
  resolveTopicId,
  topicIndex,
  topicMissMessage,
  type LessonStubRow,
  type TopicRef,
} from "../lib/lessonStubs";
import { logApproval } from "../lib/approvalLog";
import { purgeImagesForSubSegments } from "../storage/purgeImages";
import { planLessonDelete } from "../lib/contentTeardown";
import { hasCapability, hasAnyCapability } from "../middleware/jwtAuth";
import { setCardsReviewState } from "../lib/cardReview";
import { listLessonSourceDocuments } from "../lib/sourceDocuments";
import {
  mapPublishError,
  interpretPublishResult,
  resolvePublishActor,
} from "../lib/lessonPublish";

const router = Router();
const BUCKET = "lessons";

// approve_segment_bundle / unapprove_segment_bundle are new in migration 029 and not
// yet in database.types — scoped bridge for those two rpc calls; drop after types regen.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// POST /lessons/generate
// Creates a generate_lessons job: queries existing lessons, calls OpenAI,
// inserts new lessons + one segment per lesson.
router.post("/generate", async (req: Request, res: Response): Promise<void> => {
  const { prompt, track_id, topic_id, count } = req.body as {
    prompt?: string;
    track_id?: string;
    topic_id?: string;
    count?: number;
  };

  if (!prompt) {
    apiError(res, 400, "missing_field", "prompt is required");
    return;
  }
  if (!track_id) {
    apiError(res, 400, "missing_field", "track_id is required");
    return;
  }

  try {
    const jobId = await createAndStartJob("generate_lessons", {
      prompt,
      track_id,
      ...(topic_id && { topic_id }),
      ...(count !== undefined && { count }),
      ...(req.user?.id && { created_by: req.user.id }),
    });
    res.status(202).json({ job_id: jobId });
  } catch (err) {
    console.error("Failed to create generate_lessons job:", err);
    apiError(res, 500, "job_create_failed", "Failed to create lesson generation job");
  }
});

// POST /lessons/:id/approve — BULK CLINICAL approve a lesson: content + images + quiz cross
// the app's gate together. Under migration 056 this is the CLINICAL sign-off — cards move
// editorial_reviewed → clinically_approved (so a lesson must be editorial-approved first),
// and seg_status is DERIVED by recompute (no direct write). Requires CLINICAL capability:
// Mark (super_admin, no clinical capability) is structurally 403 here and can never sign
// health content. Fans out to the lesson's segment(s) via approve_segment_bundle; content +
// quiz are all-or-nothing per segment. Refuses a segment with no content.
router.post("/:id/approve", async (req: Request, res: Response): Promise<void> => {
  const lessonId = req.params.id;
  if (!hasCapability(req.user, "clinical")) { apiError(res, 403, "forbidden", "Requires clinical capability"); return; }
  // Actor is the verified JWT user ONLY — the client-supplied approver field is retired.
  const approvedBy = req.user?.id ?? null;

  const { data: segs, error: segErr } = await supabase
    .from("segments").select("id").eq("lesson_id", lessonId);
  if (segErr) { apiError(res, 500, "db_error", segErr.message); return; }
  if (!segs || segs.length === 0) { apiError(res, 404, "no_segments", "lesson has no segments to approve"); return; }

  // EDITORIAL GATE (bulk clinical): refuse if ANY card across the lesson is still 'draft'
  // (awaiting editorial review). Approve NOTHING — not quiz, not images, not cards. This runs
  // BEFORE any approve_segment_bundle, so a refused lesson is entirely untouched. Post the 056
  // backfill (all cards → draft) this catches the first-approve-approves-nothing trap: the
  // clinical caller must editorial-approve the lesson first.
  const segIds = segs.map((s) => s.id);
  const { count: draftCount, error: draftErr } = await (supabase as unknown as { from: (t: string) => any })
    .from("sub_segments").select("id", { count: "exact", head: true }).in("seg_id", segIds).eq("review_state", "draft");
  if (draftErr) { apiError(res, 500, "db_error", draftErr.message); return; }
  if ((draftCount ?? 0) > 0) {
    apiError(res, 409, "editorial_review_required",
      `${draftCount} card(s) across this lesson await editorial review — clinical approval refused; nothing was ` +
      `approved (not quiz, not images, not cards). Editorial-approve the lesson first.`);
    return;
  }

  const results: unknown[] = [];
  for (const seg of segs) {
    const { data: subs } = await supabase.from("sub_segments").select("id").eq("seg_id", seg.id);
    if (!subs || subs.length === 0) {
      apiError(res, 409, "no_content", `segment ${seg.id} has no content cards to approve — generate content first`);
      return;
    }
    // Latest candidate image per card (a card may have several; approve the newest).
    const { data: cands } = await supabase
      .from("content_images")
      .select("id, sub_segment_id, storage_path, created_at")
      .in("sub_segment_id", subs.map((s) => s.id))
      .eq("status", "candidate")
      .neq("storage_path", "pending")
      .order("created_at", { ascending: false });
    const latestBySub = new Map<string, { id: string; storage_path: string }>();
    for (const c of cands ?? []) {
      if (c.sub_segment_id && !latestBySub.has(c.sub_segment_id)) {
        latestBySub.set(c.sub_segment_id, { id: c.id, storage_path: c.storage_path as string });
      }
    }
    const images = [...latestBySub.entries()].map(([subId, c]) => ({
      id: c.id,
      sub_segment_id: subId,   // for the pre-check error only; the bundle fn ignores it
      public_url: supabase.storage.from(BUCKET).getPublicUrl(c.storage_path).data.publicUrl,
      storage_path: c.storage_path,
    }));

    // PRE-CHECK: sub_segments.image FKs to image_assets.url (populated out-of-backend by
    // the storage-upload flow). A candidate whose url isn't there would fail the atomic
    // bundle with a raw FK error and block the WHOLE segment (content + quiz too). Catch
    // it here and return an actionable 409 naming the card(s); approve NOTHING — do not
    // silently approve a card missing the image it was meant to have. Fix = regenerate.
    if (images.length > 0) {
      const { data: assets } = await supabase
        .from("image_assets").select("url").in("url", images.map((i) => i.public_url));
      const present = new Set((assets ?? []).map((a) => a.url));
      const missing = images.filter((i) => !present.has(i.public_url));
      if (missing.length > 0) {
        apiError(res, 409, "image_not_linkable",
          `Cannot approve: ${missing.length} generated image(s) are not linkable (no image_assets row) ` +
          `for card(s) ${missing.map((m) => m.sub_segment_id).join(", ")}. Regenerate those images and try again.`);
        return;
      }
    }

    const { data: r, error } = await db.rpc("approve_segment_bundle", {
      p_seg_id: seg.id, p_approved_by: approvedBy, p_images: images,
    });
    if (error) { apiError(res, 500, "approve_failed", error.message); return; }
    await logApproval("segment", seg.id, "clinical_approve", req);
    results.push(r);
  }
  res.json({ ok: true, lesson_id: lessonId, segments: results });
});

// POST /lessons/:id/editorial-approve — BULK EDITORIAL approve a lesson. Requires EDITORIAL
// capability. Moves every card draft → editorial_reviewed across the lesson's segments and
// recomputes each; content stays 'pending' until a subsequent clinical approve. The first of
// the two-stage bulk flow (editorial then clinical) — two actions for a whole lesson, not
// 17 cards × 2 stages.
router.post("/:id/editorial-approve", async (req: Request, res: Response): Promise<void> => {
  const lessonId = req.params.id;
  if (!hasCapability(req.user, "editorial")) { apiError(res, 403, "forbidden", "Requires editorial capability"); return; }
  const { data: segs, error: segErr } = await supabase.from("segments").select("id").eq("lesson_id", lessonId);
  if (segErr) { apiError(res, 500, "db_error", segErr.message); return; }
  if (!segs || segs.length === 0) { apiError(res, 404, "no_segments", "lesson has no segments"); return; }
  const results: unknown[] = [];
  for (const seg of segs) {
    try {
      const r = await setCardsReviewState(seg.id, null, "editorial_reviewed", "draft", null);
      await logApproval("segment", seg.id, "editorial_approve", req);
      results.push(r);
    } catch (e) { apiError(res, 500, "transition_failed", e instanceof Error ? e.message : String(e)); return; }
  }
  res.json({ ok: true, lesson_id: lessonId, segments: results });
});

// POST /lessons/:id/unapprove — full revert of the bulk approve: content, quiz, and
// images all flip back (seg_status→'pending', answer_status→'pending', approved images→
// 'candidate', sub_segments.image cleared). Nothing is regenerated; fully reversible.
router.post("/:id/unapprove", async (req: Request, res: Response): Promise<void> => {
  // Undoing a sign-off needs EITHER capability: whoever can grant one half can take it back.
  if (!hasAnyCapability(req.user, ["editorial", "clinical"])) {
    apiError(res, 403, "forbidden", "Requires editorial or clinical capability"); return;
  }
  const lessonId = req.params.id;
  const { data: segs, error: segErr } = await supabase
    .from("segments").select("id").eq("lesson_id", lessonId);
  if (segErr) { apiError(res, 500, "db_error", segErr.message); return; }
  if (!segs || segs.length === 0) { apiError(res, 404, "no_segments", "lesson has no segments"); return; }

  const results: unknown[] = [];
  for (const seg of segs) {
    const { data: r, error } = await db.rpc("unapprove_segment_bundle", { p_seg_id: seg.id });
    if (error) { apiError(res, 500, "unapprove_failed", error.message); return; }
    await logApproval("segment", seg.id, "unapprove", req);
    results.push(r);
  }
  res.json({ ok: true, lesson_id: lessonId, segments: results });
});

// POST /lessons/:id/publish — flip lessons.is_published=true server-side. Replaces the
// CMS's old Supabase-direct toggle so the publish is ATTRIBUTED (logApproval) and the
// rebuild is hooked. Writes published_by=req.user.id (wiring the previously-unwired
// column), logs the approval, and enqueues a coalesced rebuild. "Publishing ≠ content
// approval" — this only flips the app-facing published flag.
// ATOMIC (migration 068): the is_published flip and its content_approvals row are ONE
// transaction inside set_lesson_published, so a lesson can never be published or
// unpublished without its audit row. Previously these were two PostgREST calls — two
// transactions — and logApproval swallowed its own failures, so a missing audit row still
// returned 200. A 200 from here now PROVES the row exists.
async function setLessonPublished(req: Request, res: Response, published: boolean): Promise<void> {
  const id = req.params.id;
  const action = published ? "publish" : "unpublish";

  // CAPABILITY (126). The DATABASE is the authority — set_lesson_published checks can_publish
  // against p_actor_id and refuses there too. This check exists only so the common case is a
  // clean 403 with a plain message instead of a round trip that comes back as a mapped
  // database refusal. Publish needs `publish`; unpublish needs `publish` OR `clinical`, so a
  // clinical reviewer can always pull something back without being able to ship it.
  if (published) {
    if (!hasCapability(req.user, "publish")) {
      apiError(res, 403, "publish_not_permitted", "You do not have permission to publish lessons."); return;
    }
  } else if (!hasAnyCapability(req.user, ["publish", "clinical"])) {
    apiError(res, 403, "unpublish_not_permitted", "You do not have permission to unpublish lessons."); return;
  }

  // Actor from the verified JWT only (invariant 9). The RPC refuses a null actor too; this
  // just turns it into a clean 403 rather than a database exception.
  const actor = resolvePublishActor(req.user);
  if (!actor) { apiError(res, 403, "forbidden", "an authenticated actor is required to change publish state"); return; }

  const { data, error } = await db.rpc("set_lesson_published", {
    p_lesson_id: id,
    p_published: published,
    p_actor_id: actor.id,
    p_actor_role: actor.role,
  });

  if (error) {
    // 126's refusals carry a stable HINT: capability → 403, state → 409, and the HINT is the
    // error code so the CMS switches on a string rather than prose.
    const refusal = mapPublishError(error);
    if (refusal) {
      console.warn(`[lesson-${action}] refused for ${id}: ${refusal.code}`);
      apiError(res, refusal.status, refusal.code, refusal.message);
      return;
    }
    // Anything else is a real error, including the atomic failure case: if the audit insert
    // fails, the flip rolls back with it and we report the failure rather than a silent
    // partial success. (The pre-068 fallback that used to live here is gone — 068 is applied
    // on both projects, so the RPC is the ONLY publish path and a missing function is a
    // genuine fault, not a version skew to tolerate.)
    console.error(`[lesson-${action}] set_lesson_published failed for ${id}: ${error.message}`);
    apiError(res, 500, "db_error", error.message);
    return;
  }

  const result = interpretPublishResult(data);
  if (!result.found) { apiError(res, 404, "not_found", "lesson not found"); return; }

  // Awaited, not fire-and-forget: the caller needs to know whether its own rebuild was queued or
  // folded into one already waiting. This waits for the job INSERT only — the rebuild itself runs
  // in-process after the response (createAndStartJob -> startJob), and the helper never throws.
  const rebuild = await enqueueRebuildAllIfIdle({ reason: `lesson_${action}`, correlationId: id });
  res.json({ ok: true, lesson_id: id, is_published: result.isPublished, ...describeRebuild(rebuild) });
}

router.post("/:id/publish", async (req: Request, res: Response): Promise<void> => {
  await setLessonPublished(req, res, true);
});

// POST /lessons/:id/unpublish — flip is_published=false, clear published_by, log, rebuild.
router.post("/:id/unpublish", async (req: Request, res: Response): Promise<void> => {
  await setLessonPublished(req, res, false);
});

// POST /lessons/coverage-accept — accept selected track-coverage-audit proposals as lesson
// STUBS. Sync (just an insert, no LLM). Per-proposal: the CMS sends only the picked
// proposals (they're ephemeral — held in the audit job's result). Resolves each topic
// name -> id and FAILS LOUD on any miss (identical to generate_lessons), then inserts via
// the SAME atomic create_lessons_with_segments RPC — so accepted stubs are byte-identical
// to ideation-created stubs (unpublished, un-approved, one segment each). The RPC PERSISTS
// band_rationale + safety_sensitive (added in migration 011) and curator_note (044); this
// handler forwards all three from each proposal so an accepted safety-sensitive lesson lands
// flagged (the old "RPC drops them" note was pre-011 folklore). coverage_rationale/fills_gap
// stay display-only (never sent). NOTE: the CMS acceptPayload currently sends only the 6-field
// subset — until it forwards safety_sensitive/band_rationale too, accepts THROUGH the CMS still
// default those; direct callers (import) that send the full proposal get them persisted.
router.post("/coverage-accept", async (req: Request, res: Response): Promise<void> => {
  const { track_id, proposals } = req.body as {
    track_id?: string;
    proposals?: Array<{
      lesson_name: string; description: string;
      min_child_age: number; max_child_age: number; topic: string; priority: number;
      // Persisted columns the model emits on each proposal (create_lessons_with_segments
      // has carried these since 011). Optional so a caller still sending the old 6-field
      // subset keeps working: absent safety_sensitive coalesces false, absent band_rationale
      // inserts NULL. curator_note is human-supplied provenance (011/044) — absent = NULL.
      // internal_name is the curator catalog handle (047) — absent → the RPC coalesces it to
      // lesson_name, so the column is never left NULL.
      safety_sensitive?: boolean; band_rationale?: string; curator_note?: string;
      internal_name?: string;
    }>;
  };
  if (!track_id) { apiError(res, 400, "missing_field", "track_id is required"); return; }
  if (!Array.isArray(proposals) || proposals.length === 0) {
    apiError(res, 400, "missing_field", "proposals (non-empty array) is required"); return;
  }

  // Topic allow-set for name -> id resolution. SHARED with generate_lessons and
  // /tracks/import since 2026-12-01 (src/lib/lessonStubs.ts) — this route used to carry its
  // own copy of the normaliser and its own phrasing of the same refusal.
  const { data: topics, error: topicsErr } = await supabase.from("topics").select("id, name");
  if (topicsErr || !topics) { apiError(res, 500, "db_error", topicsErr?.message ?? "failed to load topics"); return; }
  const index = topicIndex(topics as TopicRef[]);

  // A1: the one-row track lookup this route did not have. The TRACK decides lessons.kind, so an
  // accept onto an activity track must stamp 'activity' — otherwise one track would hold both
  // kinds, which is exactly what the decision forbids. 142 bridge: read through the untyped `db`
  // alias until gen:types knows tracks.is_activity_track.
  const { data: track, error: trackErr } = await db
    .from("tracks").select("id, is_activity_track").eq("id", track_id).maybeSingle();
  if (trackErr) { apiError(res, 500, "db_error", trackErr.message); return; }
  if (!track) { apiError(res, 404, "track_not_found", `Track ${track_id} does not exist.`); return; }
  const lessonKind = lessonKindForTrack(
    (track as { is_activity_track?: boolean | null }).is_activity_track
  );

  const unresolved: string[] = [];
  const rows = proposals.map((p) => {
    const topic_id = resolveTopicId(p.topic, index);
    if (!topic_id) unresolved.push(`"${p.lesson_name}" → topic "${p.topic}"`);
    return {
      lesson_name: p.lesson_name,
      description: p.description,
      min_child_age: p.min_child_age,
      max_child_age: p.max_child_age,
      priority: p.priority,
      track_id,
      topic_id,
      // Forward the model's flags so an accepted proposal lands byte-identical to
      // ideation. safety_sensitive is passed as-is (including false); undefined →
      // dropped → RPC coalesces false. band_rationale undefined → dropped → NULL.
      safety_sensitive: p.safety_sensitive,
      band_rationale: p.band_rationale,
      kind: lessonKind,
      ...(p.curator_note ? { curator_note: p.curator_note } : {}),
      ...(p.internal_name ? { internal_name: p.internal_name } : {}),
      ...(req.user?.id && { created_by: req.user.id }),
    };
  });
  if (unresolved.length > 0) {
    apiError(res, 422, "unresolved_topic", topicMissMessage(unresolved, topics as TopicRef[]));
    return;
  }

  // Same atomic tail as ideation — lessons (with the model's flags) + one segment each.
  // createLessonStubs is that tail, shared (src/lib/lessonStubs.ts).
  let summary;
  try {
    summary = await createLessonStubs(db, rows as LessonStubRow[]);
  } catch (e) {
    apiError(res, 500, "insert_failed", e instanceof Error ? e.message : String(e));
    return;
  }
  // Migration 062: the RPC is idempotent per (track_id, lesson_name). A proposal whose name
  // is already live in this track comes back as the EXISTING row (created=false) instead of
  // being inserted twice, so `lessons_created` now means what its name says and
  // `lessons_existing` reports the rest. `lessons` still carries every row, so accepting the
  // same proposal twice is safe and the CMS always gets an id back.
  res.json({
    ok: true,
    track_id,
    lessons_created: summary.created,
    lessons_existing: summary.existing,
    lessons: summary.rows,
  });
});

// DELETE /lessons/:id — full teardown. The content tree is CASCADE all the way down
// (segments → sub_segments → quiz_*, content_images, content_findings, lesson_tags,
// progress/starred/completed rows), so the DB work is ONE delete. The real work is the
// IMAGE PURGE, which must run BEFORE the row delete: a raw row delete does NOT fire the
// storage.objects triggers, so it would silently orphan the storage files + image_assets.
// This is exactly why deletion is an endpoint, not CMS-direct SQL.
//
// ?dry_run=true → returns the counts the CMS confirm modal renders; deletes nothing (but
// still runs the refusal check so the modal can surface it).
// GET /lessons/:id/source-documents — the lesson's linked source documents, metadata only
// (no body), ordered by name then id. Lets the CMS see whether use_source_documents can run.
router.get("/:id/source-documents", async (req: Request, res: Response): Promise<void> => {
  const lessonId = req.params.id;
  const { data: lesson, error: lErr } = await supabase.from("lessons").select("id").eq("id", lessonId).maybeSingle();
  if (lErr) { apiError(res, 500, "db_error", lErr.message); return; }
  if (!lesson) { apiError(res, 404, "not_found", "lesson not found"); return; }
  try {
    res.json({ source_documents: await listLessonSourceDocuments(lessonId) });
  } catch (e) {
    apiError(res, 500, "db_error", e instanceof Error ? e.message : String(e));
  }
});

router.delete("/:id", async (req: Request, res: Response): Promise<void> => {
  const id = req.params.id;
  const dryRun = req.query.dry_run === "true";

  const plan = await planLessonDelete(id);
  if (!plan.found) { apiError(res, 404, "not_found", `lesson ${id} not found`); return; }

  // REFUSE if any lesson-/segment-level content_images exist (sub_segment_id NULL):
  // purgeImagesForSubSegments filters sub_segment_id only, so those files would orphan.
  // None exist today — refusing turns a future silent leak into a loud, early error.
  if (plan.orphanImageCount > 0) {
    apiError(
      res, 409, "unpurgeable_images",
      `Lesson has ${plan.orphanImageCount} lesson- or segment-level content_images (sub_segment_id NULL) ` +
      `that the per-card image purge does not cover; deleting now would orphan their storage files. ` +
      `Remove those images first, then retry.`
    );
    return;
  }

  if (dryRun) {
    res.json({ dry_run: true, lesson_id: id, would_delete: plan.counts, sub_segments_to_purge: plan.subSegmentIds.length });
    return;
  }

  // Purge the cards' images BEFORE deleting the row (storage ordering; sub_segments.image →
  // image_assets.url is ON DELETE RESTRICT, so a wrong order would BLOCK, not corrupt).
  const images_purged = await purgeImagesForSubSegments(plan.subSegmentIds);

  const { error: delErr } = await supabase.from("lessons").delete().eq("id", id);
  if (delErr) { apiError(res, 500, "delete_failed", delErr.message); return; }

  // The pool changed → propagate to users via a coalesced rebuild (fire-and-forget, same as
  // publish/unpublish). Never blocks or fails the delete.
  void enqueueRebuildAllIfIdle({ reason: "lesson_delete", correlationId: id });

  res.json({ ok: true, lesson_id: id, deleted: plan.counts, images_purged });
});

export default router;
