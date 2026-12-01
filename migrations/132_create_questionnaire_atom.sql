-- ============================================================================
-- MIGRATION 132: `create_questionnaire_atom` — a questionnaire, its questions, their answers
--                and its routing rule, written in ONE transaction.
--
-- *** BOTH PROJECTS. Schema only, no rows. ***
-- ============================================================================
-- WHY. `generate_questionnaire` wrote the atom with FOUR PostgREST calls: the questionnaire
-- root, then one insert per question, then its answers, then the `questionnaire_response` rule.
-- PostgREST runs ONE TRANSACTION PER REQUEST, so those were four transactions and a failure at
-- any point left the earlier rows behind.
--
-- It is not hypothetical. Job `97a1bf97-dce8-405b-860a-6a0b07f820d5` (Moosii, 2026-11-30
-- 18:46Z) called gpt-4o, wrote questionnaire `c5e4d6ac-7be6-439f-870b-956932d55daf`
-- ("Adoption Readiness") with 1 question and 4 answers, and was THEN refused on the rule
-- insert by 128's same-group guard: *"questionnaire 'Adoption Readiness' (mem) -> track
-- 'Adoption' (live)"*. The job is `failed`, the CMS shows nothing, and the rows are still there.
--
-- The same reasoning as `set_lesson_published` (068): supabase-js has no cross-statement
-- transaction, so ONE SQL function is the only way to make a multi-row write atomic. 128's
-- guard (and every FK and CHECK) now fires INSIDE that transaction, so a refusal rolls the
-- whole atom back and leaves nothing to clean up.
--
-- NOTE ON THE ORDER OF DEFENCES. This migration makes the failure HARMLESS; it does not make
-- it rare. The same slice adds the same-group check to `POST /jobs` (a 409 with HINT
-- `cross_group_link`, before the job row exists) and to the handler before the model is called.
-- The database stays the authority — `assert_no_cross_group_links()` is unchanged and still has
-- the last word.
--
-- SHAPE. One jsonb payload, so the column list lives in ONE place (the handler) rather than
-- being duplicated as 20 SQL parameters:
--   { "questionnaire": { …the questionnaire row… },
--     "questions": [ { "question_text": …, "type": …, "answer_status": …,
--                      "answers": [ { "answer_text": …, "score": … } ] } ],
--     "response":  { "track_id": …, "tag_id": …, "add": …,
--                    "score_min_range": …, "score_max_range": … } }
-- Returns `{ questionnaire_id, response_rule_id, questions_written, answers_written }`.
--
-- Every value is read with `->>` and cast explicitly: a jsonb payload must never be able to
-- widen what this function writes, and an unknown key is IGNORED rather than passed through.
-- `response` may be absent (a check-in has no routing rule) — then no rule row is written and
-- `response_rule_id` is null.
--
-- VALIDATION stays in TypeScript (`validateAtom`, generateQuestionnaire.ts): the scores, the
-- threshold band and the >= 2 answers rule are the model's output being checked, which is the
-- handler's job and is unit-tested there. This function checks only what it cannot delegate:
-- that the payload has a questionnaire and at least one question with at least one answer.
--
-- UNDO: `DROP FUNCTION IF EXISTS public.create_questionnaire_atom(jsonb);` and revert the
-- handler to its four inserts. No rows are written by this file.
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii','financial') THEN
    RAISE EXCEPTION '132 PRE-CHECK: app_settings.domain is %, expected moosii or financial',
      coalesce(v_domain, '(null)');
  END IF;

  IF to_regprocedure('public.create_questionnaire_atom(jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION '132 PRE-CHECK: create_questionnaire_atom(jsonb) already exists';
  END IF;

  -- 128 must be live: this function writes THROUGH its same-group guard, and the whole point
  -- is that the guard's refusal now rolls back the atom.
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgname = 'questionnaire_response_group_guard_trg'
                    AND tgrelid = 'public.questionnaire_response'::regclass) THEN
    RAISE EXCEPTION '132 PRE-CHECK: 128 is not applied here (questionnaire_response_group_guard_trg missing)';
  END IF;

  RAISE NOTICE '132 PRE-CHECK ok on domain %', v_domain;
END $$;

