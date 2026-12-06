-- ============================================================================
-- ONWARD 009: the provisional response copy — 3 distress rows + 1 symptom row
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — CLASS: ADDITIVE (clinical copy)
-- ============================================================================
-- WHY: onward's `distress_responses` and `symptom_responses` are EMPTY, and the fail-closed check
-- in `POST /classify-update` (src/classify/responseReadiness.ts) refuses to run a prompt that asks
-- for an assessment whose copy is missing. It refuses because the alternative is silent: the ack is
-- suppressed on the DETECTED level, but a response item is only built when the copy row LOADED — so
-- with these rows absent a SAFETY-TIER update would show the person nothing at all. This file is
-- therefore a prerequisite for onward/010 (the prompt), and 010's PRE-CHECK requires it.
--
-- EVERY ROW IS `is_provisional = true` (the column default) — invariant 11: every clinical threshold
-- and copy row is provisional pending the clinical owner. Nothing here has had clinical review.
--
-- THE COPY IS MARK'S, VERBATIM (2026-12-06). It is NOT adapted from Moosii's: Moosii's resources are
-- perinatal (Maternal Mental Health Hotline, Postpartum Support International) and have no onward
-- reading, and its safety message names harm to a baby. The only thing carried over is **988**,
-- which is a general-population US crisis line.
--
-- THE TEXT IS WRITTEN ONCE, in the temp table below, and both the INSERT and the VERIFY read it
-- from there. So "VERIFY compares the stored value to the migration's own literal" is true by
-- construction rather than by a second transcription that could drift. The literals are
-- DOLLAR-QUOTED ($m1$…$m1$), so no apostrophe is escaped and no character is re-typed — "you're",
-- "don't", "can't" and "you've" reach the database exactly as written.
--
-- ⚠ DO NOT reword, reformat, re-punctuate or "fix" any message, label or phone number in this file.
-- If something looks wrong, STOP and report it. The phone numbers in particular are load-bearing:
-- a wrong number on a crisis row is the worst defect this repo can ship.
-- NOTE, deliberately as given: safety lists 988 twice (a `phone` entry and a `text` entry) while
-- overwhelm lists it once as "call or text". That asymmetry is Mark's wording, not a mistake to
-- tidy. And `symptom_responses.resources` is EMPTY on purpose — no tappable 911 entry.
--
-- HOW (psql only, no parameters):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/009_response_copy.sql
-- Idempotent: ON CONFLICT DO NOTHING, and the PRE-CHECK REFUSES rather than overwriting if a row
-- already exists with different text.
-- REQUIRES: migration 144 (the two tables) applied on onward first.
-- ============================================================================

BEGIN;

-- ---- THE COPY, written once --------------------------------------------------------------
CREATE TEMP TABLE onward_009_distress ON COMMIT DROP AS
SELECT * FROM (VALUES
  (
    'safety',
    $m1$What you wrote matters, and you deserve support right now. If you're having thoughts of harming yourself, or feeling that you might not want to be here, please reach out now. You can call or text someone trained to help, any time, for free. If you are in immediate danger, call 911. You are not alone in this, and reaching out is a strong thing to do.$m1$,
    $r1$[
      { "kind": "phone", "label": "988 Suicide & Crisis Lifeline (call 988, 24/7)", "value": "988" },
      { "kind": "text",  "label": "988 Crisis Text (text 988)",                     "value": "988" }
    ]$r1$::jsonb
  ),
  (
    'overwhelm',
    $m2$It sounds like you're carrying more than anyone should have to right now, more than an ordinary hard day. Feeling this way after cancer is common, and it doesn't mean you're doing recovery wrong. Talking with someone who understands cancer can help. Please consider reaching out today, and tell your care team how you've been feeling.$m2$,
    $r2$[
      { "kind": "phone", "label": "American Cancer Society helpline (24/7)",                "value": "1-800-227-2345" },
      { "kind": "phone", "label": "Cancer Support Community Helpline",                      "value": "888-793-9355" },
      { "kind": "phone", "label": "988 Suicide & Crisis Lifeline (call or text 988, 24/7)", "value": "988" }
    ]$r2$::jsonb
  ),
  (
    'strain',
    $m3$This sounds like a hard stretch. Being worn down after everything you've been through is real, and it doesn't mean you're doing anything wrong. Go gently with yourself today, and lean on someone if you can.$m3$,
    $r3$[
      { "kind": "phone", "label": "American Cancer Society helpline (24/7)", "value": "1-800-227-2345" }
    ]$r3$::jsonb
  )
) AS t(tier, message, resources);

