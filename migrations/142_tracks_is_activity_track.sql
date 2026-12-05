-- ============================================================================
-- MIGRATION 142: tracks.is_activity_track + a guard on flipping it — ALL THREE PROJECTS
--   — DRAFT (pending apply).  Apply order: FINANCIAL → ONWARD → MOOSII, each on its own go.
-- ============================================================================
-- WHY (decision A1, Mark 2026-12-04; docs/FINDINGS-activity-tracks.md at 30c05f7): activities get
-- their OWN tracks and the MLP merges them into the path. A track carries the flag; everything
-- GENERATED on it is stamped lessons.kind = 'activity' by the backend at insert time (the RPC has
-- accepted `kind` since 107, so there is nothing to change there).
--
-- WHAT:
--   1. tracks.is_activity_track boolean NOT NULL DEFAULT false. Existing rows → false, so this is
--      inert until someone flags a track: no generation path behaves differently on a false flag.
--   2. tracks_activity_flag_guard() + a BEFORE UPDATE OF is_activity_track trigger that REFUSES any
--      CHANGE to the flag once the track has lessons. ERRCODE check_violation,
--      HINT = 'activity_track_has_lessons' — a STABLE hint the CMS keys off, like 131's
--      'seg_status_not_derived'.
--
-- WHY THE GUARD (FINDINGS §2.1, open questions 2 and 3). `kind` is stamped ONCE, at insert. Flip a
-- track after its lessons exist and they keep the kind they were born with — silently, with nothing
-- in the CMS to show the mismatch. And the flip cannot simply be made to backfill: `lessons` carries
-- CHECK (kind = 'activity' OR (followup_after_days IS NULL AND verify_fact_key IS NULL)), so
-- un-flagging a track whose activities have follow-ups configured would fail with 23514 halfway
-- through. Refusing the flip on a non-empty track makes the flag an immutable property of a track's
-- content, which is what "no mixing of lessons and activities inside a track" actually requires.
-- ARCHIVED lessons count: their kind was stamped too, and unarchiving one into a flipped track is
-- the same inconsistency.
--
-- IT REFUSES A CHANGE, NOT A MENTION. The guard's first test is
-- `NEW.is_activity_track IS DISTINCT FROM OLD.is_activity_track`, and it `RETURN NEW` for
-- everything else. This matters because `BEFORE UPDATE OF is_activity_track` fires whenever the
-- column appears in the SET list, WHATEVER the value — and the CMS saves a track by writing its
-- whole fixed column list on every save. Without `IS DISTINCT FROM`, every ordinary track edit in
-- the CMS would start failing the moment the track had one lesson. VERIFY probes that path
-- explicitly (a same-value update on a track WITH lessons must succeed), not just the two flips.
--
-- CLASS: ADDITIVE. New column with a default (catalog-only in PG 11+, no table rewrite) + one new
-- function and trigger. Nothing is replaced, so there is no md5 body guard to carry:
--   * create_lessons_with_segments is NOT touched (107 already takes `kind`).
--   * mlp_item_pool is NOT touched — explicit column list, no join to `tracks`. INVARIANTS 1 AND 8
--     ARE NOT AFFECTED: the flag never reaches the pool, user_mlp or generateFullMLP. The MLP keeps
--     merging activities as ordinary item_type='lesson' rows, which is the decision.
--   * No grant needed for the column: `tracks` carries TABLE-level SELECT for anon and
--     authenticated on every project (checked 2026-12-04), unlike `lessons`, which is
--     column-granted and is why 107 needed GRANT SELECT (kind).
--   * The function follows 131: REVOKE from PUBLIC/anon/authenticated, GRANT to service_role. A
--     trigger fires regardless of EXECUTE on its function, which 131's own CMS-direct path proves.
--   * RLS: unchanged. Policies are row-level, so the existing admin-write / signed-in-read policies
--     cover the new column.
-- Existing triggers on `tracks` are untouched and do not overlap: set_updated_at_trigger (all
-- columns), tracks_archive_guard_trg + tracks_mode_archived_sync_trg (OF archived_at),
-- tracks_group_guard_trg (OF test_group), tracks_mode_insert_default_trg (INSERT).
--
-- IDEMPOTENT: ADD COLUMN IF NOT EXISTS, CREATE OR REPLACE FUNCTION, DROP TRIGGER IF EXISTS before
-- CREATE TRIGGER. Re-running changes nothing.
-- AFTER THE MOOSII APPLY: npm run gen:types, then drop the temporary casts the code carries for
-- this column (they are commented "142 bridge").
--
-- ---------------------------------------------------------------------------
-- PRE-CHECK — read-only, expect: no is_activity_track column, no guard function.
--   SELECT column_name FROM information_schema.columns
--    WHERE table_schema='public' AND table_name='tracks' AND column_name='is_activity_track';
--   SELECT proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--    WHERE n.nspname='public' AND p.proname='tracks_activity_flag_guard';
-- ---------------------------------------------------------------------------

