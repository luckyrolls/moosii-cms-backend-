-- ============================================================================
-- ONWARD 008: the two tracks the classifier may NEVER auto-add
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — CLASS: REVIEW REQUIRED (updates existing rows)
-- ============================================================================
-- WHY (Mark, 2026-12-06; docs/FINDINGS-onward-freetext.md §4): onward's demo catalogue contains two
-- tracks that must never be added to anyone's plan by the classifier:
--
--     T18  When Mood Is Low        0d030000-0000-4000-8000-000000000018   priority 900
--     T29  Facing a Recurrence     0d030000-0000-4000-8000-000000000029   priority 1450
--
-- Both were seeded by onward/003, and BOTH OF THEIR OWN DESCRIPTIONS ALREADY SAY SO — each begins
-- "HOLD: do not generate content for this track until …" (T18: until distress handling is
-- clinically signed off; T29: until it has its own clinical design). That HOLD came from Mark's
-- workbook; this file is the first thing that ENFORCES it rather than documenting it.
--
-- STAYS ELIGIBLE, by decision (Mark, 2026-12-06): **T15 Living with Fear of Recurrence**
-- (0d030000-…-000000000015, priority 750). It is a coping-with-worry track, not a
-- your-cancer-is-back track. VERIFY asserts it is still eligible, so this file can never quietly
-- take it with the other two.
--
-- WHAT: `UPDATE public.tracks SET classifier_eligible = false` for exactly TWO ids. Nothing else —
-- no insert, no delete, no other column, no other row.
--
-- WHAT IT DOES **NOT** DO: it does not archive them (invariant 6 — they stay fully visible in the
-- CMS and the app, and content can still be written for them), it does not unpublish anything, and
-- it does not touch a plan anyone already has (`user_mlp_mods` rows stand). The flag is read by
-- ONE caller, `assembleCatalog` (src/lib/classifyCatalog.ts), which is the single door the
-- classifier sees — `applyGate` drops any proposal whose track_id is not in that catalogue.
-- A HUMAN CAN STILL ADD EITHER TRACK BY HAND. If that must also be impossible, this file is not
-- the mechanism (FINDINGS §4c, open question Q1).
--
-- REQUIRES MIGRATION 143 (the shared column) to be applied on onward first. The PRE-CHECK refuses
-- the run if the column is absent, so the order cannot be got wrong.
--
-- IDENTIFIED BY ID, CROSS-CHECKED BY NAME. The ids are the deterministic ones onward/003 assigned
-- (0d030000-0000-4000-8000-0000000000NN where NN is the T-number). The PRE-CHECK also asserts the
-- track_name still matches, because this file exists to flag two SPECIFIC tracks: if one has been
-- renamed in the CMS, the right answer is to stop and have a human confirm which track is which,
-- not to flip a flag on something whose meaning may have moved.
--
-- HOW (psql only, no parameters):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/008_classifier_ineligible_tracks.sql
-- Idempotent: the UPDATE is a fixed assignment, and the PRE-CHECK tolerates them already being
-- false (a re-run is a no-op) while refusing any OTHER track being false.
-- ============================================================================

BEGIN;

-- The two, and the one that must NOT be taken with them. Kept as a table so every statement below
-- reads from the same list and the ids appear exactly once in this file.
CREATE TEMP TABLE onward_008_target ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('0d030000-0000-4000-8000-000000000018'::uuid, 'When Mood Is Low',    false),
  ('0d030000-0000-4000-8000-000000000029'::uuid, 'Facing a Recurrence', false)
) AS t(id, expected_name, keep_eligible);

CREATE TEMP TABLE onward_008_before ON COMMIT DROP AS
SELECT id, track_name, classifier_eligible, archived_at FROM public.tracks;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain  text;
  v_sysid   text;
  v_missing int;
  v_badname text;
  v_other   int;
  v_already int;
  v_t15     boolean;
  v_holds   int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 008 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %',
      coalesce(v_domain, '(null)');
  END IF;

  SELECT system_identifier::text INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM '7709921036448056681' THEN
    RAISE EXCEPTION 'onward 008 PRE-CHECK: system_identifier is %, expected 7709921036448056681 (the demo onward project, ref kgidcpuvsktqwwrzyvne)', v_sysid;
  END IF;

  -- 143 must be applied here first.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'tracks' AND column_name = 'classifier_eligible'
  ) THEN
    RAISE EXCEPTION 'onward 008 PRE-CHECK: tracks.classifier_eligible does not exist — apply the SHARED migration 143 on onward first';
  END IF;

  -- Both target rows must exist...
  SELECT count(*) INTO v_missing
    FROM onward_008_target t
   WHERE NOT EXISTS (SELECT 1 FROM public.tracks k WHERE k.id = t.id);
  IF v_missing > 0 THEN
    RAISE EXCEPTION 'onward 008 PRE-CHECK: % of the 2 target track id(s) do not exist on this project — onward/003 is the source of these ids', v_missing;
  END IF;

  -- ...and still be the tracks this file means.
  SELECT string_agg(format('%s: expected "%s", found "%s"', t.id, t.expected_name, k.track_name), '; ')
    INTO v_badname
    FROM onward_008_target t JOIN public.tracks k ON k.id = t.id
   WHERE k.track_name IS DISTINCT FROM t.expected_name;
  IF v_badname IS NOT NULL THEN
    RAISE EXCEPTION 'onward 008 PRE-CHECK: a target track has been renamed (%) — stop and confirm by hand which track is which before flagging it', v_badname;
  END IF;

  -- Nothing ELSE may already be ineligible: this file is the only thing that sets the flag on
  -- onward, so another false row means someone changed it outside a migration.
  SELECT count(*) INTO v_other
    FROM public.tracks k
   WHERE NOT k.classifier_eligible
     AND k.id NOT IN (SELECT id FROM onward_008_target);
  IF v_other > 0 THEN
    RAISE EXCEPTION 'onward 008 PRE-CHECK: % track(s) OTHER than the two targets are already classifier_eligible = false — someone set the flag outside this file; look before overwriting the picture', v_other;
  END IF;

  SELECT count(*) INTO v_already FROM public.tracks k
    JOIN onward_008_target t ON t.id = k.id WHERE NOT k.classifier_eligible;

  -- T15 is the one Mark decided to LEAVE eligible — record what it is now, so VERIFY can prove
  -- this file did not touch it.
  SELECT classifier_eligible INTO v_t15 FROM public.tracks
   WHERE id = '0d030000-0000-4000-8000-000000000015'::uuid;

  -- Corroboration only (never a refusal): both targets' descriptions should still carry the HOLD.
  SELECT count(*) INTO v_holds FROM public.tracks k
    JOIN onward_008_target t ON t.id = k.id WHERE k.description LIKE 'HOLD:%';

  RAISE NOTICE 'onward 008 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, 143 applied; both target tracks present with matching names; % of them already ineligible; no other track ineligible; T15 Living with Fear of Recurrence is currently eligible=% (must stay true); % of 2 targets still carry the "HOLD:" description; % track row(s) fingerprinted',
    v_already, coalesce(v_t15::text, '<missing>'), v_holds, (SELECT count(*) FROM onward_008_before);
