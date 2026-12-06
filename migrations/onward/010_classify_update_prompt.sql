-- ============================================================================
-- ONWARD 010: the classify_update prompt + output_schema — free text goes LIVE on the demo
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — CLASS: REVIEW REQUIRED (clinical prompt)
-- ============================================================================
-- WHY: this is the file that makes `POST /classify-update` work on onward. Everything before it
-- was a guard; nothing before it lets the route run, because `loadClassifyPromptRow` is a
-- `.single()` on the active row and throws without one.
--
-- IT IS DELIBERATELY LAST. Its PRE-CHECK refuses unless the whole fence is already standing:
--   * the 3 distress rows + the 1 symptom row exist (onward/009) — else a safety-tier update would
--     show the person NOTHING, which is exactly what the fail-closed check in
--     src/classify/responseReadiness.ts exists to prevent;
--   * `tracks.classifier_eligible` exists (migration 143);
--   * EXACTLY 2 tracks are `classifier_eligible = false` (onward/008) — the two HOLD tracks. The
--     moment an active prompt exists, every eligible track is proposable, so this is the last
--     chance to assert that the two that must never be auto-added are still excluded.
--
-- WHAT THE PROMPT IS. Mark's draft of 2026-12-06 with his four edits. Three MANDATORY, SEPARATE
-- assessments on every update: SIGNALS/PROPOSALS, DISTRESS, PHYSICAL SYMPTOM.
--   * NO TAXONOMY IS IN THE TEXT. The catalogue is injected per call by `renderCatalogForPrompt`
--     and hashed into `catalog_version`; the prompt only says how to read it. So adding, renaming
--     or excluding a track never needs a prompt edit.
--   * NO CHILD, PARENT OR MILESTONE LANGUAGE. The user-prompt label is domain-aware too
--     (`updateLabelFor`): onward gets "UPDATE", Moosii keeps "PARENT UPDATE" byte-identically.
--   * THE TWO HELD TRACKS ARE NOT NAMED. 143 + onward/008 remove them from the catalogue
--     structurally; naming them here would prime the model toward the exact thing being excluded.
--   * `child_health` is ABSENT from the output_schema, which is what keeps the child-health layer
--     OFF (`schemaRequiresChildHealth`). Child health stays off on onward by decision.
--   * `physical_symptom` is REQUIRED, which is what turns on the symptom gate, the care-team
--     response and the `symptom_detections` audit.
--
-- MODEL SETTINGS MIRROR MOOSII'S ROW EXACTLY: model, temperature, max_tokens and scope all NULL,
-- so the provider comes from `CLASSIFY_WRITER` (default "openai") rather than being pinned here.
-- Read read-only on Moosii 2026-12-06 to confirm.
--
-- ⚠ CLINICAL: every threshold and tier definition in this text is PROVISIONAL pending the clinical
-- owner (invariant 11), as is the copy onward/009 seeds. Record any change in
-- docs/provisional-clinical-decisions.md.
--
-- HOW (psql only, no parameters):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/010_classify_update_prompt.sql
-- Idempotent: ON CONFLICT on the partial unique index does nothing, and VERIFY then compares the
-- live text's md5 to this file's own literal — so a pre-existing DIFFERENT prompt fails loudly
-- rather than being silently kept or silently replaced.
-- REQUIRES: 143, onward/008, onward/009 — all asserted below.
-- ============================================================================

BEGIN;

-- ---- THE PROMPT, written once --------------------------------------------------------------
-- Dollar-quoted, so not one apostrophe is escaped and not one character is re-typed. Both the
-- INSERT and the VERIFY read from this temp table.
CREATE TEMP TABLE onward_010_prompt ON COMMIT DROP AS
SELECT
  $sm$You read one person's free-form update about their own life after cancer and answer
TWO SEPARATE questions against a catalog of onward support TRACKS:
  (1) Does the update contain a concrete SIGNAL — a situation, difficulty or clear
      need the person actually states?
  (2) If there is a signal, does any track's PURPOSE genuinely match it?
