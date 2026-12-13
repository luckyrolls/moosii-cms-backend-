-- ============================================================================
-- 150: track intro drafting -- prompt_blocks accepts 'track_intro', plus the prompt rows for
--      moosii and financial
--   SHARED (moosii | financial | onward)   -- DRAFT (pending apply)
--   CLASS: one CHECK widened (nothing that passed before fails now) + three new prompt rows.
-- ============================================================================
-- WHAT. The instructions for generate_track_intro / generate_track_intros (api-contract.md section 16):
--   prompts        prompt_type 'track_intro_draft'   the task, the hold rule, the output format
--   prompt_blocks  track_intro / track_intro_voice_v1   who the reader is (DIFFERS per domain)
--   prompt_blocks  track_intro / track_intro_rules_v1   rules for every intro (the same everywhere)
-- The code joins them in that order and fails before any AI call if one is missing or inactive.
--
-- WHY A NEW block_type. The CMS lists 'structure' blocks as a library an editor can put on a lesson,
-- and these must not appear there. They are resolved by (block_type, name), like grounding_v1 (110).
--
-- PER DOMAIN
--   moosii     the CHECK + three rows, moosii voice
--   financial  the CHECK + three rows, financial voice
--   onward     the CHECK ONLY. Its rows come from migrations/onward/012, which needs this file first.
--
-- NOTHING IS GENERATED OR APPROVED BY THIS FILE.
--
-- HOW (psql only; NOT re-runnable, the PRE-CHECK refuses an existing row):
--   psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/150_track_intro_draft_prompt.sql
--
-- UNDO (on onward, undo onward/012 first):
--   DELETE FROM public.prompts WHERE prompt_type = 'track_intro_draft';
--   DELETE FROM public.prompt_blocks WHERE block_type = 'track_intro';
--   ALTER TABLE public.prompt_blocks DROP CONSTRAINT prompt_blocks_block_type_check;
--   ALTER TABLE public.prompt_blocks ADD CONSTRAINT prompt_blocks_block_type_check
--     CHECK (block_type IN ('tone','structure','length','card_positions','grounding'));
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_def    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '150 PRE-CHECK: app_settings.domain is % -- expected financial | onward | moosii',
      coalesce(quote_literal(v_domain), '(absent)');
  END IF;
  IF to_regprocedure('public.save_track_intro(uuid,text,text,uuid,text)') IS NULL THEN
    RAISE EXCEPTION '150 PRE-CHECK: save_track_intro is missing -- apply 148 and 149 first';
  END IF;
  IF EXISTS (SELECT 1 FROM public.prompts WHERE prompt_type = 'track_intro_draft')
     OR EXISTS (SELECT 1 FROM public.prompt_blocks WHERE name LIKE 'track\_intro\_%') THEN
    RAISE EXCEPTION '150 PRE-CHECK: track-intro prompt rows already exist';
  END IF;
  SELECT pg_get_constraintdef(oid) INTO v_def FROM pg_constraint
   WHERE conname = 'prompt_blocks_block_type_check' AND conrelid = 'public.prompt_blocks'::regclass;
  IF v_def IS DISTINCT FROM $def$CHECK ((block_type = ANY (ARRAY['tone'::text, 'structure'::text, 'length'::text, 'card_positions'::text, 'grounding'::text])))$def$ THEN
    RAISE EXCEPTION '150 PRE-CHECK: prompt_blocks_block_type_check is not 110''s definition: %', coalesce(v_def, '(absent)');
  END IF;
  RAISE NOTICE '150 PRE-CHECK ok: domain=%', v_domain;
END
$pre$;

-- ---- 1. the block type (all three domains) -------------------------------------------------
ALTER TABLE public.prompt_blocks DROP CONSTRAINT prompt_blocks_block_type_check;
ALTER TABLE public.prompt_blocks ADD CONSTRAINT prompt_blocks_block_type_check
  CHECK (block_type IN ('tone', 'structure', 'length', 'card_positions', 'grounding', 'track_intro'));

-- ---- 2. the rows (moosii and financial only) -----------------------------------------------
DO $seed$
DECLARE
  v_domain text := (SELECT value FROM public.app_settings WHERE key = 'domain');
  v_voice  text;
