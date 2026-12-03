-- ============================================================================
-- Migration 138: delete the legacy Speech & Language track and its two dependents
--
-- *** MOOSII ONLY ***  (the track id exists only on Moosii; financial and onward RAISE.)
-- *** REVIEW REQUIRED — this DELETES three live rows. It is not reversible. ***
-- ============================================================================
-- WHY. Migration 128's backfill swept every active non-`mooselist` track into `legacy`
-- + archived (128:356-364), which included Michelle's seven July-2026 "Typ Dev" tracks.
-- `Speech & Language | Typical Dev` (767a1d87) was one of them: an empty shell — zero
-- lessons, ever. The real Speech curriculum now lives in a track created on 2026-12-02
-- (3caf78fa, 16 lessons imported from Michelle's sheet).
--
-- The legacy row is in the way. It was unarchived by hand on 2026-12-02 22:07, which put
-- it back in the MLP's default arm (see CONSEQUENCE), and while it carried the same name
-- as the new track the CMS import picker — which keys on `track_name`, not `id` — showed
-- only one of the two. Mark renamed the new track to work around that. Deleting the
-- legacy row removes the cause. Mark chose deletion over repointing, 2026-12-02.
--
-- A manual delete in the CMS failed: two rows reference it, one RESTRICT and one NO
-- ACTION, both raising 23503.
--
-- WHAT CHANGES. Three DELETEs, in FK order, on Moosii only:
--
--   1. questionnaire_answer_actions  8bd49863-93da-47d6-ad4e-3cdc0d8799fe
--      `add_track` -> 767a1d87, on answer 01c0466b ("yes") of the question "crawling" in
--      questionnaire be4def92 "crawling" — UNPUBLISHED, one of the two August orphan
--      questionnaires already flagged for review. FK rule RESTRICT.
--      The answer, question and questionnaire are NOT touched; only this action row.
--   2. new_user_tracks             30c43a4c-8d61-4ed6-9bf6-aeebaecf56f4
--      the default-arm entry for this track, created 2026-08-01, reason_label NULL.
--      FK rule NO ACTION.
--   3. tracks                      767a1d87-3796-4028-815b-e48923eaf880
--
-- No DELETE trigger exists on `tracks` (the five triggers there are INSERT- or
-- UPDATE-scoped), so nothing fires and no audit row is written by the delete itself.
--
-- CONSEQUENCE, stated plainly and accepted. `new_user_tracks` is the "every member gets
-- it" default arm of the plan, CROSS JOINed in `user_active_tracks_for_user`
-- (037:59, 045:50, 074:167, 119:177). Removing row 2 means SPEECH LEAVES THE DEFAULT ARM
-- ENTIRELY: the new track 3caf78fa is NOT in `new_user_tracks` and this migration does
-- NOT add it. Until someone does, the 16 new Speech lessons reach nobody through that
-- arm. Deliberate — Mark picked "just delete it" over repointing the two rows at
-- 3caf78fa. The same gap already exists for Gross Motor: the default arm lists the empty
-- legacy 3e2203cc, not the built b27a8728.
--
-- SAFE TO DELETE because no user ever received it: `user_tracks` 0 rows,
-- `questionnaire_responses_tracks` 0 rows, `lessons` 0 rows (measured 2026-12-02 22:4x).
-- The PRE-CHECK re-measures all of it and refuses if any of it has changed.
--
-- AUDIT ROWS SURVIVE ON PURPOSE. `content_approvals` (its 2026-11-20 archive row) and
-- `catalog_mode_switches.backfill_archived_ids` (seq 1 names this id) are polymorphic
-- history with no FK to `tracks`. They stay: they record what happened, and a deleted
-- track does not unhappen it. `content_approvals` already holds rows for other deleted
-- tracks, so this is the established shape.
--
-- CLASSIFICATION: **destructive, not additive.** Three row deletions, no DDL, no schema
-- change. Nothing in `src/` references this id. Code needs no deploy before or after.
--
-- UNDO. There is none for the track row's identity — a re-INSERT would get a new uuid and
-- `created_at`, and `created_by` was NULL. If it must come back as data rather than as
-- the same row, the values were:
--   tracks: id 767a1d87-3796-4028-815b-e48923eaf880, track_name 'Speech & Language | Typical Dev',
--           description 'Speech and language development education for typically developing children',
--           test_group 'legacy', archived_at NULL, mode_archived false, track_type 'Age',
--           "order" 2, priority 400, weight 40, created_at 2026-07-24 21:22:43+00, created_by NULL
--   new_user_tracks: id 30c43a4c-8d61-4ed6-9bf6-aeebaecf56f4, reason_label NULL,
--           created_at 2026-08-01 18:03:48.329994+00
--   questionnaire_answer_actions: id 8bd49863-93da-47d6-ad4e-3cdc0d8799fe,
--           answer_id 01c0466b-1893-462c-8818-75a571023922, action_type 'add_track',
--           tag_id NULL, milestone_id NULL, created_at 2026-08-03 13:31:48.420172+00
--   An explicit id can be supplied on re-insert, so the FK graph above is restorable.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------- PRE-CHECK
DO $$
DECLARE
  v_domain  text;
  v_tid     uuid := '767a1d87-3796-4028-815b-e48923eaf880';
  v_act     uuid := '8bd49863-93da-47d6-ad4e-3cdc0d8799fe';
  v_nut     uuid := '30c43a4c-8d61-4ed6-9bf6-aeebaecf56f4';
  v_keep    uuid := '3caf78fa-f40b-4c3b-8b3a-013106ac5d40';
  v_name    text;
  v_n       bigint;
  r         record;
  v_extra   text := '';
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '138 is MOOSII ONLY — this database reports domain=%', coalesce(v_domain,'(null)');
  END IF;

  -- the track, by id AND by name, so a wrong database cannot match by accident
  SELECT track_name INTO v_name FROM public.tracks WHERE id = v_tid;
  IF NOT FOUND THEN
    RAISE EXCEPTION '138: track % not found — already deleted? Nothing to do.', v_tid;
  END IF;
  IF v_name IS DISTINCT FROM 'Speech & Language | Typical Dev' THEN
    RAISE EXCEPTION '138: track % is named %, expected "Speech & Language | Typical Dev"', v_tid, v_name;
  END IF;

  -- it must still be EMPTY and never assigned
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_tid;
  IF v_n <> 0 THEN RAISE EXCEPTION '138: track % now has % lesson(s) — REFUSING to delete content', v_tid, v_n; END IF;
  SELECT count(*) INTO v_n FROM public.user_tracks WHERE track_id = v_tid;
  IF v_n <> 0 THEN RAISE EXCEPTION '138: track % is assigned to % user(s) — REFUSING', v_tid, v_n; END IF;
  SELECT count(*) INTO v_n FROM public.questionnaire_responses_tracks WHERE track_id = v_tid;
  IF v_n <> 0 THEN RAISE EXCEPTION '138: track % has % questionnaire response link(s) — REFUSING', v_tid, v_n; END IF;

  -- the two dependents must be EXACTLY the rows named in the header
  SELECT count(*) INTO v_n FROM public.questionnaire_answer_actions WHERE track_id = v_tid;
  IF v_n <> 1 THEN RAISE EXCEPTION '138: expected 1 questionnaire_answer_actions row for %, found %', v_tid, v_n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.questionnaire_answer_actions WHERE id = v_act AND track_id = v_tid) THEN
    RAISE EXCEPTION '138: questionnaire_answer_actions % does not point at % — the row changed', v_act, v_tid;
  END IF;

  SELECT count(*) INTO v_n FROM public.new_user_tracks WHERE track_id = v_tid;
  IF v_n <> 1 THEN RAISE EXCEPTION '138: expected 1 new_user_tracks row for %, found %', v_tid, v_n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.new_user_tracks WHERE id = v_nut AND track_id = v_tid) THEN
    RAISE EXCEPTION '138: new_user_tracks % does not point at % — the row changed', v_nut, v_tid;
  END IF;

  -- NOTHING ELSE may reference it. Generic sweep over every FK that targets tracks, so a
  -- reference created between committing this file and applying it stops the delete rather
  -- than surfacing as a 23503 mid-migration.
  FOR r IN
    SELECT c.conrelid::regclass::text AS tbl, a.attname AS col
      FROM pg_constraint c
      JOIN unnest(c.conkey) k(attnum) ON true
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
     WHERE c.contype = 'f' AND c.confrelid = 'public.tracks'::regclass
  LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I = $1', r.tbl, r.col) INTO v_n USING v_tid;
    IF v_n > 0
       AND NOT (r.tbl = 'questionnaire_answer_actions' AND r.col = 'track_id')
       AND NOT (r.tbl = 'new_user_tracks'              AND r.col = 'track_id')
    THEN
      v_extra := v_extra || format('%s.%s=%s ', r.tbl, r.col, v_n);
    END IF;
  END LOOP;
  IF v_extra <> '' THEN
    RAISE EXCEPTION '138: unexpected references to % — % — REFUSING', v_tid, v_extra;
  END IF;

  -- the replacement track must exist and be the one with the content, so this is not run
  -- against a database where the import never happened
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_keep;
  IF NOT EXISTS (SELECT 1 FROM public.tracks WHERE id = v_keep) THEN
    RAISE EXCEPTION '138: replacement track % not found — is this the right database?', v_keep;
  END IF;
  IF v_n = 0 THEN
    RAISE EXCEPTION '138: replacement track % has no lessons — REFUSING to delete the old one', v_keep;
  END IF;

  RAISE NOTICE '138 PRE-CHECK ok: domain=%, track=% (%) 0 lessons / 0 users, dependents 1+1, replacement % has % lesson(s)',
    v_domain, v_tid, v_name, v_keep, v_n;
