-- ============================================================================
-- Migration 139: unarchive `Sleep | Typical Dev` so it appears in the live catalog
--
-- *** MOOSII ONLY ***  (the track id exists only on Moosii; financial and onward RAISE.)
-- ============================================================================
-- WHY. 128's backfill swept this track into `legacy` + archived on 2026-11-20 12:14:40
-- along with the rest of Michelle's July-2026 "Typ Dev" tracks (128:356-364). On
-- 2026-12-02 22:44:08 Mark moved it back by setting `test_group = 'live'` directly in
-- Supabase — but `archived_at` was left set, and the CMS lists filter on
-- `archived_at IS NULL`, not on the group. The result is a live track that is still
-- archived, so it does not show up. Clearing `archived_at` is the whole fix.
--
-- WHY NOT `set_track_group`. That is the function that normally does this, and before the
-- manual edit it would have: with `v_old = 'legacy' AND v_was_arch`, the branch at
-- 128:691-695 clears `archived_at` and `mode_archived` together. After the manual edit
-- `v_old` is `'live'`, so the same call now falls to the plain branch at 128:697 and sets
-- only the group — leaving it archived. The manual edit put the row out of that
-- function's reach, which is why this is a direct, guarded UPDATE of the one column.
--
-- WHAT CHANGES. One row, one column:
--     tracks e76d8561-aa77-46dc-8788-000786ce69e2  archived_at -> NULL
--
-- Two triggers fire, both wanted:
--   * `tracks_mode_archived_sync` (BEFORE UPDATE OF archived_at) sets `mode_archived` to
--     false. It is already false, so this is a no-op — but it is why the UPDATE does not
--     need to name that column.
--   * `archive_guard` (BEFORE UPDATE OF archived_at) writes ONE `content_approvals` row,
--     action 'unarchive'. `auth.uid()` is NULL over psql, so its super_admin check passes
--     by design ("a call with no JWT ... passes: there is no actor to check") and the row
--     is recorded as actor_id NULL / actor_role 'service'.
--
-- ⚠ ATTRIBUTION. Because this runs over psql rather than through the CMS, the audit row
-- says 'service', not Mark. Clicking Unarchive in the CMS would have recorded him as the
-- actor. The change is identical either way; only the attribution differs.
--
-- CONSEQUENCE. `new_user_tracks` row 6d239f4c already points at this track, and that table
-- is the "every member gets it" default arm of the plan, CROSS JOINed in
-- `user_active_tracks_for_user` (037:59, 045:50, 074:167, 119:177) and filtered on
-- archival. Unarchiving therefore puts `Sleep | Typical Dev` back into EVERY user's
-- default arm. It holds 0 lessons today, so nothing reaches anyone — and that is the
-- point: when Michelle's Sleep sheet is imported into THIS track rather than a new one,
-- the lessons are wired into the default arm from the start. Contrast Speech and Gross
-- Motor, where new tracks were created and the default arm still names the empty originals.
--
-- CLASSIFICATION: **not additive, but reversible.** One column on one row, no DDL. Nothing
-- in `src/` references this id; no deploy is needed before or after.
--
-- UNDO:
--   UPDATE public.tracks SET archived_at = '2026-11-20 12:14:40.895004+00'
--    WHERE id = 'e76d8561-aa77-46dc-8788-000786ce69e2';
--   (which writes a second `content_approvals` row, action 'archive' — the audit is
--   append-only and records both moves, as it should.)
--
-- NOTE ON ORDER: this is applied BEFORE 138, which is committed and still pending. The two
-- are independent — different tracks, no shared rows — so either order is safe.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------- PRE-CHECK
DO $$
DECLARE
  v_domain text;
  v_tid    uuid := 'e76d8561-aa77-46dc-8788-000786ce69e2';
  v_was    timestamptz := '2026-11-20 12:14:40.895004+00';
  r        record;
  v_n      bigint;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '139 is MOOSII ONLY — this database reports domain=%', coalesce(v_domain,'(null)');
  END IF;

  SELECT track_name, test_group, archived_at, mode_archived INTO r
    FROM public.tracks WHERE id = v_tid;
  IF NOT FOUND THEN
    RAISE EXCEPTION '139: track % not found', v_tid;
  END IF;

  -- match by name too, so a wrong database cannot satisfy this by id alone
  IF r.track_name IS DISTINCT FROM 'Sleep | Typical Dev' THEN
    RAISE EXCEPTION '139: track % is named %, expected "Sleep | Typical Dev"', v_tid, r.track_name;
  END IF;

  -- the EXACT state the manual edit left behind. Any difference means something else moved
  -- it in the meantime and this migration is no longer the right instrument.
  IF r.archived_at IS NULL THEN
    RAISE EXCEPTION '139: track % is already unarchived — nothing to do', v_tid;
  END IF;
  IF r.archived_at IS DISTINCT FROM v_was THEN
    RAISE EXCEPTION '139: archived_at is %, expected % (128 backfill) — it has been changed since',
      r.archived_at, v_was;
  END IF;
  IF r.test_group IS DISTINCT FROM 'live' THEN
    RAISE EXCEPTION '139: test_group is %, expected live — re-read the WHY before running this', r.test_group;
  END IF;
  IF r.mode_archived IS NOT FALSE THEN
    RAISE EXCEPTION '139: mode_archived is %, expected false — a mode switch owns this row, use the switch',
      r.mode_archived;
  END IF;

  -- it must still be EMPTY: unarchiving a track with lessons changes what users receive,
  -- which is a different decision from this one.
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_tid;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '139: track % now has % lesson(s) — unarchiving it would publish content, REFUSING', v_tid, v_n;
  END IF;

  RAISE NOTICE '139 PRE-CHECK ok: domain=%, track=% (Sleep | Typical Dev) test_group=live, archived_at=%, mode_archived=false, 0 lessons',
    v_domain, v_tid, r.archived_at;
