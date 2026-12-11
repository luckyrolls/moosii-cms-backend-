-- ============================================================================
-- 146: the app-activity log -- user_activity_events + log_activity_event()
--   SHARED (moosii | financial | onward)   -- DRAFT (pending apply)
--   CLASS: *** REVIEW REQUIRED *** -- it GRANTS EXECUTE to `authenticated` on a new
--   SECURITY DEFINER function, and it REPLACES public.reset_test_account.
-- ============================================================================
-- ALL THREE PROJECTS, ONWARD INCLUDED, GET THE IDENTICAL TABLE AND FUNCTION. There is no
-- per-domain branch anywhere in this file: the table is empty on apply, the function is inert
-- until an app calls it, and onward is not special-cased.
--
-- WHY (backlog, quoted in Mark's brief 2026-12-11): "App-user activity log: one append-only
-- table (app opened, lesson opened, questionnaire opened), no client policies, written only
-- through a SECURITY DEFINER function the app calls directly on Supabase; user from auth.uid(),
-- server timestamp, event type allow-listed by CHECK."
--
-- The gap this fills (docs/FINDINGS-activity-log.md, 2026-12-11): NOTHING records an app open,
-- a session or a last-active time. The only last-active signal in existence is
-- auth.users.last_sign_in_at, which moves on token refresh, and `user_mlp.created_at` is
-- re-stamped for EVERY user by any `rebuild_mlp scope:all` -- so neither can answer "when was
-- this parent last here".
--
-- THE HOUSE PATTERN THIS FOLLOWS is user_activity_followups (113): RLS on, NO policy, table
-- privileges revoked from the client, rows written ONLY by a function. The difference, and it is
-- deliberate: 113's writers are `EXECUTE service_role` (the backend calls them), while this
-- function is `EXECUTE authenticated` because the APP calls it directly on Supabase with no
-- backend hop. The precedent for an authenticated-executable function is
-- activity_followup_limits() (113), which grants authenticated AND service_role.
--
-- WHAT THIS TABLE MUST NEVER DO: feed distress or symptom detection, or any clinical
-- inference. It records that a screen was opened, never anything a person wrote. It has NO
-- free-text column by construction, and the comment on the table says so.
--
-- NOTHING READS IT YET. No view, no report, no endpoint, no MLP input (invariants 1 and 8 are
-- untouched -- this table is not in mlp_item_pool or user_active_tracks_for_user).
--
-- HOW (psql only, no parameters):
--   psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/146_user_activity_events.sql
-- Idempotent on the table (CREATE TABLE IF NOT EXISTS + a shape assertion in the PRE-CHECK).
-- APPLY ORDER: FINANCIAL -> ONWARD -> MOOSII, each on its own go.
--
-- UNDO:
--   DROP FUNCTION public.log_activity_event(text,uuid,uuid,text,text);
--   DROP TABLE public.user_activity_events;
--   -- and restore reset_test_account from migration 145 (the body in git is the prior version).
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain  text;
  v_n       int;
  v_cols    int;
  v_md5     text;
  v_applied boolean := false;
BEGIN
  -- The EXACT stored values are lowercase on all three projects (measured read-only
  -- 2026-12-11): 'financial', 'onward', 'moosii'. The brief said 'Moosii'; the stored value is
  -- 'moosii', and a capitalised literal here would RAISE on the Moosii apply.
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '146 PRE-CHECK: app_settings.domain is % -- expected financial | onward | moosii',
      coalesce(quote_literal(v_domain), '(absent)');
  END IF;

  -- FK targets must exist before the table is created.
  IF to_regclass('auth.users') IS NULL THEN
    RAISE EXCEPTION '146 PRE-CHECK: auth.users is missing -- it is the user_id FK target';
  END IF;
  IF to_regclass('public.lessons') IS NULL OR to_regclass('public.questionnaire') IS NULL THEN
    RAISE EXCEPTION '146 PRE-CHECK: lessons and/or questionnaire are missing -- both are FK targets';
  END IF;

  -- A half-made table is caught, never silently accepted.
  IF to_regclass('public.user_activity_events') IS NOT NULL THEN
    SELECT count(*) INTO v_cols FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'user_activity_events';
    IF v_cols <> 8 THEN
      RAISE EXCEPTION '146 PRE-CHECK: user_activity_events already exists with % columns, expected 8', v_cols;
    END IF;
  END IF;

  -- THE FUNCTION-REPLACEMENT GUARD (CLAUDE.md): an EXACT md5 of the WHOLE live body, never a
  -- substring. 118 reverted 115 for three days behind a `prosrc LIKE` check that two different
  -- bodies both satisfied. ONE known prior version is accepted -- 145's, measured identical on
  -- financial, onward and Moosii on 2026-12-11 -- and a body already at the NEW md5 is reported
  -- as already applied rather than rewritten.
  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_n <> 1 THEN
    RAISE EXCEPTION '146 PRE-CHECK: expected exactly 1 public.reset_test_account, found %', v_n;
  END IF;
  SELECT md5(replace(p.prosrc, chr(13), '')) INTO v_md5
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_md5 = '5e8f72b1effdd7f4f7a614886305fa56' THEN
    v_applied := true;
  ELSIF v_md5 <> '6f18457ca39086c8466441d995c25166' THEN
    RAISE EXCEPTION '146 PRE-CHECK: reset_test_account body md5 is % -- expected 6f18457ca39086c8466441d995c25166 (145, the only known prior version) or 5e8f72b1effdd7f4f7a614886305fa56 (this file, already applied). REFUSING to overwrite an unknown body',
      v_md5;
  END IF;

  RAISE NOTICE '146 PRE-CHECK ok: domain=%, FK targets present, user_activity_events %, reset_test_account body %',
    v_domain,
    CASE WHEN to_regclass('public.user_activity_events') IS NULL THEN 'absent' ELSE 'already present (shape ok)' END,
    CASE WHEN v_applied THEN 'ALREADY at this file''s md5 (re-run)' ELSE 'is 145''s known version (md5 6f18457ca39086c8466441d995c25166)' END;
END
$pre$;

-- ---- 1. the table ---------------------------------------------------------------------------
-- APPEND-ONLY BY CONSTRUCTION: no UPDATE path exists for anyone but the table owner, and the
-- only writer is log_activity_event() below, which inserts and never updates.
CREATE TABLE IF NOT EXISTS public.user_activity_events (
  id               uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  -- THE HOUSE CONVENTION, per the design-partner review (2026-12-11): a per-user FK that must
  -- cover every signed-in user targets auth.users(id) -- 113's user_activity_followups does,
  -- 144's symptom_detections does, 076 set the convention and CLAUDE.md states it. public."user"
  -- only PARTIALLY covers the auth-uid space: an app parent may have no profile row, and such a
  -- parent is still a real auth.uid() who must be able to log an app_open. Targeting
  -- public."user" would fail 23503 for exactly those users -- the quietest, newest ones.
  user_id          uuid        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  event_type       text        NOT NULL,
  -- ON DELETE CASCADE matches 113 (user_activity_followups.lesson_id) and is also FORCED by the
  -- tying CHECK below: ON DELETE SET NULL would null the id a 'lesson_open' row requires and
  -- violate that CHECK on the delete. The consequence is deliberate and worth naming: deleting a
  -- lesson erases the record that it was ever opened. Keeping that history would need a denormalised
  -- copy of the id, which the brief rules out ("no free-text columns", no new reporting surface).
  lesson_id        uuid        NULL REFERENCES public.lessons(id) ON DELETE CASCADE,
  questionnaire_id uuid        NULL REFERENCES public.questionnaire(id) ON DELETE CASCADE,
  -- SERVER time only. The function takes no timestamp parameter, so a client cannot backdate.
  occurred_at      timestamptz NOT NULL DEFAULT now(),
  platform         text        NULL,
  app_version      text        NULL,

  CONSTRAINT user_activity_events_type_valid
    CHECK (event_type IN ('app_open', 'lesson_open', 'questionnaire_open')),
  CONSTRAINT user_activity_events_platform_valid
    CHECK (platform IS NULL OR platform IN ('ios', 'android', 'web')),
  -- Bounded, no free text: version-ish characters only, 1..32 of them. Inside the class '.', '+'
  -- and a trailing '-' are literal.
  CONSTRAINT user_activity_events_app_version_valid
    CHECK (app_version IS NULL OR app_version ~ '^[0-9A-Za-z.+-]{1,32}$'),
  -- The item must match the event: app_open carries NEITHER id, lesson_open carries ONLY
  -- lesson_id, questionnaire_open carries ONLY questionnaire_id.
  CONSTRAINT user_activity_events_item_matches_type
    CHECK (
      (event_type = 'app_open'           AND lesson_id IS NULL     AND questionnaire_id IS NULL)
   OR (event_type = 'lesson_open'        AND lesson_id IS NOT NULL AND questionnaire_id IS NULL)
   OR (event_type = 'questionnaire_open' AND lesson_id IS NULL     AND questionnaire_id IS NOT NULL)
    )
);

COMMENT ON TABLE public.user_activity_events IS
  'Append-only app-activity log (146): one row per app_open / lesson_open / questionnaire_open. '
  'Written ONLY by log_activity_event() (SECURITY DEFINER, EXECUTE authenticated); RLS on with NO '
  'policy, and the client holds no table privileges. NO FREE-TEXT COLUMN BY CONSTRUCTION. It MUST '
  'NEVER feed distress or symptom detection, or any clinical inference: it records that a screen '
  'was opened, never anything a person wrote. Nothing reads it yet -- no view, no report, no '
  'endpoint, and it is not an MLP input.';
COMMENT ON COLUMN public.user_activity_events.occurred_at IS
  'SERVER timestamp (now()) at the moment of the call. The function takes no timestamp parameter, so a client cannot backdate an event.';
COMMENT ON COLUMN public.user_activity_events.user_id IS
  'The caller, from auth.uid() inside log_activity_event -- never a parameter. FK to auth.users(id) '
  'ON DELETE CASCADE, the house convention (076/113/144), because it must cover every signed-in '
  'user including an app parent with no public."user" profile row.';

CREATE INDEX IF NOT EXISTS user_activity_events_user_occurred_idx
  ON public.user_activity_events (user_id, occurred_at DESC);

-- RLS ON, NO POLICY: backend/function-only, the same posture as distress_detections,
-- health_detections and symptom_detections. The REVOKEs undo Supabase's default grants to the
-- client roles on a NEW table -- moot under RLS-with-no-policy, but the repo's convention for a
-- non-client table and defence in depth if a policy is ever added by mistake.
ALTER TABLE public.user_activity_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.user_activity_events FROM PUBLIC, anon, authenticated;
-- service_role for parity with every other backend-only table (144): the function does not need
-- it (SECURITY DEFINER runs as the owner), but a future backend reader or teardown would.
GRANT SELECT, INSERT, DELETE ON TABLE public.user_activity_events TO service_role;

-- ---- 2. the writer --------------------------------------------------------------------------
-- The ONLY way a row is written. The app calls it directly on Supabase:
--   supabase.rpc('log_activity_event', { p_event_type: 'app_open', p_platform: 'ios' })
CREATE OR REPLACE FUNCTION public.log_activity_event(
  p_event_type      text,
  p_lesson_id       uuid DEFAULT NULL,
  p_questionnaire_id uuid DEFAULT NULL,
  p_platform        text DEFAULT NULL,
  p_app_version     text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $log$
DECLARE
  v_user uuid;
BEGIN
  -- The caller is the token, never a parameter (invariant 7's spirit: the actor comes from the
  -- verified identity). `auth` is schema-qualified because search_path is pinned to public.
  v_user := auth.uid();
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'activity_log:no_user: log_activity_event requires a signed-in caller'
      USING ERRCODE = '28000';
  END IF;

  -- Allow-listed here as well as by the table CHECK, so a bad call gets a named error instead of
  -- a raw 23514 reaching the app. The CHECK remains the authority.
  IF p_event_type IS NULL OR p_event_type NOT IN ('app_open', 'lesson_open', 'questionnaire_open') THEN
    RAISE EXCEPTION 'activity_log:bad_event_type: % is not one of app_open | lesson_open | questionnaire_open',
      coalesce(p_event_type, '(null)') USING ERRCODE = '22023';
  END IF;

  -- Argument validation runs BEFORE the app_open dedupe (design-partner review, 2026-12-11), so
  -- a bad argument always fails loudly instead of being swallowed as a suppressed-but-valid call
  -- inside the 30-minute window. Same rules as the table CHECKs, which remain the authority.
  IF p_platform IS NOT NULL AND p_platform NOT IN ('ios', 'android', 'web') THEN
    RAISE EXCEPTION 'activity_log:bad_platform: % is not one of ios | android | web', p_platform
      USING ERRCODE = '22023';
  END IF;
  IF p_app_version IS NOT NULL AND p_app_version !~ '^[0-9A-Za-z.+-]{1,32}$' THEN
    RAISE EXCEPTION 'activity_log:bad_app_version: % does not match ^[0-9A-Za-z.+-]{1,32}$',
      p_app_version USING ERRCODE = '22023';
  END IF;

  -- app_open: at most one row per user per 30 minutes. A rare double insert from two simultaneous
  -- calls is ACCEPTED (Mark, 2026-12-11) -- deliberately NO locking, no unique index, no advisory
  -- lock, so a cold start never blocks on this.
  IF p_event_type = 'app_open' THEN
    IF EXISTS (
      SELECT 1 FROM public.user_activity_events e
       WHERE e.user_id = v_user
         AND e.event_type = 'app_open'
         AND e.occurred_at > now() - interval '30 minutes'
    ) THEN
      RETURN false;
    END IF;
  END IF;

  INSERT INTO public.user_activity_events
    (user_id, event_type, lesson_id, questionnaire_id, platform, app_version)
  VALUES
    (v_user, p_event_type,
     CASE WHEN p_event_type = 'lesson_open'        THEN p_lesson_id        END,
     CASE WHEN p_event_type = 'questionnaire_open' THEN p_questionnaire_id END,
     p_platform, p_app_version);

  RETURN true;
END
$log$;

COMMENT ON FUNCTION public.log_activity_event(text,uuid,uuid,text,text) IS
  'Append one app-activity event for the CALLER (auth.uid()); returns true when a row was written. '
  'app_open is rate-limited to one row per user per 30 minutes and returns false when suppressed. '
  'occurred_at is always server now(). SECURITY DEFINER because user_activity_events has RLS on '
  'with no policy and the client holds no table privileges. Migration 146.';

-- EXECUTE: `authenticated` only, per the brief. Supabase grants EXECUTE on every NEW function to
-- PUBLIC, which is what the REVOKE removes (094's rule, applied the other way round: this one is
-- app-facing, so the grantee is authenticated rather than service_role).
REVOKE ALL ON FUNCTION public.log_activity_event(text,uuid,uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_activity_event(text,uuid,uuid,text,text) TO authenticated;

-- ---- 3. the test-account reset clears the new table at BOTH depths --------------------------
-- GENERATED FROM THE LIVE BODY, not from a migration file: the text below is the body psql read
-- out of pg_proc on 2026-12-11 (md5 6f18457ca39086c8466441d995c25166, identical on all three
-- projects, which is 145's version) with ONE line added to v_activity. Everything else -- the
-- signature, SECURITY DEFINER, the pinned search_path, the interlock, the denylist, every other
-- DELETE -- is byte-identical to what is running now.
--
-- ONE line covers BOTH depths: step 2 loops v_activity unconditionally, and 'full' runs step 2
-- and THEN v_onboarding, so an entry in v_activity is deleted at 'activity' AND at 'full'. The
-- v_onboarding array is for rows only a full reset should clear, which is not true of activity
-- events.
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

-- ---- VERIFY -- RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_n        int;
  v_rls      boolean;
  v_pol      int;
  v_rows     bigint;
  v_md5      text;
  v_secdef   boolean;
  v_bad      text;
  v_priv     text := '';
  v_cons     int;
BEGIN
  -- (a) the table: exists, 8 columns. The row count is REPORTED, never asserted: this file seeds
  -- nothing, but a re-run after the app has started logging must still pass.
  IF to_regclass('public.user_activity_events') IS NULL THEN
    RAISE EXCEPTION '146 VERIFY: user_activity_events does not exist';
  END IF;
  SELECT count(*) INTO v_n FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'user_activity_events';
  IF v_n <> 8 THEN RAISE EXCEPTION '146 VERIFY: user_activity_events has % columns, expected 8', v_n; END IF;
  EXECUTE 'SELECT count(*) FROM public.user_activity_events' INTO v_rows;

  -- (b) RLS on, ZERO policies
  SELECT c.relrowsecurity INTO v_rls FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = 'user_activity_events';
  IF NOT v_rls THEN RAISE EXCEPTION '146 VERIFY: RLS is NOT enabled on user_activity_events'; END IF;
  SELECT count(*) INTO v_pol FROM pg_policies
   WHERE schemaname = 'public' AND tablename = 'user_activity_events';
  IF v_pol <> 0 THEN
    RAISE EXCEPTION '146 VERIFY: user_activity_events carries % policy(ies), expected 0 (backend/function-only)', v_pol;
  END IF;

  -- (c) anon and authenticated hold NO table privilege at all, checked per privilege per role
  FOR v_bad IN
    SELECT r || ':' || p FROM unnest(ARRAY['anon','authenticated']) r
      CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
     WHERE has_table_privilege(r, 'public.user_activity_events', p)
  LOOP
    v_priv := v_priv || v_bad || ' ';
  END LOOP;
  IF v_priv <> '' THEN
    RAISE EXCEPTION '146 VERIFY: client roles hold table privileges they must not: %', v_priv;
  END IF;

  -- (d) the four semantic CHECKs are present AND validated
  SELECT count(*) INTO v_cons FROM pg_constraint
   WHERE conrelid = 'public.user_activity_events'::regclass AND contype = 'c' AND convalidated
     AND conname IN ('user_activity_events_type_valid','user_activity_events_platform_valid',
                     'user_activity_events_app_version_valid','user_activity_events_item_matches_type');
  IF v_cons <> 4 THEN
    RAISE EXCEPTION '146 VERIFY: % of 4 named CHECK constraints present and validated', v_cons;
  END IF;

  -- (e) the index
  IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'public'
                  AND tablename = 'user_activity_events'
                  AND indexname = 'user_activity_events_user_occurred_idx') THEN
    RAISE EXCEPTION '146 VERIFY: user_activity_events_user_occurred_idx is missing';
  END IF;

  -- (f) log_activity_event: exists once, SECURITY DEFINER, search_path pinned
  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'log_activity_event';
  IF v_n <> 1 THEN RAISE EXCEPTION '146 VERIFY: expected exactly 1 log_activity_event, found %', v_n; END IF;
  SELECT p.prosecdef INTO v_secdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'log_activity_event';
  IF NOT v_secdef THEN RAISE EXCEPTION '146 VERIFY: log_activity_event is NOT SECURITY DEFINER'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'log_activity_event'
                    AND 'search_path=public, pg_temp' = ANY(p.proconfig)) THEN
    RAISE EXCEPTION '146 VERIFY: log_activity_event does not pin search_path to public, pg_temp';
  END IF;

  -- (g) EXECUTE: authenticated YES; anon and PUBLIC NO
  IF NOT has_function_privilege('authenticated', 'public.log_activity_event(text,uuid,uuid,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION '146 VERIFY: authenticated CANNOT execute log_activity_event -- the app could not log anything';
  END IF;
  IF has_function_privilege('anon', 'public.log_activity_event(text,uuid,uuid,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION '146 VERIFY: anon CAN execute log_activity_event -- it must not';
  END IF;
  -- PUBLIC is grantee oid 0 in the ACL. A NULL proacl means DEFAULT privileges, which for a new
  -- function INCLUDE PUBLIC EXECUTE -- so a NULL acl is itself a failure here, not a pass.
  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND p.proname = 'log_activity_event' AND p.proacl IS NULL) THEN
    RAISE EXCEPTION '146 VERIFY: log_activity_event has default privileges (NULL acl) -- PUBLIC implicitly holds EXECUTE';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              CROSS JOIN aclexplode(p.proacl) a
              WHERE n.nspname = 'public' AND p.proname = 'log_activity_event'
                AND a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN
    RAISE EXCEPTION '146 VERIFY: PUBLIC still holds EXECUTE on log_activity_event';
  END IF;

  -- (h) the reset function: new body exact, and it NAMES the new table
  SELECT md5(replace(p.prosrc, chr(13), '')) INTO v_md5
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_md5 <> '5e8f72b1effdd7f4f7a614886305fa56' THEN
    RAISE EXCEPTION '146 VERIFY: reset_test_account body md5 is %, expected 5e8f72b1effdd7f4f7a614886305fa56', v_md5;
  END IF;
  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account'
     AND p.prosrc LIKE '%user_activity_events%';
  IF v_n <> 1 THEN
    RAISE EXCEPTION '146 VERIFY: the new reset_test_account body does NOT reference user_activity_events';
  END IF;
  -- it is in v_activity (both depths), and the older subtree is still there
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname = 'reset_test_account'
                  AND p.prosrc LIKE '%[''user_activity_events'',''user_id'']%') THEN
    RAISE EXCEPTION '146 VERIFY: user_activity_events is not in the v_activity array (it would then clear at neither depth)';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname = 'reset_test_account'
                  AND p.prosrc LIKE '%distress_detections%' AND p.prosrc LIKE '%symptom_detections%') THEN
    RAISE EXCEPTION '146 VERIFY: the classify subtree deletes are missing -- this file adds a table, it never removes one';
  END IF;
  -- signature, SECURITY DEFINER, search_path and privileges unchanged
  SELECT p.prosecdef INTO v_secdef FROM pg_proc p WHERE p.proname = 'reset_test_account';
  IF NOT v_secdef THEN RAISE EXCEPTION '146 VERIFY: reset_test_account is no longer SECURITY DEFINER'; END IF;
  IF has_function_privilege('authenticated', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION '146 VERIFY: a client role can execute reset_test_account';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION '146 VERIFY: service_role cannot execute reset_test_account';
  END IF;

  RAISE NOTICE '146 VERIFY ok: user_activity_events (8 cols) holds % row(s) (this file seeds none), with RLS on and 0 policies; anon and authenticated hold NO table privilege; 4 named CHECKs validated (type, platform, app_version, item-matches-type); the (user_id, occurred_at DESC) index present. log_activity_event is SECURITY DEFINER with search_path pinned, executable by authenticated and NOT by anon or PUBLIC. reset_test_account body md5 5e8f72b1effdd7f4f7a614886305fa56 (was 6f18457ca39086c8466441d995c25166) and now clears user_activity_events at BOTH depths via v_activity, with the classify subtree untouched. Nothing reads the table yet.', v_rows;
END
$ver$;

COMMIT;
