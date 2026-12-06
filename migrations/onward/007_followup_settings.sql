-- ============================================================================
-- ONWARD 007: the three activity-follow-up settings migration 113 seeded as rows
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — CLASS: ADDITIVE (inserts 3 missing rows)
-- ============================================================================
-- WHY: onward was built from a schema-only dump, which carries objects but never rows, so
-- migration 113's three `app_settings` seeds never arrived (recorded as ⚠ absent in
-- migrations/README.md and docs/onward-standup.md). 113's two value CHECKs DID arrive — they are
-- constraints, not rows — so this file only has to insert.
--
-- WHAT IS BROKEN WITHOUT THEM, and it is SILENT both times — nothing raises, nothing logs:
--   * `activity_followup_limits()` returns (NULL, NULL), so every predicate in
--     `user_activity_followups_due` that uses them is NULL and **the due view is permanently
--     EMPTY**: no follow-up is ever asked, however many activities are committed.
--   * `resolve_activity_followups()` reads the bonus as NULL and passes it to `activity_award`,
--     whose `greatest(coalesce(p_amount, 0), 0)` turns it into **0** — the follow-up is marked
--     verified and the user is paid nothing.
--
-- VALUES: Moosii's, read read-only on 2026-12-06 — followup_max_asks 2, followup_grace_days 14,
-- followup_verified_bonus 5. Identical to 113's own seeds; no judgement is being exercised here.
--
-- WHAT THIS FILE DOES NOT DO: it does not touch `domain`, `demo_mode` or `grounding_max_chars`
-- (onward's three existing rows), it adds no constraint, and it REFUSES rather than overwriting if
-- any of the three already holds a different value — ON CONFLICT DO NOTHING plus a PRE-CHECK that
-- names the row it found. 113's own CHECKs still police the values independently.
--
-- HOW (psql only, no parameters):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/007_followup_settings.sql
-- Idempotent: a re-run inserts nothing and VERIFY still passes.
-- ============================================================================

BEGIN;

CREATE TEMP TABLE onward_007_want ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('followup_max_asks',       '2'),
  ('followup_grace_days',    '14'),
  ('followup_verified_bonus', '5')
) AS t(key, value);

CREATE TEMP TABLE onward_007_before ON COMMIT DROP AS
SELECT key, value FROM public.app_settings;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain  text;
  v_sysid   text;
  v_clash   text;
  v_present int;
  v_checks  int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 007 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %',
      coalesce(v_domain, '(null)');
  END IF;

  SELECT system_identifier::text INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM '7709921036448056681' THEN
    RAISE EXCEPTION 'onward 007 PRE-CHECK: system_identifier is %, expected 7709921036448056681 (the demo onward project, ref kgidcpuvsktqwwrzyvne)', v_sysid;
  END IF;

  -- Absent, or already EXACTLY the wanted value. A different value is someone's deliberate
  -- setting and this file must not quietly replace it.
  SELECT string_agg(format('%s is %s, this file seeds %s', s.key, s.value, w.value), '; ' ORDER BY s.key)
    INTO v_clash
    FROM public.app_settings s JOIN onward_007_want w ON w.key = s.key
   WHERE s.value IS DISTINCT FROM w.value;
  IF v_clash IS NOT NULL THEN
    RAISE EXCEPTION 'onward 007 PRE-CHECK: % — REFUSING to overwrite a value someone set on purpose; decide by hand', v_clash;
  END IF;

  SELECT count(*) INTO v_present
    FROM public.app_settings s JOIN onward_007_want w ON w.key = s.key;

  -- 113's value CHECKs came with the schema dump; if they are missing, the rows would go in
  -- unpoliced and a later bad edit would be accepted.
  SELECT count(*) INTO v_checks FROM pg_constraint
   WHERE conrelid = 'public.app_settings'::regclass
     AND conname IN ('app_settings_followup_positive', 'app_settings_followup_bonus_valid')
     AND convalidated;
  IF v_checks <> 2 THEN
    RAISE EXCEPTION 'onward 007 PRE-CHECK: expected both of migration 113''s value CHECKs (app_settings_followup_positive, app_settings_followup_bonus_valid) present and validated, found %', v_checks;
  END IF;

  RAISE NOTICE 'onward 007 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, both of 113''s value CHECKs present and validated, % of the 3 follow-up row(s) already present with the wanted value, % app_settings row(s) now',
    v_present, (SELECT count(*) FROM onward_007_before);