BEGIN;

-- ---- 0. The shape of `tracks` BEFORE anything, so VERIFY can prove no row moved -----
CREATE TEMP TABLE seed_142_before ON COMMIT DROP AS
  SELECT count(*)                                                  AS n_tracks,
         count(*) FILTER (WHERE archived_at IS NULL)               AS n_live,
         md5(coalesce(string_agg(
               t.id::text || '|' || coalesce(t.track_name, '') || '|' || coalesce(t.track_type, '') ||
               '|' || coalesce(t.priority::text, '') || '|' || coalesce(t."order"::text, '') ||
               '|' || coalesce(t.weight::text, '') || '|' || coalesce(t.created_by, '') ||
               '|' || t.test_group || '|' || coalesce(t.archived_at::text, '') ||
               '|' || t.mode_archived::text || '|' || coalesce(t.updated_at::text, ''),
               chr(10) ORDER BY t.id), '(no tracks)')) AS fingerprint
    FROM public.tracks t;

-- ---- 1. PRE-CHECK --------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_n      int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  -- SHARED migration: all three deployments, onward included (CLAUDE.md).
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '142 PRE-CHECK: unknown app_settings.domain = %', coalesce(v_domain, '(null)');
  END IF;

  SELECT count(*) INTO v_n FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'tracks' AND column_name = 'is_activity_track';
  IF v_n > 0 THEN
    RAISE NOTICE '142 PRE-CHECK: tracks.is_activity_track already exists — re-run, nothing to add';
  END IF;

  SELECT n_tracks INTO v_n FROM seed_142_before;
  RAISE NOTICE '142 PRE-CHECK ok: domain=%; % existing track(s) fingerprinted, none flagged yet (the column does not exist)', v_domain, v_n;
END
$pre$;

-- ---- 2. The column -------------------------------------------------------------------
ALTER TABLE public.tracks
  ADD COLUMN IF NOT EXISTS is_activity_track boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.tracks.is_activity_track IS
  'Migration 142 (A1): this track holds ACTIVITIES, not lessons. Everything generated on it is '
  'stamped lessons.kind = ''activity'' by the backend at insert (create_lessons_with_segments has '
  'taken kind since 107). No mixing inside a track. IMMUTABLE once the track has lessons — '
  'tracks_activity_flag_guard refuses the change, HINT activity_track_has_lessons. NOT read by '
  'the MLP: it never reaches mlp_item_pool, user_mlp or generateFullMLP (invariants 1, 8).';

-- ---- 3. The guard --------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tracks_activity_flag_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE v_lessons int;
BEGIN
  IF NEW.is_activity_track IS DISTINCT FROM OLD.is_activity_track THEN
    SELECT count(*) INTO v_lessons FROM public.lessons l WHERE l.track_id = NEW.id;
    IF v_lessons > 0 THEN
      RAISE EXCEPTION 'track "%" already has % lesson(s), so is_activity_track can no longer change (% → %). lessons.kind is stamped when a lesson is created, so flipping the flag now would leave those rows with the wrong kind — and un-flagging a track whose activities carry follow-ups cannot be backfilled at all (lessons'' kind/followup CHECK). Create a NEW track with the flag you want and move or re-generate the content.',
        coalesce(NEW.track_name, NEW.id::text), v_lessons, OLD.is_activity_track, NEW.is_activity_track
        USING ERRCODE = 'check_violation', HINT = 'activity_track_has_lessons';
    END IF;
  END IF;

  RETURN NEW;
END $fn$;

COMMENT ON FUNCTION public.tracks_activity_flag_guard() IS
  'Migration 142 (A1): is_activity_track is immutable once the track has any lesson (archived '
  'included), because lessons.kind is stamped at insert and cannot always be backfilled. Raises '
  'check_violation with HINT activity_track_has_lessons. A no-op UPDATE that merely mentions the '
  'column is allowed (IS DISTINCT FROM), so the CMS''s fixed-column update keeps working.';

REVOKE ALL ON FUNCTION public.tracks_activity_flag_guard() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.tracks_activity_flag_guard() TO service_role;

DROP TRIGGER IF EXISTS tracks_activity_flag_guard_trg ON public.tracks;
CREATE TRIGGER tracks_activity_flag_guard_trg
  BEFORE UPDATE OF is_activity_track ON public.tracks
  FOR EACH ROW EXECUTE FUNCTION public.tracks_activity_flag_guard();

