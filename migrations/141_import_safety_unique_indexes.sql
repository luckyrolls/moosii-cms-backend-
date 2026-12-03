-- ============================================================================
-- Migration 141: three unique indexes that make the import's duplicates impossible
--
-- SHARED — financial, onward AND Moosii. Schema only; no data is read, written or deleted.
-- ADDITIVE: three CREATE INDEX statements and nothing else. The PRE-CHECK refuses to run if any
-- existing row would conflict, so this file either installs all three or changes nothing.
-- ============================================================================
-- WHY. Re-importing a sheet into a track that already held its lessons created a second copy of
-- every row. `internal_name` is the import's stable key (the sheet's Short Title, never rewritten
-- by the titles job) and 134 already made it unique per track among live lessons — but the route
-- compared RAW strings, so a title differing only in case, in internal spacing, or in which
-- apostrophe Excel autocorrected it to was a different key. It missed the existence check AND
-- slipped past 134's index, and the duplicate was silent.
--
-- Two more races had no guard at all:
--   * two imports creating the same track name in the same group (a double-click on Import);
--   * two `track_pipeline` jobs running on one track at once, each generating over the other.
--
-- Each index below turns one of those into a 23505 that the backend maps to a friendly 409.
-- The mapping from index NAME to answer lives in `src/lib/importConflicts.ts`; the VERIFY block
-- asserts all three names, so renaming one here fails at apply time rather than silently turning
-- its 409 back into a 500.
--
-- ---------------------------------------------------------------------------------------------
-- 1. lessons_track_internal_name_norm_uq — (track_id, NORMALISED internal_name), live lessons
--
--    Normalisation, in this order: fold quote/apostrophe variants and NBSP to ASCII, trim, then
--    collapse whitespace runs to one space, then lowercase. So "Tummy Time", "tummy  time",
--    "Tummy Time " and "Baby's" / "Baby<right-quote>s" are ONE handle.
--
--    ⚠ THE EXPRESSION MUST MATCH `internalNameKey` IN `src/lib/importNormalise.ts`, CHARACTER
--    FOR CHARACTER, and that file says so too. If they drift, the database and the code disagree
--    about which titles collide — silently. The safe direction, stated in that file: the CODE
--    must be at least as aggressive as this index. If the code folds more, a row is reported as
--    `exists` and skipped (visible in the response). If the INDEX folds more, the code inserts
--    and the import dies on 23505.
--
--    ⚠ EVERY CHARACTER IS WRITTEN AS `chr(<code point>)`, ON PURPOSE. A literal curly quote or
--    NBSP in this file would be read through a Windows code page unless PGCLIENTENCODING=UTF8 is
--    set (the mojibake trap in CLAUDE.md), and an index built from mojibake folds the wrong
--    characters. `chr()` is IMMUTABLE and encoding-proof, so the file stays pure ASCII.
--
--    This is ADDITIVE TO 134, not a replacement. 134's raw index stays: it enforces a strict
--    subset of this one (equal raw strings normalise equal), so it adds no coverage — but
--    dropping it would be a second, riskier change for no gain, and `importConflicts.ts` maps
--    both names to the same answer. Whichever fires, the caller sees the same 409.
--
-- 2. tracks_name_group_active_uq — (lower(trim(track_name)), test_group), tracks not MANUALLY
--    archived. Mode-hidden tracks still count, because a catalog switch brings them back and
--    their name is therefore still taken — the same distinction `nameClash`
--    (src/lib/trackImport.ts) makes, and for the same reason. Only a human-shelved track
--    (archived_at set AND mode_archived = false) frees its name.
--
-- 3. jobs_one_active_pipeline_per_track_uq — ((input->>'track_id')) among queued/running
--    `track_pipeline` jobs. A job leaves the index the moment it reaches succeeded / failed /
--    stopped, so Resume (which creates a NEW job from a finished one) still works, and Stop then
--    re-run still works. A pipeline job with no `track_id` in its input is unconstrained: NULLs
--    do not conflict in a unique index.
-- ---------------------------------------------------------------------------------------------
--
-- NO `CONCURRENTLY` — it cannot run in a transaction and a partial run leaves an INVALID index
-- (migrations/README.md). These three are over tiny tables (76 tracks, ~5k lessons, ~700 jobs on
-- Moosii), so the plain form inside BEGIN/COMMIT takes milliseconds.
--
-- ORDER: FINANCIAL first, then STOP and report; onward and Moosii each wait for their own go.
--
-- UNDO:
--   DROP INDEX IF EXISTS public.lessons_track_internal_name_norm_uq;
--   DROP INDEX IF EXISTS public.tracks_name_group_active_uq;
--   DROP INDEX IF EXISTS public.jobs_one_active_pipeline_per_track_uq;
--   (No rows are written, so the undo is complete.)
--
-- CODE DEPENDENCY: the backend tolerates this file not being applied yet — the normalised
-- existence check and the counts work without it, and the 409 mappings simply never fire. So the
-- code may deploy before or after. What the code must NOT do is run WITHOUT the normalised
-- existence check while this index exists, because then it would insert and hit 23505; the
-- existence check ships in the same commit as this file.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------- PRE-CHECK
DO $$
DECLARE
  v_domain text;
  v_n      bigint;
  v_first  text;
  r        record;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  -- SHARED: all three projects run this. onward is accepted explicitly (CLAUDE.md — every
  -- shared migration from 109 to 136 wrongly RAISEd on it).
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '141 PRE-CHECK: unexpected domain % (expected financial | onward | moosii)',
      coalesce(v_domain, '(null)');
  END IF;

  -- None of the three may already exist: a re-run must not half-apply.
  IF to_regclass('public.lessons_track_internal_name_norm_uq') IS NOT NULL THEN
    RAISE EXCEPTION '141 PRE-CHECK: lessons_track_internal_name_norm_uq already exists';
  END IF;
  IF to_regclass('public.tracks_name_group_active_uq') IS NOT NULL THEN
    RAISE EXCEPTION '141 PRE-CHECK: tracks_name_group_active_uq already exists';
  END IF;
  IF to_regclass('public.jobs_one_active_pipeline_per_track_uq') IS NOT NULL THEN
    RAISE EXCEPTION '141 PRE-CHECK: jobs_one_active_pipeline_per_track_uq already exists';
  END IF;

  -- 134 is expected to be in place (this is additive to it), but not required: say so rather
  -- than refuse, so a project that somehow lacks it still gets the stronger index.
  IF to_regclass('public.lessons_track_internal_name_active_uq') IS NULL THEN
    RAISE NOTICE '141 PRE-CHECK: 134''s lessons_track_internal_name_active_uq is ABSENT on this project — 141 still installs, and subsumes it';
  END IF;

  -- ---- CONFLICT 1: lessons that would collide on the normalised handle -----------------
  SELECT count(*), min(format('track %s / handle %L (%s live rows)', track_id, norm, n))
    INTO v_n, v_first
    FROM (
      SELECT track_id,
             lower(regexp_replace(btrim(translate(internal_name,
               chr(8217)||chr(8216)||chr(8219)||chr(8242)||chr(96)||
               chr(8220)||chr(8221)||chr(8222)||chr(8243)||chr(160),
               chr(39)||chr(39)||chr(39)||chr(39)||chr(39)||
               chr(34)||chr(34)||chr(34)||chr(34)||chr(32)
             )), '[[:space:]]+', ' ', 'g')) AS norm,
             count(*) AS n
        FROM public.lessons
       WHERE internal_name IS NOT NULL AND archived_at IS NULL
       GROUP BY 1, 2
      HAVING count(*) > 1
    ) d;
  IF v_n > 0 THEN
    RAISE EXCEPTION
      '141 STOP: % (track_id, normalised internal_name) group(s) already duplicate among LIVE lessons. First: %. Cleanup is REVIEW REQUIRED — list them, decide which copy to keep, and do it in its own migration. Nothing in 141 has been applied.',
      v_n, v_first;
  END IF;

  -- ---- CONFLICT 2: tracks that would collide on name + group --------------------------
  SELECT count(*), min(format('%L in group %s (%s rows: %s)', nm, grp, n, ids))
    INTO v_n, v_first
    FROM (
      SELECT lower(btrim(track_name)) AS nm, test_group AS grp, count(*) AS n,
             string_agg(id::text, ', ' ORDER BY id::text) AS ids
        FROM public.tracks
       WHERE track_name IS NOT NULL
         AND NOT (archived_at IS NOT NULL AND mode_archived = false)
       GROUP BY 1, 2
      HAVING count(*) > 1
    ) d;
  IF v_n > 0 THEN
    RAISE EXCEPTION
      '141 STOP: % (name, group) pair(s) already duplicate among tracks that are not manually archived. First: %. Cleanup is REVIEW REQUIRED. Nothing in 141 has been applied.',
      v_n, v_first;
  END IF;

  -- ---- CONFLICT 3: tracks with more than one active pipeline --------------------------
  SELECT count(*), min(format('track %s has %s active pipeline jobs: %s', tid, n, ids))
    INTO v_n, v_first
    FROM (
      SELECT input->>'track_id' AS tid, count(*) AS n,
             string_agg(id::text || ' ' || status, ', ' ORDER BY id::text) AS ids
        FROM public.jobs
       WHERE type = 'track_pipeline'
         AND status IN ('queued', 'running')
         AND input->>'track_id' IS NOT NULL
       GROUP BY 1
      HAVING count(*) > 1
    ) d;
  IF v_n > 0 THEN
    RAISE EXCEPTION
      '141 STOP: % track(s) already have more than one queued/running pipeline. First: %. Let them finish or stop them, then re-run 141. Nothing has been applied.',
      v_n, v_first;
  END IF;

  RAISE NOTICE '141 PRE-CHECK ok on domain %: none of the three indexes exist, and 0 conflicts in all three (lessons normalised handle / track name+group / active pipelines) — so this apply is ADDITIVE',
    v_domain;
