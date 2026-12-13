-- ============================================================================
-- 148: track intros -- track_intros, user_track_intro_seen, three app functions and two
--      CMS-side functions
--   SHARED (moosii | financial | onward)   -- DRAFT (pending apply)
--   CLASS: ADDITIVE -- new objects only; nothing existing is altered or replaced.
--   (It does grant EXECUTE to `authenticated` on three new SECURITY DEFINER functions.)
-- ============================================================================
-- WHAT. A "track intro" is a short parent-facing screen saying why a parent has a track and why it
-- matters. One row per track, written and approved in the CMS, shown by the app once per parent.
-- It is NOT tracks.description, which is an internal AI brief and is never shown to a parent.
--
-- WHY A SEPARATE TABLE and not columns on `tracks`: every signed-in user can read every column of
-- every `tracks` row, archived ones included, so a draft there would be public at once.
--
-- ONWARD GETS THE SAME SCHEMA AND NOTHING ELSE. No rows are seeded on ANY project and there is no
-- per-domain branch in this file.
--
-- ARCHIVE. tracks.archived_at is the whole test. The catalog mode switcher (128) hides a track by
-- setting archived_at too; mode_archived only records WHO archived it, so it is never read here.
--
-- DEPENDS ON 149 FOR APPROVAL. content_approvals.entity_type does not accept 'track_intro' until
-- 149 is applied. In between, drafts can be saved and read, and approve_track_intro fails WHOLE
-- (23514 on the audit insert, nothing approved) -- so no intro can reach a parent without its
-- audit row, and the app functions simply return nothing.
--
-- INVARIANTS: not an MLP input (1, 8 untouched -- user_active_tracks_for_user is CALLED, never
-- changed); actor comes from the JWT via the route, and the state change and its audit row are one
-- transaction (7).
--
-- HOW (psql only, no parameters; NOT re-runnable, the PRE-CHECK refuses an existing table):
--   psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/148_track_intros.sql
-- APPLY ORDER: FINANCIAL -> ONWARD -> MOOSII, each on its own go.
--
-- UNDO (undo 149 first if it is applied):
--   DROP FUNCTION public.my_track_intros(uuid[]);
--   DROP FUNCTION public.my_active_track_ids();
--   DROP FUNCTION public.mark_track_intro_seen(uuid);
--   DROP FUNCTION public.approve_track_intro(uuid, uuid, text);
--   DROP FUNCTION public.save_track_intro(uuid, text, text, uuid, text);
--   DROP TABLE public.user_track_intro_seen;
--   DROP TABLE public.track_intros;
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
BEGIN
  -- All three domains are accepted and get IDENTICAL objects. Onward gets the same schema and
  -- nothing else: no seed rows, no branch.
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '148 PRE-CHECK: app_settings.domain is % -- expected financial | onward | moosii',
      coalesce(quote_literal(v_domain), '(absent)');
  END IF;

  IF to_regclass('public.track_intros') IS NOT NULL THEN
    RAISE EXCEPTION '148 PRE-CHECK: public.track_intros already exists';
  END IF;
  IF to_regclass('public.user_track_intro_seen') IS NOT NULL THEN
    RAISE EXCEPTION '148 PRE-CHECK: public.user_track_intro_seen already exists';
  END IF;

  IF to_regclass('public.tracks') IS NULL OR to_regclass('public."user"') IS NULL
     OR to_regclass('public.content_approvals') IS NULL THEN
    RAISE EXCEPTION '148 PRE-CHECK: tracks, "user" and/or content_approvals are missing';
  END IF;
  IF to_regprocedure('public.user_active_tracks_for_user(uuid)') IS NULL THEN
    RAISE EXCEPTION '148 PRE-CHECK: user_active_tracks_for_user(uuid) is missing -- it is the only source of a parent''s active tracks';
  END IF;

  RAISE NOTICE '148 PRE-CHECK ok: domain=%, neither table exists', v_domain;
END
$pre$;

