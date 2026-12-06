-- ============================================================================
-- 145: reset_test_account also clears symptom_detections
--   SHARED (moosii | financial | onward)   — DRAFT (pending apply)
--   CLASS: *** REVIEW REQUIRED *** — it REPLACES AN EXISTING FUNCTION others rely on
-- ============================================================================
-- *** NOT PART OF GOES A-D. Do not apply this file with 144 / onward 009 / onward 010. ***
--
-- WHY. `reset_test_account` (127) deletes the classify subtree BY NAME, leaf-first, so the counts
-- are reported and nothing depends on a cascade — invariant 5's lesson, written into its own
-- comment: "we delete them by hand so the counts are reported and nothing depends on cascade".
-- Its detections loop is a LITERAL list:
--
--     FOREACH v_tbl IN ARRAY ARRAY['distress_detections','health_detections'] LOOP
--
-- 144 adds a THIRD audit table to that subtree, `symptom_detections`, and this list does not know
-- about it. What that actually costs today is small but real:
--   * every row this backend writes HAS an event_id (the insert is gated on it,
--     src/routes/classifyUpdate.ts:594), and the FK is ON DELETE CASCADE, so deleting the events
--     one statement later does remove them;
--   * but the reset's report would silently omit the table, the removal would depend on exactly
--     the cascade this function refuses to depend on, and a row with a NULL event_id — the column
--     is nullable, mirroring distress_detections — would survive a FULL reset forever.
-- So the gap is in the contract, not yet in the data.
--
-- WHY A SEPARATE BLOCK AND NOT THE ARRAY. `symptom_detections` has NO child_id column (there is no
-- child in this layer by construction), and the loop's shared statement is
-- `WHERE user_id = $1 OR child_id = ANY($2)` — adding the table to the array would raise 42703 on
-- every reset. The new block is user-keyed only, guarded by to_regclass, counted the same way, and
-- placed in the same step 1, immediately before the events are deleted.
--
-- WHAT CHANGES: ten lines inside one function body. NOTHING ELSE — same signature, same
-- SECURITY DEFINER, same search_path, same privileges (re-granted below because they are cheap to
-- restate and a DROP would have discarded them), no other statement touched, no table altered.
--
-- REQUIRES 144 first: the PRE-CHECK refuses to run until `symptom_detections` exists, so the
-- order cannot be got wrong. (The body itself is to_regclass-guarded, so it is safe either way —
-- the gate is about not shipping a no-op.)
--
-- THE GUARD IS AN EXACT md5 OF THE WHOLE LIVE BODY, never a substring (CLAUDE.md: 118 reverted 115
-- for three days behind a `prosrc LIKE` check that two different bodies both satisfied). ONE known
-- version is accepted:
--     127's, md5(replace(prosrc, chr(13), '')) = 7e1e60942f0eb69381ebc06bc2639e9c  (10,914 chars)
-- MEASURED READ-ONLY ON ALL THREE PROJECTS 2026-12-06: financial, onward and Moosii all carry
-- exactly that body, so one expected value covers every apply. The file this migration was built
-- from is migrations/127_test_accounts.sql in git, whose body hashes to the same value — what runs
-- below is 127's text plus the insertion, not a retyping.
-- AFTER: md5 = 6f18457ca39086c8466441d995c25166 (11,649 chars), asserted by the VERIFY.
--
-- HOW (psql only, no parameters):
--   psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/145_reset_test_account_symptoms.sql
-- Idempotent: a re-run finds the NEW md5 and the PRE-CHECK reports it as already applied, without
-- rewriting the function.
-- APPLY ORDER (when it has a go): FINANCIAL -> ONWARD -> MOOSII, each on its own go, 144 first.
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_live   text;
  v_n      int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii', 'financial', 'onward') THEN
    RAISE EXCEPTION '145 PRE-CHECK: app_settings.domain is %, expected one of moosii|financial|onward',
      coalesce(v_domain, '(null)');
  END IF;

  IF to_regclass('public.symptom_detections') IS NULL THEN
    RAISE EXCEPTION '145 PRE-CHECK: public.symptom_detections does not exist — apply 144 on this project first (this file would otherwise install a no-op)';
  END IF;

  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_n <> 1 THEN
    RAISE EXCEPTION '145 PRE-CHECK: expected exactly 1 public.reset_test_account, found % — stop and look (127 is the only file that creates it)', v_n;
  END IF;

  SELECT md5(replace(p.prosrc, chr(13), '')) INTO v_live
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';

  IF v_live = '6f18457ca39086c8466441d995c25166' THEN
    RAISE EXCEPTION '145 PRE-CHECK: this migration is ALREADY APPLIED here (body md5 %) — nothing to do', v_live;
  END IF;
  IF v_live IS DISTINCT FROM '7e1e60942f0eb69381ebc06bc2639e9c' THEN
    RAISE EXCEPTION '145 PRE-CHECK: the live reset_test_account body is md5 %, which is NOT the one known version this file was built from (127: 7e1e60942f0eb69381ebc06bc2639e9c). REFUSING to overwrite a body nobody has read — diff it by hand first (SELECT prosrc FROM pg_proc ...).', v_live;
  END IF;

  RAISE NOTICE '145 PRE-CHECK ok: domain=%, symptom_detections present (144 applied), exactly 1 reset_test_account and its body is 127''s known version (md5 %)',
    v_domain, v_live;