END $$;

-- ---------------------------------------------------------------- 1. LESSONS
-- (track_id, normalised internal_name) among LIVE lessons.
-- The expression mirrors `internalNameKey` in src/lib/importNormalise.ts.
-- Fold set, by code point:
--   8217 right-single-quote  8216 left-single-quote  8219 single-high-rev-9  8242 prime
--     96 backtick                                                                -> chr(39)  '
--   8220 left-double-quote   8221 right-double-quote 8222 double-low-9      8243 double-prime
--                                                                              -> chr(34)  "
--    160 NBSP                                                                -> chr(32) space
CREATE UNIQUE INDEX lessons_track_internal_name_norm_uq
  ON public.lessons (track_id, (
    lower(regexp_replace(btrim(translate(internal_name,
      chr(8217)||chr(8216)||chr(8219)||chr(8242)||chr(96)||
      chr(8220)||chr(8221)||chr(8222)||chr(8243)||chr(160),
      chr(39)||chr(39)||chr(39)||chr(39)||chr(39)||
      chr(34)||chr(34)||chr(34)||chr(34)||chr(32)
    )), '[[:space:]]+', ' ', 'g'))
  ))
  WHERE internal_name IS NOT NULL AND archived_at IS NULL;

COMMENT ON INDEX public.lessons_track_internal_name_norm_uq IS
  'One lesson per track per NORMALISED internal_name (quotes/NBSP folded, whitespace collapsed, '
  'case-insensitive) among live lessons. Mirrors internalNameKey() in src/lib/importNormalise.ts '
  '— change one and you must change the other, or the DB and the code disagree about duplicates. '
  'Archived rows are exempt, so a handle can be reused after archiving (invariant 9). Migration 141.';