END $$;

-- ---------------------------------------------------------------- THE CHANGE
UPDATE public.tracks
   SET archived_at = NULL
 WHERE id = 'e76d8561-aa77-46dc-8788-000786ce69e2'
   AND archived_at = '2026-11-20 12:14:40.895004+00';

-- ---------------------------------------------------------------- VERIFY
DO $$
DECLARE
  v_tid uuid := 'e76d8561-aa77-46dc-8788-000786ce69e2';
  r     record;
  v_n   bigint;
BEGIN
  SELECT test_group, archived_at, mode_archived INTO r FROM public.tracks WHERE id = v_tid;
  IF r.archived_at IS NOT NULL THEN
    RAISE EXCEPTION '139 VERIFY: archived_at is still %', r.archived_at;
  END IF;
  IF r.test_group IS DISTINCT FROM 'live' THEN
    RAISE EXCEPTION '139 VERIFY: test_group became %', r.test_group;
  END IF;
  IF r.mode_archived IS NOT FALSE THEN
    RAISE EXCEPTION '139 VERIFY: mode_archived became %', r.mode_archived;
  END IF;

  -- archive_guard must have written exactly one unarchive row in THIS transaction
  SELECT count(*) INTO v_n
    FROM public.content_approvals
   WHERE entity_type = 'track' AND entity_id = v_tid
     AND action = 'unarchive' AND created_at = now();
  IF v_n <> 1 THEN
    RAISE EXCEPTION '139 VERIFY: expected 1 audit row from archive_guard, found %', v_n;
  END IF;

  -- it is in the default arm, and that arm no longer filters it out
  IF NOT EXISTS (SELECT 1 FROM public.new_user_tracks WHERE track_id = v_tid) THEN
    RAISE EXCEPTION '139 VERIFY: new_user_tracks row for % vanished', v_tid;
  END IF;

  RAISE NOTICE '139 VERIFY ok: Sleep | Typical Dev is live and unarchived, 1 audit row (actor_role service), still in new_user_tracks, still 0 lessons';
END $$;

COMMIT;
