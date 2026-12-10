-- ============================================================================
-- ONWARD 011: bring ONE demo follow-up forward to 08:00 Eastern on 2026-12-10
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — CLASS: REVIEW REQUIRED (updates one existing row)
-- ============================================================================
-- WHY (Mark, 2026-12-09): the demo needs the "Did you do it?" check-in to be showing on the morning
-- of 2026-12-10. Mark tapped "I'll do it" on the activity "Call a friend you have not spoken too in
-- a long time" (followup_after_days = 1) at 2026-12-10 01:43:29 UTC, so it is due 24 hours later —
-- 20:43 Eastern on 2026-12-10, too late. One day is the shortest follow-up there is, and no route
-- can move a due date earlier ("Not yet" only moves it later), so this is a data change.
--
-- WHAT: `UPDATE public.user_activity_followups SET due_at = '2026-12-10 13:00:00+00'` (08:00 EST)
-- for exactly ONE row, by id. No other column (committed_at, asks, status, verify_mode untouched),
-- no other row, no insert, no delete. This project is a DEMO database that will be wiped, never
-- promoted (README "Onward track") — this file must never run anywhere else, and its PRE-CHECK
-- pins the onward system_identifier and demo_mode = 'true' to make that structural.
--
-- EFFECT: from 08:00 Eastern the row satisfies `user_activity_followups_due` (due_at <= now(),
-- asks 0 < followup_max_asks 2, inside followup_grace_days 14, published activity, live track),
-- so the app's check-in overlay shows it on launch. Answering it then works exactly as usual.
--
-- GUARDS: the row must be exactly the one Mark committed — status 'committed', asks 0, the named
-- lesson, and due_at EITHER the original 2026-12-11 01:43:29.257426+00 OR already the target (a
-- re-run is a no-op). Anything else RAISES and nothing changes.
--
-- HOW (psql only, no parameters):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/011_demo_followup_due_earlier.sql
--
-- UNDO (puts the original due time back):
--   UPDATE public.user_activity_followups SET due_at = '2026-12-11 01:43:29.257426+00'
--    WHERE id = '7ca965ce-d1e7-4215-b65a-8ed296179e4e' AND status = 'committed';
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_sysid  bigint;
  v_domain text;
  v_demo   text;
  v_row    record;
BEGIN
  SELECT system_identifier INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM 7709921036448056681 THEN
    RAISE EXCEPTION 'onward 011 PRE-CHECK: system_identifier % is not the onward demo project', v_sysid;
  END IF;

  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  SELECT value INTO v_demo   FROM public.app_settings WHERE key = 'demo_mode';
  IF v_domain IS DISTINCT FROM 'onward' OR v_demo IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'onward 011 PRE-CHECK: domain=% demo_mode=% (need onward / true)', v_domain, v_demo;
  END IF;

  SELECT f.status, f.asks, f.due_at, l.lesson_name INTO v_row
    FROM public.user_activity_followups f
    JOIN public.lessons l ON l.id = f.lesson_id
   WHERE f.id = '7ca965ce-d1e7-4215-b65a-8ed296179e4e'
     AND f.lesson_id = '71b7f258-ff4b-44a2-abdd-8c05a9839146';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'onward 011 PRE-CHECK: follow-up row not found';
  END IF;
  IF v_row.status IS DISTINCT FROM 'committed' OR v_row.asks IS DISTINCT FROM 0
     OR v_row.lesson_name NOT LIKE 'Call a friend%' THEN
    RAISE EXCEPTION 'onward 011 PRE-CHECK: row is status=% asks=% lesson=% (need committed / 0 / Call a friend…)',
      v_row.status, v_row.asks, v_row.lesson_name;
  END IF;
  IF v_row.due_at NOT IN ('2026-12-11 01:43:29.257426+00'::timestamptz, '2026-12-10 13:00:00+00'::timestamptz) THEN
    RAISE EXCEPTION 'onward 011 PRE-CHECK: due_at % is neither the original nor the target', v_row.due_at;
  END IF;

  RAISE NOTICE 'onward 011 PRE-CHECK ok: system_identifier %, domain onward, demo_mode true, row committed/0, due_at %',
    v_sysid, v_row.due_at;
END $$;

UPDATE public.user_activity_followups
   SET due_at = '2026-12-10 13:00:00+00'
 WHERE id = '7ca965ce-d1e7-4215-b65a-8ed296179e4e'
   AND status = 'committed'
   AND due_at = '2026-12-11 01:43:29.257426+00';

DO $$
DECLARE
  v_row record;
  v_other int;
BEGIN
  SELECT status, asks, due_at, committed_at INTO v_row
    FROM public.user_activity_followups WHERE id = '7ca965ce-d1e7-4215-b65a-8ed296179e4e';
  IF v_row.status IS DISTINCT FROM 'committed' OR v_row.asks IS DISTINCT FROM 0
     OR v_row.due_at IS DISTINCT FROM '2026-12-10 13:00:00+00'::timestamptz
     OR v_row.committed_at IS DISTINCT FROM '2026-12-10 01:43:29.257426+00'::timestamptz THEN
    RAISE EXCEPTION 'onward 011 VERIFY: row is status=% asks=% due_at=% committed_at=%',
      v_row.status, v_row.asks, v_row.due_at, v_row.committed_at;
  END IF;

  SELECT count(*) INTO v_other FROM public.user_activity_followups
   WHERE id <> '7ca965ce-d1e7-4215-b65a-8ed296179e4e' AND due_at = '2026-12-10 13:00:00+00'::timestamptz;
  IF v_other <> 0 THEN
    RAISE EXCEPTION 'onward 011 VERIFY: % other row(s) carry the target due_at', v_other;
  END IF;

  RAISE NOTICE 'onward 011 VERIFY ok: due_at 2026-12-10 13:00:00+00 (08:00 EST), committed, asks 0, committed_at unchanged';
END $$;

COMMIT;