END $$;

-- ---------------------------------------------------------------- THE DELETES
-- 1. RESTRICT dependent: the add_track action on the unpublished "crawling" questionnaire.
DELETE FROM public.questionnaire_answer_actions
 WHERE id = '8bd49863-93da-47d6-ad4e-3cdc0d8799fe'
   AND track_id = '767a1d87-3796-4028-815b-e48923eaf880';

-- 2. NO ACTION dependent: the default-arm entry.
DELETE FROM public.new_user_tracks
 WHERE id = '30c43a4c-8d61-4ed6-9bf6-aeebaecf56f4'
   AND track_id = '767a1d87-3796-4028-815b-e48923eaf880';

-- 3. the track itself.
DELETE FROM public.tracks
 WHERE id = '767a1d87-3796-4028-815b-e48923eaf880';

-- ---------------------------------------------------------------- VERIFY
DO $$
DECLARE
  v_tid  uuid := '767a1d87-3796-4028-815b-e48923eaf880';
  v_keep uuid := '3caf78fa-f40b-4c3b-8b3a-013106ac5d40';
  v_n    bigint;
  r      record;
  v_left text := '';
BEGIN
  IF EXISTS (SELECT 1 FROM public.tracks WHERE id = v_tid) THEN
    RAISE EXCEPTION '138 VERIFY: track % still present', v_tid;
  END IF;
  IF EXISTS (SELECT 1 FROM public.questionnaire_answer_actions WHERE id = '8bd49863-93da-47d6-ad4e-3cdc0d8799fe') THEN
    RAISE EXCEPTION '138 VERIFY: the questionnaire_answer_actions row survived';
  END IF;
  IF EXISTS (SELECT 1 FROM public.new_user_tracks WHERE id = '30c43a4c-8d61-4ed6-9bf6-aeebaecf56f4') THEN
    RAISE EXCEPTION '138 VERIFY: the new_user_tracks row survived';
  END IF;

  -- no dangling FK reference anywhere
  FOR r IN
    SELECT c.conrelid::regclass::text AS tbl, a.attname AS col
      FROM pg_constraint c
      JOIN unnest(c.conkey) k(attnum) ON true
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
     WHERE c.contype = 'f' AND c.confrelid = 'public.tracks'::regclass
  LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I = $1', r.tbl, r.col) INTO v_n USING v_tid;
    IF v_n > 0 THEN v_left := v_left || format('%s.%s=%s ', r.tbl, r.col, v_n); END IF;
  END LOOP;
  IF v_left <> '' THEN RAISE EXCEPTION '138 VERIFY: references remain — %', v_left; END IF;

  -- the questionnaire, its question and its answer are untouched; only the action went
  IF NOT EXISTS (SELECT 1 FROM public.questionnaire WHERE id = 'be4def92-c512-41dd-90c9-9d06b3b8e04e') THEN
    RAISE EXCEPTION '138 VERIFY: questionnaire be4def92 was removed — it must NOT be';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.questionnaire_answers WHERE id = '01c0466b-1893-462c-8818-75a571023922') THEN
    RAISE EXCEPTION '138 VERIFY: answer 01c0466b was removed — it must NOT be';
  END IF;

  -- the replacement track and its lessons are untouched
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_keep;
  IF v_n = 0 THEN RAISE EXCEPTION '138 VERIFY: replacement track % lost its lessons', v_keep; END IF;

  SELECT count(*) INTO v_n FROM public.new_user_tracks;
  RAISE NOTICE '138 VERIFY ok: track gone, 0 dangling refs, questionnaire+answer intact, new_user_tracks now % row(s) (Speech is NOT among them — see CONSEQUENCE)', v_n;
END $$;

COMMIT;