-- ---- 1. track_intros -----------------------------------------------------------------------
CREATE TABLE public.track_intros (
  track_id         uuid        NOT NULL,
  title            text        NOT NULL,
  body             text        NOT NULL,
  status           text        NOT NULL DEFAULT 'draft',
  approved_by      uuid        NULL,
  approved_at      timestamptz NULL,
  generated_job_id uuid        NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  updated_by       uuid        NULL,
  CONSTRAINT track_intros_pkey PRIMARY KEY (track_id),
  -- RESTRICT, like the other track config FKs (038/040): a track deletes only when bare.
  CONSTRAINT track_intros_track_id_fkey FOREIGN KEY (track_id)
    REFERENCES public.tracks(id) ON DELETE RESTRICT,
  CONSTRAINT track_intros_title_length CHECK (char_length(title) BETWEEN 1 AND 80),
  CONSTRAINT track_intros_body_length  CHECK (char_length(body)  BETWEEN 1 AND 1500),
  CONSTRAINT track_intros_status_valid CHECK (status IN ('draft', 'approved')),
  -- 'approved' exactly when BOTH stamps are present. A draft carrying one stamp is refused too.
  CONSTRAINT track_intros_approval_consistent CHECK (
    (status = 'approved' AND approved_by IS NOT NULL AND approved_at IS NOT NULL)
    OR (status = 'draft' AND approved_by IS NULL AND approved_at IS NULL)
  )
);

COMMENT ON TABLE public.track_intros IS
  'Parent-facing intro for a track: why the parent has it and why it matters. One row per track. '
  'Written ONLY by save_track_intro() and approve_track_intro(); parents read it ONLY through '
  'my_track_intros(), which serves approved intros of the caller''s own active, unarchived tracks. '
  'Not tracks.description, which is an internal AI brief. Migration 148.';
COMMENT ON COLUMN public.track_intros.body IS 'Markdown, 1-1500 characters.';
COMMENT ON COLUMN public.track_intros.generated_job_id IS
  'Provenance for AI drafting (a later slice). Deliberately no FK.';
COMMENT ON COLUMN public.track_intros.updated_at IS
  'Last change to the TEXT. Approving does not move it; see approved_at.';

ALTER TABLE public.track_intros ENABLE ROW LEVEL SECURITY;
-- Supabase's default privileges hand every new table to anon and authenticated; take it all back.
REVOKE ALL ON TABLE public.track_intros FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.track_intros TO authenticated;   -- RLS below narrows this to admins
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.track_intros TO service_role;

CREATE POLICY track_intros_select_admin ON public.track_intros
  FOR SELECT TO authenticated USING (public.is_admin());
-- No INSERT / UPDATE / DELETE policy: writes are service_role only, through the functions.

-- ---- 2. user_track_intro_seen --------------------------------------------------------------
CREATE TABLE public.user_track_intro_seen (
  user_id  uuid        NOT NULL,
  track_id uuid        NOT NULL,
  seen_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT user_track_intro_seen_pkey PRIMARY KEY (user_id, track_id),
  CONSTRAINT user_track_intro_seen_user_id_fkey FOREIGN KEY (user_id)
    REFERENCES public."user"(id) ON DELETE CASCADE,
  CONSTRAINT user_track_intro_seen_track_id_fkey FOREIGN KEY (track_id)
    REFERENCES public.tracks(id) ON DELETE CASCADE
);

COMMENT ON TABLE public.user_track_intro_seen IS
  'One row per parent per track whose intro they have seen. Written ONLY by '
  'mark_track_intro_seen(). Cleared at both depths by reset_test_account from migration 149 on. '
  'Migration 148.';

ALTER TABLE public.user_track_intro_seen ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.user_track_intro_seen FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_track_intro_seen TO service_role;