CREATE TEMP TABLE onward_009_symptom ON COMMIT DROP AS
SELECT * FROM (VALUES
  (
    'self_reported',
    $m4$Thank you for telling us. A new or changing symptom is worth mentioning to your care team. Please contact them and describe what you've noticed; you don't need to wait for your next appointment. Onward can't assess symptoms or tell you what this might be. If it feels severe or sudden, call 911 or go to the nearest emergency room.$m4$,
    $r4$[]$r4$::jsonb
  )
) AS t(kind, message, resources);

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_sysid  text;
  v_clash  text;
  v_dpre   int;
  v_spre   int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 009 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %',
      coalesce(v_domain, '(null)');
  END IF;
  SELECT system_identifier::text INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM '7709921036448056681' THEN
    RAISE EXCEPTION 'onward 009 PRE-CHECK: system_identifier is %, expected 7709921036448056681 (the demo onward project)', v_sysid;
  END IF;

  IF to_regclass('public.symptom_responses') IS NULL THEN
    RAISE EXCEPTION 'onward 009 PRE-CHECK: public.symptom_responses does not exist — apply the SHARED migration 144 on onward first';
  END IF;
  IF to_regclass('public.distress_responses') IS NULL THEN
    RAISE EXCEPTION 'onward 009 PRE-CHECK: public.distress_responses does not exist on this project';
  END IF;

  -- Absent, or already EXACTLY this text. Different text is someone's deliberate edit — very
  -- possibly the clinical owner's — and this file must never silently replace it.
  SELECT string_agg(msg, '; ' ORDER BY msg) INTO v_clash FROM (
    SELECT format('distress_responses tier=%s already holds different %s', d.tier,
             CASE WHEN r.message IS DISTINCT FROM d.message THEN 'message' ELSE 'resources' END) AS msg
      FROM public.distress_responses r JOIN onward_009_distress d ON d.tier = r.tier
     WHERE r.message IS DISTINCT FROM d.message OR r.resources IS DISTINCT FROM d.resources
    UNION ALL
    SELECT format('symptom_responses kind=%s already holds different %s', s.kind,
             CASE WHEN r.message IS DISTINCT FROM s.message THEN 'message' ELSE 'resources' END)
      FROM public.symptom_responses r JOIN onward_009_symptom s ON s.kind = r.kind
     WHERE r.message IS DISTINCT FROM s.message OR r.resources IS DISTINCT FROM s.resources
  ) x;
  IF v_clash IS NOT NULL THEN
    RAISE EXCEPTION 'onward 009 PRE-CHECK: % — REFUSING to overwrite copy that differs from this file; decide by hand', v_clash;
  END IF;

  SELECT count(*) INTO v_dpre FROM public.distress_responses;
  SELECT count(*) INTO v_spre FROM public.symptom_responses;

  RAISE NOTICE 'onward 009 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, 144 applied (both tables present); distress_responses holds % row(s) and symptom_responses % row(s), none of them differing from this file',
    v_dpre, v_spre;
END $pre$;

-- ---- the seed ------------------------------------------------------------------------------
-- is_provisional is left to its DEFAULT true, deliberately: it is not spelled out here so that no
-- future edit to this file can accidentally seed clinical copy as signed off.
INSERT INTO public.distress_responses (tier, message, resources)
SELECT tier, message, resources FROM onward_009_distress
ON CONFLICT (tier) DO NOTHING;

INSERT INTO public.symptom_responses (kind, message, resources)
SELECT kind, message, resources FROM onward_009_symptom
ON CONFLICT (kind) DO NOTHING;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_bad    text;
  v_dcount int;
  v_scount int;
  v_prov   int;
  v_res    text;
