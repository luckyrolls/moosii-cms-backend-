-- ============================================================================
-- MIGRATION 143: tracks.classifier_eligible — the ONE door the classifier reads through
--   SHARED (moosii + financial + onward)   — DRAFT (pending apply)   — ADDITIVE
-- ============================================================================
-- WHY (Mark, 2026-12-06; docs/FINDINGS-onward-freetext.md §4):
-- `POST /classify-update` proposes tracks from a catalogue assembled at call time, and that
-- catalogue filters on `archived_at` and NOTHING ELSE (`assembleCatalog`,
-- src/lib/classifyCatalog.ts). `applyGate` then drops any proposal whose track_id is not in the
-- catalogue — so "in the catalogue" IS "auto-addable to a user's plan".
--
-- onward's demo catalogue already contains two tracks that must NEVER be added automatically:
-- **When Mood Is Low** and **Facing a Recurrence** (seeded by onward/003, whose own descriptions
-- both begin "HOLD: do not generate content for this track until …"). They became reachable the
-- moment a classify_update prompt row existed, and a prompt instruction is NOT an access control.
-- This column is the hard block; `migrations/onward/008` is the onward-only file that sets it.
--
-- WHY A COLUMN AND NOT ARCHIVAL: archival is the CMS/app VISIBILITY mechanism (invariant 6), and
-- the demo is meant to SHOW these tracks — a human may add one by hand, and content may be written
-- for them later. "Visible but not auto-addable" is a different property and needs its own flag.
-- (Rejected alternatives, with reasons, are in FINDINGS-onward-freetext §4b: an app_settings uuid
-- list has no FK and no CMS affordance; a code deny-list by name breaks on a CMS rename.)
--
-- WHAT: ONE column on `public.tracks`.
--     classifier_eligible boolean NOT NULL DEFAULT true
-- DEFAULT TRUE IS THE POINT — this file is INERT everywhere. Every existing row on all three
-- projects becomes `true`, which is exactly today's behaviour, so applying it changes nothing
-- observable until onward/008 (or a CMS edit) sets a row false. Moosii and financial end up with
-- the column and no behaviour change at all.
--
-- NO GRANT IS NEEDED, and that is checked rather than assumed: `tracks` carries TABLE-level
-- SELECT/INSERT/UPDATE for anon and authenticated (verified read-only on Moosii, 2026-12-06), so a
-- new column is covered automatically — `has_column_privilege('anon','public.tracks',
-- 'is_activity_track','SELECT')` is true for 142's column, added the same way with no grant. This
-- is NOT universal: migration 107 DID need `GRANT SELECT (kind)` because `lessons` is
-- column-granted. VERIFY re-checks the privilege rather than trusting this note.
--
-- NO TRIGGER. 142 needed one because flipping `is_activity_track` after a track has lessons would
-- silently change what every existing lesson means. This flag changes nothing about existing rows:
-- turning it off removes a track from future classifier proposals and does not touch a plan a user
-- already has (`user_mlp_mods` rows stand). It is meant to be edited.
--
-- APPLY ORDER: FINANCIAL → ONWARD → MOOSII, each on its own go (CLAUDE.md "Migrations").
-- Idempotent: ADD COLUMN IF NOT EXISTS; a second run is a no-op.
--
-- CODE THAT GOES WITH IT (already pushed, and it TOLERATES THIS NOT BEING APPLIED):
-- `loadCatalogTracks` asks for `classifier_eligible = true` and, if the column does not exist yet
-- (42703 / PGRST204), warns loudly and retries unfiltered — so a deploy that lands before this
-- migration keeps classifying exactly as before instead of 500ing. Remove nothing until all three
-- projects are applied.
--
-- PRE-CHECK / VERIFY SQL (read-only, before the go):
--   SELECT column_name, is_nullable, column_default FROM information_schema.columns
--    WHERE table_schema='public' AND table_name='tracks' AND column_name='classifier_eligible';
--   -- EXPECT 0 rows on a first apply.
-- ============================================================================

BEGIN;

