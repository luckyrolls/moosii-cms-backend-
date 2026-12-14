-- ============================================================================
-- MIGRATION 151: screening questionnaires - item order, risk bands, red-flag floors
--
--   CLASS: *** REVIEW REQUIRED *** -- it replaces create_questionnaire_atom, a live function both
--   questionnaire generators call, and it installs an extension (btree_gist).
--   *** DRAFT (pending apply) on all three projects. ***
--
-- *** ALL THREE PROJECTS. SCHEMA ONLY, ZERO ROWS ANYWHERE. *** financial and onward get these
-- columns, tables and the function and NO rows, now or from 152 (the seed is Moosii only).
-- ============================================================================
-- WHY. Human-authored screening questionnaires (the first document: 5 areas x 4 age windows,
-- 6 questions each) need three things the atom cannot hold:
--   1. ORDER. Every row of one atom shares one transaction, so now() gives every question the
--      same created_at -- which is what the app and the CMS sort by. Hidden until now because
--      every existing questionnaire has exactly one question.
--   2. RISK BANDS. A total score maps to low / moderate / high.
--   3. RED-FLAG FLOORS. An answer to a red-flag question raises the result to at least a level,
--      whatever the total says.
-- Risk is CONFIGURATION ONLY here: nothing reads it, routes on it, or records a parent's result.
--
-- READING RULE FOR CONSUMERS (docs/api-contract.md, section 17):
--   ORDER BY sequence NULLS LAST, created_at.
-- Existing rows are NOT updated and keep sequence NULL.
--
-- WHY THE RISK LIVES IN ITS OWN TABLES. questionnaire_answers is readable by any signed-in user
-- (policy qna_sel), so a risk column there would be readable by parents through the API. Both new
-- tables are PRIVATE: RLS on, NO policy (102's internal-table pattern), and Supabase's default
-- client grants revoked as well (144's). Who can read or write them: service_role (the backend,
-- BYPASSRLS) and the owner, postgres. Nobody else -- not anon, not a parent, and not a CMS admin's
-- direct client either; a CMS screen would need a backend route or its own reviewed admin policy.
--
-- OVERLAP. Two bands of one questionnaire may not overlap: an EXCLUDE constraint on
-- (questionnaire_id =, int4range(score_min, score_max, '[]') &&), so touching bounds such as
-- 0-20 / 20-40 are refused too. It needs btree_gist for the uuid half, which is available and
-- trusted on all three projects (checked read-only 2026-12-14: 1.7, installed on none). It goes in
-- the `extensions` schema, so `public` and the generated types gain nothing from it.
-- A future project built from a `--schema=public` dump must install btree_gist BEFORE the restore:
-- such a dump does not carry extensions.
--
-- THE FUNCTION. Additive payload keys; nothing is removed or re-read:
--   questions[].item_code, questions[].sequence,
--   questions[].answers[].sequence, questions[].answers[].risk_floor,
--   risk_bands[] (top level: { score_min, score_max, risk_level }).
-- An absent sequence stores the 1-based array position, so both generators start writing order
-- without a code change. The RETURNED jsonb is unchanged. Exact-md5 guard on 133's body; the
-- VERIFY runs the same two payloads through the OLD body and the NEW one and compares every row.
--
-- UNDO: restore 133's function body verbatim (it must hash back to
-- 1d09a15223a1dceaa3a0d476a064539d), DROP TABLE questionnaire_answer_risk_floors and
-- questionnaire_risk_bands, then DROP the three columns. If 152 is applied, delete its 20
-- questionnaires first.
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain text;
  v_md5    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii', 'financial', 'onward') THEN
    RAISE EXCEPTION '151 PRE-CHECK: app_settings.domain is %, expected moosii, financial or onward',
      coalesce(v_domain, '(absent)');
  END IF;

  IF to_regclass('public.questionnaire_risk_bands') IS NOT NULL
     OR to_regclass('public.questionnaire_answer_risk_floors') IS NOT NULL
     OR EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_schema = 'public'
                   AND ((table_name = 'questionnaire_questions' AND column_name IN ('sequence', 'item_code'))
                     OR (table_name = 'questionnaire_answers'   AND column_name = 'sequence'))) THEN
    RAISE EXCEPTION '151 PRE-CHECK: some of this migration already exists - applied before?';
  END IF;

  SELECT md5(replace(prosrc, chr(13), '')) INTO v_md5
    FROM pg_proc WHERE oid = to_regprocedure('public.create_questionnaire_atom(jsonb)');
  IF v_md5 IS DISTINCT FROM '1d09a15223a1dceaa3a0d476a064539d' THEN
    RAISE EXCEPTION '151 PRE-CHECK: live create_questionnaire_atom body is md5 %, expected 133''s 1d09a15223a1dceaa3a0d476a064539d. Refusing to replace a body this migration has not seen.',
      coalesce(v_md5, '(function missing)');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'btree_gist') THEN
    RAISE EXCEPTION '151 PRE-CHECK: btree_gist is not available on this server';
  END IF;
  IF to_regnamespace('extensions') IS NULL THEN
    RAISE EXCEPTION '151 PRE-CHECK: the extensions schema is missing';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.tracks WHERE archived_at IS NULL AND test_group <> 'legacy') THEN
    RAISE EXCEPTION '151 PRE-CHECK: no usable track on this project, so the atom cannot be exercised here';
  END IF;

  IF v_domain = 'moosii' THEN
    RAISE NOTICE '151 PRE-CHECK ok on domain moosii (133 body confirmed): schema only, zero rows; the rows come from 152';
  ELSE
    RAISE NOTICE '151 PRE-CHECK ok on domain % (133 body confirmed): this project gets the SCHEMA and ZERO ROWS; 152 writes nothing here either', v_domain;
  END IF;
