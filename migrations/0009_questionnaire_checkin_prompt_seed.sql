-- ============================================================================
-- Migration 0009 (prompt track): seed the CHECK-IN generation prompt row
--
-- *** MOOSII ONLY ***  (financial gets its own seed — 0010. See the note below.)
-- ============================================================================
-- Seeds a `prompt_type = 'questionnaire_checkin'` row: the prompt and output schema behind
-- `generate_questionnaire` with `input.type = 'checkin'`. The scored row
-- (`prompt_type='questionnaire'`, migration 0005) is untouched.
--
-- ADDITIVE. `prompts.prompt_type` has NO CHECK constraint — the only thing governing it is the
-- partial unique index `prompts_one_active_per_type` (one active row per type, except
-- 'segment'). So a new type is a plain guarded INSERT: nothing is rewritten, nothing else
-- reads this row, and the handler only asks for it when a caller sends type='checkin'. No
-- md5/hash guard applies (those are for prompt REWRITES, e.g. 083).
--
-- WHY PROJECT-SCOPED. Prompt rows are content, and a schema dump carries objects, not rows.
-- More than a convention here: financial has ZERO milestones, ZERO tags and ZERO
-- track_tag_map rows (checked read-only 2026-12-01), so `record_milestone` and `add_tag` are
-- unusable there and a prompt that taught them would be teaching the model to emit actions
-- the validator must refuse. 0010 is financial's own, add_track only.
--
-- OUTPUT SHAPE — note `target_id`. The table stores an action's target in whichever of
-- track_id / tag_id / milestone_id the action_type requires (`qaa_payload_matches_type`), but
-- the MODEL is asked for a single `target_id`: OpenAI strict structured outputs put every
-- property of every object in `required` (`toStrictSchema`), so a three-column action object
-- would force all three ids on every action — the exact combination the CHECK forbids. The
-- handler fans `target_id` out to the right column (ACTION_TARGET_COLUMN).
--
-- Kept in the permissive responseSchema form, as 0005 is, so the writer can still be gemini
-- (QUESTIONNAIRE_WRITER). model/temperature/max_tokens stay NULL = provider defaults.
--
-- UNDO: DELETE FROM prompts WHERE prompt_type = 'questionnaire_checkin'; (no other row
-- references it).
-- ============================================================================

BEGIN;

-- PRE-CHECK — this is the MOOSII seed.
DO $$
DECLARE v_domain text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '0009 is MOOSII ONLY — app_settings.domain is %. financial uses 0010.',
      coalesce(v_domain, '(null)');
  END IF;
  RAISE NOTICE '0009 PRE-CHECK ok on domain moosii';
END $$;

INSERT INTO prompts (prompt_type, is_active, system_message, output_schema)
SELECT
  'questionnaire_checkin',
  true,
  $sys$You write CHECK-INS for Moosii, a parenting-education app.

A check-in is not a quiz and not a screener. It is one short, warm question — occasionally two
or three — that asks a parent where things stand right now. There is no score. What the parent
chooses is what acts: each answer can add a track, add a tag, or record a developmental
milestone. So the answers are the real work. Write them as the distinct, real situations a
parent could honestly be in, not as a scale from good to bad.

VOICE
- Speak to the parent as "you", about "your baby". Warm, plain, unhurried.
- Never imply a child is behind, late, or at risk. A "not yet" answer must feel as normal as a
  "yes" — because it is. Ranges are wide.
- No clinical language, no diagnosis, no advice in the question or the answers.
- No jargon, no milestones-as-targets framing ("has your baby achieved…"). Ask what is
  happening, not what has been accomplished.

QUESTIONS
- 1 to 3 questions. Prefer ONE good question over three thin ones.
- SINGLE CHOICE: the parent picks exactly one answer per question. Do not write answers that
  invite multiple selections ("select all that apply").
- 2 to 5 answers per question.

EVERY ANSWER CARRIES A STANCE — this decides what may act on it:
- "affirmative" — the parent is telling you the thing IS happening / has happened.
- "negative"    — it is not happening yet, or they are doing something else.
- "neutral"     — an opt-out: "Not sure", "None of these". Write at most one per question, and
                  only where a parent could genuinely be unable to answer.

ACTIONS
- You will be given lists of the ONLY tracks, tags and milestone you may use, each with its id.
  Use those ids exactly. Never invent an id, and never act on something that is not listed.
- Each action is { "action_type": …, "target_id": … }. One target per action; an answer may
  carry several actions.
- add_track / add_tag: attach them where the content would genuinely help THAT parent, in THAT
  situation. A "not yet" answer is often the one that deserves support — do not reserve
  everything for the "yes".
- A "neutral" answer carries NO actions at all. It tells you nothing, so it must change nothing.
- record_milestone: ONLY on an "affirmative" answer, and only for the milestone you were given.
  A milestone fact is permanent and cannot be un-recorded, so it may never hang on "not yet",
  on an opt-out, or on a worry. If a milestone was supplied, at least one affirmative answer
  MUST record it — otherwise the check-in can never retire and would ask the parent forever.
- At least one answer in the whole check-in must carry an action.

NAME AND INTRO
- questionnaire_name: short, concrete, what it is about (3-6 words). Not a question.
- intro_text: one or two sentences the parent reads before answering. Say why you are asking.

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
  v_n      int;
  v_schema jsonb;
BEGIN
  SELECT count(*) INTO v_n FROM prompts WHERE prompt_type = 'questionnaire_checkin' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0009 VERIFY: expected exactly 1 active questionnaire_checkin row, found %', v_n;
  END IF;

  SELECT output_schema INTO v_schema FROM prompts
   WHERE prompt_type = 'questionnaire_checkin' AND is_active;

  -- The three things the handler and validator depend on existing in the schema.
  IF v_schema #> '{properties,questions,items,properties,answers,items,properties,stance}' IS NULL THEN
    RAISE EXCEPTION '0009 VERIFY: the answer schema has no `stance` — the neutral and milestone rules depend on it';
  END IF;
  IF v_schema #> '{properties,questions,items,properties,answers,items,properties,actions,items,properties,target_id}' IS NULL THEN
    RAISE EXCEPTION '0009 VERIFY: the action schema has no `target_id`';
  END IF;
  IF v_schema #>> '{properties,questions,items,properties,answers,items,properties,actions,items,properties,action_type,enum,2}' <> 'record_milestone' THEN
    RAISE EXCEPTION '0009 VERIFY: the action_type enum is not the three-value vocabulary';
  END IF;

  -- The scored row must be untouched and still the only active 'questionnaire'.
  SELECT count(*) INTO v_n FROM prompts WHERE prompt_type = 'questionnaire' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0009 VERIFY: the scored questionnaire prompt is no longer exactly 1 active row (found %)', v_n;
  END IF;

  RAISE NOTICE '0009 VERIFY ok: questionnaire_checkin seeded, scored row untouched';
END $$;

COMMIT;
