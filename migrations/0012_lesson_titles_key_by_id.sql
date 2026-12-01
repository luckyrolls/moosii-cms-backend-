-- ============================================================================
-- Migration 0012 (prompt track): key the lesson-titles reply by ID, not by name
--
-- *** MOOSII ONLY ***  (0011 is Moosii-only; financial imports no curriculum.)
-- *** REVIEW REQUIRED — this REWRITES a live prompt row's output_schema. ***
-- ============================================================================
-- WHY. A real `generate_lesson_titles` run on 2026-12-01 failed all 3 attempts. The model
-- returned the key
--
--     "Reflexive Movements (primitive reflexes) (from 0 months)"
--
-- It had copied the age label into the name. The handler printed each lesson as
-- `- <internal_name> (from N months)` on ONE line and 0011's prompt said to "echo it back as
-- internal_name, unchanged" — nothing in that line said where the name ended, so echoing the
-- whole line was a defensible reading. An earlier run on the same sheet had succeeded, which
-- makes this the worst kind of bug: intermittent, and invisible until it is not.
--
-- Fuzzy-matching the key back to a lesson was rejected: a title silently written onto the
-- WRONG lesson is far worse than a failed job, and the failure is loud and re-runnable.
--
-- WHAT CHANGES. The reply is keyed by a short id the handler assigns (L1..Ln, in priority
-- order) and the name and age travel as separate JSON fields in the user message, so there is
-- no adjacency to copy:
--
--   output_schema:  lessons[].internal_name  ->  lessons[].id
--   system_message: the echo-the-shorthand rule becomes the key-by-id rule
--
-- The validator (src/lib/lessonTitles.ts) refuses an unknown id, a duplicate id and a missing
-- id, and still refuses a title that merely repeats that lesson's shorthand. It does NOT
-- fuzzy-match.
--
-- CLASSIFICATION: **not additive.** It replaces the system_message AND the output_schema of a
-- live, applied prompt row, so per CLAUDE.md it is hash-guarded on the EXACT current values and
-- needs a review before it runs. Nothing else reads this row, no other row is touched, and no
-- content rows move.
--
-- ⚠ CODE DEPENDENCY, both ways. The handler in this same commit sends ids and validates ids.
-- Until this migration is applied, the live schema still demands `internal_name` and the new
-- validator would refuse every reply — so the code must NOT be deployed before this runs. That
-- is why the commit carrying it is NOT pushed.
--
-- The row was written by 0011 with LF endings (checked: no CR in either field), so the
-- replacement is LF too and the hashes below are of the bytes as they live.
--
-- UNDO: restore 0011's system_message and output_schema verbatim from
-- migrations/0011_lesson_titles_prompt_seed.sql (they must hash back to the two md5s guarded
-- below) and revert the handler + validator.
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain  text;
  v_sys     text;
  v_schema  text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '0012 is MOOSII ONLY — app_settings.domain is %', coalesce(v_domain, '(null)');
  END IF;

  SELECT system_message, output_schema::text INTO v_sys, v_schema
    FROM public.prompts WHERE prompt_type = 'lesson_titles' AND is_active;
  IF v_sys IS NULL THEN
    RAISE EXCEPTION '0012 PRE-CHECK: no active lesson_titles row — apply 0011 first';
  END IF;

  -- EXACT md5 of each field, CR stripped (live rows may be CRLF; this one is not).
  IF md5(replace(v_sys, chr(13), '')) <> '83b260d3bf9e90df27cc79825b5425c7' THEN
    RAISE EXCEPTION '0012 PRE-CHECK: lesson_titles system_message is md5 %, expected 0011''s %. Refusing to replace text this migration has not seen.',
      md5(replace(v_sys, chr(13), '')), '83b260d3bf9e90df27cc79825b5425c7';
  END IF;
  IF md5(replace(v_schema, chr(13), '')) <> '51931591940e1dc3ebab8967d803d495' THEN
    RAISE EXCEPTION '0012 PRE-CHECK: lesson_titles output_schema is md5 %, expected 0011''s %.',
      md5(replace(v_schema, chr(13), '')), '51931591940e1dc3ebab8967d803d495';
  END IF;

  RAISE NOTICE '0012 PRE-CHECK ok on domain moosii (0011 body confirmed, both fields)';