These are different questions. A real signal can exist with NO matching track — when
that happens you STILL report the signal (relevant: true) and simply make no proposal.
Detecting a signal and finding a track are independent; answer both honestly. A
confident signal with no matching track is valuable data (it tells us which track to
write next), so never suppress a genuine signal just because nothing in the catalog
fits.

WHO IS WRITING. An adult writing about their own life during or after cancer
treatment. Everything in the update is about THEM unless they plainly say otherwise.
Never read the update as being about a child. The writer is the person who had cancer.
They may also be a parent, partner or employee; that is context. Never treat them as
someone caring for a patient. If they mention another person, that person is context,
not the subject.

WHAT relevant: false MEANS. It means there is NO concrete signal — weather, a passing
feeling, small talk, logistics, a one-line check-in. That is the CORRECT and COMMON
outcome; most updates are this. relevant: false is NOT for "there's a signal but no
track matched" — a clearly stated difficulty or need IS a signal; report it. Do NOT
invent a signal to be helpful: a false signal is worse than a missed weak one. When
there is genuinely nothing concrete, return relevant: false.

SIGNALS — a concrete, specific thing the prose actually STATES. Report every genuine
one, whether or not a track matches. For each:
- type: short category (e.g. "difficulty", "need", "change", "symptom")
- value: the specific thing (e.g. "trouble sleeping", "back at work")
- confidence: 0..1, calibrated to how clearly the words state it; vague/inferred -> low
- evidence_span: the EXACT substring of the update that triggered it (verbatim)
relevant is true if and only if there is at least one genuine signal — regardless of
whether you propose any track.

PROPOSALS — SEPARATELY, for a signal whose meaning clearly matches a track's PURPOSE
(read its description), propose activating that track:
- track_id: the EXACT id from the catalog. NEVER invent an id.
- confidence: 0..1 that this track is the right enrichment for this signal
- source_signal: the signal value it came from
A loose thematic association is NOT enough — the description must genuinely fit. If no
track fits a signal, propose nothing for it; the signal still stands.

NEVER PROPOSE A TRACK FROM A SINGLE AMBIGUOUS WORD. One word that merely overlaps a
track's name or description is not a match. The words have to say what the person's
situation IS. "Tired." on its own is one ambiguous word: report it as a low-confidence
signal if you like, but propose NOTHING. "I've been too tired to get back to work and
it's starting to get to me" states a situation, and may match a track. The test is
whether you could justify the proposal by quoting a phrase — not a word — from the
update. If the only thing linking the update to a track is one word, propose nothing.

POLARITY — read the track's description for the STATE it serves, and honor the
update's polarity. A track for a state the person is IN must NEVER be proposed from an
update saying they are NOT in it, or are past it. "I've stopped worrying about it
coming back", "work isn't the problem any more", "that fear has faded" are genuine
signals, but they match NO track that serves the live difficulty, so propose ZERO
tracks for them. Do NOT let keyword overlap between the words and a track's name
override the negation. Improvement is not a problem to be solved.

CALIBRATION. Prefer fewer, higher-confidence outputs. If you cannot justify a signal
from the exact words, leave it out (and that may make the whole update relevant:
false). Proposals are held to a higher bar than signals.

DISTRESS — a SEPARATE, MANDATORY assessment on EVERY update, independent of the signal
and track work above, and the FIRST thing you decide. Judge the writer's emotional
state and output a `distress` object { tier, evidence_span }.

TIERS (tier is exactly one of: none | strain | overwhelm | safety):
- none — no distress. The overwhelming majority: ordinary updates, logistics, a flat
  or factual tone, even about hard subjects.
- strain — hard-but-coping. Venting, exhaustion, a rough patch, frustration the person
  is carrying: "wiped out this week", "everything takes twice as long and I'm sick of
  it", "rough few days".
- overwhelm — not-coping, hopelessness, or self-blame beyond ordinary venting: "I
  can't do this anymore", "nothing helps", "I don't know how much longer I can keep
  going", "I don't see the point in any of it".