BEGIN
  IF v_domain = 'onward' THEN
    RAISE NOTICE '150: onward gets the CHECK only; its prompt rows are migrations/onward/012';
    RETURN;
  ELSIF v_domain = 'moosii' THEN
    v_voice := replace($txt$WHO YOU ARE WRITING TO
A parent who has this track in Moosii, a parenting-education app. They may be tired and reading with one hand. Write to them as "you". Families differ, so do not assume a partner, a mother, a birth story or a feeding choice unless the brief is about that.

WHAT THE INTRO DOES
1. Says who the track is for, as a situation a parent would recognise.
2. Says why the subject matters in everyday life with their child.
3. Says what they will find in the track.

VOICE
Warm, plain and steady, like a friend who knows this subject well. Short sentences and everyday words. Short paragraphs.
Use no clinical terms. If the track name or brief uses one, say it in ordinary words.
Never suggest that the parent has done something wrong, or that their child is behind, at risk or a problem to solve.
Do not give medical advice or instructions here. The lessons do the teaching.$txt$, chr(13), '');
  ELSIF v_domain = 'financial' THEN
    v_voice := replace($txt$WHO YOU ARE WRITING TO
An adult reading about their own money. Write to them as "you".

WHAT THE INTRO DOES
1. Says who the track is for, as a money situation or question the reader would recognise.
2. Says why the subject matters to their own money.
3. Says what they will find in the track.

VOICE
A calm, competent friend who knows money well. Short sentences and ordinary words. If you need a financial term, explain it in a few words.
Assume an adult managing real money, not a beginner to be protected or an expert to be impressed. Never imply that they have made a mistake or fallen behind.

LIMITS
- Write about the reader's money, never about the app: not what it does, sees, tracks or offers.
- Never state an amount, price, balance, limit, rate or return, not even as an example.
- Do not name a financial product, company or institution.
- This is general education. Do not tell the reader which choice to make, and give no legal or tax advice.$txt$, chr(13), '');
  ELSE
    RAISE EXCEPTION '150: no track-intro voice for domain %', v_domain;
  END IF;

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
('track_intro', 'track_intro_voice_v1', 'Track intro: reader and voice', v_voice, true),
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
END
$seed$;

-- ---- VERIFY --------------------------------------------------------------------------------
DO $verify$
DECLARE
  v_domain text := (SELECT value FROM public.app_settings WHERE key = 'domain');
  v_n      int;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conname = 'prompt_blocks_block_type_check' AND conrelid = 'public.prompt_blocks'::regclass
                    AND convalidated AND pg_get_constraintdef(oid) = $def$CHECK ((block_type = ANY (ARRAY['tone'::text, 'structure'::text, 'length'::text, 'card_positions'::text, 'grounding'::text, 'track_intro'::text])))$def$) THEN
    RAISE EXCEPTION '150 VERIFY: prompt_blocks_block_type_check does not accept exactly the six block types';
  END IF;
  IF v_domain = 'onward' THEN
    SELECT (SELECT count(*) FROM public.prompts WHERE prompt_type = 'track_intro_draft')
         + (SELECT count(*) FROM public.prompt_blocks WHERE block_type = 'track_intro') INTO v_n;
    IF v_n <> 0 THEN RAISE EXCEPTION '150 VERIFY: onward holds % track-intro row(s), expected 0 here', v_n; END IF;
    RAISE NOTICE '150 VERIFY ok: block type track_intro accepted; no prompt rows on onward (next: onward/012)';
    RETURN;
  END IF;
  SELECT count(*) INTO v_n FROM public.prompts
   WHERE prompt_type = 'track_intro_draft' AND is_active AND model = 'gpt-4o'
     AND output_schema->'required' = '["hold_reason","title","body"]'::jsonb
     AND system_message NOT LIKE '%' || chr(13) || '%';
  IF v_n <> 1 THEN RAISE EXCEPTION '150 VERIFY: % usable active track_intro_draft row(s), expected 1', v_n; END IF;
  SELECT count(*) INTO v_n FROM public.prompt_blocks
   WHERE block_type = 'track_intro' AND is_active AND name IN ('track_intro_voice_v1', 'track_intro_rules_v1')
     AND length(content) > 500 AND content NOT LIKE '%' || chr(13) || '%';
  IF v_n <> 2 THEN RAISE EXCEPTION '150 VERIFY: % usable track_intro block(s), expected 2', v_n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.prompt_blocks WHERE name = 'track_intro_voice_v1' AND content LIKE CASE v_domain WHEN 'moosii' THEN '%in Moosii, a parenting-education app%' ELSE '%reading about their own money%' END) THEN
    RAISE EXCEPTION '150 VERIFY: track_intro_voice_v1 is not this domain''s text';
  END IF;
  RAISE NOTICE '150 VERIFY ok: block type track_intro accepted; one active track_intro_draft prompt and two blocks, domain=%', v_domain;
END
$verify$;

COMMIT;
