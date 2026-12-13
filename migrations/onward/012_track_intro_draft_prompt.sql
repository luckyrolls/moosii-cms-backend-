-- ============================================================================
-- onward/012: the track-intro drafting prompt for onward
--   *** ONWARD ONLY ***   -- DRAFT (pending apply)
--   CLASS: DATA, three new prompt rows. REQUIRES shared migration 150 (it adds the block type).
-- ============================================================================
-- The same three rows 150 seeds on moosii and financial, with onward's voice. The prompt row and
-- track_intro_rules_v1 are word for word the same as in 150; only track_intro_voice_v1 differs.
-- Briefs marked HOLD are refused in code before this prompt is ever used.
--
-- NOTHING IS GENERATED OR APPROVED BY THIS FILE. NOT re-runnable.
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/012_track_intro_draft_prompt.sql
--
-- UNDO:
--   DELETE FROM public.prompts WHERE prompt_type = 'track_intro_draft';
--   DELETE FROM public.prompt_blocks WHERE block_type = 'track_intro';
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward/012 PRE-CHECK: app_settings.domain is % -- this file is ONWARD ONLY',
      coalesce(quote_literal(v_domain), '(absent)');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conname = 'prompt_blocks_block_type_check' AND conrelid = 'public.prompt_blocks'::regclass
                    AND pg_get_constraintdef(oid) LIKE '%''track_intro''%') THEN
    RAISE EXCEPTION 'onward/012 PRE-CHECK: prompt_blocks does not accept track_intro -- apply 150 first';
  END IF;
  IF EXISTS (SELECT 1 FROM public.prompts WHERE prompt_type = 'track_intro_draft')
     OR EXISTS (SELECT 1 FROM public.prompt_blocks WHERE block_type = 'track_intro') THEN
    RAISE EXCEPTION 'onward/012 PRE-CHECK: track-intro prompt rows already exist';
  END IF;
  RAISE NOTICE 'onward/012 PRE-CHECK ok';
END
$pre$;

INSERT INTO public.prompts (prompt_type, system_message, output_schema, model, temperature, max_tokens, is_active)
VALUES ('track_intro_draft', replace($txt$You write the first draft of a track intro. A track is a set of short lessons on one subject, inside an app. The intro is a short screen the reader sees before the lessons. A human editor reviews your draft before any reader sees it.

WHAT YOU ARE GIVEN
A JSON object with:
- track_name: the track's name. It may be an internal label, not wording meant for a reader.
- brief: an internal note about what the track covers. Readers never see it. It may contain instructions, such as what not to say. Follow every one of them. Never quote the brief or mention that it exists.
- lesson_titles: the track's lessons, in order. The list may be empty.

IF THE BRIEF SAYS NOT TO WRITE
If the brief says that content for this track must not be generated, or must wait for something first, do not write an intro. Put the reason in hold_reason, and leave title and body as empty strings.
A brief that only limits what you may say ("never predict results", "no amounts") is not a hold. Write the intro within those limits, and leave hold_reason as an empty string.

WHAT TO RETURN
JSON only, in the given schema:
- hold_reason: an empty string, unless the brief says not to write.
- title: 1 to 80 characters. Plain text, sentence case, no markdown, no full stop at the end.
- body: markdown, 1 to 1500 characters. Aim for 60 to 120 words in two to four short paragraphs. No headings, links, images or emoji. Use bold rarely or not at all.$txt$, chr(13), ''),
  '{"type":"object","required":["hold_reason","title","body"],"additionalProperties":false,"properties":{"hold_reason":{"type":"string"},"title":{"type":"string"},"body":{"type":"string"}}}'::jsonb,
  'gpt-4o', 0.7, 1200, true);

