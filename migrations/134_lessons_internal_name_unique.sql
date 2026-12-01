-- ============================================================================
-- MIGRATION 134: a UNIQUE index on (track_id, internal_name) for live lessons
--
-- *** BOTH PROJECTS. Schema only, no rows. ***
-- ============================================================================
-- WHY. The spreadsheet import needs a STABLE key per lesson. `lesson_name` cannot be it: the
-- import writes the sheet's Short Title there only as a placeholder, and the titles job then
-- REWRITES it to a parent-facing title. So the existing key — `lessons_track_name_active_uq`
-- on (track_id, lesson_name), migration 061 — stops matching the moment titles are generated,
-- and a second import of the same sheet would create a full set of duplicates.
--
-- `internal_name` is the right key: it is the curator's handle, it is written from the sheet's
-- Short Title, and nothing (least of all the AI) ever changes it. This migration makes that
-- promise structural rather than a convention in a route.
--
-- ⚠ THE COLUMN ALREADY EXISTS. The brief asked for `lessons.internal_name text NULL` to be
-- added; it has been there since migration 047 and is populated on 154 of 156 Moosii lessons
-- (11 of 13 on financial). So this file adds ONLY the index, and the PRE-CHECK asserts the
-- column is there rather than creating it — adding it again would be a silent no-op at best.
--
-- ⚠ THE PREDICATE IS NOT WHAT THE BRIEF ASKED FOR, AND COULD NOT BE. The brief specified
-- `WHERE internal_name IS NOT NULL`. Measured read-only on 2026-12-01, that index CANNOT BE
-- CREATED on Moosii — two groups of rows already collide under it, both in `New Parents`
-- (2076eb8c-…):
--     "Safe Sleep Setup for Newborns"  3 rows (1 live + 2 ARCHIVED)
--     "Newborn Bathing Basics"         2 rows (1 live + 1 ARCHIVED)
-- In every case the live row is unique and the duplicates are ARCHIVED. So the predicate also
-- carries `AND archived_at IS NULL`, which:
--   • makes the index creatable — ZERO conflicts on both projects under this predicate;
--   • matches `lessons_track_name_active_uq` (061), so the two keys behave alike; and
--   • preserves invariant 9's exemption: an archived lesson does not hold its name hostage, so
--     a sheet row can be re-imported after its lesson was archived.
-- A NULL internal_name is still exempt (2 such rows per project), so nothing is forced to
-- backfill.
--
-- NO `CONCURRENTLY` (CLAUDE.md): it cannot run in a transaction and a partial run leaves an
-- INVALID index. The plain form inside BEGIN/COMMIT is correct at this table size (156 rows).
--
-- UNDO: DROP INDEX IF EXISTS public.lessons_track_internal_name_active_uq;  (no rows written)
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain    text;
  v_conflicts int;
  v_first     text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii','financial') THEN
    RAISE EXCEPTION '134 PRE-CHECK: app_settings.domain is %, expected moosii or financial',
      coalesce(v_domain, '(null)');
  END IF;

  -- The column this index is built on must already exist (047). Fail loudly rather than
  -- adding it silently: if it is missing, this project is not where we think it is.
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema='public' AND table_name='lessons'
                    AND column_name='internal_name') THEN
    RAISE EXCEPTION '134 PRE-CHECK: lessons.internal_name does not exist (expected since 047)';
  END IF;

  IF to_regclass('public.lessons_track_internal_name_active_uq') IS NOT NULL THEN
    RAISE EXCEPTION '134 PRE-CHECK: lessons_track_internal_name_active_uq already exists';
  END IF;

  -- ZERO existing rows may conflict under the predicate this index uses. Counted, and the
  -- first offender NAMED — "the index could not be created" is not an actionable message.
  SELECT count(*), min(format('track %s / internal_name %L (%s live rows)', track_id, internal_name, n))
    INTO v_conflicts, v_first
    FROM (
      SELECT track_id, internal_name, count(*) AS n
        FROM public.lessons
       WHERE internal_name IS NOT NULL AND archived_at IS NULL
       GROUP BY 1, 2
      HAVING count(*) > 1
    ) d;

  IF v_conflicts <> 0 THEN
    RAISE EXCEPTION '134 PRE-CHECK: % (track_id, internal_name) group(s) already duplicate among LIVE lessons. First: %. Resolve or archive them first.',
      v_conflicts, v_first;
  END IF;

  RAISE NOTICE '134 PRE-CHECK ok on domain % — internal_name present, 0 live conflicts', v_domain;
END $$;

