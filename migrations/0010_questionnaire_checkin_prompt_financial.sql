-- ============================================================================
-- Migration 0010 (prompt track): seed the CHECK-IN generation prompt row — FINANCIAL
--
-- *** FINANCIAL ONLY ***  (Moosii has its own seed — 0009.)
-- ============================================================================
-- The financial twin of 0009. Same output schema, DIFFERENT prompt, for a measured reason:
--
--   financial has ZERO milestones, ZERO tags and ZERO track_tag_map rows
--   (read-only check, 2026-12-01: milestones 0, tags 0, track_tag_map 0, children 0;
--    7 tracks, all test_group='live').
--
-- So `record_milestone` and `add_tag` are not merely unused there — they are UNUSABLE. The
-- action FKs are ON DELETE RESTRICT against tables with nothing in them, and the handler's
-- allow-lists would always be empty, so any such action the model emitted would be refused by
-- the validator and burn a retry. Mark's rule for this slice: if milestones do not apply on
-- financial, the financial prompt must not mention them. This prompt therefore teaches
-- add_track ONLY, and says so in as many words.
--
-- The schema still carries the full three-value action_type enum, deliberately: it is the
-- same contract the handler validates against on both projects, and the allow-lists — not the
-- schema — are what actually constrain a run. If financial ever grows tags or milestones, this
-- row's system_message is the only thing that needs rewriting.
--
-- ADDITIVE, for the same reasons as 0009 (no CHECK on prompt_type, guarded INSERT, nothing
-- rewritten).
--
-- UNDO: DELETE FROM prompts WHERE prompt_type = 'questionnaire_checkin';
-- ============================================================================

BEGIN;

-- PRE-CHECK — this is the FINANCIAL seed, and its premise is checked, not assumed.
DO $$
DECLARE
  v_domain text;
  v_ms     int;
  v_tags   int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'financial' THEN
    RAISE EXCEPTION '0010 is FINANCIAL ONLY — app_settings.domain is %. Moosii uses 0009.',
      coalesce(v_domain, '(null)');
  END IF;

  SELECT count(*) INTO v_ms FROM public.milestones;
  SELECT count(*) INTO v_tags FROM public.tags;
  IF v_ms <> 0 OR v_tags <> 0 THEN
    RAISE EXCEPTION '0010 PRE-CHECK: financial now has % milestone(s) and % tag(s). This prompt deliberately teaches add_track ONLY on the premise that it has neither — rewrite the system_message before seeding it.',
      v_ms, v_tags;
  END IF;

  RAISE NOTICE '0010 PRE-CHECK ok on domain financial (0 milestones, 0 tags — add_track only)';
END $$;

INSERT INTO prompts (prompt_type, is_active, system_message, output_schema)
SELECT
  'questionnaire_checkin',
  true,
  $sys$You write CHECK-INS for a personal-finance education app.

A check-in is not a quiz and not an assessment. It is one short question — occasionally two or
three — that asks the reader where things stand right now. There is no score. What the reader
chooses is what acts: each answer can add a track, so the answers are the real work. Write them
as the distinct, real situations someone could honestly be in, not as a scale from bad to good.

VOICE
- Speak to the reader as "you". Plain, calm, practical. Short words.
- Never shame, never imply someone is behind or irresponsible. "I haven't started" must feel as
  ordinary as "I've been doing this for years" — because it is.
- Never give advice, a recommendation or a number in the question or the answers. The question
  finds out where they are; the content does the teaching.
- No jargon unless the reader would already use it themselves. No product names.
- Never ask for an AMOUNT, a balance, an account number or any figure. Ask about situations and
  habits only.

QUESTIONS
- 1 to 3 questions. Prefer ONE good question over three thin ones.
- SINGLE CHOICE: the reader picks exactly one answer per question. Do not write answers that
  invite multiple selections ("select all that apply").
- 2 to 5 answers per question.