-- ============================================================================ THE FUNCTION
CREATE FUNCTION public.create_questionnaire_atom(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_q           jsonb := p_payload -> 'questionnaire';
  v_questions   jsonb := coalesce(p_payload -> 'questions', '[]'::jsonb);
  v_response    jsonb := p_payload -> 'response';
  v_qid         uuid;
  v_rule_id     uuid;
  v_question    jsonb;
  v_answer      jsonb;
  v_question_id uuid;
  v_questions_n int := 0;
  v_answers_n   int := 0;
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

  -- 1. the root, as a draft. Every column named and cast explicitly.
  INSERT INTO public.questionnaire (
    questionnaire_name, description, track_id, priority, topic_id, kind,
    is_published, age, onboarding_text, onboarding_image, with_quiz, milestone_id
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
    (v_q ->> 'milestone_id')::uuid
  )
  RETURNING id INTO v_qid;

  -- 2. questions, each with its answers. Order is the array's order.
  FOR v_question IN SELECT jsonb_array_elements(v_questions) LOOP
    INSERT INTO public.questionnaire_questions (
      questionnaire_id, question_text, type, answer_status
    ) VALUES (
      v_qid,
      v_question ->> 'question_text',
      coalesce(v_question ->> 'type', 'Single Selection'),
      coalesce(v_question ->> 'answer_status', 'pending')
    )
    RETURNING question_id INTO v_question_id;

    v_this_answers := 0;
    FOR v_answer IN SELECT jsonb_array_elements(coalesce(v_question -> 'answers', '[]'::jsonb)) LOOP
      INSERT INTO public.questionnaire_answers (question_id, answer_text, score, response)
      VALUES (v_question_id, v_answer ->> 'answer_text', (v_answer ->> 'score')::int, NULL);
      v_this_answers := v_this_answers + 1;
    END LOOP;

    IF v_this_answers = 0 THEN
      RAISE EXCEPTION 'create_questionnaire_atom: question %L has no answers', v_question ->> 'question_text'
        USING ERRCODE = 'invalid_parameter_value', HINT = 'bad_atom';
    END IF;

    v_questions_n := v_questions_n + 1;
    v_answers_n   := v_answers_n + v_this_answers;
  END LOOP;

  -- 3. the routing rule, LAST, because that is where 128's guard fires. Inside this
  --    transaction its refusal takes the questionnaire and every question and answer with it.
  --    Optional: a check-in has no rule.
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
    'answers_written',   v_answers_n
  );
END $$;

COMMENT ON FUNCTION public.create_questionnaire_atom(jsonb) IS
  'Migration 132: writes a questionnaire + questions + answers + its routing rule in ONE '
  'transaction, so a refusal (128''s same-group guard, any FK or CHECK) leaves NOTHING behind. '
  'Replaces four PostgREST inserts, i.e. four transactions. Validation of the model''s output '
  'stays in generateQuestionnaire.ts validateAtom.';