END $$;

-- ---------------------------------------------------------------------------- PROBE HELPER
-- Writes one SCORED atom (the shape generateScoredQuestionnaire sends) and one CHECK-IN atom (the
-- shape buildCheckinAtomPayload sends), reads back every row, and rolls both back. Run once on
-- 133's body and once on the new one; the two results must be equal. pg_temp, and dropped below.
CREATE FUNCTION pg_temp.atom_probe() RETURNS jsonb LANGUAGE plpgsql AS $probe$
DECLARE
  v_track   uuid;
  v_payload jsonb;
  v_ret     jsonb;
  v_qid     uuid;
  v_out     jsonb := '[]'::jsonb;
BEGIN
  SELECT id INTO v_track FROM public.tracks
   WHERE archived_at IS NULL AND test_group <> 'legacy' ORDER BY id LIMIT 1;

  BEGIN
    FOREACH v_payload IN ARRAY ARRAY[
      jsonb_build_object(
        'questionnaire', jsonb_build_object(
          'questionnaire_name', '151 probe scored', 'description', 'intro', 'track_id', v_track,
          'priority', 500, 'topic_id', NULL, 'kind', 'diagnostic', 'is_published', false, 'age', 3,
          'onboarding_text', 'intro', 'onboarding_image', 'img', 'with_quiz', false, 'milestone_id', NULL),
        'questions', '[
          {"question_text":"a?","type":"Single Selection","answer_status":"pending",
           "answers":[{"answer_text":"no","score":0},{"answer_text":"yes","score":2}]},
          {"question_text":"b?","type":"Single Selection","answer_status":"pending",
           "answers":[{"answer_text":"no","score":0},{"answer_text":"some","score":1},{"answer_text":"yes","score":3}]}]'::jsonb,
        'response', jsonb_build_object('track_id', v_track, 'tag_id', NULL, 'add', true,
                                       'score_min_range', 2, 'score_max_range', 5)),
      jsonb_build_object(
        'questionnaire', jsonb_build_object(
          'questionnaire_name', '151 probe checkin', 'description', 'intro', 'track_id', v_track,
          'priority', 500, 'topic_id', NULL, 'kind', 'checkin', 'is_published', false, 'age', 3,
          'onboarding_text', 'intro', 'onboarding_image', 'img', 'with_quiz', false, 'points', 9,
          'milestone_id', NULL),
        'questions', jsonb_build_array(jsonb_build_object(
          'question_text', 'c?', 'type', '', 'answer_status', 'pending',
          'answers', jsonb_build_array(
            jsonb_build_object('answer_text', 'yes', 'score', 0, 'actions', jsonb_build_array(
              jsonb_build_object('action_type', 'add_track', 'track_id', v_track, 'tag_id', NULL, 'milestone_id', NULL))),
            jsonb_build_object('answer_text', 'not sure', 'score', 0, 'actions', '[]'::jsonb)))))]
    LOOP
      v_ret := public.create_questionnaire_atom(v_payload);
      v_qid := (v_ret ->> 'questionnaire_id')::uuid;
      v_out := v_out || jsonb_build_array(jsonb_build_object(
        'returned', (v_ret - 'questionnaire_id' - 'response_rule_id')
                    || jsonb_build_object('has_rule', v_ret ->> 'response_rule_id' IS NOT NULL),
        'questionnaire', (SELECT to_jsonb(q) - 'id' - 'created_at' - 'updated_at'
                            FROM public.questionnaire q WHERE q.id = v_qid),
        'questions', (SELECT jsonb_agg(to_jsonb(qq) - 'question_id' - 'questionnaire_id' - 'created_at' - 'updated_at'
                                       ORDER BY qq.question_text)
                        FROM public.questionnaire_questions qq WHERE qq.questionnaire_id = v_qid),
        'answers', (SELECT jsonb_agg((to_jsonb(a) - 'id' - 'question_id' - 'created_at' - 'updated_at')
                                     || jsonb_build_object('of', qq.question_text)
                                     ORDER BY qq.question_text, a.answer_text)
                      FROM public.questionnaire_answers a
                      JOIN public.questionnaire_questions qq ON qq.question_id = a.question_id
                     WHERE qq.questionnaire_id = v_qid),
        'actions', (SELECT jsonb_agg((to_jsonb(x) - 'id' - 'answer_id' - 'created_at' - 'updated_at')
                                     || jsonb_build_object('of', a.answer_text))
                      FROM public.questionnaire_answer_actions x
                      JOIN public.questionnaire_answers a ON a.id = x.answer_id
                      JOIN public.questionnaire_questions qq ON qq.question_id = a.question_id
                     WHERE qq.questionnaire_id = v_qid),
        'rules', (SELECT jsonb_agg(to_jsonb(r) - 'id' - 'questionnaire_id' - 'created_at' - 'updated_at')
                    FROM public.questionnaire_response r WHERE r.questionnaire_id = v_qid)));
    END LOOP;
    RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
  EXCEPTION WHEN OTHERS THEN          -- the rows roll back; v_out, a variable, survives
    IF SQLERRM <> 'ROLLBACK_THE_PROBE' THEN RAISE; END IF;
  END;
  RETURN v_out;
