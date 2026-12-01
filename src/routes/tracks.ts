import { Router, type Request, type Response } from "express";
import { supabase } from "../supabase";
import { apiError } from "../lib/errors";
import {
  validateImportPayload,
  planImport,
  nameClash,
  IMPORT_TEST_GROUP,
  type ImportPayload,
  type NameClashCandidate,
} from "../lib/trackImport";
import {
  createLessonStubs,
  resolveTopicId,
  topicIndex,
  topicMissMessage,
  type LessonStubRow,
  type TopicRef,
} from "../lib/lessonStubs";

const router = Router();

// database.types.ts does not carry tracks.test_group / mode_archived yet.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// ---------------------------------------------------------------------------
// POST /tracks/import — turn one sheet of Michelle's curriculum into a track + draft lessons.
//
// Admin JWT, the same gate as /lessons (mounted behind the admin middleware in index.ts).
// SYNCHRONOUS and LLM-free: this writes rows, nothing more. The parent-facing titles and
// descriptions come afterwards from the `generate_lesson_titles` job, and the content and
// image batches after that.
//
// The CMS parses the .xlsx CLIENT-SIDE and sends the parsed rows — the spreadsheet never
// reaches this service and is never stored (Mark, 2026-12-01).
//
// WHAT A ROW BECOMES (all of it decided in src/lib/trackImport.ts, which is pure and tested):
//   internal_name  = the sheet's Short Title, VERBATIM and never rewritten — the import's
//                    stable key, unique per track among live lessons since migration 134
//   lesson_name    = the same string, as a PLACEHOLDER for the titles job
//   description    = NULL (the titles job writes it; an empty description is more honest than
//                    a plausible wrong one)
//   min_child_age  = the caller's months (floor(weeks / 4.345), computed CMS-side)
//   max_child_age  = 999, the catalog's "no max" sentinel
//   priority       = the caller's value (300 + 20 x row index, questionnaire slots left empty)
//   curator_note   = the caller's source stamp — file, sheet, row, and the original WEEKS,
//                    which is the only place the week-level precision survives
//
// ONE TOPIC FOR THE WHOLE SHEET, chosen by the human in the preview and resolved by NAME
// against the closed `topics` vocabulary (shared resolver, src/lib/lessonStubs.ts). A miss is
// a 422 and nothing is written: a wrong topic mis-labels the plan card AND mis-points the
// image overlay, so it is not a thing to guess at.
// ---------------------------------------------------------------------------
router.post("/import", async (req: Request, res: Response): Promise<void> => {
  const payload = req.body as ImportPayload;

  // 1. Everything wrong with the payload, at once (pure).
  const problems = validateImportPayload(payload);
  if (problems.length > 0) {
    apiError(
      res,
      400,
      "invalid_import",
      `${problems.length} problem(s) with this sheet: ` +
        problems
          .map((p) => (p.row === null ? `${p.field}: ${p.message}` : `row ${p.row} ${p.field}: ${p.message}`))
          .join("; ")
    );
    return;
  }

  const dryRun = payload.dry_run === true;
  const wantsNewTrack = !("id" in payload.track);
  const trackName = wantsNewTrack ? (payload.track as { name: string }).name.trim() : null;
  const trackId = wantsNewTrack ? null : (payload.track as { id: string }).id;

  // 2. The topic, resolved before anything else is touched.
  const { data: topics, error: topicsErr } = await supabase.from("topics").select("id, name");
  if (topicsErr || !topics) {
    apiError(res, 500, "db_error", topicsErr?.message ?? "failed to load topics");
    return;
  }
  const topic_id = resolveTopicId(payload.topic_name, topicIndex(topics as TopicRef[]));
  if (!topic_id) {
    apiError(res, 422, "unresolved_topic",
      topicMissMessage([`this sheet → topic "${payload.topic_name}"`], topics as TopicRef[]));
    return;
  }

  // 3. The track: find the existing one, or establish that the name is free in 'mem'.
  //
  // A NON-ARCHIVED 'mem' track with this name is a 409, not a silent merge: two sheets with
  // the same name would otherwise interleave into one track and nobody would know which rows
  // came from where. The caller re-sends with { id } to add to it deliberately.
  //
  // Scoped to 'mem' ON PURPOSE. The archived LEGACY tracks of the same names
  // ("Gross Motor | Typical Dev" and friends) stay untouched, and a name existing there is not
  // a conflict — under migration 128 each group has its own tracks.
  let track: { id: string; track_name: string | null; test_group: string; archived_at: string | null; mode_archived: boolean };

  if (trackId) {
    const { data, error } = await db
      .from("tracks")
      .select("id, track_name, test_group, archived_at, mode_archived")
      .eq("id", trackId)
      .maybeSingle();
    if (error) { apiError(res, 500, "db_error", error.message); return; }
    if (!data) { apiError(res, 404, "not_found", `No track with id ${trackId}.`); return; }
    track = data;
  } else {
    // NOTE the absence of an `archived_at` filter. A track hidden by the catalog mode carries
    // an archived_at but is NOT free to reuse (nameClash explains why) — filtering it out here
    // is exactly the bug this check had: importing in Live or Michelle mode would have created
    // a second, hidden copy. Every same-name track in the group is fetched and the pure rule
    // decides.
    const { data: candidates, error: clashErr } = await db
      .from("tracks")
      .select("id, track_name, archived_at, mode_archived")
      .eq("test_group", IMPORT_TEST_GROUP)
      .ilike("track_name", trackName!);
    if (clashErr) { apiError(res, 500, "db_error", clashErr.message); return; }

    const blocking = nameClash((candidates ?? []) as NameClashCandidate[]);
    if (blocking) {
      const why =
        blocking.reason === "hidden_by_mode"
          ? `is hidden by the current catalog mode (it comes back with a switch, so its name is still taken)`
          : `already exists`;
      // Structured, so the CMS can offer "add to it" without parsing prose. The house
      // envelope is { error: { code, message } }; the two ids ride inside it.
      res.status(409).json({
        error: {
          code: "track_exists",
          message:
            `A '${IMPORT_TEST_GROUP}' track named "${blocking.track_name ?? trackName}" ${why} ` +
            `(${blocking.id}). Re-send with track: { id: "${blocking.id}" } to add these lessons to it.`,
          existing_track_id: blocking.id,
          existing_track_name: blocking.track_name,
          existing_track_state: blocking.reason,
        },
      });
      return;
    }
    // Not created yet — the dry run must not write, and the real run creates it at step 5.
    track = {
      id: "(not created yet)",
      track_name: trackName,
      test_group: IMPORT_TEST_GROUP,
      archived_at: null,
      mode_archived: false,
    };
  }

  // 4. Which internal_names does the target track already hold? LIVE rows only — an archived
  //    lesson does not hold its handle (134's predicate, invariant 9), so its row is
  //    re-importable.
  const existing = new Map<string, string>();
  if (trackId) {
    const { data: rows, error } = await db
      .from("lessons")
      .select("id, internal_name")
      .eq("track_id", trackId)
      .is("archived_at", null)
      .not("internal_name", "is", null);
    if (error) { apiError(res, 500, "db_error", error.message); return; }
    for (const r of (rows ?? []) as Array<{ id: string; internal_name: string }>) {
      existing.set(r.internal_name, r.id);
    }
  }

  const plan = planImport(payload.lessons, existing);

  // 5. DRY RUN — the same validation, the same plan, nothing written.
  //
  // For a CREATE it also predicts whether the new track will arrive HIDDEN. The BEFORE INSERT
  // trigger tracks_mode_insert_default (128) archives a track whose group is not the current
  // catalog mode, so a 'mem' track created while the mode is 'live' is born invisible. A
  // preview that did not say so would promise a visible track and deliver a hidden one, which
  // is the one thing a preview exists to prevent.
  let currentMode: string | null = null;
  if (dryRun && !trackId) {
    const { data: mode } = await db.rpc("current_catalog_mode");
    currentMode = typeof mode === "string" ? mode : null;
  }

  if (dryRun) {
    res.json({
      dry_run: true,
      track: {
        action: trackId ? "add_to_existing" : "create",
        id: trackId,
        name: track.track_name,
        test_group: IMPORT_TEST_GROUP,
        ...(trackId
          ? { archived: track.archived_at !== null, hidden_by_mode: track.mode_archived === true }
          : {
              current_catalog_mode: currentMode,
              // null mode = could not be read; say "unknown", never "visible".
              would_be_hidden_by_mode: currentMode === null ? null : currentMode !== IMPORT_TEST_GROUP,
            }),
      },
      topic: { name: payload.topic_name, topic_id },
      would_create: plan.create.length,
      already_exists: plan.exists.length,
      lessons: plan.create.map((r) => ({
        internal_name: r.internal_name,
        lesson_name: r.lesson_name,
        min_child_age: r.min_child_age,
        max_child_age: r.max_child_age,
        priority: r.priority,
        curator_note: r.curator_note,
      })),
      exists: plan.exists,
    });
    return;
  }

  // 6. Nothing to do is not an error — a re-import of an unchanged sheet lands here.
  if (plan.create.length === 0) {
    res.json({
      ok: true,
      track_id: trackId,
      lessons_created: 0,
      lessons_existing: plan.exists.length,
      exists: plan.exists,
      note: "Every row of this sheet is already in the track; nothing was written.",
    });
    return;
  }

  // 7. Create the track when asked to.
  //
  // MIRRORING THE CMS's OWN CREATE PATH (moosii-cms src/data/tracks.ts:28-40, 66-84): it sets
  // track_name, description, track_type, weight, priority, updated_at, last_updated, plus
  // created_by, and NAMES test_group explicitly. Everything else is left to the column
  // defaults. What this route does differently, and why:
  //   • description / track_type: NOT set. The sheet carries neither, and inventing a
  //     track_type would add a 16th value to a free-text column that already holds 'Type4'
  //     and 'type1'. The CMS can fill both on the track screen afterwards.
  //   • weight / priority: left to the defaults (30 / 100) — the same thing the CMS form does
  //     when its fields are untouched.
  //   • archived_at / mode_archived: NEVER written, exactly as the CMS comment insists. The
  //     BEFORE INSERT trigger tracks_mode_insert_default (128) decides: a track whose group is
  //     not the CURRENT catalog mode is born archived with mode_archived = true, precisely as a
  //     mode switch would have left it. So when the mode is not 'mem', this track arrives
  //     hidden — which is correct, and which the response reports rather than hides.
  //   • created_by: the admin's id from the verified JWT. NOTE the CMS writes the user's EMAIL
  //     here instead; the two paths disagree and this one follows the backend's own convention
  //     (coverage-accept uses req.user.id). Worth reconciling, not in this slice.
  let resolvedTrackId = trackId;
  if (!resolvedTrackId) {
    const { data: created, error: createErr } = await db
      .from("tracks")
      .insert({
        track_name: trackName,
        test_group: IMPORT_TEST_GROUP,
        ...(req.user?.id && { created_by: req.user.id }),
      })
      .select("id, track_name, test_group, archived_at, mode_archived")
      .single();
    if (createErr || !created) {
      apiError(res, 500, "track_create_failed", createErr?.message ?? "could not create the track");
      return;
    }
    track = created;
    resolvedTrackId = created.id;
  }

  // 8. The lessons, through the SHARED atomic path — one transaction, insert-or-select.
  const rows: LessonStubRow[] = plan.create.map((r) => ({
    track_id: resolvedTrackId!,   // ALWAYS explicit: the column's default is a real wrong track
    lesson_name: r.lesson_name,
    description: r.description,
    min_child_age: r.min_child_age,
    max_child_age: r.max_child_age,
    priority: r.priority,
    topic_id,
    internal_name: r.internal_name,
    ...(r.curator_note && { curator_note: r.curator_note }),
    ...(req.user?.id && { created_by: req.user.id }),
  }));

  let result;
  try {
    result = await createLessonStubs(db, rows);
  } catch (e) {
    // ⚠ THE ONE NON-ATOMIC SEAM. The lessons are one transaction (the RPC) and the track
    // insert above is another, because supabase-js has no cross-statement transaction — the
    // same constraint that made migrations 068/132/133 necessary. If the lessons fail on a
    // run that just created the track, the track would be left behind empty, so it is removed
    // again here: it is brand new, it has no lessons (that is why we are in this branch) and
    // nothing can reference it yet. A single-transaction version needs one more SQL function;
    // see the report.
    if (!trackId && resolvedTrackId) {
      const { error: undoErr } = await db.from("tracks").delete().eq("id", resolvedTrackId);
      apiError(res, 500, "import_failed",
        `${e instanceof Error ? e.message : String(e)}. The track just created was removed again` +
        (undoErr ? `, but that FAILED: ${undoErr.message} — track ${resolvedTrackId} is left empty.` : "; nothing was kept."));
      return;
    }
    apiError(res, 500, "import_failed", e instanceof Error ? e.message : String(e));
    return;
  }

  res.json({
    ok: true,
    track: {
      id: resolvedTrackId,
      name: track.track_name,
      test_group: track.test_group,
      created: !trackId,
      // Say it out loud when the mode hid the new track — otherwise the CMS shows a successful
      // import of a track the user cannot see.
      archived: track.archived_at !== null,
      hidden_by_mode: track.mode_archived === true,
    },
    topic: { name: payload.topic_name, topic_id },
    lessons_created: result.created,
    lessons_existing: result.existing + plan.exists.length,
    lessons: result.rows,
    exists: plan.exists,
  });
});

export default router;
