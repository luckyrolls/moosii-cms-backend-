-- ============================================================================
-- MIGRATION 136: jobs.stop_requested_at, and 'stopped' as a job status
--
-- *** BOTH PROJECTS. Schema only, no rows. ***
-- *** PART (a) IS ADDITIVE. PART (b) IS REVIEW REQUIRED — it DROPs and re-adds a CHECK
--     constraint on the busiest table in the schema. ***
-- ============================================================================
-- WHY. The track pipeline (titles -> content -> images) runs for 10-20 minutes, so it needs a
-- Stop that works mid-stage, and a stopped run has to be distinguishable from a failed one.
-- Today neither exists: there is no stop mechanism of any kind, and `jobs_status_check` admits
-- exactly four statuses.
--
-- (a) stop_requested_at — ADDITIVE, nullable, no default, no backfill. A request to stop, not a
--     state: the parent reads it before each stage and the two batch handlers read it between
--     units, finish the unit in flight, and end early with their partial results intact. A
--     timestamp rather than a boolean so "when was this asked for" is answerable, which matters
--     when a stop and a natural finish race.
--
-- (b) 'stopped' — REVIEW REQUIRED. Reporting a deliberate stop as `failed` would corrupt the one
--     signal every caller reads: the CMS, the MLP rebuild coalescer
--     (`listOpenRebuilds` filters on queued/running), and the orphan sweep all branch on
--     `status`. A stopped run is not a failure and must not be counted as one.
--
--     WHY DROP + RE-ADD rather than ALTER: PostgreSQL has no "widen a CHECK" operation. The
--     only route is DROP CONSTRAINT then ADD CONSTRAINT, both inside this transaction, so there
--     is no window in which `jobs` is unconstrained.
--
--     WHAT COULD GO WRONG, and what this file does about it:
--       • A row outside the NEW set would make the ADD fail and abort the whole migration.
--         The PRE-CHECK counts those first and names them, so the failure is actionable rather
--         than a bare 23514 from the ADD.
--       • The new set is a strict SUPERSET of the old one, so no existing row can be invalidated
--         by construction — asserted anyway, because "by construction" is how surprises happen.
--       • Code that enumerates statuses must learn the new one. Nothing today writes 'stopped';
--         the handlers that will are in the same commit and are NOT deployed until this is
--         applied on both projects.
--
-- The constraint is re-added under the SAME NAME (`jobs_status_check`), so nothing that refers
-- to it by name changes, and the VERIFY proves the final set is exactly five values — both that
-- all five are accepted and that a sixth is refused.
--
-- NO index on stop_requested_at: it is read by primary key (the parent and its child), never
-- scanned.
--
-- UNDO:
--   ALTER TABLE public.jobs DROP CONSTRAINT jobs_status_check;
--   -- fail any rows that used the new status first, or the re-add below will refuse:
--   --   UPDATE public.jobs SET status = 'failed' WHERE status = 'stopped';
--   ALTER TABLE public.jobs ADD CONSTRAINT jobs_status_check
--     CHECK (status = ANY (ARRAY['queued'::text, 'running'::text, 'succeeded'::text, 'failed'::text]));
--   ALTER TABLE public.jobs DROP COLUMN IF EXISTS stop_requested_at;
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain  text;
  v_def     text;
  v_bad     int;
  v_names   text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii','financial') THEN
    RAISE EXCEPTION '136 PRE-CHECK: app_settings.domain is %, expected moosii or financial',
      coalesce(v_domain, '(null)');
  END IF;

  -- (a) the column name must be free.
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema='public' AND table_name='jobs' AND column_name='stop_requested_at') THEN
    RAISE EXCEPTION '136 PRE-CHECK: jobs.stop_requested_at already exists';
  END IF;

  -- (b) the constraint must exist and still be the four-value version this migration expects
  -- to replace. Naming what was found, so a surprise is diagnosable without a second query.
  SELECT pg_get_constraintdef(oid) INTO v_def
    FROM pg_constraint
   WHERE conrelid = 'public.jobs'::regclass AND conname = 'jobs_status_check';
  IF v_def IS NULL THEN
    RAISE EXCEPTION '136 PRE-CHECK: jobs_status_check does not exist on public.jobs';
  END IF;
  IF v_def NOT LIKE '%''queued''%' OR v_def NOT LIKE '%''running''%'
     OR v_def NOT LIKE '%''succeeded''%' OR v_def NOT LIKE '%''failed''%' THEN
    RAISE EXCEPTION '136 PRE-CHECK: jobs_status_check is not the expected four-value check. Found: %', v_def;
  END IF;
  IF v_def LIKE '%''stopped''%' THEN
    RAISE EXCEPTION '136 PRE-CHECK: jobs_status_check already admits ''stopped'' — this migration has already run';
  END IF;

  -- EVERY EXISTING ROW must satisfy the NEW set. It is a superset of the old one, so this can
  -- only fail if something wrote around the constraint — in which case the ADD would abort the
  -- migration with a bare 23514, and this message is the one worth having instead.
  SELECT count(*), coalesce(string_agg(DISTINCT status, ', '), '')
    INTO v_bad, v_names
    FROM public.jobs
   WHERE status NOT IN ('queued','running','succeeded','failed','stopped');
  IF v_bad <> 0 THEN
    RAISE EXCEPTION '136 PRE-CHECK: % existing job row(s) hold a status outside the new set (%). Resolve them before widening the constraint.',
      v_bad, v_names;
  END IF;

  RAISE NOTICE '136 PRE-CHECK ok on domain % — column free, constraint is the expected 4-value version, 0 rows outside the new 5-value set',
    v_domain;