END $probe$;

-- What 133's body writes, and the row counts, kept for the VERIFY (transaction-local settings).
DO $$
BEGIN
  PERFORM set_config('m151.before', pg_temp.atom_probe()::text, true);
  PERFORM set_config('m151.counts', concat_ws('/',
    (SELECT count(*) FROM public.questionnaire), (SELECT count(*) FROM public.questionnaire_questions),
    (SELECT count(*) FROM public.questionnaire_answers), (SELECT count(*) FROM public.questionnaire_response),
    (SELECT count(*) FROM public.questionnaire_answer_actions)), true);
END $$;

-- ============================================================================ 1+2. COLUMNS
ALTER TABLE public.questionnaire_questions
  ADD COLUMN sequence  integer,
  ADD COLUMN item_code text;
CREATE UNIQUE INDEX questionnaire_questions_item_code_key
  ON public.questionnaire_questions (item_code) WHERE item_code IS NOT NULL;
ALTER TABLE public.questionnaire_answers ADD COLUMN sequence integer;

COMMENT ON COLUMN public.questionnaire_questions.sequence IS
  '151: 1-based display order. NULL on rows older than 151. Read as ORDER BY sequence NULLS LAST, created_at.';
COMMENT ON COLUMN public.questionnaire_questions.item_code IS
  '151: stable code from the authored source document; unique where present.';