INSERT INTO public.prompt_blocks (block_type, name, label, content, is_active) VALUES
('track_intro', 'track_intro_voice_v1', 'Track intro: reader and voice', replace($txt$WHO YOU ARE WRITING TO
An adult living with what comes after cancer treatment. They may be weeks or years past it, and some are still on long-term treatment. Write to them as "you". Do not assume their age, gender, type of cancer, family, partner or job, or how they feel about any of it.

WHAT THE INTRO DOES
1. Says who the track is for, as something a person in this position might be facing or wondering about.
2. Says why the subject matters in daily life.
3. Says what they will find in the track.

VOICE
Gentle, plain and unhurried, like someone sitting with them at the kitchen table. Use everyday words, at about a 6th to 8th grade reading level. Energy and concentration may be low, so keep it short.
Be honest that recovery does not go in a straight line, where that fits. Do not be falsely cheerful, and do not be alarming.
Never call the reader a "survivor", "patient" or "warrior". Never use battle words such as "fight", "beat" or "battle".

LIMITS
- No medical advice: nothing about what to take, stop, change, eat or do for a symptom, and no exercise instructions.
- Say nothing about the chance of cancer coming back, about test or scan results, or about how long or how well anyone will live. No statistics.
- Do not say that the lessons will improve the reader's health, mood or recovery.
- Where the subject touches symptoms, treatment or the reader's own health, say that their care team is the right place for those questions. Leave it out where it has no bearing.$txt$, chr(13), ''), true),
('track_intro', 'track_intro_rules_v1', 'Track intro: rules for every intro', replace($txt$RULES FOR EVERY INTRO
- Use only what is in the brief and the lesson titles. Never add a fact, a statistic, a cause, a technique or a lesson that is not there. If there is little to go on, write less.
- Never diagnose or label the reader or anyone in their family. Describe a situation or a question, not a kind of person. If the track name reads like a category or a risk label, do not repeat it in the title or the body.
- Never promise or predict an outcome. Say what the lessons cover, not what they will achieve. Do not write that the reader or their family will feel better, be better equipped, gain confidence or take control, or that something will "make a difference".
- Never say or hint at how or why the reader was given this track. No "you were matched", "based on your answers", "because you told us", "we picked this for you" or "recommended for you". The app shows its own line about that.
- Do not say how many lessons there are, how long they take or what order they come in. Lessons may be added later.
- Do not list the lesson titles one by one. Say in plain words what they cover.
- If lesson_titles is empty, describe the subject from the brief and do not name any lesson.
- Do not describe the app, its features or its screens.
- No pressure, guilt or urgency. No cheerleading, slogans or exclamation marks.
- Use plain, specific words. Avoid stock phrases such as "journey", "navigate", "you're not alone", "every step of the way", "at your own pace", "peace of mind" and "this track is designed for".
- Stop when you have said who it is for, why it matters and what is in it. No closing line of encouragement, reassurance or summary.$txt$, chr(13), ''), true);

-- ---- VERIFY --------------------------------------------------------------------------------
DO $verify$
DECLARE
  v_n int;
BEGIN
  SELECT count(*) INTO v_n FROM public.prompts
   WHERE prompt_type = 'track_intro_draft' AND is_active AND model = 'gpt-4o'
     AND output_schema->'required' = '["hold_reason","title","body"]'::jsonb
     AND system_message NOT LIKE '%' || chr(13) || '%';
  IF v_n <> 1 THEN RAISE EXCEPTION 'onward/012 VERIFY: % usable active track_intro_draft row(s), expected 1', v_n; END IF;
  SELECT count(*) INTO v_n FROM public.prompt_blocks
   WHERE block_type = 'track_intro' AND is_active AND name IN ('track_intro_voice_v1', 'track_intro_rules_v1')
     AND length(content) > 500 AND content NOT LIKE '%' || chr(13) || '%';
  IF v_n <> 2 THEN RAISE EXCEPTION 'onward/012 VERIFY: % usable track_intro block(s), expected 2', v_n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.prompt_blocks WHERE name = 'track_intro_voice_v1' AND content LIKE '%after cancer treatment%') THEN
    RAISE EXCEPTION 'onward/012 VERIFY: track_intro_voice_v1 is not this domain''s text';
  END IF;
  RAISE NOTICE 'onward/012 VERIFY ok: one active track_intro_draft prompt and two blocks';
END
$verify$;

COMMIT;
