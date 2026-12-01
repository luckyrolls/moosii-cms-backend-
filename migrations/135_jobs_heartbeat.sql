-- ============================================================================
-- MIGRATION 135: jobs.heartbeat_at + jobs.instance_id
--
-- *** BOTH PROJECTS. Schema only, no rows. ADDITIVE. ***
-- ============================================================================
-- WHY. A job runs IN-PROCESS, fire-and-forget (src/jobs/runner.ts). Today the only cleanup is
-- `reapStaleJobs`, which fails `running` jobs older than 10 minutes and runs ONCE at startup
-- (src/index.ts, inside the app.listen callback). Measured against real runs, that is wrong in
-- both directions:
--
--   • TOO SHORT for a timer. A single `generate_sub_segment_image` job has run for 1245 s
--     (20.8 minutes); `generate_track_images` averages 249 s. A periodic 10-minute reaper
--     would mark LIVE work as orphaned.
--   • NEVER RUNS AGAIN. A job killed by a redeploy at minute 4 is younger than the cutoff, so
--     the startup sweep skips it — and nothing sweeps again. It stays `running` for ever, and
--     the CMS shows it as in progress with no way for anyone to clear it.
--
-- WHY NOT "EVERYTHING RUNNING AT BOOT IS DEAD". Because Render deploys OVERLAP. Render's docs
-- (render.com/docs/deploys): "your _original_ instance continues to receive all incoming
-- traffic while the new instance is spinning up", and SIGTERM reaches the old instance only
-- "After 60 seconds" — so at the moment a new instance boots, the old one is still alive and
-- still running jobs. A blanket boot sweep would kill live work. (This corrects the
-- recommendation in docs/FINDINGS-track-pipeline.md §6, which was written before that was
-- checked.)
--
-- WHAT THESE TWO COLUMNS BUY. A LIVENESS signal instead of an age guess:
--   heartbeat_at — refreshed every 30 s by the process running the job, so "is it alive?" stops
--                  being inferred from how long it has been going. A 21-minute job with a fresh
--                  heartbeat is obviously fine; a 4-minute job whose process died is obviously
--                  not. The sweep can then be frequent (60 s) and its threshold short (3 min)
--                  without ever racing a long job.
--   instance_id  — which process owns the job, so a SIGTERM handler can fail exactly ITS OWN
--                  running jobs and leave the other instance's alone. Without this, the
--                  overlap above makes a shutdown sweep indistinguishable from sabotage.
--
-- Both NULLABLE with no default and no backfill: a row written before this migration simply
-- has no heartbeat, and the sweep falls back to `started_at` with a much longer threshold for
-- exactly those rows. Nothing existing changes.
--
-- The index is on the column the sweep filters by, which is the only new read pattern:
-- `status = 'running'` ordered by liveness. Partial, because no other status is ever swept.
--
-- UNDO: DROP INDEX IF EXISTS public.idx_jobs_running_heartbeat;
--       ALTER TABLE public.jobs DROP COLUMN IF EXISTS heartbeat_at, DROP COLUMN IF EXISTS instance_id;
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii','financial') THEN
    RAISE EXCEPTION '135 PRE-CHECK: app_settings.domain is %, expected moosii or financial',
      coalesce(v_domain, '(null)');
  END IF;

  IF to_regclass('public.jobs') IS NULL THEN
    RAISE EXCEPTION '135 PRE-CHECK: public.jobs does not exist';
  END IF;

  -- Additive means additive: refuse if either name is already taken, rather than quietly
  -- doing nothing and leaving the apply log looking successful.
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema='public' AND table_name='jobs' AND column_name='heartbeat_at') THEN
    RAISE EXCEPTION '135 PRE-CHECK: jobs.heartbeat_at already exists';
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema='public' AND table_name='jobs' AND column_name='instance_id') THEN
    RAISE EXCEPTION '135 PRE-CHECK: jobs.instance_id already exists';
  END IF;
  IF to_regclass('public.idx_jobs_running_heartbeat') IS NOT NULL THEN
    RAISE EXCEPTION '135 PRE-CHECK: idx_jobs_running_heartbeat already exists';
  END IF;

  RAISE NOTICE '135 PRE-CHECK ok on domain % — both column names free', v_domain;
END $$;

-- ============================================================================ THE COLUMNS
ALTER TABLE public.jobs
  ADD COLUMN heartbeat_at timestamptz,
  ADD COLUMN instance_id  text;

COMMENT ON COLUMN public.jobs.heartbeat_at IS
  'Migration 135: refreshed every 30s by the process running this job. The orphan sweep uses '
  'LIVENESS, not age — a 21-minute job with a fresh heartbeat is healthy, a 4-minute job whose '
  'process died is not. NULL on rows written before 135 (the sweep falls back to started_at '
  'with a much longer threshold for those) and on jobs that have not started.';