CREATE TEMP TABLE m143_before ON COMMIT DROP AS
SELECT count(*) AS track_rows FROM public.tracks;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_exists int;
  v_notnull boolean;
  v_default text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  -- A SHARED migration must accept all THREE domains (CLAUDE.md: every file from 109 to 136
  -- RAISEd on onward, which is the trap this check exists to avoid).
  IF v_domain IS NULL OR v_domain NOT IN ('moosii', 'financial', 'onward') THEN
    RAISE EXCEPTION '143 PRE-CHECK: unknown app_settings.domain = % (expected moosii, financial or onward)',
      coalesce(v_domain, '(null)');
  END IF;

  IF to_regclass('public.tracks') IS NULL THEN
    RAISE EXCEPTION '143 PRE-CHECK: public.tracks does not exist on this project';
  END IF;

  -- Already applied? Then it must already be exactly the right shape, or stop and look.
  SELECT count(*) INTO v_exists FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'tracks' AND column_name = 'classifier_eligible';
  IF v_exists > 0 THEN
    SELECT a.attnotnull, pg_get_expr(d.adbin, d.adrelid)
      INTO v_notnull, v_default
      FROM pg_attribute a
      LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
     WHERE a.attrelid = 'public.tracks'::regclass AND a.attname = 'classifier_eligible';
    IF v_notnull IS NOT TRUE OR v_default IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION '143 PRE-CHECK: classifier_eligible already exists but is NOT NULL=% DEFAULT=% — expected NOT NULL DEFAULT true',
        v_notnull, coalesce(v_default, '(none)');
    END IF;
    RAISE NOTICE '143 PRE-CHECK: classifier_eligible already present and correctly shaped on % — this run is a no-op', v_domain;
  ELSE
    RAISE NOTICE '143 PRE-CHECK ok: domain=%, public.tracks present with % row(s), classifier_eligible absent',
      v_domain, (SELECT track_rows FROM m143_before);
  END IF;
END $pre$;

-- ---- the column ----------------------------------------------------------------------------
ALTER TABLE public.tracks
  ADD COLUMN IF NOT EXISTS classifier_eligible boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN public.tracks.classifier_eligible IS
  'May POST /classify-update PROPOSE this track? (migration 143) true = yes (the default, and '
  'today''s behaviour for every existing row). false = the track is excluded from the classifier '
  'catalogue entirely, so it can never be auto-added to a plan — it stays fully visible in the '
  'CMS and the app, and a human can still add it by hand. The ONLY reader is assembleCatalog '
  '(src/lib/classifyCatalog.ts), the single door: applyGate drops any proposal whose track_id is '
  'not in that catalogue. Set false on onward for "When Mood Is Low" and "Facing a Recurrence" '
  '(onward/008). NOT archival — see invariant 6.';

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_notnull boolean;
  v_default text;
  v_type    text;
  v_false   int;
  v_rows    int;
  v_anon    boolean;
  v_auth    boolean;
BEGIN
  SELECT a.attnotnull, pg_get_expr(d.adbin, d.adrelid), format_type(a.atttypid, a.atttypmod)
    INTO v_notnull, v_default, v_type
    FROM pg_attribute a
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
   WHERE a.attrelid = 'public.tracks'::regclass AND a.attname = 'classifier_eligible';

  IF v_type IS NULL THEN
    RAISE EXCEPTION '143 VERIFY: tracks.classifier_eligible does not exist';
  END IF;
  IF v_type <> 'boolean' OR v_notnull IS NOT TRUE OR v_default IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION '143 VERIFY: classifier_eligible is % / NOT NULL=% / DEFAULT=% — expected boolean / true / true',
      v_type, v_notnull, coalesce(v_default, '(none)');
  END IF;

  -- The whole claim of this file is "inert": every existing row must be eligible.
  SELECT count(*) FILTER (WHERE NOT classifier_eligible), count(*) INTO v_false, v_rows
    FROM public.tracks;
  IF v_false <> 0 THEN
    RAISE EXCEPTION '143 VERIFY: % track(s) are already classifier_eligible = false — this file must leave every existing row eligible (the data change is onward/008)', v_false;
  END IF;
  IF v_rows <> (SELECT track_rows FROM m143_before) THEN
    RAISE EXCEPTION '143 VERIFY: the tracks row count changed (% → %)', (SELECT track_rows FROM m143_before), v_rows;
  END IF;

  -- The grant claim in the header, checked rather than trusted (107 needed a column GRANT).
  v_anon := has_column_privilege('anon', 'public.tracks', 'classifier_eligible', 'SELECT');
  v_auth := has_column_privilege('authenticated', 'public.tracks', 'classifier_eligible', 'SELECT');
  IF NOT v_anon OR NOT v_auth THEN
    RAISE EXCEPTION '143 VERIFY: SELECT on the new column is anon=% authenticated=% — tracks is column-granted on this project after all, so add GRANT SELECT (classifier_eligible) before applying', v_anon, v_auth;
  END IF;

  RAISE NOTICE '143 VERIFY ok: tracks.classifier_eligible boolean NOT NULL DEFAULT true; all % track(s) eligible (inert, as intended); anon and authenticated can SELECT it with no explicit grant',
    v_rows;
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: nothing changes behaviourally. `assembleCatalog` starts filtering on a column
-- where every row is `true`, so every project classifies exactly as before, and the warn-and-retry
-- fallback in `loadCatalogTracks` stops firing.
-- ROLLBACK (if ever needed): ALTER TABLE public.tracks DROP COLUMN classifier_eligible;
--   The code tolerates its absence, so dropping it reverts to the pre-143 behaviour cleanly.
-- ---------------------------------------------------------------------------
