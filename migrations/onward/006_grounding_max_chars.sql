-- ============================================================================
-- ONWARD 006: seed app_settings.grounding_max_chars — the reference-document cap
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — ADDITIVE (one INSERT, no DDL)
-- ============================================================================
-- WHY: migration 110 introduced REFERENCE DOCUMENTS (`use_source_documents` on generate/regen) and
-- put their size cap in `app_settings.grounding_max_chars`. There is deliberately NO fallback
-- number in code — a missing cap FAILS the job before the LLM call
-- (`parseGroundingMaxChars`, `src/lib/grounding.ts:42`: "Missing or malformed → FAIL").
-- 110 seeded the row on financial and Moosii. onward never got it, because onward was built from a
-- SCHEMA dump and a schema dump carries objects, not rows (`migrations/README.md`). So on onward
-- today, any generation run with `use_source_documents` fails with
-- "app_settings.grounding_max_chars is missing" — correctly, but for no good reason. This seeds it.
--
-- WHAT: ONE row, `grounding_max_chars = '30000'`. That is MOOSII'S VALUE, read read-only
-- 2026-12-06: Moosii `30000`, financial `30000` — the two agree, so there is one house number and
-- onward joins it rather than inventing a third.
--
-- NO DDL. The value CHECK already exists on onward, inherited through the dump:
--   app_settings_grounding_max_chars_valid
--     CHECK (key <> 'grounding_max_chars' OR value ~ '^[1-9][0-9]*$')
-- so the INSERT below is validated by the database, not merely trusted. PRE-CHECK asserts the
-- constraint is there and validated BEFORE writing — if it were missing, this file would be
-- seeding an unconstrained value and should stop.
--
-- ⚠ NOT SEEDED HERE, and still absent on onward: `followup_max_asks`, `followup_grace_days` and
-- `followup_verified_bonus` (migration 113's keys, also row-seeds a dump could not carry). They
-- gate the ACTIVITY FOLLOW-UP feature, which is a separate decision from document grounding, so
-- they are deliberately out of scope rather than quietly bundled in. After this file onward's
-- `app_settings` is: demo_mode, domain, grounding_max_chars.
--
-- HOW (psql only):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/006_grounding_max_chars.sql
-- No parameters. Idempotent: INSERT … ON CONFLICT DO NOTHING, and the PRE-CHECK refuses a re-run
-- that would find a DIFFERENT value already there (that would be a deliberate local override, and
-- overwriting it silently is exactly what a migration should not do).
-- ============================================================================

BEGIN;

CREATE TEMP TABLE seed_006_before ON COMMIT DROP AS
SELECT key, value FROM public.app_settings;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain  text;
  v_sysid   text;
  v_existing text;
  v_check   text;
  v_valid   boolean;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 006 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %',
      coalesce(v_domain, '<unset> — run onward/000 first');
  END IF;

  SELECT system_identifier::text INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM '7709921036448056681' THEN
    RAISE EXCEPTION 'onward 006 PRE-CHECK: system_identifier is %, expected 7709921036448056681 (the onward project, ref kgidcpuvsktqwwrzyvne)', v_sysid;
  END IF;

  -- The row must not already exist with a different value (see the header).
  SELECT value INTO v_existing FROM public.app_settings WHERE key = 'grounding_max_chars';
  IF v_existing IS NOT NULL AND v_existing IS DISTINCT FROM '30000' THEN
    RAISE EXCEPTION 'onward 006 PRE-CHECK: grounding_max_chars is already % on this project, not 30000 — that looks deliberate, so decide by hand rather than letting this file overwrite it', v_existing;
  END IF;

  -- The value CHECK must be present, so the database validates what we insert.
  SELECT pg_get_constraintdef(oid), convalidated INTO v_check, v_valid
    FROM pg_constraint
   WHERE conrelid = 'public.app_settings'::regclass
     AND conname = 'app_settings_grounding_max_chars_valid';
  IF v_check IS NULL THEN
    RAISE EXCEPTION 'onward 006 PRE-CHECK: app_settings_grounding_max_chars_valid is MISSING — 110 should have arrived with the schema dump; stop rather than seed an unconstrained cap';
  END IF;
  IF NOT v_valid THEN
    RAISE EXCEPTION 'onward 006 PRE-CHECK: app_settings_grounding_max_chars_valid exists but is NOT VALIDATED (%)', v_check;
  END IF;

  RAISE NOTICE 'onward 006 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681; grounding_max_chars %; the value CHECK is present and validated; % app_settings row(s) fingerprinted',
    coalesce('already ' || v_existing, 'absent'), (SELECT count(*) FROM seed_006_before);
END $pre$;

-- ---- the seed ------------------------------------------------------------------------------
INSERT INTO public.app_settings (key, value) VALUES ('grounding_max_chars', '30000')
ON CONFLICT (key) DO NOTHING;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_value text;
  v_moved int;
  v_rows  int;
BEGIN
  SELECT value INTO v_value FROM public.app_settings WHERE key = 'grounding_max_chars';
  IF v_value IS DISTINCT FROM '30000' THEN
    RAISE EXCEPTION 'onward 006 VERIFY: grounding_max_chars is %, expected 30000 (Moosii''s and financial''s value)', coalesce(v_value, '<missing>');
  END IF;
  -- The code's own parse rule: a positive integer, no sign, no spaces (src/lib/grounding.ts).
  IF v_value !~ '^[1-9][0-9]*$' THEN
    RAISE EXCEPTION 'onward 006 VERIFY: grounding_max_chars % would not parse as a positive integer', v_value;
  END IF;

  -- Nothing else moved: no pre-existing value changed, and the count grew by exactly one.
  SELECT count(*) INTO v_moved
    FROM seed_006_before b
    LEFT JOIN public.app_settings a ON a.key = b.key
   WHERE a.value IS DISTINCT FROM b.value;
  IF v_moved <> 0 THEN
    RAISE EXCEPTION 'onward 006 VERIFY: % pre-existing app_settings row(s) changed value', v_moved;
  END IF;
  IF (SELECT count(*) FROM public.app_settings) <> (SELECT count(*) FROM seed_006_before) + 1 THEN
    RAISE EXCEPTION 'onward 006 VERIFY: app_settings row count moved by more than the one new key';
  END IF;

  -- demo_mode and domain are the two this project must still carry (005, 000).
  IF (SELECT value FROM public.app_settings WHERE key = 'domain') IS DISTINCT FROM 'onward'
     OR (SELECT value FROM public.app_settings WHERE key = 'demo_mode') IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'onward 006 VERIFY: domain or demo_mode is no longer what 000/005 left';
  END IF;

  SELECT count(*) INTO v_rows FROM public.app_settings;
  RAISE NOTICE 'onward 006 VERIFY ok: grounding_max_chars = 30000 (parses as a positive integer, matches Moosii and financial); % app_settings row(s) now (%); domain=onward and demo_mode=true untouched; no pre-existing value moved',
    v_rows, (SELECT string_agg(key, ',' ORDER BY key) FROM public.app_settings);
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: generation with `use_source_documents` can run on onward — the cap is 30,000
-- characters across the lesson's linked `source_documents`, over which the job fails BEFORE the
-- LLM call (110). The cap applies to GENERATION ONLY, never to the reviewers.
-- READ-BACK (read-only): SELECT key, value FROM app_settings ORDER BY key;
-- ---------------------------------------------------------------------------
