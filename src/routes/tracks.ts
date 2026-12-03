import { Router, type Request, type Response } from "express";
import { supabase } from "../supabase";
import { createAndStartJob } from "../jobs/runner";
import { apiError } from "../lib/errors";
import {
  validateImportPayload,
  planImport,
  importLessonCounts,
  nameClash,
  isImportGroup,
  IMPORT_GROUPS,
  type ImportPayload,
  type NameClashCandidate,
} from "../lib/trackImport";
import { indexExistingByKey } from "../lib/importNormalise";
import { isTrackNameViolation, isActivePipelineViolation } from "../lib/importConflicts";
import { findActivePipelineJob } from "../lib/activePipeline";
import { isPipelineName, stagesFor, pipelineUnitCounts } from "../jobs/pipelineStages";
import { loadEstimateBasis, estimateFor } from "../lib/batchEstimate";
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
  // Default TRUE: an imported lesson is unusable until it has a title and a description, so
  // the common case should not need a second deliberate action.
  const generateTitles = payload.generate_titles !== false;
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

  // 3. THE TARGET GROUP. Supplied, else the CURRENT catalog mode's group (Mark, 2026-12-01 —
  // imports are no longer pinned to 'mem'). Resolved before any track work, because both the
  // clash check and the hidden-by-mode prediction are scoped to it.
  //
  // The mode is read even when the caller named a group, so the response can say whether the
  // track will land visible: a track created OUTSIDE the current mode is born archived by
  // tracks_mode_insert_default (128), which is correct and must be reported, not hidden.
  const { data: modeRaw } = await db.rpc("current_catalog_mode");
  const currentMode = typeof modeRaw === "string" ? modeRaw : null;

  const targetGroup = payload.test_group ?? currentMode;
  if (!targetGroup) {
    apiError(res, 500, "catalog_mode_unavailable",
      "Could not read the current catalog mode, so there is no group to import into. " +
      "Re-send with an explicit test_group (live | mem | mdm).");
    return;
  }
  // The payload validator already refused a bad explicit group; this catches a MODE that is
  // not importable (a 'legacy' mode should be impossible, but inferring a group is exactly
  // where an impossible value would arrive unnoticed).
  if (!isImportGroup(targetGroup)) {
    apiError(res, 500, "catalog_mode_unavailable",
      `The current catalog mode is "${targetGroup}", which is not an importable group ` +
      `(${IMPORT_GROUPS.join(" | ")}). Re-send with an explicit test_group.`);
    return;
  }

  // 4. The track: find the existing one, or establish that the name is free in the target group.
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
      .eq("test_group", targetGroup)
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
            `A '${targetGroup}' track named "${blocking.track_name ?? trackName}" ${why} ` +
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
      test_group: targetGroup,
      archived_at: null,
      mode_archived: false,
    };
  }

  // 4. Which internal_names does the target track already hold? LIVE rows only — an archived
  //    lesson does not hold its handle (134's predicate, invariant 9), so its row is
  //    re-importable.
  //    KEYED BY `internalNameKey`, NOT BY THE RAW TITLE. Keying it raw is what let a re-import
  //    duplicate a whole track: a title differing only in case, internal spacing or quote style
  //    missed this lookup and ALSO slipped past 134's raw index, so it was created again. The
  //    route, the payload's own duplicate check and 141's unique index now share one key
  //    function, so the three cannot disagree about what "already there" means.
  //
  //    The SAME read supplies `lessons_before`, so the counts in the response come from the
  //    state this plan was actually computed against rather than from a second, later query that
  //    could disagree with it. Archived rows are counted but NOT keyed — an archived lesson does
  //    not hold its handle (134/141's predicate, invariant 9), so its row is re-importable.
  const existing = new Map<string, string>();
  let lessonsBefore = { live: 0, archived: 0 };
  let existingCollisions: Array<{ key: string; kept: string; also: string }> = [];
  if (trackId) {
    const { data: rows, error } = await db
      .from("lessons")
      .select("id, internal_name, archived_at")
      .eq("track_id", trackId);
    if (error) { apiError(res, 500, "db_error", error.message); return; }
    const all = (rows ?? []) as Array<{ id: string; internal_name: string | null; archived_at: string | null }>;
    lessonsBefore = {
      live: all.filter((r) => r.archived_at === null).length,
      archived: all.filter((r) => r.archived_at !== null).length,
    };
    const indexed = indexExistingByKey(all.filter((r) => r.archived_at === null));
    for (const [k, v] of indexed.byKey) existing.set(k, v);
    // Rows written BEFORE 141 can still collide on the normalised handle (141 installs nothing
    // and deletes nothing). First wins; the loser is reported rather than silently ignored, so
    // "why did it match that one" is answerable.
    existingCollisions = indexed.collisions;
    if (existingCollisions.length > 0) {
      console.warn(
        `[tracks/import] track ${trackId} holds ${existingCollisions.length} live lesson(s) whose ` +
        `internal_name collides on the normalised handle; matched the first of each: ` +
        existingCollisions.map((c) => `${c.key} -> kept ${c.kept}, also ${c.also}`).join("; ")
      );
    }
  }

  const plan = planImport(payload.lessons, existing);
  const counts = importLessonCounts({
    before: lessonsBefore,
    created: plan.create.length,
    exists: plan.exists.length,
  });

  // THE WHOLE-PIPELINE ESTIMATE. Computed for a named pipeline only, and from the same measured
  // basis the batch previews use (`loadEstimateBasis` — averages from ai_generation_log over a
  // stated window, plus the live cards-per-segment multiplier). Calls and tokens, never money:
  // there is no rate card in this repo and a hard-coded price goes stale silently.
  //
  // ⚠ THE IMAGE FIGURE IS AN ESTIMATE AND SAYS SO. Image slots are cards, and the cards do not
  // exist until the content stage runs — how many a segment gets is the model's decision. So it
  // is lessons x the measured average, labelled `image_is_estimated`, because reporting it as a
  // count would give the CMS a progress denominator that is fiction.
  const wantPipelineName = isPipelineName(payload.pipeline) ? payload.pipeline : null;
  // QUIZZES default TRUE when the pipeline includes content (Mark, 2026-12-01) — an imported
  // lesson is normally wanted with its quiz, and asking for it later means a second batch over
  // the same segments. The content batch's OWN default stays false: this is the import's
  // choice, passed explicitly, not a change to the batch. The batch still never gives an
  // activity a quiz (`activity` skip reason), so "lessons only" needs nothing here.
  const wantQuizzes =
    wantPipelineName && stagesFor(wantPipelineName).includes("content")
      ? payload.quizzes !== false
      : payload.quizzes === true;
  let pipelineEstimate: Record<string, unknown> | null = null;
  if (wantPipelineName && plan.create.length > 0) {
    try {
      const basis = await loadEstimateBasis();
      const counts = pipelineUnitCounts({
        stages: stagesFor(wantPipelineName),
        lessons: plan.create.length,
        quizzes: wantQuizzes,
        cardsPerSegmentAvg: basis.cards_per_segment?.avg ?? null,
      });
      // The titles call is passed THROUGH to estimateFor rather than added on afterwards, so
      // its tokens are counted too. Adding only its call count was the bug that made a
      // titles-only estimate read `tokens_total: 0`.
      const est = estimateFor(
        { content: counts.content, quiz: counts.quiz, image: counts.image, titles: counts.titles_calls },
        basis
      );
      pipelineEstimate = {
        pipeline: wantPipelineName,
        stages: stagesFor(wantPipelineName),
        units: counts,
        ai_calls: est.ai_calls,
        tokens_in: est.tokens_in,
        tokens_out: est.tokens_out,
        tokens_total: est.tokens_total,
        by_unit: est.by_unit,
        image_units_are_estimated: true,
        // False when a planned unit kind has no logged history: its average is 0, and a 0 shown
        // as a figure reads as "free". `missing_basis` names which.
        complete: est.complete,
        missing_basis: est.missing_basis,
        cards_per_segment: basis.cards_per_segment,
        basis: { window_days: basis.window_days, window_from: basis.window_from, notes: basis.notes },
      };
    } catch (e) {
      // An estimate is informational: never fail an import because history could not be read.
      console.warn(`[tracks/import] could not build the pipeline estimate: ${e instanceof Error ? e.message : String(e)}`);
    }
  }

  // 5. DRY RUN — the same validation, the same plan, nothing written.
  //
  // For a CREATE it also predicts whether the new track will arrive HIDDEN. The BEFORE INSERT
  // trigger tracks_mode_insert_default (128) archives a track whose group is not the current
  // catalog mode, so a 'mem' track created while the mode is 'live' is born invisible. A
  // preview that did not say so would promise a visible track and deliver a hidden one, which
  // is the one thing a preview exists to prevent.
  if (dryRun) {
    res.json({
      dry_run: true,
      track: {
        action: trackId ? "add_to_existing" : "create",
        id: trackId,
        name: track.track_name,
        test_group: targetGroup,
        // Where the group came from, so a preview can say "into Michelle mode, because that is
        // the current mode" rather than leaving the user to infer it.
        test_group_source: payload.test_group ? "requested" : "current_catalog_mode",
        current_catalog_mode: currentMode,
        ...(trackId
          ? { archived: track.archived_at !== null, hidden_by_mode: track.mode_archived === true }
          : {
              // null mode = could not be read; say "unknown", never "visible".
              would_be_hidden_by_mode: currentMode === null ? null : currentMode !== targetGroup,
            }),
      },
      topic: { name: payload.topic_name, topic_id },
      // Uniform with the real run's shape, so the CMS reads one field either way.
      titles_job_id: null,
      titles_job_skipped: "dry_run",
      would_generate_titles: generateTitles,
      would_run_pipeline: wantPipelineName,
      would_generate_quizzes: wantPipelineName ? wantQuizzes : null,
      estimate: pipelineEstimate,
      would_create: plan.create.length,
      already_exists: plan.exists.length,
      // The counts block (141's slice). `lessons_after.live` is what the real run is EXPECTED to
      // report, so a preview and the run that follows it can be compared field for field.
      // `would_create` / `already_exists` above are kept unchanged — the live CMS reads them.
      ...counts,
      ...(existingCollisions.length > 0 && { existing_handle_collisions: existingCollisions }),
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
      ...counts,
      ...(existingCollisions.length > 0 && { existing_handle_collisions: existingCollisions }),
      titles_job_id: null,
      titles_job_skipped: "nothing_created",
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
        test_group: targetGroup,
        ...(req.user?.id && { created_by: req.user.id }),
      })
      .select("id, track_name, test_group, archived_at, mode_archived")
      .single();
    // THE DOUBLE-CLICK RACE. The clash check above ran in its own statement, so two imports can
    // both pass it and both insert. 141's tracks_name_group_active_uq makes the second insert
    // fail with 23505 instead of creating a second track — and the loser gets the SAME structured
    // 409 the polite path gives, so a race and a sequential retry are indistinguishable to the
    // CMS. Without this mapping the index would turn a race into a 500.
    if (createErr && isTrackNameViolation(createErr)) {
      // Re-run the SAME clash read and the SAME pure rule as the polite path above, so the race
      // answer and the sequential answer are produced by one piece of logic rather than two that
      // can drift. By now the winner is committed, so this finds it.
      const { data: candidates } = await db
        .from("tracks")
        .select("id, track_name, archived_at, mode_archived")
        .eq("test_group", targetGroup)
        .ilike("track_name", trackName!);
      const winner = nameClash((candidates ?? []) as NameClashCandidate[]);
      res.status(409).json({
        error: {
          code: "track_exists",
          message:
            `A '${targetGroup}' track named "${winner?.track_name ?? trackName}" was created by ` +
            `another request a moment ago` +
            (winner
              ? ` (${winner.id}). Re-send with track: { id: "${winner.id}" } to add these lessons to it.`
              : `, and this one was refused to avoid a duplicate. Re-send to pick it up.`),
          ...(winner && { existing_track_id: winner.id }),
          existing_track_name: winner?.track_name ?? trackName,
          ...(winner && { existing_track_state: winner.reason }),
          raced: true,
        },
      });
      return;
    }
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

  // 9. TITLES — enqueued only now, AFTER the lessons have committed.
  //
  // Order matters: generate_lesson_titles reads the track's untitled lessons, so starting it
  // before the insert returned would race its own input and title nothing. It runs
  // fire-and-forget in-process like every other job (createAndStartJob), so this returns as
  // soon as the row exists.
  //
  // A FAILURE TO ENQUEUE MUST NOT FAIL THE IMPORT. The lessons are already written and correct;
  // losing them over a job row would be absurd. It is reported instead, and the CMS can offer
  // the Generate-titles button, which is the same call.
  let titlesJobId: string | null = null;
  let titlesSkipped: string | null = null;
  let titlesError: string | null = null;
  let pipelineJobId: string | null = null;
  // Set only when 141's index refused a second pipeline: the job that already holds the track.
  let blockingPipelineJobId: string | null = null;

  // WHICH JOB, and the compatibility rule that decides it:
  //   `pipeline` named  -> the whole pipeline (it RUNS the titles stage, so the standalone
  //                        titles job would be a duplicate)
  //   `pipeline` absent -> exactly today's behaviour, the standalone titles job
  // The live CMS sends no `pipeline` and must keep reading `titles_job_id`, so this is additive
  // rather than a replacement (Mark, 2026-12-01).
  const wantPipeline = wantPipelineName;

  if (result.created === 0) {
    titlesSkipped = "nothing_created";
  } else if (wantPipeline) {
    try {
      pipelineJobId = await createAndStartJob("track_pipeline", {
        track_id: resolvedTrackId,
        pipeline: wantPipeline,
        ...(payload.tone_id && { tone_id: payload.tone_id }),
        quizzes: wantQuizzes,
        // Carried so GET /jobs/:id/pipeline can show "so far vs estimate" without recomputing.
        ...(pipelineEstimate && { estimate: pipelineEstimate }),
      });
      titlesSkipped = "ran_in_pipeline";
    } catch (e) {
      // A SECOND PIPELINE ON THIS TRACK is not a failure to report as one. 141's
      // jobs_one_active_pipeline_per_track_uq refused the insert because one is already queued or
      // running — and the lessons of THIS import are already committed, so answering 409 would
      // wrongly say nothing happened. Report the blocker by name and keep the 200: the import
      // succeeded, the pipeline did not start, and the response says which job holds it.
      const asDbError = e as { message?: string; code?: string; details?: string; hint?: string };
      if (isActivePipelineViolation(asDbError)) {
        const active = await findActivePipelineJob(db, resolvedTrackId!);
        titlesSkipped = "pipeline_in_progress";
        blockingPipelineJobId = active?.id ?? null;
        titlesError =
          (active
            ? `Track ${resolvedTrackId} already has a '${active.status}' pipeline (job ${active.id}).`
            : `Track ${resolvedTrackId} already has a queued or running pipeline.`) +
          ` The lessons were imported; the pipeline was not started.`;
        console.warn(`[tracks/import] ${titlesError}`);
      } else {
        titlesSkipped = "enqueue_failed";
        titlesError = e instanceof Error ? e.message : String(e);
        console.error(
          `[tracks/import] lessons imported into ${resolvedTrackId} but track_pipeline could not be enqueued: ${titlesError}`
        );
      }
    }
  } else if (!generateTitles) {
    titlesSkipped = "disabled";
  } else {
    try {
      titlesJobId = await createAndStartJob("generate_lesson_titles", { track_id: resolvedTrackId });
    } catch (e) {
      titlesSkipped = "enqueue_failed";
      titlesError = e instanceof Error ? e.message : String(e);
      console.error(
        `[tracks/import] lessons imported into ${resolvedTrackId} but generate_lesson_titles could not be enqueued: ${titlesError}`
      );
    }
  }

  res.json({
    ok: true,
    track: {
      id: resolvedTrackId,
      name: track.track_name,
      test_group: track.test_group,
      test_group_source: payload.test_group ? "requested" : "current_catalog_mode",
      current_catalog_mode: currentMode,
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
    // RECOMPUTED from what the RPC actually did, not from the plan. `result.created` can be
    // lower than `plan.create.length`: 062's insert-or-select may find a row the plan did not
    // match (a lesson_name collision, 061's index), and those arrive in `result.existing`. So
    // `lessons_after.live` is reported from the real outcome — which is also what makes it
    // comparable to the dry run's prediction rather than a restatement of it.
    ...importLessonCounts({
      before: lessonsBefore,
      created: result.created,
      exists: result.existing + plan.exists.length,
    }),
    ...(existingCollisions.length > 0 && { existing_handle_collisions: existingCollisions }),
    titles_job_id: titlesJobId,
    titles_job_skipped: titlesSkipped,
    ...(titlesError && { titles_job_error: titlesError }),
    // Null unless `pipeline` was named. The titles job and the pipeline are mutually exclusive:
    // when a pipeline runs, titles_job_skipped is 'ran_in_pipeline'.
    pipeline: wantPipeline,
    pipeline_job_id: pipelineJobId,
    // Present only when titles_job_skipped is 'pipeline_in_progress': the job that held the
    // track, so the CMS can link to it rather than telling the user to go looking.
    ...(blockingPipelineJobId && { blocking_pipeline_job_id: blockingPipelineJobId }),
  });
});

export default router;