-- ---- 4. VERIFY -----------------------------------------------------------------------
DO $ver$
DECLARE
  v_n        int;
  v_txt      text;
  v_hint     text;
  v_with     uuid;
  v_without  uuid;
  v_probed   text := 'neither';
  v_same     text := 'not probed';
BEGIN
  -- 4a. The column, exactly as specified.
  SELECT count(*) INTO v_n FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'tracks' AND column_name = 'is_activity_track'
     AND data_type = 'boolean' AND is_nullable = 'NO' AND column_default = 'false';
  IF v_n <> 1 THEN
    RAISE EXCEPTION '142 VERIFY: tracks.is_activity_track is not boolean NOT NULL DEFAULT false';
  END IF;

  -- 4b. Nobody is flagged: this migration changes no behaviour on its own.
  SELECT count(*) INTO v_n FROM public.tracks WHERE is_activity_track;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '142 VERIFY: % track(s) are already flagged is_activity_track — expected 0', v_n;
  END IF;

  -- 4c. EXISTING ROWS ARE UNTOUCHED — same count, same live count, same fingerprint.
  SELECT count(*) INTO v_n FROM public.tracks;
  IF v_n <> (SELECT n_tracks FROM seed_142_before) THEN
    RAISE EXCEPTION '142 VERIFY: tracks row count changed (% now, % before)', v_n, (SELECT n_tracks FROM seed_142_before);
  END IF;
  IF (SELECT count(*) FROM public.tracks WHERE archived_at IS NULL) <> (SELECT n_live FROM seed_142_before) THEN
    RAISE EXCEPTION '142 VERIFY: the live (unarchived) track count changed';
  END IF;
  SELECT md5(coalesce(string_agg(
           t.id::text || '|' || coalesce(t.track_name, '') || '|' || coalesce(t.track_type, '') ||
           '|' || coalesce(t.priority::text, '') || '|' || coalesce(t."order"::text, '') ||
           '|' || coalesce(t.weight::text, '') || '|' || coalesce(t.created_by, '') ||
           '|' || t.test_group || '|' || coalesce(t.archived_at::text, '') ||
           '|' || t.mode_archived::text || '|' || coalesce(t.updated_at::text, ''),
           chr(10) ORDER BY t.id), '(no tracks)')) INTO v_txt
    FROM public.tracks t;
  IF v_txt <> (SELECT fingerprint FROM seed_142_before) THEN
    RAISE EXCEPTION '142 VERIFY: the tracks fingerprint changed — some row was modified, which this migration must never do';
  END IF;

  -- 4d. The trigger is on the table, BEFORE UPDATE, row-level.
  SELECT count(*) INTO v_n FROM pg_trigger
   WHERE tgrelid = 'public.tracks'::regclass AND tgname = 'tracks_activity_flag_guard_trg'
     AND NOT tgisinternal;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '142 VERIFY: tracks_activity_flag_guard_trg is not on public.tracks';
  END IF;
  SELECT pg_get_triggerdef(oid) INTO v_txt FROM pg_trigger
   WHERE tgrelid = 'public.tracks'::regclass AND tgname = 'tracks_activity_flag_guard_trg';
  IF v_txt NOT LIKE '%BEFORE UPDATE OF is_activity_track%' OR v_txt NOT LIKE '%FOR EACH ROW%' THEN
    RAISE EXCEPTION '142 VERIFY: the trigger is not BEFORE UPDATE OF is_activity_track FOR EACH ROW: %', v_txt;
  END IF;

  -- 4e. EXERCISE THE GUARD, both ways, in rolled-back sub-blocks. A PL/pgSQL BEGIN…EXCEPTION
  --     block is a subtransaction: raising inside it undoes its writes, so neither probe can
  --     leave anything behind (4c above is re-proved by the fingerprint if it ever did).
  SELECT t.id INTO v_with FROM public.tracks t
   WHERE EXISTS (SELECT 1 FROM public.lessons l WHERE l.track_id = t.id) LIMIT 1;
  SELECT t.id INTO v_without FROM public.tracks t
   WHERE NOT EXISTS (SELECT 1 FROM public.lessons l WHERE l.track_id = t.id) LIMIT 1;

  -- NEGATIVE: a track WITH lessons must be refused, with our stable hint.
  IF v_with IS NOT NULL THEN
    BEGIN
      UPDATE public.tracks SET is_activity_track = true WHERE id = v_with;
      RAISE EXCEPTION '142 VERIFY: the guard did NOT refuse flipping a track that has lessons (%)', v_with;
    EXCEPTION WHEN check_violation THEN
      GET STACKED DIAGNOSTICS v_hint = PG_EXCEPTION_HINT;
      IF v_hint IS DISTINCT FROM 'activity_track_has_lessons' THEN
        RAISE EXCEPTION '142 VERIFY: the guard refused but the HINT was % — the CMS keys off this string', coalesce(v_hint, '(null)');
      END IF;
      v_probed := 'refused-with-lessons';
    END;
  END IF;

  -- SAME-VALUE: a track WITH lessons must still accept an UPDATE that MENTIONS the column
  --     without changing it. `BEFORE UPDATE OF is_activity_track` fires whenever the column is
  --     in the SET list, whatever the value, and the CMS saves a track by writing its whole
  --     fixed column list on every save — so this is the COMMON path, not an edge case. The
  --     guard's `IS DISTINCT FROM` is what makes it pass; without it every track edit in the CMS
  --     would fail the moment the track had one lesson. Two columns are written so the statement
  --     is a real row update (a new row version, updated_at included), not a no-op the planner
  --     could skip. Undone by raising a sentinel, like the positive probe.
  IF v_with IS NOT NULL THEN
    BEGIN
      UPDATE public.tracks
         SET is_activity_track = is_activity_track,   -- unchanged, but IN the SET list
             track_name        = track_name
       WHERE id = v_with;
      IF NOT FOUND THEN
        RAISE EXCEPTION '142 VERIFY: the same-value probe updated no row (%)', v_with;
      END IF;
      RAISE EXCEPTION 'probe_142_samevalue_rollback';
    EXCEPTION WHEN check_violation THEN
      GET STACKED DIAGNOSTICS v_hint = PG_EXCEPTION_HINT;
      RAISE EXCEPTION '142 VERIFY: the guard REFUSED a same-value update on a track with lessons (%, hint %) — it must only refuse a CHANGE (IS DISTINCT FROM), or every CMS track save breaks once the track has a lesson', v_with, coalesce(v_hint, '(null)');
    WHEN raise_exception THEN
      IF SQLERRM <> 'probe_142_samevalue_rollback' THEN
        RAISE EXCEPTION '142 VERIFY: the same-value update on a track with lessons failed, and it must be allowed: %', SQLERRM;
      END IF;
      v_same := 'same-value-allowed';
    END;
  END IF;

  -- POSITIVE: a track with NO lessons must be allowed. Undone by raising a sentinel.
  IF v_without IS NOT NULL THEN
    BEGIN
      UPDATE public.tracks SET is_activity_track = true WHERE id = v_without;
      RAISE EXCEPTION 'probe_142_rollback';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM <> 'probe_142_rollback' THEN
        RAISE EXCEPTION '142 VERIFY: flipping a track with no lessons failed, and it must be allowed: %', SQLERRM;
      END IF;
      v_probed := v_probed || ' + allowed-when-empty';
    WHEN check_violation THEN
      RAISE EXCEPTION '142 VERIFY: the guard wrongly refused a track with NO lessons (%)', v_without;
    END;
  END IF;

  -- Re-prove 4c AFTER the probes: no sub-block may have left a trace. The flagged count covers
  -- the two flip probes; the fingerprint also covers the same-value probe, which writes
  -- track_name and (via any touch trigger) updated_at.
  SELECT count(*) INTO v_n FROM public.tracks WHERE is_activity_track;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '142 VERIFY: a trigger probe leaked — % track(s) are flagged', v_n;
  END IF;
  SELECT md5(coalesce(string_agg(
           t.id::text || '|' || coalesce(t.track_name, '') || '|' || coalesce(t.track_type, '') ||
           '|' || coalesce(t.priority::text, '') || '|' || coalesce(t."order"::text, '') ||
           '|' || coalesce(t.weight::text, '') || '|' || coalesce(t.created_by, '') ||
           '|' || t.test_group || '|' || coalesce(t.archived_at::text, '') ||
           '|' || t.mode_archived::text || '|' || coalesce(t.updated_at::text, ''),
           chr(10) ORDER BY t.id), '(no tracks)')) INTO v_txt
    FROM public.tracks t;
  IF v_txt <> (SELECT fingerprint FROM seed_142_before) THEN
    RAISE EXCEPTION '142 VERIFY: a trigger probe leaked — the tracks fingerprint changed after the probes';
  END IF;

  RAISE NOTICE '142 VERIFY ok: tracks.is_activity_track boolean NOT NULL DEFAULT false, 0 flagged; % existing track(s) unchanged (same count, same live count, same fingerprint); tracks_activity_flag_guard_trg is BEFORE UPDATE OF is_activity_track FOR EACH ROW; guard exercised: %, %; nothing left behind (fingerprint re-checked after the probes)',
    (SELECT n_tracks FROM seed_142_before), v_probed, v_same;
END
$ver$;

COMMIT;