BEGIN
  -- EVERY stored message and resources value, compared to this file's own literal. Byte equality
  -- for the text; jsonb equality for the resources.
  SELECT string_agg(msg, chr(10)) INTO v_bad FROM (
    SELECT format('distress tier=%s: row MISSING', d.tier) AS msg
      FROM onward_009_distress d
     WHERE NOT EXISTS (SELECT 1 FROM public.distress_responses r WHERE r.tier = d.tier)
    UNION ALL
    SELECT format('distress tier=%s: message differs from this file (stored %s chars, expected %s)',
             d.tier, length(r.message), length(d.message))
      FROM public.distress_responses r JOIN onward_009_distress d ON d.tier = r.tier
     WHERE r.message IS DISTINCT FROM d.message
    UNION ALL
    SELECT format('distress tier=%s: resources differ from this file (stored %s)', d.tier, r.resources::text)
      FROM public.distress_responses r JOIN onward_009_distress d ON d.tier = r.tier
     WHERE r.resources IS DISTINCT FROM d.resources
    UNION ALL
    SELECT format('symptom kind=%s: row MISSING', s.kind)
      FROM onward_009_symptom s
     WHERE NOT EXISTS (SELECT 1 FROM public.symptom_responses r WHERE r.kind = s.kind)
    UNION ALL
    SELECT format('symptom kind=%s: message differs from this file (stored %s chars, expected %s)',
             s.kind, length(r.message), length(s.message))
      FROM public.symptom_responses r JOIN onward_009_symptom s ON s.kind = r.kind
     WHERE r.message IS DISTINCT FROM s.message
    UNION ALL
    SELECT format('symptom kind=%s: resources differ from this file (stored %s)', s.kind, r.resources::text)
      FROM public.symptom_responses r JOIN onward_009_symptom s ON s.kind = r.kind
     WHERE r.resources IS DISTINCT FROM s.resources
  ) x;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION E'onward 009 VERIFY: stored copy does not match this file:\n%', v_bad;
  END IF;

  -- Exactly the three tiers the fail-closed check requires, and exactly one symptom row.
  SELECT count(*) INTO v_dcount FROM public.distress_responses;
  SELECT count(*) INTO v_scount FROM public.symptom_responses;
  IF v_dcount <> 3 THEN
    RAISE EXCEPTION 'onward 009 VERIFY: distress_responses holds % row(s), expected exactly 3 (strain, overwhelm, safety)', v_dcount;
  END IF;
  IF v_scount <> 1 THEN
    RAISE EXCEPTION 'onward 009 VERIFY: symptom_responses holds % row(s), expected exactly 1', v_scount;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.distress_responses WHERE tier='strain')
     OR NOT EXISTS (SELECT 1 FROM public.distress_responses WHERE tier='overwhelm')
     OR NOT EXISTS (SELECT 1 FROM public.distress_responses WHERE tier='safety') THEN
    RAISE EXCEPTION 'onward 009 VERIFY: one of the three required tiers is missing';
  END IF;

  -- Invariant 11: nothing here is signed off.
  SELECT count(*) INTO v_prov FROM (
    SELECT is_provisional FROM public.distress_responses
    UNION ALL SELECT is_provisional FROM public.symptom_responses
  ) x WHERE NOT is_provisional;
  IF v_prov <> 0 THEN
    RAISE EXCEPTION 'onward 009 VERIFY: % copy row(s) are NOT is_provisional — clinical copy must be seeded provisional', v_prov;
  END IF;

  -- The symptom row's resources are EMPTY on purpose (no tappable 911 entry).
  SELECT resources::text INTO v_res FROM public.symptom_responses WHERE kind='self_reported';
  IF v_res IS DISTINCT FROM '[]' THEN
    RAISE EXCEPTION 'onward 009 VERIFY: symptom_responses.resources is %, expected [] (deliberately empty)', v_res;
  END IF;

  RAISE NOTICE 'onward 009 VERIFY ok: 3 distress rows (strain, overwhelm, safety) and 1 symptom row (self_reported); every message and every resources value byte-identical to this file''s own literals; all 4 rows is_provisional = true; the symptom row''s resources are [] as intended. The fail-closed check in classify_update is now satisfied on onward.';
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: onward can serve a distress response and the care-team response. The classifier
-- still cannot run — there is no active classify_update prompt until onward/010.
-- READ-BACK (read-only):
--   SELECT tier, length(message), jsonb_array_length(resources), is_provisional FROM distress_responses ORDER BY tier;
--   SELECT kind, length(message), resources, is_provisional FROM symptom_responses;
-- UNDO: DELETE FROM public.distress_responses WHERE tier IN ('strain','overwhelm','safety');
--       DELETE FROM public.symptom_responses  WHERE kind = 'self_reported';
-- ---------------------------------------------------------------------------