END $pre$;

-- ---- the seed ------------------------------------------------------------------------------
INSERT INTO public.app_settings (key, value)
SELECT key, value FROM onward_007_want
ON CONFLICT (key) DO NOTHING;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_bad     text;
  v_limits  record;
  v_bonus   integer;
  v_moved   int;
  v_rows    int;
  v_before  int := (SELECT count(*) FROM onward_007_before);
BEGIN
  SELECT string_agg(format('%s=%s (wanted %s)', w.key, coalesce(s.value, '<absent>'), w.value), '; ' ORDER BY w.key)
    INTO v_bad
    FROM onward_007_want w LEFT JOIN public.app_settings s ON s.key = w.key
   WHERE s.value IS DISTINCT FROM w.value;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 007 VERIFY: %', v_bad;
  END IF;

  -- The reader, not just the row: this is the function the due view cross-joins.
  SELECT * INTO v_limits FROM public.activity_followup_limits();
  IF v_limits.max_asks IS DISTINCT FROM 2 OR v_limits.grace_days IS DISTINCT FROM 14 THEN
    RAISE EXCEPTION 'onward 007 VERIFY: activity_followup_limits() returned (%, %), expected (2, 14)',
      coalesce(v_limits.max_asks::text, 'null'), coalesce(v_limits.grace_days::text, 'null');
  END IF;
  SELECT value::int INTO v_bonus FROM public.app_settings WHERE key = 'followup_verified_bonus';
  IF v_bonus IS DISTINCT FROM 5 THEN
    RAISE EXCEPTION 'onward 007 VERIFY: the bonus reads as %, expected 5', coalesce(v_bonus::text, 'null');
  END IF;

  -- Nothing that was already here moved, and only the missing rows were added.
  SELECT count(*) INTO v_moved
    FROM onward_007_before b JOIN public.app_settings s ON s.key = b.key
   WHERE s.value IS DISTINCT FROM b.value;
  IF v_moved <> 0 THEN
    RAISE EXCEPTION 'onward 007 VERIFY: % pre-existing app_settings row(s) changed value', v_moved;
  END IF;
  SELECT count(*) INTO v_rows FROM public.app_settings;
  IF v_rows <> v_before + (SELECT count(*) FROM onward_007_want w
                            WHERE NOT EXISTS (SELECT 1 FROM onward_007_before b WHERE b.key = w.key)) THEN
    RAISE EXCEPTION 'onward 007 VERIFY: app_settings holds % row(s), which is not % plus the rows this file had to add', v_rows, v_before;
  END IF;

  RAISE NOTICE 'onward 007 VERIFY ok: followup_max_asks=2, followup_grace_days=14, followup_verified_bonus=5; activity_followup_limits() returns (2, 14) so user_activity_followups_due can match rows; no pre-existing row changed value; app_settings went from % to % row(s)',
    v_before, v_rows;
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: the due view can return rows on onward (it still needs a published activity
-- lesson with follow-up columns and a committed row — none exist yet), and a data-verified
-- follow-up pays 5 moosies instead of silently paying 0.
-- READ-BACK (read-only): SELECT key, value FROM app_settings ORDER BY key;   -- 6 rows
--                        SELECT * FROM activity_followup_limits();           -- (2, 14)
-- UNDO: DELETE FROM public.app_settings
--        WHERE key IN ('followup_max_asks','followup_grace_days','followup_verified_bonus');
-- ---------------------------------------------------------------------------
