-- ============================================================================
-- Migration 0011 (prompt track): seed the LESSON TITLES prompt row
--
-- *** MOOSII ONLY ***  (financial has no imported curriculum; see the note below.)
-- ============================================================================
-- Seeds a `prompt_type = 'lesson_titles'` row: the prompt and output schema behind the
-- `generate_lesson_titles` job, which gives a freshly imported track's lessons their
-- parent-facing titles and descriptions — one call per track, so the titles read as a set.
--
-- ADDITIVE, on the same grounds as 0009/0010: `prompts.prompt_type` has NO CHECK constraint,
-- the only thing governing it is the partial unique index `prompts_one_active_per_type`, and
-- this is a guarded INSERT of a brand-new type. Nothing is rewritten, nothing else reads this
-- row, and no md5/hash guard applies (those are for prompt REWRITES, e.g. 083).
--
-- WHY MOOSII ONLY. The spreadsheet import exists for Michelle's parenting curriculum; financial
-- has no sheets, no imported lessons and no second curriculum to title. A financial twin would
-- be an unused row whose voice rules nobody had reviewed. If financial ever imports a
-- curriculum, it gets its own seed with its own voice, exactly as 0010 did for check-ins.
--
-- WHY THE DESCRIPTION MATTERS MORE THAN THE TITLE. The content batch's entire topical brief is
-- `Lesson title:` and `Description:` (src/lib/contentContext.ts:13-27), and the description it
-- reads is the SEGMENT's — which `create_lessons_with_segments` copies from the lesson at
-- creation. So this prompt is not writing display copy; it is writing the brief every card of
-- that lesson will be generated from. The schema asks for 40-400 characters for exactly that
-- reason, and the job validates it (src/lib/lessonTitles.ts).
--
-- Kept in the permissive responseSchema form so the writer can still be gemini.
-- model/temperature/max_tokens stay NULL = provider defaults.
--
-- UNDO: DELETE FROM prompts WHERE prompt_type = 'lesson_titles';
-- ============================================================================

BEGIN;

-- PRE-CHECK — this is the MOOSII seed.
DO $$
DECLARE v_domain text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '0011 is MOOSII ONLY — app_settings.domain is %. financial imports no curriculum.',
      coalesce(v_domain, '(null)');
  END IF;
  RAISE NOTICE '0011 PRE-CHECK ok on domain moosii';
END $$;

INSERT INTO prompts (prompt_type, is_active, system_message, output_schema)
SELECT
  'lesson_titles',
  true,
  $sys$You name lessons for Moosii, a parenting-education app for the first year.

You are given one track and the list of its lessons in teaching order. Each lesson is shown by
its internal shorthand — the curriculum author's own label, like "Midline Breakthrough" or
"Disappearing Head Lag and Core Engagement". A parent must never see those words. Your job is
to give every lesson a title a tired parent would recognise, and a description that says what
the lesson covers.

You title them ALL AT ONCE, as a set. That is the point: the titles must not repeat each
other's shape, and the descriptions must divide the ground between them instead of overlapping.

THE TITLE
- What the parent will DO or UNDERSTAND, in their words. "Helping your baby lift their head",
  not "Cervical extension development".
- 4 to 10 words. Sentence case. No colons, no numbering, no "Lesson 3:".
- Never the internal shorthand, and never two titles alike within the track.
- No clinical terms (midline, extension, prone, reciprocal, flexion). If the shorthand is
  jargon, translate it; if you are unsure what it means, describe the plainest reading of it
  and keep the title general rather than guessing at specifics.
- Never imply a baby is behind, late or at risk. These are things that happen in a wide range
  of time, and a parent reading the list must not be able to score themselves against it.

THE DESCRIPTION
- Two or three sentences, 40 to 400 characters. This is the BRIEF the lesson's content is
  written from, so it must say what the lesson actually covers — not sell it.
- Say what the parent will see in their baby, and what they can do about it. Concrete.
- No advice that belongs in the lesson itself, no numbers, no ages, no milestones framed as
  targets. Do not promise outcomes.
- Written to the parent as "you", about "your baby".

ECHO THE SHORTHAND BACK. Return `internal_name` exactly as given for each lesson, unchanged,
so each title can be matched to its lesson. Return one entry per lesson, no more and no fewer.

Return JSON only, in the given schema.$sys$,
  $schema${
    "type": "object",
    "additionalProperties": false,
    "properties": {
      "lessons": {
        "type": "array",
        "items": {
          "type": "object",
          "additionalProperties": false,
          "properties": {
            "internal_name": { "type": "string" },
            "lesson_name": { "type": "string" },
            "description": { "type": "string" }
          },
          "required": ["internal_name", "lesson_name", "description"]
        }
      }
    },
    "required": ["lessons"]
  }$schema$::jsonb
WHERE NOT EXISTS (
  SELECT 1 FROM prompts WHERE prompt_type = 'lesson_titles' AND is_active = true
);

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_n      int;
  v_schema jsonb;
  v_sys    text;
BEGIN
  SELECT count(*) INTO v_n FROM prompts WHERE prompt_type = 'lesson_titles' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0011 VERIFY: expected exactly 1 active lesson_titles row, found %', v_n;
  END IF;

  SELECT system_message, output_schema INTO v_sys, v_schema
    FROM prompts WHERE prompt_type = 'lesson_titles' AND is_active;

  -- The three fields the job matches on and validates.
  IF v_schema #> '{properties,lessons,items,properties,internal_name}' IS NULL
     OR v_schema #> '{properties,lessons,items,properties,lesson_name}' IS NULL
     OR v_schema #> '{properties,lessons,items,properties,description}' IS NULL THEN
    RAISE EXCEPTION '0011 VERIFY: the schema is missing one of internal_name / lesson_name / description';
  END IF;

  -- The two rules that make this prompt safe to run against a parenting catalog.
  IF v_sys NOT LIKE '%ECHO THE SHORTHAND BACK%' THEN
    RAISE EXCEPTION '0011 VERIFY: the echo-the-shorthand rule is missing — titles could not be matched to lessons';
  END IF;
  IF v_sys NOT LIKE '%behind, late or at risk%' THEN
    RAISE EXCEPTION '0011 VERIFY: the no-scoring-yourself rule is missing';
  END IF;

  -- Nothing else moved.
  SELECT count(*) INTO v_n FROM prompts WHERE prompt_type = 'lesson' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0011 VERIFY: the lesson ideation prompt is no longer exactly 1 active row (found %)', v_n;
  END IF;

  RAISE NOTICE '0011 VERIFY ok: lesson_titles seeded, ideation prompt untouched';
END $$;

COMMIT;
