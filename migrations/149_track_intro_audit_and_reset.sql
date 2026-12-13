-- ============================================================================
-- 149: track intros -- content_approvals accepts 'track_intro'; reset_test_account clears
--      user_track_intro_seen
--   SHARED (moosii | financial | onward)   -- DRAFT (pending review, then apply)
--   CLASS: *** REVIEW REQUIRED *** -- it replaces a CHECK on the approval audit table and it
--   REPLACES public.reset_test_account (the fourth time: 145, 146, 147, now 149).
-- ============================================================================
-- Identical on all three projects, onward included. No per-domain branch, no rows written.
--
-- 1. content_approvals.entity_type gains 'track_intro'. The new list is a strict SUPERSET of 126's,
--    so no existing row can fail it. Until this is applied, approve_track_intro (148) fails whole
--    on its audit insert: no intro can be approved without its audit row.
-- 2. reset_test_account gains ONE line, ['user_track_intro_seen','user_id'] in v_activity. Step 2
--    of the reset runs that array at `activity` AND at `full`, so one entry covers both depths.
--    The reset never deletes the "user" row, so the table's ON DELETE CASCADE would never fire:
--    left out, a reset account would keep its "seen" rows and never be shown an intro again.
--    The body below was built FROM 147's committed text plus that line, not re-typed.
--
-- REQUIRES 148. NOT re-runnable: the PRE-CHECK demands the exact prior versions.
-- HOW: psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/149_track_intro_audit_and_reset.sql
-- APPLY ORDER: FINANCIAL -> ONWARD -> MOOSII, each on its own go.
--
-- UNDO: restore reset_test_account from migration 147 (the body in git), then re-add the CHECK
--   without 'track_intro' -- which is refused while any 'track_intro' audit row exists. The audit
--   is append-only, so in practice leave the CHECK in place; the wider list harms nothing.
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_n      int;
  v_def    text;
  v_md5    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '149 PRE-CHECK: app_settings.domain is % -- expected financial | onward | moosii',
      coalesce(quote_literal(v_domain), '(absent)');
  END IF;

  IF to_regclass('public.user_track_intro_seen') IS NULL OR to_regclass('public.track_intros') IS NULL THEN
    RAISE EXCEPTION '149 PRE-CHECK: track_intros and/or user_track_intro_seen are missing -- apply 148 first';
  END IF;

  -- The live CHECK must be exactly 126's list (read on all three, PG 15 and 17, 2026-12-13).
  SELECT pg_get_constraintdef(k.oid) INTO v_def FROM pg_constraint k
   WHERE k.conrelid = 'public.content_approvals'::regclass
     AND k.conname = 'content_approvals_entity_type_check';
  IF v_def IS DISTINCT FROM
     'CHECK ((entity_type = ANY (ARRAY[''segment''::text, ''image''::text, ''quiz''::text, ''questionnaire''::text, ''lesson''::text, ''sub_segment''::text, ''track''::text])))' THEN
    RAISE EXCEPTION '149 PRE-CHECK: content_approvals_entity_type_check is not 126''s definition. REFUSING to replace it. Live: %',
      coalesce(v_def, '(absent)');
  END IF;

  -- The function-replacement guard (CLAUDE.md): an EXACT md5 of the whole live body.
  SELECT count(*), min(md5(replace(p.prosrc, chr(13), ''))) INTO v_n, v_md5
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_n <> 1 THEN
    RAISE EXCEPTION '149 PRE-CHECK: expected exactly 1 public.reset_test_account, found %', v_n;
  END IF;
  IF v_md5 <> '7ce795a32d42c6b57727bef821f1f4f6' THEN
    RAISE EXCEPTION '149 PRE-CHECK: reset_test_account body md5 is % -- expected 7ce795a32d42c6b57727bef821f1f4f6 (147). REFUSING to overwrite an unknown body', v_md5;
  END IF;

  RAISE NOTICE '149 PRE-CHECK ok: domain=%, 148 present, entity_type CHECK is 126''s, reset_test_account is 147''s', v_domain;
END
$pre$;

-- ---- 1. content_approvals.entity_type -------------------------------------------------------
ALTER TABLE public.content_approvals DROP CONSTRAINT content_approvals_entity_type_check;
ALTER TABLE public.content_approvals
  ADD CONSTRAINT content_approvals_entity_type_check
  CHECK (entity_type = ANY (ARRAY['segment','image','quiz','questionnaire','lesson',
                                  'sub_segment','track','track_intro']));

-- ---- 2. reset_test_account: 147's body plus ONE line in v_activity ---------------------------
CREATE OR REPLACE FUNCTION public.reset_test_account(p_user uuid, p_depth text, p_actor uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $reset$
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
    ['user_activity_events','user_id'],   -- 146: the app-activity log; BOTH depths
    ['user_onboarding_asks','user_id'],   -- 147: delayed-onboarding ask counter; BOTH depths
    ['user_track_intro_seen','user_id'],  -- 149: which track intros the parent has seen; BOTH depths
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
END $reset$;

REVOKE ALL ON FUNCTION public.reset_test_account(uuid,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_test_account(uuid,text,uuid) TO service_role;

-- ---- VERIFY --------------------------------------------------------------------------------
DO $verify$
DECLARE
  v_def text;
  v_md5 text;
  v_oid oid := 'public.reset_test_account(uuid,text,uuid)'::regprocedure;
BEGIN
  SELECT pg_get_constraintdef(k.oid) INTO v_def FROM pg_constraint k
   WHERE k.conrelid = 'public.content_approvals'::regclass AND k.convalidated
     AND k.conname = 'content_approvals_entity_type_check';
  IF v_def IS DISTINCT FROM
     'CHECK ((entity_type = ANY (ARRAY[''segment''::text, ''image''::text, ''quiz''::text, ''questionnaire''::text, ''lesson''::text, ''sub_segment''::text, ''track''::text, ''track_intro''::text])))' THEN
    RAISE EXCEPTION '149 VERIFY: content_approvals_entity_type_check is %', coalesce(v_def, '(absent or not validated)');
  END IF;

  SELECT md5(replace(p.prosrc, chr(13), '')) INTO v_md5 FROM pg_proc p WHERE p.oid = v_oid;
  IF v_md5 <> '7b9bcfcb2981edbc315fa97b9aa6cb37' THEN
    RAISE EXCEPTION '149 VERIFY: reset_test_account body md5 is %, expected 7b9bcfcb2981edbc315fa97b9aa6cb37', v_md5;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = v_oid AND p.prosecdef
                  AND p.prosrc LIKE '%[''user_track_intro_seen'',''user_id'']%') THEN
    RAISE EXCEPTION '149 VERIFY: reset_test_account is not SECURITY DEFINER, or does not name user_track_intro_seen';
  END IF;
  IF has_function_privilege('anon', v_oid, 'EXECUTE') OR has_function_privilege('authenticated', v_oid, 'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) x WHERE p.oid = v_oid AND x.grantee = 0) THEN
    RAISE EXCEPTION '149 VERIFY: a client role or PUBLIC can execute reset_test_account';
  END IF;
  IF NOT has_function_privilege('service_role', v_oid, 'EXECUTE') THEN
    RAISE EXCEPTION '149 VERIFY: service_role cannot execute reset_test_account';
  END IF;

  RAISE NOTICE '149 VERIFY ok: content_approvals accepts track_intro; reset_test_account body md5 7b9bcfcb2981edbc315fa97b9aa6cb37 (was 7ce795a32d42c6b57727bef821f1f4f6) clears user_track_intro_seen at both depths; EXECUTE is service_role only';
END
$verify$;

COMMIT;