-- ============================================================================ THE INDEX
-- Deliberately shaped like 061's lessons_track_name_active_uq: same table, same leading
-- column, same archived exemption. The extra `internal_name IS NOT NULL` term keeps rows that
-- never got a handle out of the key entirely (a NULL would be DISTINCT from another NULL in a
-- unique index anyway, so this is documentation as much as filtering).
CREATE UNIQUE INDEX lessons_track_internal_name_active_uq
  ON public.lessons (track_id, internal_name)
  WHERE internal_name IS NOT NULL AND archived_at IS NULL;

COMMENT ON INDEX public.lessons_track_internal_name_active_uq IS
  'Migration 134: the spreadsheet import''s stable key. internal_name comes from the sheet''s '
  'Short Title and is never rewritten, unlike lesson_name, which the titles job replaces — so '
  're-importing a sheet matches on THIS key. Archived rows are exempt (invariant 9), so an '
  'archived lesson does not hold its handle hostage.';

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_def      text;
  v_track    uuid;
  v_dup      text;
  v_exempt   text;
  v_before   bigint;
  v_after    bigint;
BEGIN
  SELECT indexdef INTO v_def FROM pg_indexes
   WHERE schemaname='public' AND indexname='lessons_track_internal_name_active_uq';
  IF v_def IS NULL THEN
    RAISE EXCEPTION '134 VERIFY: the index is missing';
  END IF;
  IF v_def NOT LIKE 'CREATE UNIQUE INDEX%' THEN
    RAISE EXCEPTION '134 VERIFY: the index is not UNIQUE: %', v_def;
  END IF;
  IF v_def NOT LIKE '%archived_at IS NULL%' OR v_def NOT LIKE '%internal_name IS NOT NULL%' THEN
    RAISE EXCEPTION '134 VERIFY: the predicate is not (internal_name IS NOT NULL AND archived_at IS NULL): %', v_def;
  END IF;
  IF NOT (SELECT indisvalid FROM pg_index WHERE indexrelid = 'public.lessons_track_internal_name_active_uq'::regclass) THEN
    RAISE EXCEPTION '134 VERIFY: the index is INVALID';
  END IF;

  -- PROVE IT BITES, and prove the archived exemption — on live data, inside a sub-transaction
  -- that ALWAYS rolls back via a sentinel, so no probe row is ever committed and no cleanup
  -- DELETE is needed (the same shape 132/133 use).
  SELECT id INTO v_track FROM public.tracks ORDER BY id LIMIT 1;
  IF v_track IS NULL THEN
    RAISE NOTICE '134 VERIFY: no tracks on this project, so the behaviour probes are skipped';
  ELSE
    SELECT count(*) INTO v_before FROM public.lessons;

    BEGIN
      -- (a) two LIVE lessons, same handle, same track → the second must be refused.
      INSERT INTO public.lessons (track_id, lesson_name, internal_name, description)
      VALUES (v_track, '134 VERIFY probe A', '134 VERIFY handle', 'probe');
      BEGIN
        INSERT INTO public.lessons (track_id, lesson_name, internal_name, description)
        VALUES (v_track, '134 VERIFY probe B', '134 VERIFY handle', 'probe');
        v_dup := 'ACCEPTED';
      EXCEPTION WHEN unique_violation THEN
        v_dup := 'REFUSED';
      END;

      -- (b) the holder is ARCHIVED → the handle must be reusable (invariant 9).
      INSERT INTO public.lessons (track_id, lesson_name, internal_name, description, archived_at)
      VALUES (v_track, '134 VERIFY probe C', '134 VERIFY handle 2', 'probe', now());
      BEGIN
        INSERT INTO public.lessons (track_id, lesson_name, internal_name, description)
        VALUES (v_track, '134 VERIFY probe D', '134 VERIFY handle 2', 'probe');
        v_exempt := 'ALLOWED';
      EXCEPTION WHEN unique_violation THEN
        v_exempt := 'REFUSED';
      END;

      RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM <> 'ROLLBACK_THE_PROBE' THEN RAISE; END IF;
    END;

    IF v_dup <> 'REFUSED' THEN
      RAISE EXCEPTION '134 VERIFY: two live lessons shared an internal_name in one track (%) — the index does not bite', v_dup;
    END IF;
    IF v_exempt <> 'ALLOWED' THEN
      RAISE EXCEPTION '134 VERIFY: an ARCHIVED lesson blocked its handle from being reused (%) — invariant 9 says it must not', v_exempt;
    END IF;

    SELECT count(*) INTO v_after FROM public.lessons;
    IF v_after <> v_before THEN
      RAISE EXCEPTION '134 VERIFY: the probes left % row(s) behind', v_after - v_before;
    END IF;
    RAISE NOTICE '134 VERIFY: duplicate live handle REFUSED, archived handle REUSABLE, 0 rows left behind';
  END IF;

  RAISE NOTICE '134 VERIFY ok: (track_id, internal_name) is unique among live lessons';
END $$;

COMMIT;
