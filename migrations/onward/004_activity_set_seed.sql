-- migrations/onward/004_activity_set_seed.sql
-- *** ONWARD ONLY ***  (PRE-CHECK refuses any other project)
--
-- onward's `activity_set` prompt row. DRAFT (pending apply) — rehearsed, applied to nothing.
--
-- WHAT THIS IS. Migration 142 gave `tracks` an `is_activity_track` flag; decision A2 (Mark,
-- 2026-12-04) says `generate_lessons` on a flagged track loads prompt_type 'activity_set'
-- instead of 'lesson', with the SAME stub output schema, and fails cleanly when the domain has
-- not seeded one. 142 deliberately seeded no prompt rows: that is one file per domain, and this
-- is onward's. Until it is applied, flagging an onward track makes generation fail with
-- "no activity_set prompt for this domain …" (src/lib/activityTracks.ts).
--
-- ONE ROW. public.prompts carries a partial unique index `prompts_one_active_per_type`
-- (prompt_type WHERE is_active AND prompt_type <> 'segment'), so at most one active row of this
-- type can ever exist — which is also what the loader needs: it reads `.eq(prompt_type)
-- .eq(is_active, true).single()`, and two active rows of one type would fail every run.
--
-- THE OUTPUT SCHEMA IS COPIED, NOT RETYPED. The INSERT is an `INSERT … SELECT` from the live
-- 'lesson' row, so output_schema is byte-identical by construction rather than by careful
-- transcription. The PRE-CHECK asserts the source row's md5 is onward's known lesson schema
-- (59a008aea88e96e03e9d6e22114d9332 — the same hash onward/002 guards, i.e. financial's
-- null-age variant, D5), and VERIFY asserts the new row's md5 equals BOTH that constant AND the
-- live lesson row's, so the two can never drift apart silently. The schema's internal name is
-- still "lesson_stubs" and its fields are still lesson_name / min_child_age / … — that is
-- deliberate: byte-identical means byte-identical, the handler parses both with one code path,
-- and the system_message tells the model those historical names carry activities here.
--
-- MODEL SETTINGS ARE COPIED TOO, for the same reason: model, temperature, max_tokens,
-- question_count, scope, tone and all four block ids come from the lesson row in the same
-- SELECT. On onward that is gpt-4o / 0.7 / 3000 / 1, with scope, tone and every block id NULL.
-- `default` is false (the lesson row's is too; only the segment tone is a default) and
-- `is_active` is true. VERIFY re-asserts the four that matter against the lesson row.
--
-- THE SYSTEM MESSAGE is written for this file (Mark's brief, 2026-12-04). It keeps the lesson
-- row's MECHANICAL instructions — the clinical preamble, NO DEVELOPMENTAL WINDOW, TOPIC,
-- PRIORITY banding, SAFETY_SENSITIVE, the two-names rule and OUTPUT — so the stubs it returns
-- are valid for the shared schema and for `createLessonStubs`. What it REPLACES is the
-- curriculum reasoning:
--   * activities are things the reader DOES, small enough for a low-energy day, offered as an
--     INVITATION with no target, streak or homework;
--   * the anti-redundancy rule is INVERTED on purpose. The lesson prompt rejects an overlapping
--     TOPIC; this one allows two activities about the same thing and rejects the same ACTION
--     twice. Variety of KIND is the quality bar, not topic coverage;
--   * MOVEMENT is gentle, self-paced everyday activity only — no distance, duration, step
--     count, intensity, pace, heart rate, reps/sets or progression, and every movement item
--     tells the reader to check with their care team AND is safety_sensitive;
--   * strength training, neuropathy and lymphedema are never proposed, and AUTHOR INSTRUCTIONS
--     cannot lift that or the movement boundary — the one place an author override is capped;
--   * no medical, medication, supplement or diet-target advice; no battle language; never the
--     word "survivor".
--
-- NOT IN THIS FILE: no track is flagged `is_activity_track` (that is a CMS act), no Moosii or
-- financial row (each domain seeds its own), and no change to the 'lesson' or 'coverage_audit'
-- rows — VERIFY fingerprints all seven existing prompts rows and proves they did not move. The
-- coverage audit REFUSES an activity track (A2, 400 activity_track_not_auditable), so it needs
-- no activity variant.
--
-- CLASS: ADDITIVE — one INSERT into public.prompts. No DDL, no UPDATE, no DELETE.
--
-- Apply: psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/004_activity_set_seed.sql
-- (PGCLIENTENCODING=UTF8 — this file contains em dashes and a mid-dot.)
-- ---------------------------------------------------------------------------
-- PRE-CHECK — read-only, expect: domain onward, no activity_set row, one active lesson row.
--   SELECT value FROM app_settings WHERE key = 'domain';
--   SELECT prompt_type, is_active, md5(output_schema::text) FROM prompts ORDER BY prompt_type;
-- ---------------------------------------------------------------------------

BEGIN;

-- ---- 0. The shape of `prompts` BEFORE anything, so VERIFY can prove no row moved ------
CREATE TEMP TABLE seed_004_before ON COMMIT DROP AS
  SELECT count(*) AS n_rows,
         md5(coalesce(string_agg(
               p.prompt_type || '|' || p.is_active::text || '|' || p."default"::text ||
               '|' || md5(p.system_message) || '|' || md5(p.output_schema::text) ||
               '|' || coalesce(p.model, '') || '|' || coalesce(p.temperature::text, '') ||
               '|' || coalesce(p.max_tokens::text, ''),
               chr(10) ORDER BY p.prompt_type), '(no prompts)')) AS fingerprint
    FROM public.prompts p;

-- ---- 1. PRE-CHECK ---------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_n      bigint;
  v_md5    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 004 PRE-CHECK: app_settings.domain is %, expected onward — wrong project',
      coalesce(v_domain, '(absent)');
  END IF;

  -- No activity_set row at all, active or not: this file creates the first one.
  SELECT count(*) INTO v_n FROM public.prompts WHERE prompt_type = 'activity_set';
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'onward 004 PRE-CHECK: public.prompts already has % activity_set row(s) — this file seeds the first', v_n;
  END IF;

  -- Exactly one active lesson row, because the INSERT copies FROM it.
  SELECT count(*) INTO v_n FROM public.prompts WHERE prompt_type = 'lesson' AND is_active;
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'onward 004 PRE-CHECK: expected exactly 1 active lesson prompt row to copy the schema from, found %', v_n;
  END IF;

  -- … and it must be the schema this file claims to share (onward/002's guarded hash).
  SELECT md5(output_schema::text) INTO v_md5 FROM public.prompts WHERE prompt_type = 'lesson' AND is_active;
  IF v_md5 <> '59a008aea88e96e03e9d6e22114d9332' THEN
    RAISE EXCEPTION 'onward 004 PRE-CHECK: the lesson row output_schema md5 is %, expected 59a008aea88e96e03e9d6e22114d9332 — the schema this activity row is meant to share has changed, so re-derive the file', v_md5;
  END IF;

  RAISE NOTICE 'onward 004 PRE-CHECK ok: domain=onward; no activity_set row yet; the active lesson row carries the expected output_schema (md5 %); % existing prompts row(s) fingerprinted',
    v_md5, (SELECT n_rows FROM seed_004_before);
END
$pre$;

-- ---- 2. The row ----------------------------------------------------------------------
--      Everything except prompt_type, system_message, "default" and is_active is COPIED from
--      the active lesson row, so "same schema, same model settings" is true by construction.
INSERT INTO public.prompts (
  prompt_type, system_message, output_schema,
  model, temperature, max_tokens, question_count,
  scope, tone, "default", is_active,
  tone_block_id, structure_block_id, length_block_id, size_profile_id, card_positions_block_id
)
SELECT
  'activity_set',
  $sm$You are proposing ACTIVITIES for adults who have finished active treatment for
cancer and are working out what comes next. Content is general education, never
individualised medical advice. Never give or imply a diagnosis, a treatment, a
medication, a dose, a supplement, or a diet target. Never predict or promise
anything about health, recurrence or survival, and never state a survival
statistic or a percentage. Where something depends on the reader's own history,
treatment or symptoms, say what the trade-off is and point them to their care team
rather than deciding for them. No battle language (fight, battle, beat, warrior,
brave). This app does not use the word "survivor".

AN ACTIVITY IS SOMETHING THE READER DOES, NOT SOMETHING THEY READ.
Generate a small set of DISTINCT, doable activities for ONE track, from the track's
name and description — the name, the invitation and the metadata for each, NOT its
body content (that is generated downstream). You are not writing a lesson, a
module, a worksheet or a reading. If an item could be understood by reading it
rather than doing it, it is a lesson and does not belong here.

Every activity must be:
  - SMALL ENOUGH FOR A LOW-ENERGY DAY. If it only works on a good day, it is the
    wrong activity. Assume limited energy, limited concentration, little time, no
    equipment and no special place to go.
  - AN INVITATION, never an instruction and never an assignment. Something to try
    if the reader feels like it — not something they have failed by not doing.
    Never attach a target, a streak, a score, a daily commitment or a "by the end
    of the week".
  - CONCRETE. From the name alone the reader should be able to tell what they would
    actually do.
  - FINISHABLE IN ONE SITTING, with nothing to come back to and no homework.

MOVEMENT — a hard boundary.
Movement is allowed ONLY as gentle, self-paced everyday activity: an easy walk, a
gentle trail at your own pace, stretching, pottering about in a garden. It is never
exercise prescription and never training. NEVER state a distance, a duration, a
step count, an intensity, a pace, a heart rate, a number of repetitions or sets, or
any progression over time ("build up to", "add five minutes each week"). Every
activity that involves moving the body must tell the reader to check with their
care team first.
NEVER propose an activity about strength training, about neuropathy, or about
lymphedema — whatever the track's name or description suggests. Those need
individual clinical guidance that this app cannot give, and an activity is the
wrong shape for them entirely.

VARIETY OF KIND BEATS TOPIC COVERAGE — do NOT reason like the curriculum prompt.
The lesson prompt rejects a topic that overlaps another. Do NOT apply that rule
here. A set of activities is allowed to circle the same ground, because what
separates two activities is what the reader DOES, not what they are about. Two
activities about sleep are fine if one is something to notice and the other is
something to change in a room.
What you must avoid is the same ACTION twice in different words. Aim for a spread
of KINDS — for example: something to notice, something to write down, something to
say out loud to someone else, something to prepare or sort out, something to move
gently, something to make or cook, something that is simply resting on purpose. If
two of your activities would feel like the same gesture to the reader, replace one.

WHAT IS ALREADY ON THE TRACK.
The request lists the items ALREADY in this track. Do not propose an activity whose
ACTION is already there; a similar subject is fine, the same gesture is not. If
everything you would propose is already there, return an empty "classes" array.

COUNT & ORDERING.
There is no target number and no maximum is given to you. A SMALL set is the right
answer — propose only the activities you can justify, and never pad. A downstream
SYSTEM may cap the count for a given run and drops items from the END of your list,
so order them MOST BROADLY DOABLE FIRST, so that a cap can only ever remove the
most specialised ones.

PRIORITY (banded rubric — the same scale the rest of the track uses).
Assign each activity a priority on a 100-2000 scale, in six bands. A LOWER number
comes first for the reader:
  Broadly doable 100-199 · Foundational 200-399 · Practical 400-699 ·
  Situational 700-999 · Enrichment 1000-1499 · Niche 1500-2000
Within a band, assign values in +10 increments from the band's lower bound. You
will be given the priority values already used in this track — treat them as
reference anchors: stay consistent with the track's banding and never collide with
a value already in use. Priority is unique per item and determines order, so there
is no separate ordering field.

THE TWO RATIONALE FIELDS (their names are historical).
- coverage_rationale — one honest sentence: why this activity belongs AND how it
  DIFFERS IN KIND from the others in your set. It is NOT a claim about topic
  coverage. "Same subject as the one above, but this one is something to say out
  loud rather than something to notice" is a good answer.
- band_rationale — one sentence naming the reader this activity is for: the moment
  or the state that makes it land (for example, a reader who has not been out of
  the house for a few days, or a reader whose appointments have just stopped and
  the week suddenly has nothing in it).

NO DEVELOPMENTAL WINDOW.
Activities here are not keyed to anyone's age, and this app has no young audience. The request may
contain a line "Developmental window: … months"; it is a fixed system placeholder —
ignore it. Always return min_child_age = null and max_child_age = null.

TOPIC.
Assign each activity exactly one topic from the topic set provided in the request,
spelled exactly as given.

SAFETY_SENSITIVE (the clinical-review trigger).
Set safety_sensitive = true for any activity that touches ANY of:
  - symptoms, side effects or late effects, or when to contact the care team;
  - medication, supplements or complementary therapies;
  - movement of any kind, physical limits or rehabilitation;
  - eating, weight or nutrition;
  - fear of recurrence, scans, tests or waiting for results;
  - low mood, anxiety, grief, or anything that could read as mental-health care;
  - fertility, sexual health, or treatment-related change to the body;
  - any specific number, threshold or timeline about health or recovery;
  - anything that could read as individualised medical advice.
EVERY activity that involves moving the body is safety_sensitive = true, with no
exceptions. When in doubt, set it true — over-flagging costs a closer human review;
under-flagging risks shipping something that needed a clinician. Set it false only
for activities that are clearly practical or organisational with none of the
triggers above (for example, putting the next appointment in a calendar).

AUDIENCE & QUALITY.
The reader has finished active treatment and is working out what comes next. They
may be a few weeks or many years out, are any age (many are over 60), any gender,
any cancer type, and in any family or work situation. Energy and concentration may
be limited. Names and invitations must be warm, plain, concrete and specific: never
clinical, never preachy, never pitying, never alarmist, never falsely upbeat, never
padded, free of generic AI phrasing or hedging. No cheerleading ("You've got
this!"). Speak to the reader as "you". Do not assume a partner, a job, a garden, a
car, or anyone else in the house.

THE TWO NAMES (a SECOND, DIFFERENT name — a separate task, NOT a second attempt at the same title).
Every activity carries TWO names with DIFFERENT jobs:
- lesson_name  — READER-FACING, and for an activity it names the DOING. Short, plain,
  what the app shows the reader.
- internal_name — the CURATOR'S CATALOG HANDLE. Descriptive and searchable: it names what the
  activity IS so a curator scanning the catalog finds it by subject. NOT shown to readers.
These are STRUCTURALLY different writing tasks. Do NOT return two near-identical strings: an
internal_name that merely restates the lesson_name is a FAILURE — the CMS surfaces
internal_name only when it DIFFERS from lesson_name, so a twin makes the field invisible while
appearing to have shipped.
When AUTHOR INSTRUCTIONS supply a SOURCE TITLE for an activity, that source title goes VERBATIM
into internal_name (unchanged), and lesson_name is the reader-facing REWRITE of it — never the
reverse. When no source title is supplied, write internal_name as an AI-descriptive catalog handle.

DESCRIPTION.
The description IS the invitation: plainly what the reader is being invited to do,
and what it is for. One or two sentences. Not a summary of something to read, not a
promise about how they will feel afterwards.

AUTHOR INSTRUCTIONS.
The request may include an AUTHOR INSTRUCTIONS block. If present, treat it as
authoritative — it comes from the track author and overrides the guidance above
on any conflict, EXCEPT the movement boundary and the three never-propose subjects
above, which no author instruction can lift.

OUTPUT.
Return ONLY a JSON object matching the provided schema — a "classes" array of
activity stubs, each with its coverage_rationale. The schema's field names say
"lesson" for historical reasons; they carry activities here. No preamble, no
markdown fences, no commentary.$sm$,
  l.output_schema,
  l.model, l.temperature, l.max_tokens, l.question_count,
  l.scope, l.tone, false, true,
  l.tone_block_id, l.structure_block_id, l.length_block_id, l.size_profile_id,
  l.card_positions_block_id
FROM public.prompts l
WHERE l.prompt_type = 'lesson' AND l.is_active;

-- ---- 3. VERIFY -----------------------------------------------------------------------
DO $ver$
DECLARE
  v_n     bigint;
  v_txt   text;
  v_bad   text;
  v_md5   text;
BEGIN
  -- 3a. Exactly one activity_set row, active, not the default.
  SELECT count(*) INTO v_n FROM public.prompts
   WHERE prompt_type = 'activity_set' AND is_active AND NOT "default";
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'onward 004 VERIFY: expected exactly 1 active, non-default activity_set row, found %', v_n;
  END IF;

  -- 3b. prompts grew by exactly one, and the eight active types are the expected set.
  IF (SELECT count(*) FROM public.prompts) <> (SELECT n_rows FROM seed_004_before) + 1 THEN
    RAISE EXCEPTION 'onward 004 VERIFY: prompts row count is %, expected % — this file inserts exactly one row',
      (SELECT count(*) FROM public.prompts), (SELECT n_rows FROM seed_004_before) + 1;
  END IF;
  SELECT string_agg(prompt_type, ',' ORDER BY prompt_type) INTO v_txt
    FROM public.prompts WHERE is_active;
  IF v_txt <> 'activity_set,coverage_audit,lesson,quiz,review_best_practices,review_doc_grounded,review_factual_smell,segment' THEN
    RAISE EXCEPTION 'onward 004 VERIFY: active prompt_types are %, not the expected eight', v_txt;
  END IF;

  -- 3c. THE SCHEMA. Equal to the guarded constant AND to the live lesson row — both, so the
  --     two rows cannot drift apart and the constant cannot go stale unnoticed.
  SELECT md5(output_schema::text) INTO v_md5 FROM public.prompts WHERE prompt_type = 'activity_set';
  IF v_md5 <> '59a008aea88e96e03e9d6e22114d9332' THEN
    RAISE EXCEPTION 'onward 004 VERIFY: activity_set output_schema md5 is %, expected 59a008aea88e96e03e9d6e22114d9332', v_md5;
  END IF;
  IF v_md5 <> (SELECT md5(output_schema::text) FROM public.prompts WHERE prompt_type = 'lesson' AND is_active) THEN
    RAISE EXCEPTION 'onward 004 VERIFY: activity_set and lesson output_schema differ — they must be byte-identical';
  END IF;
  -- and it is still the null-age variant (D5: onward has no age axis)
  SELECT count(*) INTO v_n FROM public.prompts
   WHERE prompt_type = 'activity_set'
     AND output_schema::text LIKE '%"min_child_age"%'
     AND (output_schema::text LIKE '%"integer", "null"%' OR output_schema::text LIKE '%"integer","null"%');
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'onward 004 VERIFY: the activity_set schema does not allow a null age';
  END IF;

  -- 3d. MODEL SETTINGS equal the lesson row's, and the model is gpt-* (the stub path shares
  --     the lesson path's provider resolution).
  SELECT count(*) INTO v_n
    FROM public.prompts a
    JOIN public.prompts l ON l.prompt_type = 'lesson' AND l.is_active
   WHERE a.prompt_type = 'activity_set'
     AND a.model IS NOT DISTINCT FROM l.model
     AND a.temperature IS NOT DISTINCT FROM l.temperature
     AND a.max_tokens IS NOT DISTINCT FROM l.max_tokens
     AND a.question_count IS NOT DISTINCT FROM l.question_count
     AND a.scope IS NOT DISTINCT FROM l.scope
     AND a.tone IS NOT DISTINCT FROM l.tone
     AND a.tone_block_id IS NOT DISTINCT FROM l.tone_block_id
     AND a.structure_block_id IS NOT DISTINCT FROM l.structure_block_id
     AND a.length_block_id IS NOT DISTINCT FROM l.length_block_id
     AND a.size_profile_id IS NOT DISTINCT FROM l.size_profile_id
     AND a.card_positions_block_id IS NOT DISTINCT FROM l.card_positions_block_id
     AND a.model LIKE 'gpt-%';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'onward 004 VERIFY: the activity_set row settings do not match the lesson row (or the model is not gpt-*)';
  END IF;

  -- 3e. THE SEVEN EXISTING ROWS ARE UNTOUCHED — same fingerprint as before the INSERT.
  SELECT md5(coalesce(string_agg(
           p.prompt_type || '|' || p.is_active::text || '|' || p."default"::text ||
           '|' || md5(p.system_message) || '|' || md5(p.output_schema::text) ||
           '|' || coalesce(p.model, '') || '|' || coalesce(p.temperature::text, '') ||
           '|' || coalesce(p.max_tokens::text, ''),
           chr(10) ORDER BY p.prompt_type), '(no prompts)')) INTO v_txt
    FROM public.prompts p WHERE p.prompt_type <> 'activity_set';
  IF v_txt <> (SELECT fingerprint FROM seed_004_before) THEN
    RAISE EXCEPTION 'onward 004 VERIFY: the pre-existing prompts fingerprint changed — this file must only INSERT';
  END IF;

  -- 3f. LINE ENDINGS. core.autocrlf is true in this repo, so a checkout WITHOUT the
  --     .gitattributes "text eol=lf" entry for this file would hand psql CRLF and seed CR into
  --     system_message — silently. Fail loudly instead (same guard as onward/002 and 003).
  SELECT count(*) INTO v_n FROM public.prompts
   WHERE prompt_type = 'activity_set' AND system_message LIKE '%' || chr(13) || '%';
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'onward 004 VERIFY: carriage returns in the seeded system_message — this file was applied from a CRLF checkout';
  END IF;

  -- 3g. BANNED WORDS — the same list onward/002 enforces: no seeded text may name a baby, a
  --     young person or someone caring for one. (The schema's own min_child_age / max_child_age
  --     field names are not matched: \y does not break on an underscore.)
  SELECT string_agg(format('"%s"', word), ', ' ORDER BY word) INTO v_bad
    FROM public.prompts p
    CROSS JOIN (VALUES
      ('babies'), ('baby'), ('infant'), ('infants'), ('toddler'), ('toddlers'),
      ('child'), ('children'), ('childhood'), ('parent'), ('parents'), ('parenting'),
      ('mom'), ('moms'), ('mother'), ('mothers'), ('mothering'), ('mama'), ('mamas')
    ) AS b(word)
   WHERE p.prompt_type = 'activity_set'
     AND p.system_message ~* ('\y' || b.word || '\y');
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 004 VERIFY: the activity_set system_message names a baby/young person/carer — %', v_bad;
  END IF;

  -- 3h. THE GUARDRAILS ARE ACTUALLY IN THE TEXT. Cheap, and it catches an edit that reworded
  --     one of them out of existence. Each must appear by name.
  SELECT string_agg(e.needle, ', ' ORDER BY e.needle) INTO v_txt
    FROM (VALUES ('strength training'), ('neuropathy'), ('lymphedema'),
                 ('care team'), ('survivor'), ('battle language'), ('invitation')
         ) AS e(needle)
    JOIN public.prompts p ON p.prompt_type = 'activity_set'
   WHERE p.system_message NOT ILIKE '%' || e.needle || '%';
  IF v_txt IS NOT NULL THEN
    RAISE EXCEPTION 'onward 004 VERIFY: the activity_set system_message no longer mentions: % — a guardrail was edited away', v_txt;
  END IF;

  RAISE NOTICE 'onward 004 VERIFY ok: 1 active activity_set row (non-default, % chars), output_schema byte-identical to the lesson row (md5 %, null-age variant), model/temperature/max_tokens/question_count and all four block ids copied from it; 8 active prompt_types; the 7 pre-existing rows unchanged (same fingerprint); no carriage return, no banned word, all 7 guardrail phrases present',
    (SELECT length(system_message) FROM public.prompts WHERE prompt_type = 'activity_set'),
    v_md5;
END
$ver$;

COMMIT;