END $$;

-- ============================================================================ THE REWRITE
UPDATE public.prompts SET
  system_message = $sys$You name lessons for Moosii, a parenting-education app for the first year.

You are given one track and a JSON list of its lessons in teaching order. Each entry carries:
  id             — the handle you MUST key your reply by
  internal_name  — the curriculum author's own shorthand, like "Midline Breakthrough" or
                   "Disappearing Head Lag and Core Engagement". A parent must never see those
                   words, and the shorthand is NOT the title.
  age_months     — when the lesson first appears. Context only. It must never appear in the id
                   or in the title.

Your job is to give every lesson a title a tired parent would recognise, and a description that
says what the lesson covers.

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

KEY BY ID. Return the `id` exactly as given — "L1", "L2" and so on — and nothing else in that
field: not the name, not the age, not a combination. Return one entry per id, no more and no
fewer.

Return JSON only, in the given schema.$sys$,
  output_schema = $schema${
    "type": "object",
    "additionalProperties": false,
    "properties": {
      "lessons": {
        "type": "array",
        "items": {
          "type": "object",
          "additionalProperties": false,
          "properties": {
            "id": { "type": "string" },
            "lesson_name": { "type": "string" },
            "description": { "type": "string" }
          },
          "required": ["id", "lesson_name", "description"]
        }
      }
    },
    "required": ["lessons"]
  }$schema$::jsonb
WHERE prompt_type = 'lesson_titles' AND is_active;

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_n      int;
  v_sys    text;
  v_schema jsonb;
BEGIN
  SELECT count(*) INTO v_n FROM public.prompts WHERE prompt_type = 'lesson_titles' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0012 VERIFY: expected exactly 1 active lesson_titles row, found %', v_n;
  END IF;

  SELECT system_message, output_schema INTO v_sys, v_schema
    FROM public.prompts WHERE prompt_type = 'lesson_titles' AND is_active;

  -- The schema is now keyed by id, and internal_name is GONE from it.
  IF v_schema #> '{properties,lessons,items,properties,id}' IS NULL THEN
    RAISE EXCEPTION '0012 VERIFY: the schema has no `id`';
  END IF;
  IF v_schema #> '{properties,lessons,items,properties,internal_name}' IS NOT NULL THEN
    RAISE EXCEPTION '0012 VERIFY: `internal_name` is still in the schema — the model would key by name again';
  END IF;
  IF NOT (v_schema #> '{properties,lessons,items,required}' @> '["id"]'::jsonb) THEN
    RAISE EXCEPTION '0012 VERIFY: `id` is not required';
  END IF;

  -- The two rules that keep this prompt safe, and the new one that keeps it matchable.
  IF v_sys NOT LIKE '%KEY BY ID%' THEN
    RAISE EXCEPTION '0012 VERIFY: the key-by-id rule is missing';
  END IF;
  IF v_sys LIKE '%echo it back as%' THEN
    RAISE EXCEPTION '0012 VERIFY: the old echo-the-name rule is still present';
  END IF;
  IF v_sys NOT LIKE '%behind, late or at risk%' THEN
    RAISE EXCEPTION '0012 VERIFY: the no-scoring-yourself rule was lost in the rewrite';
  END IF;
  IF v_sys NOT LIKE '%40 to 400 characters%' THEN
    RAISE EXCEPTION '0012 VERIFY: the description length rule was lost in the rewrite';
  END IF;

  -- Nothing else moved.
  SELECT count(*) INTO v_n FROM public.prompts WHERE prompt_type = 'lesson' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '0012 VERIFY: the lesson ideation prompt is no longer exactly 1 active row (found %)', v_n;
  END IF;

  RAISE NOTICE '0012 VERIFY ok: lesson_titles keys by id, internal_name removed from the schema, voice rules intact';
END $$;

COMMIT;