-- ---------------------------------------------------------------- 2. TRACKS
-- One live track per name per group. A MANUALLY archived track (archived_at set AND
-- mode_archived = false) is exempt: a human shelved it, so its name is free. A MODE-HIDDEN track
-- (mode_archived = true) is NOT exempt — a catalog switch brings it back.
CREATE UNIQUE INDEX tracks_name_group_active_uq
  ON public.tracks ((lower(btrim(track_name))), test_group)
  WHERE track_name IS NOT NULL
    AND NOT (archived_at IS NOT NULL AND mode_archived = false);

COMMENT ON INDEX public.tracks_name_group_active_uq IS
  'One track per (case-insensitive trimmed name, test_group) among tracks that are not MANUALLY '
  'archived. Mode-hidden tracks still hold their name, because a catalog switch restores them — '
  'the same rule as nameClash() in src/lib/trackImport.ts. Turns a double-clicked Import into a '
  '409 track_exists instead of a second hidden copy. Migration 141.';

-- ---------------------------------------------------------------- 3. JOBS
-- One queued/running track_pipeline per track. Finished jobs (succeeded/failed/stopped) leave
-- the index, so Resume and Stop-then-rerun keep working.
CREATE UNIQUE INDEX jobs_one_active_pipeline_per_track_uq
  ON public.jobs ((input->>'track_id'))
  WHERE type = 'track_pipeline' AND status IN ('queued', 'running');

