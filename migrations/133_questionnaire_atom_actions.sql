-- ============================================================================
-- MIGRATION 133: create_questionnaire_atom also writes PER-ANSWER ACTIONS (and points)
--
-- *** BOTH PROJECTS. Schema only, no rows. ***
-- ============================================================================
-- WHY. 132 made a generated questionnaire atomic: root + questions + answers + the routing
-- rule in ONE transaction. A CHECK-IN has no routing rule — its routing IS the per-answer
-- `questionnaire_answer_actions` rows (read by the check-in arm of
-- questionnaire_responses_tracks with add=true hardcoded, migrations 048/049). Those rows were
-- outside the atom, so the check-in generator would have been right back where
-- generate_questionnaire started on 2026-11-30: a questionnaire written, and then a refusal on
-- a later statement leaving it behind. 128's same-group guard fires on
-- questionnaire_answer_actions.track_id / .tag_id as well, so this is not a theoretical path.
--
-- WHAT CHANGES. Two additive payload keys; nothing is removed or re-interpreted:
--   • `questions[].answers[].actions[]` — 0..N per answer:
--        { "action_type": "add_track"|"add_tag"|"record_milestone",
--          "track_id": …, "tag_id": …, "milestone_id": … }
--     Exactly one target id per action, matching the type: the table's own
--     `qaa_payload_matches_type` CHECK decides, this function does not re-implement it (the
--     TypeScript validator mirrors it to fail even earlier — src/lib/checkinAtom.ts).
--   • `questionnaire.points` — written through `coalesce(…, 7)`. See the note below.
--   • the returned jsonb gains `actions_written`.
-- A payload with no `actions` keys behaves exactly as it did under 132.
--
-- ⚠ `points` AND THE SCORED PATH. `questionnaire.points` is nullable with DEFAULT 7, and the
-- scored generator does not send it, so it has always stored 7 BY DEFAULT. This function now
-- names the column, and a named column passing NULL does NOT fall back to its default — that
-- would silently turn 7 into NULL, which the payout trigger reads as "use
-- user_configurations.moosi_to_add" (migration 111). So the value is `coalesce(payload, 7)`,
-- and the PRE-CHECK below ASSERTS the column default is still 7 — if someone changes it, this
-- apply fails loudly instead of quietly diverging. The stored value for a scored questionnaire
-- is therefore identical before and after this migration, and the VERIFY proves it.
--
-- A check-in pays on EVERY completion (112 exempts only diagnostics from repeat payment), so
-- the check-in generator always sends `points` explicitly rather than inheriting anything.
--
-- MD5-GUARDED REPLACEMENT. Per CLAUDE.md this replaces a function body, so it guards on the
-- EXACT md5 of the live body — not a substring (the trap 118 fell into and 120 repaired) — and
-- names the version it expects: 132's body, which is byte-identical on financial and Moosii.
-- CREATE OR REPLACE keeps the existing privileges, and the VERIFY re-asserts the 094 posture
-- anyway rather than trusting that.
--
-- UNDO: restore 132's body verbatim from migrations/132_create_questionnaire_atom.sql (it must
-- hash back to 98693859182288f5b4a5430a5b7e8a18) and revert the handler. No rows are written.
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $$
DECLARE
  v_domain  text;
  v_md5     text;
  v_default text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii','financial') THEN
    RAISE EXCEPTION '133 PRE-CHECK: app_settings.domain is %, expected moosii or financial',
      coalesce(v_domain, '(null)');
  END IF;

  IF to_regprocedure('public.create_questionnaire_atom(jsonb)') IS NULL THEN
    RAISE EXCEPTION '133 PRE-CHECK: create_questionnaire_atom(jsonb) is missing — apply 132 first';
  END IF;

  -- EXACT md5 of the live body, CR stripped (live rows may be CRLF).
  SELECT md5(replace(p.prosrc, chr(13), ''))
    INTO v_md5
    FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
   WHERE ns.nspname = 'public' AND p.proname = 'create_questionnaire_atom';

  IF v_md5 <> '98693859182288f5b4a5430a5b7e8a18' THEN
    RAISE EXCEPTION '133 PRE-CHECK: live create_questionnaire_atom body is md5 %, expected 132''s %. Refusing to replace a body this migration has not seen.',
      v_md5, '98693859182288f5b4a5430a5b7e8a18';
  END IF;

  -- The default this function is about to hardcode in a coalesce (see the header).
  SELECT column_default INTO v_default
    FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'questionnaire' AND column_name = 'points';
  IF v_default IS DISTINCT FROM '''7''::smallint' THEN
    RAISE EXCEPTION '133 PRE-CHECK: questionnaire.points default is %, expected ''7''::smallint — the coalesce in this function would no longer match it',
      coalesce(v_default, '(none)');
  END IF;

  -- The actions table and its shape CHECK must be the ones this function writes through.
  IF to_regclass('public.questionnaire_answer_actions') IS NULL THEN
    RAISE EXCEPTION '133 PRE-CHECK: questionnaire_answer_actions is missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conname = 'qaa_payload_matches_type'
                    AND conrelid = 'public.questionnaire_answer_actions'::regclass) THEN
    RAISE EXCEPTION '133 PRE-CHECK: qaa_payload_matches_type is missing — this function relies on it to police action payloads';
  END IF;

  RAISE NOTICE '133 PRE-CHECK ok on domain % (132 body confirmed)', v_domain;
END $$;

-- ============================================================================ THE FUNCTION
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
      VALUES (v_question_id, v_answer ->> 'answer_text', (v_answer ->> 'score')::int, NULL)
      RETURNING id INTO v_answer_id;
      v_this_answers := v_this_answers + 1;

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
  'Migrations 132 + 133: writes a questionnaire + questions + answers + per-answer actions + '
  'its optional routing rule in ONE transaction, so a refusal (128''s same-group guard, any FK '
  'or CHECK) leaves NOTHING behind. Scored questionnaires send a `response` and no actions; '
  'check-ins send actions and no `response`. Validation of the model''s output stays in '
  'TypeScript (validateAtom / validateCheckinAtom).';

-- 094: CREATE OR REPLACE keeps the existing grants, but assert rather than assume — the
-- VERIFY below fails the apply if anon/authenticated can execute this.
REVOKE ALL ON FUNCTION public.create_questionnaire_atom(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_questionnaire_atom(jsonb) TO service_role;

-- ============================================================================ VERIFICATION
DO $$
DECLARE
  v_n       int;
  v_track   uuid;
  v_before  bigint[];
  v_after   bigint[];
  v_out     jsonb;
  v_points  smallint;
  v_err     text;
BEGIN
  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
   WHERE ns.nspname = 'public' AND p.proname = 'create_questionnaire_atom'
     AND (NOT p.prosecdef
          OR p.proconfig IS NULL
          OR NOT ('search_path=public, pg_temp' = ANY(p.proconfig))
          OR has_function_privilege('anon', p.oid, 'EXECUTE')
          OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
          OR NOT has_function_privilege('service_role', p.oid, 'EXECUTE'));
  IF v_n <> 0 THEN
    RAISE EXCEPTION '133 VERIFY: not SECURITY DEFINER + pinned search_path + service_role-only (094)';
  END IF;

  SELECT id INTO v_track FROM public.tracks
   WHERE archived_at IS NULL AND test_group <> 'legacy' ORDER BY id LIMIT 1;
  IF v_track IS NULL THEN
    RAISE EXCEPTION '133 VERIFY: no usable track on this project, so the atom cannot be exercised here';
  END IF;

  SELECT ARRAY[(SELECT count(*) FROM public.questionnaire),
               (SELECT count(*) FROM public.questionnaire_questions),
               (SELECT count(*) FROM public.questionnaire_answers),
               (SELECT count(*) FROM public.questionnaire_answer_actions)] INTO v_before;

  -- PROOF 1 — a CHECK-IN atom with actions is written, counted, and points defaults to 7 when
  -- the payload omits it (the scored path's behaviour, unchanged). Rolled back via a sentinel.
  BEGIN
    v_out := public.create_questionnaire_atom(jsonb_build_object(
      'questionnaire', jsonb_build_object(
        'questionnaire_name', '133 VERIFY probe (rolled back)',
        'description', 'probe', 'track_id', v_track,
        'priority', 1, 'kind', 'checkin', 'is_published', false, 'age', 12,
        'onboarding_text', 'probe', 'onboarding_image', 'probe', 'with_quiz', false),
      'questions', jsonb_build_array(jsonb_build_object(
        'question_text', 'probe?', 'type', '',
        'answers', jsonb_build_array(
          jsonb_build_object('answer_text', 'yes', 'score', 0,
            'actions', jsonb_build_array(
              jsonb_build_object('action_type', 'add_track', 'track_id', v_track))),
          jsonb_build_object('answer_text', 'no', 'score', 0))))
      -- no 'response': a check-in has no routing rule
    ));

    IF (v_out ->> 'actions_written')::int <> 1 THEN
      RAISE EXCEPTION '133 VERIFY: actions_written is %, expected 1', v_out ->> 'actions_written';
    END IF;
    IF v_out ->> 'response_rule_id' IS NOT NULL THEN
      RAISE EXCEPTION '133 VERIFY: a check-in atom produced a routing rule, which it must not';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.questionnaire_answer_actions a
        JOIN public.questionnaire_answers ans ON ans.id = a.answer_id
        JOIN public.questionnaire_questions qq ON qq.question_id = ans.question_id
       WHERE qq.questionnaire_id = (v_out ->> 'questionnaire_id')::uuid
         AND a.action_type = 'add_track' AND a.track_id = v_track) THEN
      RAISE EXCEPTION '133 VERIFY: the action row is not where it should be';
    END IF;

    SELECT points INTO v_points FROM public.questionnaire WHERE id = (v_out ->> 'questionnaire_id')::uuid;
    IF v_points IS DISTINCT FROM 7::smallint THEN
      RAISE EXCEPTION '133 VERIFY: points is % with no payload value, expected the default 7', coalesce(v_points::text, 'NULL');
    END IF;

    RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM <> 'ROLLBACK_THE_PROBE' THEN RAISE; END IF;
  END;

  SELECT ARRAY[(SELECT count(*) FROM public.questionnaire),
               (SELECT count(*) FROM public.questionnaire_questions),
               (SELECT count(*) FROM public.questionnaire_answers),
               (SELECT count(*) FROM public.questionnaire_answer_actions)] INTO v_after;
  IF v_after IS DISTINCT FROM v_before THEN
    RAISE EXCEPTION '133 VERIFY: the probe left rows behind (%->%) — the rollback did not hold',
      v_before, v_after;
  END IF;
  RAISE NOTICE '133 VERIFY: a check-in atom wrote 1 action, no routing rule, points defaulted to 7 — rolled back cleanly';

  -- PROOF 2 — ATOMICITY WITH ACTIONS. An action pointing at a track_id that does not exist is
  -- refused by questionnaire_answer_actions_track_id_fkey (23503), and the questionnaire, the
  -- question and the answers written before it must go with it. This is the 2026-11-30 failure
  -- shape, moved to the actions.
  BEGIN
    PERFORM public.create_questionnaire_atom(jsonb_build_object(
      'questionnaire', jsonb_build_object(
        'questionnaire_name', '133 VERIFY probe 2 (rolled back)',
        'description', 'probe', 'track_id', v_track,
        'priority', 1, 'kind', 'checkin', 'is_published', false, 'age', 12,
        'onboarding_text', 'probe', 'onboarding_image', 'probe', 'with_quiz', false),
      'questions', jsonb_build_array(jsonb_build_object(
        'question_text', 'probe?', 'type', '',
        'answers', jsonb_build_array(
          jsonb_build_object('answer_text', 'yes', 'score', 0,
            'actions', jsonb_build_array(jsonb_build_object(
              'action_type', 'add_track',
              'track_id', '00000000-0000-0000-0000-000000000000'))),
          jsonb_build_object('answer_text', 'no', 'score', 0))))
    ));
    v_err := 'ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    v_err := SQLERRM;
  END;

  IF v_err = 'ACCEPTED' THEN
    RAISE EXCEPTION '133 VERIFY: an action pointing at a nonexistent track was ACCEPTED';
  END IF;

  SELECT ARRAY[(SELECT count(*) FROM public.questionnaire),
               (SELECT count(*) FROM public.questionnaire_questions),
               (SELECT count(*) FROM public.questionnaire_answers),
               (SELECT count(*) FROM public.questionnaire_answer_actions)] INTO v_after;
  IF v_after IS DISTINCT FROM v_before THEN
    RAISE EXCEPTION '133 VERIFY: a refused ACTION left rows behind (%->%) — NOT atomic',
      v_before, v_after;
  END IF;
  RAISE NOTICE '133 VERIFY: a bad action was refused (%) and took the whole atom with it', left(v_err, 70);

  RAISE NOTICE '133 VERIFY ok: actions are inside the atom, points preserves the default, 094 posture intact';
END $$;

COMMIT;