END $pre$;

-- ---- the replacement: 127's body, plus one guarded user-keyed DELETE ----------------------
CREATE OR REPLACE FUNCTION public.reset_test_account(p_user uuid, p_depth text, p_actor uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_flag     boolean;
  v_kids     uuid[];
  v_deleted  jsonb := '{}'::jsonb;
  v_n        bigint;
  v_tbl      text;
  v_col      text;
  v_pair     text[];
  -- ACTIVITY depth: what the parent DID. {table, user-keyed column}
  v_activity text[][] := ARRAY[
    ['moosie_awards','user_id'],
    ['completed_items','user_id'],
    ['user_lesson_progress','user_id'],
    ['user_segement_track','user_id'],
    ['starred_items','user id'],
    ['user_activity_followups','user_id'],
    ['user_questionnaire_progress','user_id'],
    ['questionnaire_user_answers','user_id'],
    ['user_mlp','user_id'],
    ['user_mlp_v2','user_id'],
    ['user_mlp_bs_backup','user_id'],
    ['user_mlp_mods','user_id'],
    ['user_track_activations','user_id'],
    ['user_template_history','user_id'],
    ['notifications','user_id'],
    ['notification_log','user_id'],
    ['user_tag','user_id'],
    ['quiz_user_progress', NULL]          -- NULL column = known to have no user key; skipped, reported
  ];
  -- FULL depth, additionally: onboarding. `children` is handled separately, after its child rows.
  v_onboarding text[][] := ARRAY[
    ['user_demographic_responses','user_id'],
    ['user_configurations','user_id'],
    ['user_settings','user_id'],
    ['user_tracks','user_id'],
    ['user_track_weights','user_id']
  ];
BEGIN
  IF p_depth IS NULL OR p_depth NOT IN ('activity','full') THEN
    RAISE EXCEPTION 'reset_test_account: depth must be activity or full, got %', coalesce(p_depth,'(null)')
      USING ERRCODE = 'check_violation', HINT = 'bad_depth';
  END IF;

  SELECT u.is_test_account INTO v_flag FROM public."user" u WHERE u.id = p_user;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  -- THE SAFETY INTERLOCK. A reset is only ever possible against a deliberately flagged account.
  IF NOT coalesce(v_flag, false) THEN
    RAISE EXCEPTION 'reset_test_account: user % is not a test account', p_user
      USING ERRCODE = 'check_violation', HINT = 'not_test_account';
  END IF;

  -- CAPABILITY, as in set_test_account: p_actor or nothing.
  IF p_actor IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public."user" a WHERE a.id = p_actor AND a.role = 'super_admin') THEN
    RAISE EXCEPTION 'reset_test_account: actor % is not a super_admin', p_actor
      USING ERRCODE = 'check_violation', HINT = 'test_account_not_permitted';
  END IF;

  SELECT coalesce(array_agg(c.id), '{}'::uuid[]) INTO v_kids
    FROM public.children c WHERE c.parent_id = p_user;

  -- ---- 1. the classify subtree, explicitly: signals -> detections -> events ----------------
  -- user_update_signals has no user key at all (only event_id), and the detections are keyed by
  -- BOTH user_id and child_id. Deleting the events would cascade all three (016/025/081), but we
  -- delete them by hand so the counts are reported and nothing depends on cascade (invariant 5's
  -- lesson). Child-keyed rows are removed by child_id as well, because child_milestones and the
  -- detections carry NO FK to children -- deleting a child would orphan them, not fail.
  IF to_regclass('public.user_update_signals') IS NOT NULL THEN
    DELETE FROM public.user_update_signals s
     WHERE s.event_id IN (SELECT e.id FROM public.user_update_events e
                           WHERE e.user_id = p_user OR e.child_id = ANY(v_kids));
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_update_signals', v_n);
  END IF;

  FOREACH v_tbl IN ARRAY ARRAY['distress_detections','health_detections'] LOOP
    IF to_regclass('public.' || quote_ident(v_tbl)) IS NOT NULL THEN
      EXECUTE format('DELETE FROM public.%I WHERE user_id = $1 OR child_id = ANY($2)', v_tbl)
        USING p_user, v_kids;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_deleted := v_deleted || jsonb_build_object(v_tbl, v_n);
    END IF;
  END LOOP;

  -- symptom_detections (migration 144): user-keyed ONLY -- there is no child_id on it by
  -- construction, so it cannot join the loop above (the shared WHERE names child_id). Deleted BY
  -- NAME and COUNTED, not left to the FK cascade from user_update_events: the cascade reaches only
  -- rows whose event_id is set, and this function deliberately depends on no cascade anywhere
  -- (invariant 5's lesson, and the reason the two detections above are deleted by hand too).
  IF to_regclass('public.symptom_detections') IS NOT NULL THEN
    DELETE FROM public.symptom_detections d WHERE d.user_id = p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('symptom_detections', v_n);
  END IF;

  IF to_regclass('public.user_update_events') IS NOT NULL THEN
    DELETE FROM public.user_update_events e WHERE e.user_id = p_user OR e.child_id = ANY(v_kids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_update_events', v_n);
  END IF;

  -- child_milestones: child-keyed only, no FK (019). "Milestone facts" in the brief's wording.
  IF to_regclass('public.child_milestones') IS NOT NULL THEN
    DELETE FROM public.child_milestones m WHERE m.child_id = ANY(v_kids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('child_milestones', v_n);
  END IF;

  -- ---- 2. the plain user-keyed activity tables, leaf-first ---------------------------------
  FOREACH v_pair SLICE 1 IN ARRAY v_activity LOOP
    v_tbl := v_pair[1];
    v_col := v_pair[2];
    IF to_regclass('public.' || quote_ident(v_tbl)) IS NULL THEN
      CONTINUE;                                        -- absent on this project
    END IF;
    IF v_col IS NULL THEN
      -- quiz_user_progress has NO user column (FINDINGS-test-mode.md section B1): it cannot be
      -- reset per user and must not be emptied wholesale. Reported so the gap stays visible.
      v_deleted := v_deleted || jsonb_build_object(v_tbl, 'skipped_no_user_column');
      CONTINUE;
    END IF;
    EXECUTE format('DELETE FROM public.%I WHERE %I = $1', v_tbl, v_col) USING p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object(v_tbl, v_n);
  END LOOP;

  -- ---- 3. facts, by SOURCE ------------------------------------------------------------------
  -- One table, six provenances (101, 104). 'derived' and 'manual' are what the parent produced.
  -- 'seed' is the demo outcome story and is NEVER deleted at either depth; 'platform_api' (the
  -- partner intake) and 'estimated' survive an activity reset because they are not parent actions.
  -- user_activity_followups.verified_fact_id is ON DELETE SET NULL, and the followups are already
  -- gone by now anyway, so no ordering hazard either way.
  IF to_regclass('public.user_facts') IS NOT NULL THEN
    DELETE FROM public.user_facts f
     WHERE f.user_id = p_user
       AND f.source IN ('derived','manual');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_facts_derived_manual', v_n);
  END IF;

  -- ---- 4. the moosies balance --------------------------------------------------------------
  -- moosie_awards rows were deleted in step 2. The ledger is the source of truth and
  -- "user".moosies is its running total (111), so it must be zeroed explicitly -- the award
  -- trigger fires on INSERT only and nothing reverses it on DELETE. `moosies` is deliberately NOT
  -- in the denylist below.
  UPDATE public."user" SET moosies = 0 WHERE id = p_user AND moosies <> 0;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_deleted := v_deleted || jsonb_build_object('user_moosies_zeroed', v_n);

  -- ---- 5. FULL depth only ------------------------------------------------------------------
  IF p_depth = 'full' THEN
    FOREACH v_pair SLICE 1 IN ARRAY v_onboarding LOOP
      v_tbl := v_pair[1];
      v_col := v_pair[2];
      IF to_regclass('public.' || quote_ident(v_tbl)) IS NULL THEN CONTINUE; END IF;
      EXECUTE format('DELETE FROM public.%I WHERE %I = $1', v_tbl, v_col) USING p_user;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_deleted := v_deleted || jsonb_build_object(v_tbl, v_n);
    END LOOP;

    -- facts that are not parent actions, but are onboarding-shaped. 'seed' still excluded.
    IF to_regclass('public.user_facts') IS NOT NULL THEN
      DELETE FROM public.user_facts f
       WHERE f.user_id = p_user
         AND f.source IN ('platform_api','estimated');
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_deleted := v_deleted || jsonb_build_object('user_facts_platform_estimated', v_n);
    END IF;

    -- children LAST of the deletes: their child-keyed rows went in step 1, and those tables carry
    -- no FK to children, so this order is about not leaving orphans rather than about 23503.
    DELETE FROM public.children c WHERE c.parent_id = p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('children', v_n);

    -- The "user" row: onboarding columns only.
    --
    -- DENYLIST, never written by this function at either depth:
    --   id, email, role, can_review_editorial, can_approve_clinical, can_publish, is_verified,
    --   auth_provider, is_test_account.
    -- That is what keeps Mark's and Michelle's super_admin CMS logins intact through a reset.
    --
    -- onboarding_complete is set to FALSE and never NULL: moosii-rn coerces a NULL to `true`
    -- (`onboarding_complete ?? true`, src/hooks/useUserProfile.ts:42), so a NULL here would read as
    -- "already onboarded" and silently turn a full reset into an activity one. Step (f) below makes
    -- that structurally impossible as well.
    --
    -- NOT NULL columns must go back to their DEFAULT, never to NULL. Measured on both projects
    -- 2026-11-17: `birth_date` is NOT NULL DEFAULT now() and `name` is nullable DEFAULT ''. The
    -- first version of this function nulled birth_date and raised 23502 on every real account --
    -- caught by docs/drafts/127-test-accounts (the fixture has a profile; an empty table would
    -- have hidden it). `SET col = DEFAULT` keeps this correct even if a default changes later.
    --
    -- daily_reminder_time is deliberately LEFT ALONE: NOT NULL with NO default, so there is
    -- nothing to reset it to. Notification preferences, fcm_token and user_offset are
    -- device/consent settings, not onboarding, and are also left.
    UPDATE public."user" SET
        onboarding_complete          = false,   -- explicit false, never NULL (see above)
        has_seen_mlp_intro           = false,
        has_seen_lesson_intro        = false,
        has_seen_questionnaire_intro = false,
        birth_date      = DEFAULT,              -- NOT NULL DEFAULT now()
        name            = DEFAULT,              -- DEFAULT ''::text
        display_name    = NULL,
        gender          = NULL,
        birth_month     = NULL,
        birth_year      = NULL,
        parenting_status = NULL,
        financials      = NULL,
        image_url       = NULL,
        image_blur_hash = NULL,
        phone           = NULL,
        region          = NULL
      WHERE id = p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_onboarding_cleared', v_n);
  END IF;

  -- ---- 6. audit, same transaction ----------------------------------------------------------
  INSERT INTO public.test_account_events (user_id, action, actor_id, actor_role, detail)
  VALUES (p_user,
          'reset_' || p_depth,
          p_actor,
          coalesce((SELECT a.role FROM public."user" a WHERE a.id = p_actor), coalesce(auth.role(), 'service')),
          v_deleted);

  RETURN jsonb_build_object('found', true, 'depth', p_depth, 'deleted', v_deleted);
END $$;

-- CREATE OR REPLACE keeps existing privileges (only a DROP discards them); restated so this file
-- stands alone and matches 127 exactly.
REVOKE ALL ON FUNCTION public.reset_test_account(uuid, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_test_account(uuid, text, uuid) TO service_role;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_md5    text;
  v_src    text;
  v_def    boolean;
  v_cfg    text[];
  v_args   text;
  v_pub    boolean;
  v_svc    boolean;
BEGIN
  SELECT md5(replace(p.prosrc, chr(13), '')), p.prosrc, p.prosecdef, p.proconfig,
         pg_get_function_identity_arguments(p.oid)
    INTO v_md5, v_src, v_def, v_cfg, v_args
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';

  IF v_md5 IS DISTINCT FROM '6f18457ca39086c8466441d995c25166' THEN
    RAISE EXCEPTION '145 VERIFY: the new body is md5 %, expected 6f18457ca39086c8466441d995c25166 — the text that ran is not the text in this file', v_md5;
  END IF;

  -- The one thing this file exists to add, present exactly once...
  IF (length(v_src) - length(replace(v_src, 'DELETE FROM public.symptom_detections', ''))) / length('DELETE FROM public.symptom_detections') <> 1 THEN
    RAISE EXCEPTION '145 VERIFY: the symptom_detections DELETE does not appear exactly once in the body';
  END IF;
  IF strpos(v_src, 'jsonb_build_object(''symptom_detections'', v_n)') = 0 THEN
    RAISE EXCEPTION '145 VERIFY: the reset report does not count symptom_detections — a silent removal is the thing this file fixes';
  END IF;
  -- ...and the two it must NOT have disturbed.
  IF strpos(v_src, 'ARRAY[''distress_detections'',''health_detections'']') = 0 THEN
    RAISE EXCEPTION '145 VERIFY: the distress/health detections loop is gone — this file must add a table, never remove one';
  END IF;

  -- Signature, SECURITY DEFINER, search_path and privileges: all unchanged from 127.
  IF v_args IS DISTINCT FROM 'p_user uuid, p_depth text, p_actor uuid' THEN
    RAISE EXCEPTION '145 VERIFY: the identity arguments changed to (%) — every caller binds by signature', v_args;
  END IF;
  IF NOT v_def THEN
    RAISE EXCEPTION '145 VERIFY: the function is no longer SECURITY DEFINER';
  END IF;
  IF v_cfg IS NULL OR NOT ('search_path=public, pg_temp' = ANY(v_cfg)) THEN
    RAISE EXCEPTION '145 VERIFY: search_path is no longer pinned to public, pg_temp (proconfig %)', v_cfg;
  END IF;
  v_pub := has_function_privilege('authenticated', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE')
        OR has_function_privilege('anon',          'public.reset_test_account(uuid,text,uuid)', 'EXECUTE');
  v_svc := has_function_privilege('service_role',  'public.reset_test_account(uuid,text,uuid)', 'EXECUTE');
  IF v_pub THEN
    RAISE EXCEPTION '145 VERIFY: anon or authenticated can EXECUTE reset_test_account — PostgREST exposes public, and this function wipes a user';
  END IF;
  IF NOT v_svc THEN
    RAISE EXCEPTION '145 VERIFY: service_role cannot EXECUTE reset_test_account — the backend would fail';
  END IF;

  RAISE NOTICE '145 VERIFY ok: reset_test_account body md5 % (was 7e1e60942f0eb69381ebc06bc2639e9c); the symptom_detections DELETE appears exactly once and is counted in the report; the distress/health loop is untouched; signature, SECURITY DEFINER, search_path and privileges (service_role only) all unchanged.', v_md5;
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: a full or activity reset of a flagged test account reports a
-- `symptom_detections` count alongside `distress_detections` and `health_detections`, and removes
-- those rows by user_id whether or not they carry an event_id.
-- READ-BACK (read-only):
--   SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--    WHERE n.nspname='public' AND p.proname='reset_test_account';   -- 6f18457ca39086c8466441d995c25166
-- UNDO: re-apply migrations/127_test_accounts.sql section (e) — the body in git is the prior
-- version, md5 7e1e60942f0eb69381ebc06bc2639e9c.
-- ---------------------------------------------------------------------------