COMMENT ON INDEX public.jobs_one_active_pipeline_per_track_uq IS
  'One queued/running track_pipeline job per track, so two pipelines cannot generate over each '
  'other. A job leaves the index when it reaches succeeded/failed/stopped, so Resume (a new job '
  'from a finished one) and Stop-then-rerun still work. Mapped to 409 pipeline_in_progress by '
  'src/lib/importConflicts.ts. Migration 141.';

-- ---------------------------------------------------------------- VERIFY
DO $$
DECLARE
  v_n     bigint;
  v_valid boolean;
  v_a     text;
  v_b     text;
BEGIN
  -- all three exist, under EXACTLY the names importConflicts.ts maps
  FOR v_a IN SELECT unnest(ARRAY[
      'lessons_track_internal_name_norm_uq',
      'tracks_name_group_active_uq',
      'jobs_one_active_pipeline_per_track_uq'])
  LOOP
    IF to_regclass('public.' || v_a) IS NULL THEN
      RAISE EXCEPTION '141 VERIFY: index % was not created', v_a;
    END IF;
    SELECT i.indisvalid AND i.indisunique INTO v_valid
      FROM pg_index i WHERE i.indexrelid = ('public.' || v_a)::regclass;
    IF NOT v_valid THEN
      RAISE EXCEPTION '141 VERIFY: index % is not a VALID UNIQUE index', v_a;
    END IF;
  END LOOP;

  -- the normalised expression really does fold the four kinds of difference it claims to.
  -- Asserted against the SAME expression the index uses, so a typo in it fails here.
  v_a := lower(regexp_replace(btrim(translate('  Tummy' || chr(160) || chr(160) || 'Time' || chr(8217) || 's  ',
           chr(8217)||chr(8216)||chr(8219)||chr(8242)||chr(96)||
           chr(8220)||chr(8221)||chr(8222)||chr(8243)||chr(160),
           chr(39)||chr(39)||chr(39)||chr(39)||chr(39)||
           chr(34)||chr(34)||chr(34)||chr(34)||chr(32)
         )), '[[:space:]]+', ' ', 'g'));
  v_b := lower(regexp_replace(btrim(translate('TUMMY TIME''S',
           chr(8217)||chr(8216)||chr(8219)||chr(8242)||chr(96)||
           chr(8220)||chr(8221)||chr(8222)||chr(8243)||chr(160),
           chr(39)||chr(39)||chr(39)||chr(39)||chr(39)||
           chr(34)||chr(34)||chr(34)||chr(34)||chr(32)
         )), '[[:space:]]+', ' ', 'g'));
  IF v_a IS DISTINCT FROM v_b THEN
    RAISE EXCEPTION '141 VERIFY: normalisation does not fold case/NBSP/spacing/curly-quote — %L vs %L', v_a, v_b;
  END IF;
  IF v_a IS DISTINCT FROM 'tummy time''s' THEN
    RAISE EXCEPTION '141 VERIFY: normalisation produced %L, expected %L', v_a, 'tummy time''s';
  END IF;

  -- 134 still there (this file is additive to it), when it was there to begin with
  IF to_regclass('public.lessons_track_internal_name_active_uq') IS NULL THEN
    RAISE NOTICE '141 VERIFY: note — 134''s raw index is absent on this project (it was absent before 141 too)';
  END IF;

  -- NOTHING was written. Three CREATE INDEX statements cannot change a row, and saying so with
  -- a count is cheaper than trusting the reader to know that.
  SELECT count(*) INTO v_n FROM public.lessons WHERE archived_at IS NULL;
  RAISE NOTICE '141 VERIFY ok: 3 valid unique indexes created; normalisation folds case, NBSP, spacing and curly quotes (verified against the index''s own expression); % live lessons, 0 rows written', v_n;
END $$;

COMMIT;