COMMENT ON COLUMN public.questionnaire_answers.sequence IS
  '151: 1-based display order within the question. NULL on rows older than 151. Same reading rule.';

-- ============================================================================ 3. RISK BANDS
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;

CREATE TABLE public.questionnaire_risk_bands (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  questionnaire_id uuid NOT NULL REFERENCES public.questionnaire(id) ON DELETE CASCADE,
  score_min        integer NOT NULL,
  score_max        integer NOT NULL,
  risk_level       text NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT questionnaire_risk_bands_range_valid CHECK (score_min <= score_max),
  CONSTRAINT questionnaire_risk_bands_level_valid CHECK (risk_level IN ('low', 'moderate', 'high')),
  CONSTRAINT questionnaire_risk_bands_no_overlap
    EXCLUDE USING gist (questionnaire_id WITH =, int4range(score_min, score_max, '[]') WITH &&)
);

-- ============================================================================ 4. RED-FLAG FLOORS
CREATE TABLE public.questionnaire_answer_risk_floors (
  answer_id  uuid PRIMARY KEY REFERENCES public.questionnaire_answers(id) ON DELETE CASCADE,
  risk_floor text NOT NULL,
  CONSTRAINT questionnaire_answer_risk_floors_valid CHECK (risk_floor IN ('moderate', 'high'))
);

-- ============================================================================ 5. PRIVATE
ALTER TABLE public.questionnaire_risk_bands         ENABLE ROW LEVEL SECURITY;   -- no policy: default deny
ALTER TABLE public.questionnaire_answer_risk_floors ENABLE ROW LEVEL SECURITY;   -- no policy: default deny
REVOKE ALL ON TABLE public.questionnaire_risk_bands         FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.questionnaire_answer_risk_floors FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.questionnaire_risk_bands         TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.questionnaire_answer_risk_floors TO service_role;

COMMENT ON TABLE public.questionnaire_risk_bands IS
  '151: total score -> risk level, per questionnaire. PRIVATE (backend only). Configuration: nothing reads it yet.';
COMMENT ON TABLE public.questionnaire_answer_risk_floors IS
  '151: choosing this answer makes the result at least risk_floor, whatever the total. PRIVATE (backend only).';