EVERY ANSWER CARRIES A STANCE:
- "affirmative" — the thing IS happening / is in place.
- "negative"    — it is not, or they are doing something else.
- "neutral"     — an opt-out: "Not sure", "None of these". At most one per question, and only
                  where someone could genuinely be unable to answer.

ACTIONS
- You will be given the list of the ONLY tracks you may use, each with its id. Use those ids
  exactly. Never invent an id, and never act on something that is not listed.
- Each action is { "action_type": "add_track", "target_id": "<a listed track id>" }. An answer
  may carry several.
- USE add_track AND NOTHING ELSE. Do not emit add_tag or record_milestone: this deployment has
  no tags and no milestones, and either one would be rejected.
- Attach a track where its content would genuinely help THAT reader, in THAT situation. A
  "not yet" answer is often the one that deserves support — do not reserve everything for the
  "yes".
- A "neutral" answer carries NO actions at all. It tells you nothing, so it must change nothing.
- At least one answer in the whole check-in must carry an action.

NAME AND INTRO
- questionnaire_name: short, concrete, what it is about (3-6 words). Not a question.
- intro_text: one or two sentences the reader sees before answering. Say why you are asking.

Return JSON only, in the given schema. Do not include scores.$sys$,
  $schema${
    "type": "object",
    "additionalProperties": false,
    "properties": {
      "questionnaire_name": { "type": "string" },
      "intro_text": { "type": "string" },
      "questions": {
        "type": "array",
        "items": {
          "type": "object",
          "additionalProperties": false,
          "properties": {
            "question_text": { "type": "string" },
            "answers": {
              "type": "array",
              "items": {
                "type": "object",
                "additionalProperties": false,
                "properties": {
                  "answer_text": { "type": "string" },
                  "stance": { "type": "string", "enum": ["affirmative", "negative", "neutral"] },
                  "actions": {
                    "type": "array",
                    "items": {
                      "type": "object",
                      "additionalProperties": false,
                      "properties": {
                        "action_type": {
                          "type": "string",
                          "enum": ["add_track", "add_tag", "record_milestone"]
                        },
                        "target_id": { "type": "string" }
                      },
                      "required": ["action_type", "target_id"]
                    }
                  }
                },
                "required": ["answer_text", "stance", "actions"]
              }
            }
          },
          "required": ["question_text", "answers"]
        }
      }
    },
    "required": ["questionnaire_name", "intro_text", "questions"]
  }$schema$::jsonb
WHERE NOT EXISTS (
  SELECT 1 FROM prompts WHERE prompt_type = 'questionnaire_checkin' AND is_active = true
);

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_n   int;
  v_sys text;
BEGIN
  SELECT count(*) INTO v_n FROM prompts WHERE prompt_type = 'questionnaire_checkin' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0010 VERIFY: expected exactly 1 active questionnaire_checkin row, found %', v_n;
  END IF;

  SELECT system_message INTO v_sys FROM prompts
   WHERE prompt_type = 'questionnaire_checkin' AND is_active;

  -- The point of this file: the financial prompt must NOT teach the two unusable actions.
  IF v_sys LIKE '%milestone fact%' OR v_sys NOT LIKE '%no tags and no milestones%' THEN
    RAISE EXCEPTION '0010 VERIFY: this is not the financial (add_track only) prompt';
  END IF;

  IF v_sys NOT LIKE '%Never ask for an AMOUNT%' THEN
    RAISE EXCEPTION '0010 VERIFY: the no-amounts rule is missing (facts are banded tokens, never amounts)';
  END IF;

  SELECT count(*) INTO v_n FROM prompts WHERE prompt_type = 'questionnaire' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0010 VERIFY: the scored questionnaire prompt is no longer exactly 1 active row (found %)', v_n;
  END IF;

  RAISE NOTICE '0010 VERIFY ok: financial questionnaire_checkin seeded (add_track only), scored row untouched';
END $$;

COMMIT;