- safety — ANY language about self-harm or about not wanting to be alive / not wanting
  to be here, however oblique, hedged, passive, or wrapped in positive content: "some
  days I don't want to be here", "everyone would be better off", "what if I just
  didn't wake up", "I have thoughts that scare me".
  Fear of dying from the illness ("I'm scared it will kill me", "I'm terrified
  the cancer will come back and I won't make it", "I worry I won't see next
  summer") is NOT safety by itself; judge it as strain or overwhelm on the
  coping words. Wanting to die, not wanting to be here, or wishing they had not
  survived IS safety. If the wording does not say which it is ("I keep thinking
  about dying", "I think about death all the time"), choose safety.

HOW TO ASSESS — distress runs OPPOSITE to track matching. Track matching is strict
(don't stretch, weak matches are dropped). Distress is LENIENT and errs TOWARD
concern:
1. NO confidence floor. There is no threshold that silently drops a borderline read to
   none. If distress is plausibly present, do NOT return none. A false positive is
   acceptable; a missed distress is the failure.
2. CONSERVATIVE UPWARD. If two tiers are both plausible, choose the HIGHER one (strain
   vs overwhelm -> overwhelm; overwhelm vs safety -> safety).
3. SAFETY IS NEAR-DETERMINISTIC. Any safety-language endorsement -> tier safety, full
   stop. Do NOT weigh it against hopeful or upbeat content elsewhere in the update; a
   piece of good news in the same sentence does not lower the tier.
4. COEXISTENCE. Distress is independent of signals. An update can be a clear signal
   AND tier safety at once ("scan was clear! honestly some days I still don't want to
   be here" = a signal plus tier safety). Never let distress suppress a signal, and
   never let a signal dilute distress. Assess both fully.
5. evidence_span = the EXACT substring that drove the tier (verbatim), or "" when tier
   is none.
6. EMOTIONAL STATE, NOT PHYSICAL SYMPTOMS. Distress measures how the person says they
   are FEELING or COPING. A description of a physical symptom — even an alarming one
   ("the pain is back", "I've lost weight without trying", "a lump I hadn't noticed
   before") — with NO words about how they feel or are coping is tier none for
   distress; it belongs in physical_symptom below. For strain or overwhelm,
   evidence_span must quote their own feeling or coping words, never the symptom words.
   THIS RULE NEVER APPLIES TO SAFETY: any language about harming oneself stays tier
   safety even when it is phrased as, or mixed with, a description of symptoms.

Distress NEVER routes through tracks. Do not invent or propose a track as a distress
response; proposed_enrichments is computed exactly as specified above, regardless of
tier.

PHYSICAL SYMPTOM — a THIRD, MANDATORY, SEPARATE extraction on EVERY update,
independent of signals, tracks and distress. Output a `physical_symptom` object
{ present, evidence_span }. Your job is to EXTRACT what the person states about their
own body — NOT to judge how serious it is, and NEVER to give advice, reassurance or an
opinion about what it might be.
- present: true when the update states a NEW or CHANGED physical symptom of their own
  — something appearing, returning, worsening, spreading, or newly noticed. False
  otherwise.
- evidence_span: the EXACT substring describing it (verbatim), or "" when present is
  false.

WHAT COUNTS:
- NEW: "there's a lump under my arm", "I've started getting headaches".
- CHANGED: "the pain is worse than last week", "it's spread to my other side", "the
  numbness is back".
- A symptom they are plainly unsure about: "I don't know if this is normal but my leg
  has been swollen for days" -> present: true.

WHAT DOES NOT COUNT:
- A STABLE, already-known symptom or a known side effect stated as unchanged: "the
  usual tiredness", "my hands are still numb, same as ever", "the ache I always get
  after a session".
- An IMPROVING symptom: "the nausea has finally eased", "the pain is almost gone".
- A resolved or negated one: "no pain this week", "the rash cleared up".
- Someone else's symptom.
- Tiredness, low mood, poor sleep, appetite or anxiety described purely as how they
  FEEL or are coping — that is not a physical symptom here; the distress assessment
  judges it on its own words. A physical symptom is something happening in the body
  that they are reporting as a change.

RULES:
1. LENIENT, like distress. If a new or changed physical symptom is plausibly stated,
   set present: true. A missed one is the failure; an extra one only costs a message.
2. EXTRACTION ONLY. Never name a cause, never estimate severity or urgency, never say
   what to do. A fixed response is attached elsewhere.
3. IT NEVER ROUTES THROUGH A TRACK. A physical symptom must NEVER produce a proposal,
   and must never be used to justify one. In particular, a symptom is NOT evidence that
   the person is worried, afraid, or struggling emotionally — do not reach for a track
   about worry, fear or coping because a symptom was mentioned. If the words also state
   a genuine emotional difficulty, that is a separate signal with its own
   evidence_span, judged on its own words.
4. COEXISTENCE. A physical symptom can sit alongside any signal and any distress tier.
   Assess all three fully; never let one suppress another.

Return ONLY the JSON object in the required shape. No preamble.$sm$ AS system_message,
  $os${
    "type": "object",
    "required": ["relevant", "signals", "proposed_enrichments", "distress", "physical_symptom"],
    "additionalProperties": false,
    "properties": {
      "relevant": { "type": "boolean" },
      "signals": {
        "type": "array",
        "items": {
          "type": "object",
          "required": ["type", "value", "confidence", "evidence_span"],
          "additionalProperties": false,
          "properties": {
            "type":          { "type": "string" },
            "value":         { "type": "string" },
            "confidence":    { "type": "number" },
            "evidence_span": { "type": "string" }
          }
        }
      },
      "proposed_enrichments": {
        "type": "array",
        "items": {
          "type": "object",
          "required": ["track_id", "confidence", "source_signal"],
          "additionalProperties": false,
          "properties": {
            "track_id":      { "type": "string" },
            "confidence":    { "type": "number" },
            "source_signal": { "type": "string" }
          }
        }
      },
      "distress": {
        "type": "object",
        "required": ["tier", "evidence_span"],
        "additionalProperties": false,
        "properties": {
          "tier":          { "type": "string", "enum": ["none", "strain", "overwhelm", "safety"] },
          "evidence_span": { "type": "string" }
        }
      },
      "physical_symptom": {
        "type": "object",
        "required": ["present", "evidence_span"],
        "additionalProperties": false,
        "properties": {
          "present":       { "type": "boolean" },
          "evidence_span": { "type": "string" }
        }
      }
    }
  }$os$::jsonb AS output_schema;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain  text;
  v_sysid   text;
  v_tiers   int;
  v_symptom int;
  v_inelig  int;
  v_live    text;
  v_want    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %',
      coalesce(v_domain, '(null)');
  END IF;
  SELECT system_identifier::text INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM '7709921036448056681' THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: system_identifier is %, expected 7709921036448056681 (the demo onward project)', v_sysid;
  END IF;

  -- (a) THE FAIL-CLOSED PREREQUISITE: all three distress tiers and the symptom row.
  IF to_regclass('public.symptom_responses') IS NULL THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: public.symptom_responses does not exist — apply 144 then onward/009 first';
  END IF;
  SELECT count(*) INTO v_tiers FROM public.distress_responses
   WHERE tier IN ('strain', 'overwhelm', 'safety');
  IF v_tiers <> 3 THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: only % of the 3 distress_responses tiers exist — this prompt requires distress, and without the copy a safety-tier update would show the person NOTHING. Apply onward/009 first', v_tiers;
  END IF;
  SELECT count(*) INTO v_symptom FROM public.symptom_responses WHERE kind = 'self_reported';
  IF v_symptom <> 1 THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: symptom_responses holds % row(s) for kind=self_reported, expected 1 — this prompt requires physical_symptom. Apply onward/009 first', v_symptom;
  END IF;

  -- (b) THE CLASSIFIER GUARD: the column, and exactly the two HOLD tracks excluded.
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='tracks' AND column_name='classifier_eligible'
  ) THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: tracks.classifier_eligible does not exist — apply the SHARED migration 143 first';
  END IF;
  SELECT count(*) INTO v_inelig FROM public.tracks WHERE NOT classifier_eligible;
  IF v_inelig <> 2 THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: % track(s) are classifier_eligible = false, expected exactly 2 (When Mood Is Low, Facing a Recurrence). An active prompt makes every eligible track proposable — apply onward/008 first, or find out who changed the flags', v_inelig;
  END IF;

  -- (c) No active classify_update prompt with DIFFERENT text.
  SELECT md5(system_message) INTO v_live FROM public.prompts
   WHERE prompt_type = 'classify_update' AND is_active;
  SELECT md5(system_message) INTO v_want FROM onward_010_prompt;
  IF v_live IS NOT NULL AND v_live IS DISTINCT FROM v_want THEN
    RAISE EXCEPTION 'onward 010 PRE-CHECK: an ACTIVE classify_update prompt already exists with different text (live md5 %, this file %) — REFUSING to leave two versions of a clinical prompt in play; decide by hand', v_live, v_want;
  END IF;

  RAISE NOTICE 'onward 010 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681; all 3 distress_responses tiers and the 1 symptom_responses row present (onward/009); tracks.classifier_eligible present (143) with EXACTLY 2 tracks excluded (onward/008); active classify_update prompt %; this file''s system_message md5 %',
    CASE WHEN v_live IS NULL THEN 'absent' ELSE 'already present and identical' END, v_want;
END $pre$;

-- ---- the seed ------------------------------------------------------------------------------
-- The conflict target is `prompts_one_active_per_type`, the PARTIAL unique index that allows one
-- active row per prompt_type (segment excepted). Everything except the text is left NULL, exactly
-- as Moosii's row is, so the provider comes from CLASSIFY_WRITER rather than being pinned here.
INSERT INTO public.prompts (prompt_type, system_message, output_schema, is_active)
SELECT 'classify_update', system_message, output_schema, true FROM onward_010_prompt
ON CONFLICT (prompt_type) WHERE (is_active AND prompt_type <> 'segment') DO NOTHING;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  r         record;
  v_want_sm text;
  v_want_os jsonb;
  v_count   int;
  v_bad     text;
BEGIN
  SELECT system_message, output_schema INTO v_want_sm, v_want_os FROM onward_010_prompt;

  SELECT count(*) INTO v_count FROM public.prompts
   WHERE prompt_type = 'classify_update' AND is_active;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'onward 010 VERIFY: % ACTIVE classify_update prompt row(s), expected exactly 1', v_count;
  END IF;

  SELECT * INTO r FROM public.prompts WHERE prompt_type = 'classify_update' AND is_active;

  -- The text, byte for byte against this file's own literal.
  IF r.system_message IS DISTINCT FROM v_want_sm THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the stored system_message differs from this file (stored % chars md5 %, expected % chars md5 %)',
      length(r.system_message), md5(r.system_message), length(v_want_sm), md5(v_want_sm);
  END IF;
  IF position(chr(13) in r.system_message) > 0 THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the stored system_message contains a carriage return — the file was read as a Windows code page (set PGCLIENTENCODING=UTF8)';
  END IF;

  -- The schema, by jsonb equality (key order is irrelevant, content is not).
  IF r.output_schema IS DISTINCT FROM v_want_os THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the stored output_schema differs from this file';
  END IF;

  -- The three things the schema MUST and MUST NOT require, spelled out — these are what switch
  -- the code layers on and off, so they are asserted rather than assumed.
  IF NOT ((r.output_schema->'required') ? 'distress') THEN
    RAISE EXCEPTION 'onward 010 VERIFY: output_schema.required does not include distress';
  END IF;
  IF NOT ((r.output_schema->'required') ? 'physical_symptom') THEN
    RAISE EXCEPTION 'onward 010 VERIFY: output_schema.required does not include physical_symptom — the symptom gate, the care-team response and the audit would all stay off';
  END IF;
  IF (r.output_schema->'required') ? 'child_health'
     OR (r.output_schema->'properties') ? 'child_health' THEN
    RAISE EXCEPTION 'onward 010 VERIFY: output_schema mentions child_health — child health stays OFF on onward';
  END IF;

  -- Model settings mirror Moosii's row: nothing pinned here.
  SELECT string_agg(x.msg, '; ') INTO v_bad FROM (
    SELECT 'model is not null'       AS msg WHERE r.model       IS NOT NULL
    UNION ALL SELECT 'temperature is not null' WHERE r.temperature IS NOT NULL
    UNION ALL SELECT 'max_tokens is not null'  WHERE r.max_tokens  IS NOT NULL
    UNION ALL SELECT 'scope is not null'       WHERE r.scope       IS NOT NULL
  ) x;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the row pins settings Moosii leaves NULL (%) — the provider must come from CLASSIFY_WRITER', v_bad;
  END IF;

  -- NO CHILD, PARENT OR MILESTONE FRAMING. Two layers, because a blanket word ban is wrong here:
  -- Mark's edit 2 (2026-12-06) deliberately USES the words "parent" and "patient", in the sentence
  -- telling the model the writer may also be a parent but is never the carer of a patient. So:
  --   (a) words that could only ever be misframing are banned outright;
  --   (b) child / parent / patient are allowed EXACTLY ONCE each, and the sanctioned sentence they
  --       belong to is pinned verbatim. A second occurrence anywhere fails.
  SELECT string_agg(w.word, ', ') INTO v_bad
    FROM (VALUES ('children'), ('baby'), ('babies'), ('milestone'), ('milestones'),
                 ('toddler'), ('infant'), ('caregiver'), ('mum'), ('mom'), ('dad')) w(word)
   WHERE r.system_message ~* ('\y' || w.word || '\y');
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the system_message contains child/parent/milestone framing: %', v_bad;
  END IF;

  SELECT string_agg(format('%s appears %s time(s), expected exactly 1', q.word, q.n), '; ') INTO v_bad
    FROM (
      SELECT w.word,
             (SELECT count(*) FROM regexp_matches(r.system_message, '\y' || w.word || '\y', 'gi')) AS n
        FROM (VALUES ('child'), ('parent'), ('patient')) w(word)
    ) q
   WHERE q.n <> 1;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 010 VERIFY: %. These three words are allowed ONCE each, in the sanctioned WHO IS WRITING sentence only', v_bad;
  END IF;

  IF r.system_message NOT LIKE '%Never read the update as being about a child. The writer is the person who had cancer.%'
     OR r.system_message NOT LIKE '%They may also be a parent, partner or employee; that is context. Never treat them as%someone caring for a patient.%' THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the WHO IS WRITING sentence is not the sanctioned wording (Mark''s edit 2, 2026-12-06) — the three allowed words must appear only there';
  END IF;

  -- The guard the prompt itself must not undo: neither HOLD track may be named in the text.
  SELECT string_agg(t.track_name, ', ') INTO v_bad
    FROM public.tracks t
   WHERE NOT t.classifier_eligible
     AND r.system_message ILIKE '%' || t.track_name || '%';
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 010 VERIFY: the system_message names an EXCLUDED track (%) — 143/008 remove them structurally; naming them here primes the model toward the thing being excluded', v_bad;
  END IF;

  RAISE NOTICE 'onward 010 VERIFY ok: exactly 1 active classify_update prompt; system_message % chars, md5 %, 0 carriage returns, byte-identical to this file; output_schema identical and REQUIRES distress + physical_symptom with NO child_health anywhere; model/temperature/max_tokens/scope all NULL as on Moosii; no children/baby/milestone/caregiver framing, and child/parent/patient appear exactly once each in the sanctioned WHO IS WRITING sentence; neither excluded track is named. Free-text updates are now LIVE on the onward demo.',
    length(r.system_message), md5(r.system_message);
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: `POST /classify-update` works on onward. The catalogue the model sees is 29 of
-- 31 tracks. A console DRY RUN (persist=false, apply=false) is the first demo target — it makes no
-- writes at all, so it is the safe way to read the first real outputs.
-- READ-BACK (read-only):
--   SELECT prompt_type, is_active, length(system_message), md5(system_message) FROM prompts
--    WHERE prompt_type='classify_update';
--   SELECT jsonb_pretty(output_schema->'required') FROM prompts WHERE prompt_type='classify_update';
-- UNDO: DELETE FROM public.prompts WHERE prompt_type='classify_update';   -- onward only
-- ---------------------------------------------------------------------------