-- 094: Supabase grants EXECUTE on every new function to anon/authenticated, and PostgREST
-- exposes all of public at /rest/v1/rpc/* — a SECURITY DEFINER function there would let anyone
-- with the anon key write a questionnaire.
REVOKE ALL ON FUNCTION public.create_questionnaire_atom(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_questionnaire_atom(jsonb) TO service_role;

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_n      int;
  v_track  uuid;
  v_other  uuid;
  v_label  text;
  v_target uuid;
  v_before bigint[];
  v_after  bigint[];
  v_err    text;
  v_ran    int := 0;
BEGIN
  IF to_regprocedure('public.create_questionnaire_atom(jsonb)') IS NULL THEN
    RAISE EXCEPTION '132 VERIFY: the function is missing';
  END IF;

  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
   WHERE ns.nspname = 'public' AND p.proname = 'create_questionnaire_atom'
     AND (NOT p.prosecdef
          OR p.proconfig IS NULL
          OR NOT ('search_path=public, pg_temp' = ANY(p.proconfig))
          OR has_function_privilege('anon', p.oid, 'EXECUTE')
          OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
          OR NOT has_function_privilege('service_role', p.oid, 'EXECUTE'));
  IF v_n <> 0 THEN
    RAISE EXCEPTION '132 VERIFY: not SECURITY DEFINER + pinned search_path + service_role-only (094)';
  END IF;

  -- ATOMICITY, PROVEN ON LIVE DATA, ROLLED BACK. Each probe writes a real questionnaire with a
  -- question and two answers and is then REFUSED on the LAST insert, the routing rule. If the
  -- function were not atomic the root, the question and the answers would survive that refusal —
  -- which is exactly what the four PostgREST calls did on 2026-11-30. Every probe runs inside a
  -- sub-transaction, so the proof itself is undone, and the whole file is one transaction anyway.
  --
  -- PROBE 1 is universal: a rule pointing at a track_id that does not exist dies on
  -- questionnaire_response_track_id_fkey (23503).
  -- PROBE 2 is 128's same-group guard itself, and needs a SECOND catalog group to exist. It is
  -- SKIPPED where there is only one rather than failing the apply: financial has 7 tracks, all
  -- `live` (checked read-only, 2026-12-01). An earlier draft of this file ran ONLY probe 2 and
  -- would have ABORTED on financial — with one group the "other group" track_id comes back NULL,
  -- a NULL track_id is a perfectly legal rule, so the atom would have been accepted and the
  -- count check would have called it non-atomic. That draft also omitted `onboarding_image`,
  -- which is NOT NULL and whose default a named column passing NULL does not get, so the probe
  -- would have died on the FIRST insert and proven nothing.
  SELECT id INTO v_track FROM public.tracks ORDER BY id LIMIT 1;
  IF v_track IS NULL THEN
    RAISE EXCEPTION '132 VERIFY: no tracks on this project, so atomicity cannot be proven here';
  END IF;
  SELECT t2.id INTO v_other FROM public.tracks t2
   WHERE t2.test_group IS DISTINCT FROM (SELECT t1.test_group FROM public.tracks t1 WHERE t1.id = v_track)
   ORDER BY t2.id LIMIT 1;

  FOR v_label, v_target IN
    SELECT 'nonexistent track_id (FK 23503)'::text, '00000000-0000-0000-0000-000000000000'::uuid
    UNION ALL
    SELECT 'cross-group link (128 guard)'::text, v_other WHERE v_other IS NOT NULL
  LOOP
    SELECT ARRAY[(SELECT count(*) FROM public.questionnaire),
                 (SELECT count(*) FROM public.questionnaire_questions),
                 (SELECT count(*) FROM public.questionnaire_answers)] INTO v_before;

    BEGIN
      PERFORM public.create_questionnaire_atom(jsonb_build_object(
        'questionnaire', jsonb_build_object(
          'questionnaire_name', '132 VERIFY probe (rolled back)',
          'description',        'probe',
          'track_id',           v_track,
          'priority',           1,
          'kind',               'diagnostic',
          'is_published',       false,
          'age',                12,
          'onboarding_text',    'probe',
          'onboarding_image',   'probe',
          'with_quiz',          false),
        'questions', jsonb_build_array(jsonb_build_object(
          'question_text', 'probe?',
          'answers', jsonb_build_array(
            jsonb_build_object('answer_text', 'a', 'score', 0),
            jsonb_build_object('answer_text', 'b', 'score', 1)))),
        'response', jsonb_build_object(
          'track_id', v_target, 'add', true, 'score_min_range', 1, 'score_max_range', 1)
      ));
      v_err := 'ACCEPTED';
    EXCEPTION WHEN OTHERS THEN
      v_err := SQLERRM;
    END;

    IF v_err = 'ACCEPTED' THEN
      RAISE EXCEPTION '132 VERIFY: the % probe was ACCEPTED — it must be REFUSED for this proof to mean anything',
        v_label;
    END IF;

    SELECT ARRAY[(SELECT count(*) FROM public.questionnaire),
                 (SELECT count(*) FROM public.questionnaire_questions),
                 (SELECT count(*) FROM public.questionnaire_answers)] INTO v_after;
    IF v_after IS DISTINCT FROM v_before THEN
      RAISE EXCEPTION '132 VERIFY: the % probe was refused but LEFT ROWS BEHIND (questionnaire/questions/answers % -> %) — NOT atomic',
        v_label, v_before, v_after;
    END IF;

    v_ran := v_ran + 1;
    RAISE NOTICE '132 VERIFY: % -> refused (%), 0 rows left behind', v_label, left(v_err, 70);
  END LOOP;

  IF v_other IS NULL THEN
    RAISE NOTICE '132 VERIFY: one catalog group only on this project, so the cross-group probe was skipped';
  END IF;
  IF v_ran = 0 THEN
    RAISE EXCEPTION '132 VERIFY: no atomicity probe ran';
  END IF;

  RAISE NOTICE '132 VERIFY ok: create_questionnaire_atom is atomic (% probe(s)), SECURITY DEFINER, service_role only',
    v_ran;
END $$;

COMMIT;