COMMENT ON COLUMN public.jobs.instance_id IS
  'Migration 135: the boot id of the process that started this job. Render deploys OVERLAP — the '
  'old instance keeps running jobs while the new one boots — so a shutdown handler must fail '
  'exactly ITS OWN running jobs and leave the other instance''s alone.';

-- The sweep's only read pattern. Partial: no other status is ever swept.
CREATE INDEX idx_jobs_running_heartbeat
  ON public.jobs (heartbeat_at)
  WHERE status = 'running';

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_n      int;
  v_type   text;
  v_null   text;
  v_def    text;
  v_before bigint;
  v_after  bigint;
  v_err    text;
BEGIN
  -- 1. Both columns exist, with the right type, NULLABLE, and no default.
  FOR v_type, v_null, v_def IN
    SELECT data_type, is_nullable, coalesce(column_default, '(none)')
      FROM information_schema.columns
     WHERE table_schema='public' AND table_name='jobs'
       AND column_name IN ('heartbeat_at','instance_id')
  LOOP
    IF v_null <> 'YES' THEN
      RAISE EXCEPTION '135 VERIFY: a new column is NOT NULL (%), which would break every existing insert', v_type;
    END IF;
    IF v_def <> '(none)' THEN
      RAISE EXCEPTION '135 VERIFY: a new column has a default (%), which this migration does not want', v_def;
    END IF;
  END LOOP;

  SELECT count(*) INTO v_n FROM information_schema.columns
   WHERE table_schema='public' AND table_name='jobs'
     AND column_name IN ('heartbeat_at','instance_id');
  IF v_n <> 2 THEN
    RAISE EXCEPTION '135 VERIFY: expected both new columns, found %', v_n;
  END IF;

  SELECT data_type INTO v_type FROM information_schema.columns
   WHERE table_schema='public' AND table_name='jobs' AND column_name='heartbeat_at';
  IF v_type <> 'timestamp with time zone' THEN
    RAISE EXCEPTION '135 VERIFY: heartbeat_at is %, expected timestamp with time zone', v_type;
  END IF;
  SELECT data_type INTO v_type FROM information_schema.columns
   WHERE table_schema='public' AND table_name='jobs' AND column_name='instance_id';
  IF v_type <> 'text' THEN
    RAISE EXCEPTION '135 VERIFY: instance_id is %, expected text', v_type;
  END IF;

  -- 2. The index exists, is partial on running, and is valid.
  IF to_regclass('public.idx_jobs_running_heartbeat') IS NULL THEN
    RAISE EXCEPTION '135 VERIFY: idx_jobs_running_heartbeat is missing';
  END IF;
  IF NOT (SELECT indisvalid FROM pg_index WHERE indexrelid='public.idx_jobs_running_heartbeat'::regclass) THEN
    RAISE EXCEPTION '135 VERIFY: idx_jobs_running_heartbeat is INVALID';
  END IF;
  IF (SELECT indexdef FROM pg_indexes
       WHERE schemaname='public' AND indexname='idx_jobs_running_heartbeat') NOT LIKE '%WHERE (status = ''running''::text)%' THEN
    RAISE EXCEPTION '135 VERIFY: the index is not partial on status = running';
  END IF;

  -- 3. EXISTING ROWS ARE UNTOUCHED: every job still has a NULL heartbeat and NULL instance.
  SELECT count(*) INTO v_n FROM public.jobs
   WHERE heartbeat_at IS NOT NULL OR instance_id IS NOT NULL;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '135 VERIFY: % existing row(s) already carry a heartbeat or instance — this migration backfills nothing', v_n;
  END IF;

  -- 4. AN INSERT THAT NAMES NEITHER COLUMN STILL WORKS — the whole point of "additive". Proven
  --    on live data in a sub-transaction that always rolls back, so no probe row is committed.
  SELECT count(*) INTO v_before FROM public.jobs;
  BEGIN
    INSERT INTO public.jobs (type, status, input)
    VALUES ('dummy', 'queued', '{"probe":"135 VERIFY"}'::jsonb);
    RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
  EXCEPTION WHEN OTHERS THEN
    v_err := SQLERRM;
    IF v_err <> 'ROLLBACK_THE_PROBE' THEN
      RAISE EXCEPTION '135 VERIFY: an insert naming neither new column FAILED (%) — the columns are not additive', v_err;
    END IF;
  END;
  SELECT count(*) INTO v_after FROM public.jobs;
  IF v_after <> v_before THEN
    RAISE EXCEPTION '135 VERIFY: the probe left % row(s) behind', v_after - v_before;
  END IF;

  RAISE NOTICE '135 VERIFY ok: heartbeat_at + instance_id are nullable and defaultless, the partial index is valid, 0 rows backfilled, and a two-column-free insert still works';
END $$;

COMMIT;