END $pre$;

-- ---- the update ----------------------------------------------------------------------------
UPDATE public.tracks k
   SET classifier_eligible = false
  FROM onward_008_target t
 WHERE k.id = t.id
   AND k.classifier_eligible;   -- no-op on a re-run, so updated_at is not churned

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_false   int;
  v_wrong   int;
  v_targets int;
  v_moved   int;
  v_rows    int;
  v_t15     boolean;
  v_names   text;
BEGIN
  -- Exactly two ineligible rows, and they are exactly the two targets.
  SELECT count(*) INTO v_false FROM public.tracks WHERE NOT classifier_eligible;
  IF v_false <> 2 THEN
    RAISE EXCEPTION 'onward 008 VERIFY: % track(s) are classifier_eligible = false, expected exactly 2', v_false;
  END IF;
  SELECT count(*) INTO v_wrong
    FROM public.tracks k
   WHERE NOT k.classifier_eligible AND k.id NOT IN (SELECT id FROM onward_008_target);
  IF v_wrong <> 0 THEN
    RAISE EXCEPTION 'onward 008 VERIFY: % ineligible track(s) are not one of the two targets', v_wrong;
  END IF;
  SELECT count(*) INTO v_targets
    FROM public.tracks k JOIN onward_008_target t ON t.id = k.id WHERE NOT k.classifier_eligible;
  IF v_targets <> 2 THEN
    RAISE EXCEPTION 'onward 008 VERIFY: only % of the 2 target tracks ended up ineligible', v_targets;
  END IF;

  -- Mark's explicit carve-out: T15 must be untouched and still eligible.
  SELECT classifier_eligible INTO v_t15 FROM public.tracks
   WHERE id = '0d030000-0000-4000-8000-000000000015'::uuid;
  IF v_t15 IS NOT TRUE THEN
    RAISE EXCEPTION 'onward 008 VERIFY: T15 "Living with Fear of Recurrence" is eligible=% — Mark decided it STAYS eligible (2026-12-06)', coalesce(v_t15::text, '<missing>');
  END IF;

  -- Nothing else moved: no name, no archival state, no other row's flag.
  SELECT count(*) INTO v_moved
    FROM onward_008_before b
    JOIN public.tracks k ON k.id = b.id
   WHERE (k.track_name, k.archived_at) IS DISTINCT FROM (b.track_name, b.archived_at)
      OR (k.id NOT IN (SELECT id FROM onward_008_target)
          AND k.classifier_eligible IS DISTINCT FROM b.classifier_eligible);
  IF v_moved <> 0 THEN
    RAISE EXCEPTION 'onward 008 VERIFY: % track row(s) changed in a way this file must not change (name, archived_at, or another row''s flag)', v_moved;
  END IF;
  SELECT count(*) INTO v_rows FROM public.tracks;
  IF v_rows <> (SELECT count(*) FROM onward_008_before) THEN
    RAISE EXCEPTION 'onward 008 VERIFY: the tracks row count changed';
  END IF;

  SELECT string_agg(k.track_name, ' + ' ORDER BY k.track_name) INTO v_names
    FROM public.tracks k WHERE NOT k.classifier_eligible;

  RAISE NOTICE 'onward 008 VERIFY ok: exactly 2 tracks are classifier_eligible = false and they are the intended two (%); T15 Living with Fear of Recurrence still eligible; the other % track(s) still eligible; no name and no archived_at changed; % row(s) total, unchanged',
    v_names, v_rows - 2, v_rows;
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: `assembleCatalog` returns 29 of onward's 31 tracks, so the classifier cannot
-- propose either held track and `applyGate` would drop it even if a model named its id. Both stay
-- visible in the CMS and the app; a human can still add either by hand.
-- READ-BACK (read-only): SELECT track_name, classifier_eligible FROM tracks
--                         WHERE NOT classifier_eligible ORDER BY track_name;
-- UNDO: UPDATE public.tracks SET classifier_eligible = true
--        WHERE id IN ('0d030000-0000-4000-8000-000000000018',
--                     '0d030000-0000-4000-8000-000000000029');
-- ---------------------------------------------------------------------------