-- ---- 3. app functions: the caller is auth.uid(), never a parameter ---------------------------
CREATE FUNCTION public.my_active_track_ids()
RETURNS SETOF uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_user uuid := auth.uid();
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'track_intro:no_user' USING ERRCODE = '28000';
  END IF;
  -- The ONE resolver (invariant 8). It already drops archived tracks.
  RETURN QUERY SELECT a.track_id FROM public.user_active_tracks_for_user(v_user) a;
END
$fn$;

CREATE FUNCTION public.my_track_intros(p_track_ids uuid[] DEFAULT NULL)
RETURNS TABLE (track_id uuid, track_name text, title text, body text, seen boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_user uuid := auth.uid();
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'track_intro:no_user' USING ERRCODE = '28000';
  END IF;
  RETURN QUERY
  SELECT t.id, t.track_name, i.title, i.body,
         EXISTS (SELECT 1 FROM public.user_track_intro_seen s
                  WHERE s.user_id = v_user AND s.track_id = t.id)
    FROM public.user_active_tracks_for_user(v_user) a
    JOIN public.tracks t       ON t.id = a.track_id
    JOIN public.track_intros i ON i.track_id = t.id
   WHERE i.status = 'approved'
     AND t.archived_at IS NULL   -- the resolver does this too; stated so this function stands alone
     AND (p_track_ids IS NULL OR t.id = ANY (p_track_ids))
   ORDER BY a.weight DESC, t.id;
END
$fn$;

CREATE FUNCTION public.mark_track_intro_seen(p_track_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_user uuid := auth.uid();
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'track_intro:no_user' USING ERRCODE = '28000';
  END IF;
  INSERT INTO public.user_track_intro_seen (user_id, track_id)
  VALUES (v_user, p_track_id)
  ON CONFLICT DO NOTHING;
END
$fn$;

-- ---- 4. CMS-side functions: service_role only -----------------------------------------------
-- Both lock the TRACK row first, so a save and an approve on the same track cannot interleave --
-- including the first save, when there is no intro row yet to lock.
-- Refusals carry a stable HINT, which the route uses as the error code (the 126/127 convention).
CREATE FUNCTION public.save_track_intro(
  p_track_id uuid, p_title text, p_body text, p_actor_id uuid, p_actor_role text)
RETURNS public.track_intros
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_was_approved boolean;
  v_row          public.track_intros;
BEGIN
  IF p_actor_id IS NULL THEN
    RAISE EXCEPTION 'save_track_intro: an actor is required'
      USING ERRCODE = 'check_violation', HINT = 'track_intro_actor_required';
  END IF;

  PERFORM 1 FROM public.tracks t WHERE t.id = p_track_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'save_track_intro: no track %', p_track_id
      USING ERRCODE = 'check_violation', HINT = 'track_not_found';
  END IF;

  SELECT i.status = 'approved' INTO v_was_approved
    FROM public.track_intros i WHERE i.track_id = p_track_id;

  INSERT INTO public.track_intros AS i (track_id, title, body, status, updated_by)
  VALUES (p_track_id, p_title, p_body, 'draft', p_actor_id)
  ON CONFLICT ON CONSTRAINT track_intros_pkey DO UPDATE
     SET title       = EXCLUDED.title,
         body        = EXCLUDED.body,
         status      = 'draft',
         approved_by = NULL,
         approved_at = NULL,
         updated_at  = now(),
         updated_by  = EXCLUDED.updated_by
  RETURNING i.* INTO v_row;

  -- An edit that takes an approved intro away from parents is audited with it, or not made.
  IF coalesce(v_was_approved, false) THEN
    INSERT INTO public.content_approvals (entity_type, entity_id, action, actor_id, actor_role)
    VALUES ('track_intro', p_track_id, 'unapprove', p_actor_id, p_actor_role);
  END IF;

  RETURN v_row;
END
$fn$;

CREATE FUNCTION public.approve_track_intro(p_track_id uuid, p_actor_id uuid, p_actor_role text)
RETURNS public.track_intros
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_row public.track_intros;
BEGIN
  IF p_actor_id IS NULL THEN
    RAISE EXCEPTION 'approve_track_intro: an actor is required'
      USING ERRCODE = 'check_violation', HINT = 'track_intro_actor_required';
  END IF;

  PERFORM 1 FROM public.tracks t WHERE t.id = p_track_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approve_track_intro: no track %', p_track_id
      USING ERRCODE = 'check_violation', HINT = 'track_not_found';
  END IF;

  SELECT i.* INTO v_row FROM public.track_intros i WHERE i.track_id = p_track_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approve_track_intro: track % has no intro', p_track_id
      USING ERRCODE = 'check_violation', HINT = 'track_intro_missing';
  END IF;
  IF v_row.status = 'approved' THEN
    RAISE EXCEPTION 'approve_track_intro: the intro of track % is already approved', p_track_id
      USING ERRCODE = 'check_violation', HINT = 'track_intro_already_approved';
  END IF;

  UPDATE public.track_intros i
     SET status = 'approved', approved_by = p_actor_id, approved_at = now()
   WHERE i.track_id = p_track_id
  RETURNING i.* INTO v_row;

  -- Same transaction, no handler: if this insert fails, the approval does not happen.
  INSERT INTO public.content_approvals (entity_type, entity_id, action, actor_id, actor_role)
  VALUES ('track_intro', p_track_id, 'approve', p_actor_id, p_actor_role);

  RETURN v_row;
END
$fn$;

-- ---- 5. grants -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.my_active_track_ids()       FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.my_track_intros(uuid[])     FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mark_track_intro_seen(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_active_track_ids()       TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_track_intros(uuid[])     TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_track_intro_seen(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.save_track_intro(uuid, text, text, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.approve_track_intro(uuid, uuid, text)          FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.save_track_intro(uuid, text, text, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_track_intro(uuid, uuid, text)          TO service_role;

-- ---- VERIFY --------------------------------------------------------------------------------
DO $verify$
DECLARE
  v_t    text;
  v_c    text;
  v_n    int;
  v_fn   record;
  v_oid  oid;
  v_list text;
BEGIN
  FOREACH v_t IN ARRAY ARRAY['track_intros', 'user_track_intro_seen'] LOOP
    IF to_regclass('public.' || v_t) IS NULL THEN
      RAISE EXCEPTION '148 VERIFY: % does not exist', v_t;
    END IF;
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = to_regclass('public.' || v_t)) THEN
      RAISE EXCEPTION '148 VERIFY: RLS is NOT enabled on %', v_t;
    END IF;
    EXECUTE format('SELECT count(*) FROM public.%I', v_t) INTO v_n;
    IF v_n <> 0 THEN RAISE EXCEPTION '148 VERIFY: % holds % row(s); this file seeds none', v_t, v_n; END IF;
  END LOOP;

  -- every named constraint, present and validated
  FOREACH v_c IN ARRAY ARRAY[
    'track_intros_pkey', 'track_intros_track_id_fkey', 'track_intros_title_length',
    'track_intros_body_length', 'track_intros_status_valid', 'track_intros_approval_consistent',
    'user_track_intro_seen_pkey', 'user_track_intro_seen_user_id_fkey',
    'user_track_intro_seen_track_id_fkey'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_constraint k
                    WHERE k.conname = v_c AND k.convalidated
                      AND k.conrelid IN ('public.track_intros'::regclass, 'public.user_track_intro_seen'::regclass)) THEN
      RAISE EXCEPTION '148 VERIFY: constraint % is missing or not validated', v_c;
    END IF;
  END LOOP;
  -- confdeltype: r = RESTRICT, c = CASCADE
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'track_intros_track_id_fkey'
                  AND confrelid = 'public.tracks'::regclass AND confdeltype = 'r') THEN
    RAISE EXCEPTION '148 VERIFY: track_intros.track_id is not ON DELETE RESTRICT to tracks';
  END IF;
  IF (SELECT count(*) FROM pg_constraint
       WHERE conrelid = 'public.user_track_intro_seen'::regclass AND contype = 'f' AND confdeltype = 'c'
         AND confrelid IN ('public."user"'::regclass, 'public.tracks'::regclass)) <> 2 THEN
    RAISE EXCEPTION '148 VERIFY: user_track_intro_seen FKs are not both ON DELETE CASCADE to "user" and tracks';
  END IF;

  -- policies: exactly one on track_intros (admin SELECT), none on user_track_intro_seen
  SELECT count(*) INTO v_n FROM pg_policies WHERE schemaname = 'public' AND tablename = 'track_intros';
  IF v_n <> 1 OR NOT EXISTS (SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'track_intros' AND cmd = 'SELECT' AND qual LIKE '%is_admin()%') THEN
    RAISE EXCEPTION '148 VERIFY: track_intros must carry exactly one policy, an is_admin() SELECT (found %)', v_n;
  END IF;
  SELECT count(*) INTO v_n FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_track_intro_seen';
  IF v_n <> 0 THEN RAISE EXCEPTION '148 VERIFY: user_track_intro_seen carries % policy(ies), expected 0', v_n; END IF;

  -- client table privileges: authenticated SELECT on track_intros and nothing else
  SELECT string_agg(r || ':' || t || ':' || p, ', ') INTO v_list
    FROM unnest(ARRAY['anon','authenticated']) r
    CROSS JOIN unnest(ARRAY['track_intros','user_track_intro_seen']) t
    CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
   WHERE has_table_privilege(r, 'public.' || t, p)
     AND NOT (r = 'authenticated' AND t = 'track_intros' AND p = 'SELECT');
  IF v_list IS NOT NULL THEN RAISE EXCEPTION '148 VERIFY: unexpected client table privileges: %', v_list; END IF;

  -- the five functions
  FOR v_fn IN SELECT * FROM (VALUES
      ('public.my_active_track_ids()', true),
      ('public.my_track_intros(uuid[])', true),
      ('public.mark_track_intro_seen(uuid)', true),
      ('public.save_track_intro(uuid,text,text,uuid,text)', false),
      ('public.approve_track_intro(uuid,uuid,text)', false)) f(sig, app_facing) LOOP
    v_oid := to_regprocedure(v_fn.sig);
    IF v_oid IS NULL THEN RAISE EXCEPTION '148 VERIFY: % does not exist', v_fn.sig; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = v_oid AND p.prosecdef
                    AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path=%')) THEN
      RAISE EXCEPTION '148 VERIFY: % is not SECURITY DEFINER with a pinned search_path', v_fn.sig;
    END IF;
    -- PUBLIC is grantee 0; a NULL proacl also means "PUBLIC may execute"
    IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = v_oid AND (p.proacl IS NULL
                 OR EXISTS (SELECT 1 FROM aclexplode(p.proacl) x WHERE x.grantee = 0))) THEN
      RAISE EXCEPTION '148 VERIFY: PUBLIC can execute %', v_fn.sig;
    END IF;
    IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION '148 VERIFY: anon can execute %', v_fn.sig;
    END IF;
    IF has_function_privilege('authenticated', v_oid, 'EXECUTE') <> v_fn.app_facing THEN
      RAISE EXCEPTION '148 VERIFY: authenticated EXECUTE on % should be %', v_fn.sig, v_fn.app_facing;
    END IF;
    IF NOT v_fn.app_facing AND NOT has_function_privilege('service_role', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION '148 VERIFY: service_role cannot execute %', v_fn.sig;
    END IF;
  END LOOP;

  RAISE NOTICE '148 VERIFY ok: track_intros and user_track_intro_seen exist, empty, RLS on (1 admin SELECT policy / 0 policies), 9 constraints validated; 5 functions SECURITY DEFINER with a pinned search_path, 3 executable by authenticated and 2 by service_role only, none by anon or PUBLIC. Approving needs 149.';
END
$verify$;

COMMIT;