END $$;

-- ============================================================================ (a) THE COLUMN
ALTER TABLE public.jobs ADD COLUMN stop_requested_at timestamptz;

COMMENT ON COLUMN public.jobs.stop_requested_at IS
  'Migration 136: when a stop was REQUESTED (not when it took effect). The pipeline parent '
  'reads it before each stage; the content and image batch handlers read it between units, '
  'finish the unit in flight and end `stopped` with their partial results. A timestamp rather '
  'than a boolean so a stop racing a natural finish is diagnosable.';

-- ============================================================================ (b) THE STATUS
-- DROP + ADD in ONE transaction: PostgreSQL cannot widen a CHECK in place, and doing it here
-- means `jobs` is never unconstrained from any other session's point of view.
ALTER TABLE public.jobs DROP CONSTRAINT jobs_status_check;

ALTER TABLE public.jobs ADD CONSTRAINT jobs_status_check
  CHECK (status = ANY (ARRAY['queued'::text, 'running'::text, 'succeeded'::text, 'failed'::text, 'stopped'::text]));

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_def    text;
  v_null   text;
  v_defval text;
  v_before bigint;
  v_after  bigint;
  v_err    text;
  v_status text;
BEGIN
  -- (a) the column: present, nullable, no default, nothing backfilled.
  SELECT is_nullable, coalesce(column_default,'(none)') INTO v_null, v_defval
    FROM information_schema.columns
   WHERE table_schema='public' AND table_name='jobs' AND column_name='stop_requested_at';
  IF v_null IS NULL THEN
    RAISE EXCEPTION '136 VERIFY: jobs.stop_requested_at is missing';
  END IF;
  IF v_null <> 'YES' THEN
    RAISE EXCEPTION '136 VERIFY: stop_requested_at is NOT NULL, which would break every existing insert';
  END IF;
  IF v_defval <> '(none)' THEN
    RAISE EXCEPTION '136 VERIFY: stop_requested_at has a default (%)', v_defval;
  END IF;
  IF (SELECT count(*) FROM public.jobs WHERE stop_requested_at IS NOT NULL) <> 0 THEN
    RAISE EXCEPTION '136 VERIFY: a row already carries stop_requested_at — this migration backfills nothing';
  END IF;

  -- (b) the constraint: present, under the same name, admitting exactly five values.
  SELECT pg_get_constraintdef(oid) INTO v_def
    FROM pg_constraint
   WHERE conrelid = 'public.jobs'::regclass AND conname = 'jobs_status_check';
  IF v_def IS NULL THEN
    RAISE EXCEPTION '136 VERIFY: jobs_status_check is GONE — the re-add did not happen';
  END IF;
  IF v_def NOT LIKE '%''stopped''%' THEN
    RAISE EXCEPTION '136 VERIFY: jobs_status_check does not admit ''stopped''. Found: %', v_def;
  END IF;

  -- ALL FIVE ACCEPTED, and a sixth REFUSED — proven by insert, in a sub-transaction that always
  -- rolls back. A CHECK that reads right and behaves wrong is exactly what a definition string
  -- cannot tell you.
  SELECT count(*) INTO v_before FROM public.jobs;
  BEGIN
    FOREACH v_status IN ARRAY ARRAY['queued','running','succeeded','failed','stopped'] LOOP
      INSERT INTO public.jobs (type, status, input)
      VALUES ('dummy', v_status, jsonb_build_object('probe','136 VERIFY','status',v_status));
    END LOOP;

    -- …and the sixth must be refused.
    BEGIN
      INSERT INTO public.jobs (type, status, input)
      VALUES ('dummy', 'paused', '{"probe":"136 VERIFY"}'::jsonb);
      RAISE EXCEPTION '136 VERIFY: status ''paused'' was ACCEPTED — the constraint is not limiting the set';
    EXCEPTION WHEN check_violation THEN
      NULL;   -- refused, as it must be
    END;

    RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
  EXCEPTION WHEN OTHERS THEN
    v_err := SQLERRM;
    IF v_err <> 'ROLLBACK_THE_PROBE' THEN
      RAISE EXCEPTION '136 VERIFY: the status probe failed — %', v_err;
    END IF;
  END;

  SELECT count(*) INTO v_after FROM public.jobs;
  IF v_after <> v_before THEN
    RAISE EXCEPTION '136 VERIFY: the probes left % row(s) behind', v_after - v_before;
  END IF;

  RAISE NOTICE '136 VERIFY ok: stop_requested_at is nullable and defaultless with 0 rows backfilled; jobs_status_check accepts all five statuses and refuses a sixth';
END $$;

COMMIT;