-- ============================================================================ 6. THE FUNCTION
CREATE OR REPLACE FUNCTION public.create_questionnaire_atom(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_q            jsonb := p_payload -> 'questionnaire';
  v_questions    jsonb := coalesce(p_payload -> 'questions', '[]'::jsonb);
  v_response     jsonb := p_payload -> 'response';
  v_qid          uuid;
  v_rule_id      uuid;
  v_question     jsonb;
  v_answer       jsonb;
  v_action       jsonb;
  v_bands        jsonb := coalesce(p_payload -> 'risk_bands', '[]'::jsonb);
  v_band         jsonb;
  v_question_id  uuid;
  v_answer_id    uuid;
  v_questions_n  int := 0;
  v_answers_n    int := 0;
  v_actions_n    int := 0;
  v_this_answers int;
BEGIN
  IF v_q IS NULL OR jsonb_typeof(v_q) <> 'object' THEN
    RAISE EXCEPTION 'create_questionnaire_atom: payload.questionnaire is required'
      USING ERRCODE = 'invalid_parameter_value', HINT = 'bad_atom';
  END IF;
  IF jsonb_typeof(v_questions) <> 'array' OR jsonb_array_length(v_questions) = 0 THEN
    RAISE EXCEPTION 'create_questionnaire_atom: payload.questions must be a non-empty array'
      USING ERRCODE = 'invalid_parameter_value', HINT = 'bad_atom';
  END IF;

  IF jsonb_typeof(v_bands) <> 'array' THEN
    RAISE EXCEPTION 'create_questionnaire_atom: payload.risk_bands must be an array'
      USING ERRCODE = 'invalid_parameter_value', HINT = 'bad_atom';
  END IF;

  -- 1. the root, as a draft. Every column named and cast explicitly.
  --    `points`: coalesce to the column default 7, asserted in the PRE-CHECK — a named column
  --    passing NULL does not get its default, and NULL points means something else entirely
  --    to the payout trigger (111).
  INSERT INTO public.questionnaire (
    questionnaire_name, description, track_id, priority, topic_id, kind,
    is_published, age, onboarding_text, onboarding_image, with_quiz, milestone_id, points
  ) VALUES (
    v_q ->> 'questionnaire_name',
    v_q ->> 'description',
    (v_q ->> 'track_id')::uuid,
    (v_q ->> 'priority')::int,
    (v_q ->> 'topic_id')::uuid,
    coalesce(v_q ->> 'kind', 'diagnostic'),
    coalesce((v_q ->> 'is_published')::boolean, false),
    (v_q ->> 'age')::int,
    v_q ->> 'onboarding_text',
    v_q ->> 'onboarding_image',
    coalesce((v_q ->> 'with_quiz')::boolean, false),
    (v_q ->> 'milestone_id')::uuid,
    coalesce((v_q ->> 'points')::smallint, 7::smallint)
  )
  RETURNING id INTO v_qid;

  -- 2. questions, each with its answers, and each answer with its actions. Order is the
  --    array's order.
  FOR v_question IN SELECT jsonb_array_elements(v_questions) LOOP
    INSERT INTO public.questionnaire_questions (
      questionnaire_id, question_text, type, answer_status, item_code, sequence
    ) VALUES (
      v_qid,
      v_question ->> 'question_text',
      coalesce(v_question ->> 'type', 'Single Selection'),
      coalesce(v_question ->> 'answer_status', 'pending'),
      v_question ->> 'item_code',
      coalesce((v_question ->> 'sequence')::int, v_questions_n + 1)   -- absent: 1-based array position
    )
    RETURNING question_id INTO v_question_id;

    v_this_answers := 0;
    FOR v_answer IN SELECT jsonb_array_elements(coalesce(v_question -> 'answers', '[]'::jsonb)) LOOP
      INSERT INTO public.questionnaire_answers (question_id, answer_text, score, response, sequence)
      VALUES (v_question_id, v_answer ->> 'answer_text', (v_answer ->> 'score')::int, NULL,
              coalesce((v_answer ->> 'sequence')::int, v_this_answers + 1))   -- absent: 1-based array position
      RETURNING id INTO v_answer_id;
      v_this_answers := v_this_answers + 1;

      -- 2a. RED-FLAG FLOOR (151). 0..1. The table's CHECK decides which values are legal.
      IF v_answer ->> 'risk_floor' IS NOT NULL THEN
        INSERT INTO public.questionnaire_answer_risk_floors (answer_id, risk_floor)
        VALUES (v_answer_id, v_answer ->> 'risk_floor');
      END IF;

      -- 2b. PER-ANSWER ACTIONS (check-ins). 0..N. The target columns are set from the payload
      --     exactly as given and the table's qaa_payload_matches_type CHECK decides whether
      --     the combination is legal — this function does not second-guess it, so there is one
      --     definition of a valid action, not two.
      --
      --     NOTE: 128's group guard on this table is statement-level AFTER INSERT, so it
      --     re-scans every questionnaire link once per action inserted here. At our scale
      --     (a handful of actions, a few hundred links) that is free, and the alternative —
      --     one multi-row INSERT — would lose the per-action error message.
      FOR v_action IN SELECT jsonb_array_elements(coalesce(v_answer -> 'actions', '[]'::jsonb)) LOOP
        INSERT INTO public.questionnaire_answer_actions (
          answer_id, action_type, track_id, tag_id, milestone_id
        ) VALUES (
          v_answer_id,
          v_action ->> 'action_type',
          (v_action ->> 'track_id')::uuid,
          (v_action ->> 'tag_id')::uuid,
          (v_action ->> 'milestone_id')::uuid
        );
        v_actions_n := v_actions_n + 1;
      END LOOP;
    END LOOP;

    IF v_this_answers = 0 THEN
      RAISE EXCEPTION 'create_questionnaire_atom: question %L has no answers', v_question ->> 'question_text'
        USING ERRCODE = 'invalid_parameter_value', HINT = 'bad_atom';
    END IF;

    v_questions_n := v_questions_n + 1;
    v_answers_n   := v_answers_n + v_this_answers;
  END LOOP;

  -- 2c. RISK BANDS (151). 0..N. The table's exclusion constraint refuses an overlap.
  FOR v_band IN SELECT jsonb_array_elements(v_bands) LOOP
    INSERT INTO public.questionnaire_risk_bands (questionnaire_id, score_min, score_max, risk_level)
    VALUES (v_qid, (v_band ->> 'score_min')::int, (v_band ->> 'score_max')::int, v_band ->> 'risk_level');
  END LOOP;

  -- 3. the routing rule, LAST, because that is where 128's guard fires for a SCORED
  --    questionnaire. Inside this transaction its refusal takes the whole atom with it.
  --    Optional: a CHECK-IN has no rule at all — its routing is the actions above.
  IF v_response IS NOT NULL AND jsonb_typeof(v_response) = 'object' THEN
    INSERT INTO public.questionnaire_response (
      questionnaire_id, track_id, tag_id, add, score_min_range, score_max_range
    ) VALUES (
      v_qid,
      (v_response ->> 'track_id')::uuid,
      (v_response ->> 'tag_id')::uuid,
      coalesce((v_response ->> 'add')::boolean, true),
      (v_response ->> 'score_min_range')::int,
      (v_response ->> 'score_max_range')::int
    )
    RETURNING id INTO v_rule_id;
  END IF;

  RETURN jsonb_build_object(
    'questionnaire_id',  v_qid,
    'response_rule_id',  v_rule_id,
    'questions_written', v_questions_n,
    'answers_written',   v_answers_n,
    'actions_written',   v_actions_n
  );
END $$;

COMMENT ON FUNCTION public.create_questionnaire_atom(jsonb) IS
  'Migrations 132 + 133 + 151: writes a questionnaire + questions + answers + per-answer actions + '
  'red-flag floors + risk bands + its optional routing rule in ONE transaction, so a refusal (128''s '
  'same-group guard, any FK, CHECK or band overlap) leaves NOTHING behind. Scored questionnaires send '
  'a `response` and no actions; check-ins send actions and no `response`; screening questionnaires '
  'send `risk_bands` and neither. Validation of a model''s output stays in TypeScript.';

-- 094: CREATE OR REPLACE keeps the existing grants; assert rather than assume.
REVOKE ALL ON FUNCTION public.create_questionnaire_atom(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_questionnaire_atom(jsonb) TO service_role;

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_before jsonb := current_setting('m151.before')::jsonb;
  v_raw    jsonb;
  v_after  jsonb;
  v_track  uuid;
  v_base   jsonb;
  v_ret    jsonb;
  v_qid    uuid;
  v_state  text;
  v_con    text;
  v_role   text;
  v_table  text;
  v_n      int;
BEGIN
  -- A. posture: the function (094) and both tables (102 + 144).
  IF EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = 'public.create_questionnaire_atom(jsonb)'::regprocedure
     AND (NOT p.prosecdef OR p.proconfig IS NULL
          OR NOT ('search_path=public, pg_temp' = ANY(p.proconfig))
          OR has_function_privilege('anon', p.oid, 'EXECUTE')
          OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
          OR NOT has_function_privilege('service_role', p.oid, 'EXECUTE'))) THEN
    RAISE EXCEPTION '151 VERIFY: the function is not SECURITY DEFINER + pinned search_path + service_role-only (094)';
  END IF;
  FOREACH v_table IN ARRAY ARRAY['questionnaire_risk_bands', 'questionnaire_answer_risk_floors'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || v_table)::regclass)
       OR EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = v_table) THEN
      RAISE EXCEPTION '151 VERIFY: % must have RLS on and no policy', v_table;
    END IF;
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      -- A comma list means ANY of them is held.
      IF has_table_privilege(v_role, 'public.' || v_table, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE') THEN
        RAISE EXCEPTION '151 VERIFY: % still holds a privilege on %', v_role, v_table;
      END IF;
      -- Behaviour, not just catalog: an actual read as the client role.
      v_state := 'READ';
      BEGIN
        EXECUTE format('SET LOCAL ROLE %I', v_role);
        EXECUTE format('SELECT count(*) FROM public.%I', v_table);
      EXCEPTION WHEN insufficient_privilege THEN v_state := 'refused';   -- the role reverts with the subtransaction
      END;
      IF v_state <> 'refused' THEN
        RAISE EXCEPTION '151 VERIFY: % could read %', v_role, v_table;
      END IF;
    END LOOP;
    IF NOT (has_table_privilege('service_role', 'public.' || v_table, 'SELECT')
        AND has_table_privilege('service_role', 'public.' || v_table, 'INSERT')) THEN
      RAISE EXCEPTION '151 VERIFY: service_role cannot use %', v_table;
    END IF;
  END LOOP;
  RAISE NOTICE '151 VERIFY: anon and authenticated were refused on both private tables';

  -- B. existing rows untouched.
  IF EXISTS (SELECT 1 FROM public.questionnaire_questions WHERE sequence IS NOT NULL OR item_code IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.questionnaire_answers WHERE sequence IS NOT NULL) THEN
    RAISE EXCEPTION '151 VERIFY: an existing row gained a sequence or an item_code';
  END IF;

  -- C. PARITY: the same scored and check-in payloads, through 133's body (before) and this one.
  v_raw := pg_temp.atom_probe();
  SELECT jsonb_agg(x || jsonb_build_object(
           'questions', (SELECT jsonb_agg(q - 'sequence' - 'item_code' ORDER BY i)
                           FROM jsonb_array_elements(x -> 'questions') WITH ORDINALITY t(q, i)),
           'answers',   (SELECT jsonb_agg(a - 'sequence' ORDER BY i)
                           FROM jsonb_array_elements(x -> 'answers') WITH ORDINALITY t(a, i))) ORDER BY n)
    INTO v_after FROM jsonb_array_elements(v_raw) WITH ORDINALITY e(x, n);
  IF jsonb_array_length(v_before) <> 2 OR v_after IS DISTINCT FROM v_before THEN
    RAISE EXCEPTION '151 VERIFY: an existing payload no longer writes what 133 wrote. Before: % After: %', v_before, v_after;
  END IF;
  -- ...and the new columns hold the array position (the probe reads its rows back alphabetically).
  IF (SELECT string_agg(q ->> 'sequence', ',' ORDER BY i)
        FROM jsonb_array_elements(v_raw #> '{0,questions}') WITH ORDINALITY t(q, i)) IS DISTINCT FROM '1,2'
     OR (SELECT string_agg(a ->> 'sequence', ',' ORDER BY i)
        FROM jsonb_array_elements(v_raw #> '{0,answers}') WITH ORDINALITY t(a, i)) IS DISTINCT FROM '1,2,1,2,3'
     OR (SELECT string_agg(a ->> 'sequence', ',' ORDER BY i)
        FROM jsonb_array_elements(v_raw #> '{1,answers}') WITH ORDINALITY t(a, i)) IS DISTINCT FROM '2,1' THEN
    RAISE EXCEPTION '151 VERIFY: an absent sequence did not store the array position: %', v_raw;
  END IF;
  RAISE NOTICE '151 VERIFY: scored and check-in payloads write exactly what 133 wrote, plus their array positions';

  -- D. A SCREENING payload writes its codes, explicit order, floors and bands.
  SELECT id INTO v_track FROM public.tracks
   WHERE archived_at IS NULL AND test_group <> 'legacy' ORDER BY id LIMIT 1;
  v_base := jsonb_build_object(
    'questionnaire', jsonb_build_object('questionnaire_name', '151 probe screening', 'track_id', v_track,
      'priority', 1, 'age', 0, 'onboarding_text', 'x', 'onboarding_image', 'x', 'points', 7),
    'questions', '[{"question_text":"s?","item_code":"__151_PROBE__","sequence":5,"answers":[
        {"answer_text":"Yes","score":10,"sequence":7},
        {"answer_text":"Sometimes","score":5,"sequence":8,"risk_floor":"moderate"},
        {"answer_text":"Not yet","score":0,"sequence":9,"risk_floor":"high"}]}]'::jsonb);
  BEGIN
    v_ret := public.create_questionnaire_atom(v_base || '{"risk_bands":[
      {"score_min":0,"score_max":3,"risk_level":"high"},
      {"score_min":4,"score_max":7,"risk_level":"moderate"},
      {"score_min":8,"score_max":10,"risk_level":"low"}]}'::jsonb);
    v_qid := (v_ret ->> 'questionnaire_id')::uuid;
    IF (SELECT string_agg(concat_ws(':', score_min, score_max, risk_level), ' ' ORDER BY score_min)
          FROM public.questionnaire_risk_bands WHERE questionnaire_id = v_qid)
       IS DISTINCT FROM '0:3:high 4:7:moderate 8:10:low' THEN
      RAISE EXCEPTION '151 VERIFY: the bands were not written as sent';
    END IF;
    IF (SELECT string_agg(concat_ws(':', qq.item_code, qq.sequence, a.sequence, a.answer_text,
                                    coalesce(f.risk_floor, '-')), ' ' ORDER BY a.sequence)
          FROM public.questionnaire_questions qq
          JOIN public.questionnaire_answers a ON a.question_id = qq.question_id
          LEFT JOIN public.questionnaire_answer_risk_floors f ON f.answer_id = a.id
         WHERE qq.questionnaire_id = v_qid)
       IS DISTINCT FROM '__151_PROBE__:5:7:Yes:- __151_PROBE__:5:8:Sometimes:moderate __151_PROBE__:5:9:Not yet:high' THEN
      RAISE EXCEPTION '151 VERIFY: codes, order or floors were not written as sent';
    END IF;
    -- Deleting the questionnaire takes both new tables' rows with it.
    DELETE FROM public.questionnaire WHERE id = v_qid;
    SELECT (SELECT count(*) FROM public.questionnaire_risk_bands)
         + (SELECT count(*) FROM public.questionnaire_answer_risk_floors) INTO v_n;
    IF v_n <> 0 THEN
      RAISE EXCEPTION '151 VERIFY: a questionnaire delete left % risk rows behind', v_n;
    END IF;
    RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'ROLLBACK_THE_PROBE' THEN RAISE; END IF;
  END;
  RAISE NOTICE '151 VERIFY: a screening payload wrote 3 bands and 2 floors, and they cascade on delete';

  -- E. An OVERLAPPING band is refused by the constraint itself, and takes the atom with it.
  v_state := 'ACCEPTED';
  BEGIN
    PERFORM public.create_questionnaire_atom(v_base || '{"risk_bands":[
      {"score_min":0,"score_max":5,"risk_level":"high"},
      {"score_min":5,"score_max":10,"risk_level":"low"}]}'::jsonb);
  EXCEPTION WHEN exclusion_violation THEN
    GET STACKED DIAGNOSTICS v_con = CONSTRAINT_NAME;
    v_state := 'refused';
  END;
  IF v_state <> 'refused' OR v_con IS DISTINCT FROM 'questionnaire_risk_bands_no_overlap' THEN
    RAISE EXCEPTION '151 VERIFY: an overlapping band was not refused by questionnaire_risk_bands_no_overlap';
  END IF;
  RAISE NOTICE '151 VERIFY: an overlapping band was refused (%)', v_con;

  -- F. nothing left behind.
  IF current_setting('m151.counts') IS DISTINCT FROM concat_ws('/',
       (SELECT count(*) FROM public.questionnaire), (SELECT count(*) FROM public.questionnaire_questions),
       (SELECT count(*) FROM public.questionnaire_answers), (SELECT count(*) FROM public.questionnaire_response),
       (SELECT count(*) FROM public.questionnaire_answer_actions))
     OR EXISTS (SELECT 1 FROM public.questionnaire_risk_bands)
     OR EXISTS (SELECT 1 FROM public.questionnaire_answer_risk_floors) THEN
    RAISE EXCEPTION '151 VERIFY: a probe left rows behind';
  END IF;

  RAISE NOTICE '151 VERIFY ok on domain %: schema in place, zero rows written',
    (SELECT value FROM public.app_settings WHERE key = 'domain');
END $$;

DROP FUNCTION pg_temp.atom_probe();

COMMIT;
