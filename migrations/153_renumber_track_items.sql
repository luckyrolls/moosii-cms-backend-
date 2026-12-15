-- ============================================================================
-- 153 — renumber_track_items: re-space a WHOLE track, lessons and questionnaires
--       together, on the one shared priority line the plan builder already reads.
--
-- WHY. The CMS "Lesson priorities" screen is becoming "Track order": one list of
-- every unarchived item of a track — lessons, activities, questionnaires,
-- check-ins — in priority order, any item draggable. Today a drag with no free
-- whole number calls renumber_track_priorities(p_track_id, uuid[]), which
-- re-spaces LESSONS ONLY to 50, 100, 150 … and leaves every questionnaire of that
-- track at its old number. The questionnaires then sit in the wrong place, because
-- the plan builder orders lessons and questionnaires of a track on ONE line:
--   * mlp_item_pool UNION ALLs lessons (archived excluded, ANY lessons.kind, so
--     activities are on the same line) with questionnaire, exposing one `priority`;
--   * generateFullMLP sorts each track's bucket by `(a.priority ?? 9999) -
--     (b.priority ?? 9999)`, lower first, NULL last (src/mlp/generateFullMLP.ts:222).
-- So a track's order is one sequence, and only a whole-track renumber can keep it.
--
-- WHAT. ONE new function, renumber_track_items(p_track_id uuid, p_items jsonb),
-- where p_items is an ORDERED array of { "kind": "lesson" | "questionnaire",
-- "id": uuid }. It writes priority = 300 + 20 * (0-based position) to both tables
-- in one transaction, and nothing else.
--
-- renumber_track_priorities IS LEFT IN PLACE, UNCHANGED. This migration adds a
-- function; it changes no existing object and writes no row on any project.
--
-- THE CALLER GUARD AND GRANTS ARE THE SIBLING'S, DELIBERATELY: is_admin() or
-- `not authorized`, and EXECUTE held by PUBLIC, anon, authenticated and
-- service_role, which is what renumber_track_priorities has on all three projects
-- (migration 095 chose not to revoke anon from it — "the CMS calls them; guarded
-- by is_admin()" — and onward/000a reproduced that grant set exactly). anon and a
-- non-admin signed-in caller therefore reach the function and are refused BY THE
-- GUARD, which the VERIFY proves by calling it as anon. Revoking anon from BOTH
-- functions together is worth doing, but it is not this migration's business.
--
-- REFUSALS (clear error, ERRCODE 22023, nothing written). The list must contain
-- EXACTLY every unarchived lesson of the track (any lessons.kind) and every
-- questionnaire whose host track it is — no missing item, no extra, no duplicate,
-- no item of another track. ARCHIVED LESSONS ARE NOT IN THE LIST, ARE REFUSED IF
-- SENT, AND KEEP THEIR NUMBERS.
--
-- WRITES ONLY `priority`. Review state, publish state and content_approvals are
-- untouched, and no trigger changes them on a priority-only UPDATE: on lessons,
-- content_edit_policy_guard_trg is UPDATE OF description, safety_sensitive;
-- lessons_archive_guard_trg is UPDATE OF archived_at; lessons_publish_guard_trg is
-- UPDATE OF is_published; on questionnaire, questionnaire_group_guard_trg is
-- UPDATE OF track_id, defer_topic. What DOES fire is set_updated_at_trigger on
-- both tables, and lessons_force_derived_with_quiz_trg, which only re-derives the
-- derived column with_quiz (invariant 10). An item already at its target number is
-- NOT rewritten, so its updated_at is not stamped either; the return value is how
-- many items actually moved.
--
-- ALL THREE PROJECTS get the identical function and NO ROW CHANGES anywhere.
--
-- HOW: psql -X -v ON_ERROR_STOP=1 -f migrations/153_renumber_track_items.sql
-- UNDO: DROP FUNCTION public.renumber_track_items(uuid, jsonb);
-- ============================================================================

BEGIN;

-- ============================================================================ PRE-CHECK
DO $pre$
DECLARE
  v_domain text;
  v_admins int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '153 PRE-CHECK: app_settings.domain is %, expected financial, onward or moosii',
      coalesce(v_domain, '(null)');
  END IF;

  IF to_regprocedure('public.renumber_track_items(uuid, jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION '153 PRE-CHECK: renumber_track_items already exists - applied before?';
  END IF;

  IF to_regprocedure('public.renumber_track_priorities(uuid, uuid[])') IS NULL THEN
    RAISE EXCEPTION '153 PRE-CHECK: renumber_track_priorities is missing; this migration mirrors its guard and grants';
  END IF;

  IF to_regclass('public.mlp_item_pool') IS NULL THEN
    RAISE EXCEPTION '153 PRE-CHECK: mlp_item_pool is missing - this is not a Moosii-shaped schema';
  END IF;

  -- The behaviour probe signs in as a real admin, because the guard is is_admin().
  SELECT count(*) INTO v_admins FROM public."user" WHERE role IN ('admin', 'super_admin');
  IF v_admins = 0 THEN
    RAISE EXCEPTION '153 PRE-CHECK: no admin user on this project, so the guarded function cannot be exercised here';
  END IF;

  RAISE NOTICE '153 PRE-CHECK ok: domain=%, renumber_track_priorities and mlp_item_pool present, renumber_track_items absent, % admin user(s) for the probe. ALL THREE PROJECTS get the identical function and NO ROW CHANGES.',
    v_domain, v_admins;
END $pre$;

-- ============================================================================ THE FUNCTION
CREATE OR REPLACE FUNCTION public.renumber_track_items(p_track_id uuid, p_items jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $fn$
DECLARE
  v_bad     text;
  v_moved   int;
  v_n       int;
BEGIN
  -- Only CMS admins may re-space a track. Same guard, same wording, as
  -- renumber_track_priorities.
  IF NOT is_admin() THEN
    RAISE EXCEPTION 'not authorized';
  END IF;

  IF p_track_id IS NULL THEN
    RAISE EXCEPTION 'renumber_track_items: p_track_id is required'
      USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.tracks t WHERE t.id = p_track_id) THEN
    RAISE EXCEPTION 'renumber_track_items: no track %', p_track_id
      USING ERRCODE = '22023';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' THEN
    RAISE EXCEPTION 'renumber_track_items: p_items must be a JSON array of { "kind": "lesson" | "questionnaire", "id": uuid }'
      USING ERRCODE = '22023';
  END IF;

  -- Shape, before any cast: an object, a known kind, an id that parses as a uuid.
  SELECT string_agg(DISTINCT e.value::text, ', ') INTO v_bad
    FROM jsonb_array_elements(p_items) AS e(value)
   WHERE jsonb_typeof(e.value) <> 'object'
      OR coalesce(e.value ->> 'kind', '') NOT IN ('lesson', 'questionnaire')
      OR coalesce(e.value ->> 'id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'renumber_track_items: malformed item(s) %. Each must be { "kind": "lesson" | "questionnaire", "id": uuid }', v_bad
      USING ERRCODE = '22023';
  END IF;

  -- No duplicates.
  SELECT string_agg(d.kind || ':' || d.id, ', ' ORDER BY d.kind, d.id) INTO v_bad
    FROM (SELECT e.value ->> 'kind' AS kind, (e.value ->> 'id')::uuid AS id
            FROM jsonb_array_elements(p_items) AS e(value)
           GROUP BY 1, 2 HAVING count(*) > 1) d;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'renumber_track_items: item(s) % appear more than once', v_bad
      USING ERRCODE = '22023';
  END IF;

  -- Nothing in the list that is not an unarchived item of THIS track. Catches an
  -- extra id, another track's item and an archived lesson in one test.
  WITH sent AS (
    SELECT e.value ->> 'kind' AS kind, (e.value ->> 'id')::uuid AS id
      FROM jsonb_array_elements(p_items) AS e(value)),
  expected AS (
    SELECT 'lesson'::text AS kind, l.id FROM public.lessons l
      WHERE l.track_id = p_track_id AND l.archived_at IS NULL
    UNION ALL
    SELECT 'questionnaire'::text, q.id FROM public.questionnaire q
      WHERE q.track_id = p_track_id)
  SELECT string_agg(s.kind || ':' || s.id, ', ' ORDER BY s.kind, s.id) INTO v_bad
    FROM sent s LEFT JOIN expected x ON x.kind = s.kind AND x.id = s.id
   WHERE x.id IS NULL;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'renumber_track_items: item(s) % are not unarchived items of track % (unknown id, another track, or an archived lesson)', v_bad, p_track_id
      USING ERRCODE = '22023';
  END IF;

  -- Nothing of this track left out.
  WITH sent AS (
    SELECT e.value ->> 'kind' AS kind, (e.value ->> 'id')::uuid AS id
      FROM jsonb_array_elements(p_items) AS e(value)),
  expected AS (
    SELECT 'lesson'::text AS kind, l.id FROM public.lessons l
      WHERE l.track_id = p_track_id AND l.archived_at IS NULL
    UNION ALL
    SELECT 'questionnaire'::text, q.id FROM public.questionnaire q
      WHERE q.track_id = p_track_id)
  SELECT string_agg(x.kind || ':' || x.id, ', ' ORDER BY x.kind, x.id) INTO v_bad
    FROM expected x LEFT JOIN sent s ON s.kind = x.kind AND s.id = x.id
   WHERE s.id IS NULL;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'renumber_track_items: item(s) % of track % are missing from the list. Send every unarchived lesson and every questionnaire of the track.', v_bad, p_track_id
      USING ERRCODE = '22023';
  END IF;

  -- The list is now exactly the track. Write 300, 320, 340, ... in its order, and
  -- only where the number actually changes, so updated_at stays meaningful.
  WITH sent AS (
    SELECT e.value ->> 'kind' AS kind, (e.value ->> 'id')::uuid AS id,
           300 + 20 * (e.ord - 1)::int AS target
      FROM jsonb_array_elements(p_items) WITH ORDINALITY AS e(value, ord))
  UPDATE public.lessons l
     SET priority = s.target
    FROM sent s
   WHERE s.kind = 'lesson'
     AND l.id = s.id
     AND l.track_id = p_track_id
     AND l.archived_at IS NULL
     AND l.priority IS DISTINCT FROM s.target;
  GET DIAGNOSTICS v_moved = ROW_COUNT;

  WITH sent AS (
    SELECT e.value ->> 'kind' AS kind, (e.value ->> 'id')::uuid AS id,
           300 + 20 * (e.ord - 1)::int AS target
      FROM jsonb_array_elements(p_items) WITH ORDINALITY AS e(value, ord))
  UPDATE public.questionnaire q
     SET priority = s.target
    FROM sent s
   WHERE s.kind = 'questionnaire'
     AND q.id = s.id
     AND q.track_id = p_track_id
     AND q.priority IS DISTINCT FROM s.target;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  RETURN v_moved + v_n;
END $fn$;

COMMENT ON FUNCTION public.renumber_track_items(uuid, jsonb) IS
  'Re-spaces a WHOLE track to 300, 320, 340 ... in the order sent. p_items is an ordered array of { "kind": "lesson" | "questionnaire", "id": uuid } and must be EXACTLY every unarchived lesson (any kind) and every questionnaire of p_track_id - no missing item, extra, duplicate or other track. Archived lessons are not sent and keep their numbers. Writes only priority, and only where it changes; returns how many items moved. 153. Admin-only (is_admin()), like renumber_track_priorities, which is unchanged.';

-- Grants: EXACTLY renumber_track_priorities', see the header.
GRANT EXECUTE ON FUNCTION public.renumber_track_items(uuid, jsonb) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.renumber_track_items(uuid, jsonb) TO anon;
GRANT EXECUTE ON FUNCTION public.renumber_track_items(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.renumber_track_items(uuid, jsonb) TO service_role;

-- ============================================================================ VERIFY 1 — shape and grants
DO $v1$
DECLARE
  v_secdef  boolean;
  v_cfg     text[];
  v_ret     text;
  v_mine    text;
  v_sibling text;
BEGIN
  SELECT p.prosecdef, p.proconfig, pg_get_function_result(p.oid)
    INTO v_secdef, v_cfg, v_ret
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'renumber_track_items';

  IF v_secdef IS NOT TRUE THEN
    RAISE EXCEPTION '153 VERIFY: renumber_track_items is not SECURITY DEFINER';
  END IF;
  IF NOT ('search_path=public' = ANY(v_cfg)) THEN
    RAISE EXCEPTION '153 VERIFY: search_path is not pinned to public (got %)', coalesce(v_cfg::text, '(null)');
  END IF;
  IF v_ret <> 'integer' THEN
    RAISE EXCEPTION '153 VERIFY: expected RETURNS integer, got %', v_ret;
  END IF;

  -- The grant set must match the sibling's, role for role.
  SELECT string_agg(r || '=' || has_function_privilege(r, 'public.renumber_track_items(uuid, jsonb)', 'EXECUTE')::text, ' ' ORDER BY r),
         string_agg(r || '=' || has_function_privilege(r, 'public.renumber_track_priorities(uuid, uuid[])', 'EXECUTE')::text, ' ' ORDER BY r)
    INTO v_mine, v_sibling
    FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) AS r;
  IF v_mine IS DISTINCT FROM v_sibling THEN
    RAISE EXCEPTION '153 VERIFY: grants differ from renumber_track_priorities. mine: % sibling: %', v_mine, v_sibling;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  CROSS JOIN aclexplode(p.proacl) a
                  WHERE n.nspname = 'public' AND p.proname = 'renumber_track_items'
                    AND a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN
    RAISE EXCEPTION '153 VERIFY: PUBLIC does not hold EXECUTE, so the grants do not match the sibling';
  END IF;

  RAISE NOTICE '153 VERIFY (1/3) ok: SECURITY DEFINER, search_path=public, RETURNS integer, and the EXECUTE grants are renumber_track_priorities'' exactly (%), PUBLIC included - the guard, not the grant, is what refuses', v_mine;
END $v1$;

-- ============================================================================ VERIFY 2 — behaviour, on throwaway rows that are rolled back
DO $v2$
DECLARE
  v_admin   uuid;
  v_track   uuid;
  v_other   uuid;
  v_l1      uuid;
  v_l2      uuid;
  v_act     uuid;
  v_arch    uuid;
  v_q1      uuid;
  v_q2      uuid;
  v_oth_l   uuid;
  v_items   jsonb;
  v_moved   int;
  v_before  jsonb;
  v_after   jsonb;
  v_stamps  jsonb;
  v_arch_at timestamptz;
  v_got     text;
  v_report  text := '';
BEGIN
  SELECT id INTO v_admin FROM public."user" WHERE role IN ('admin', 'super_admin') ORDER BY id LIMIT 1;

  BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin::text)::text, true);

    INSERT INTO public.tracks (track_name, test_group) VALUES ('m153 probe', 'mem') RETURNING id INTO v_track;
    INSERT INTO public.tracks (track_name, test_group) VALUES ('m153 probe other', 'mem') RETURNING id INTO v_other;

    INSERT INTO public.lessons (track_id, lesson_name, kind, priority)
      VALUES (v_track, 'm153 L1', 'lesson', 11) RETURNING id INTO v_l1;
    INSERT INTO public.lessons (track_id, lesson_name, kind, priority)
      VALUES (v_track, 'm153 L2', 'lesson', 12) RETURNING id INTO v_l2;
    INSERT INTO public.lessons (track_id, lesson_name, kind, priority)
      VALUES (v_track, 'm153 activity', 'activity', 13) RETURNING id INTO v_act;
    INSERT INTO public.lessons (track_id, lesson_name, kind, priority, archived_at)
      VALUES (v_track, 'm153 archived', 'lesson', 777, now()) RETURNING id INTO v_arch;
    INSERT INTO public.questionnaire (track_id, questionnaire_name, kind, priority)
      VALUES (v_track, 'm153 Q1', 'diagnostic', 14) RETURNING id INTO v_q1;
    INSERT INTO public.questionnaire (track_id, questionnaire_name, kind, priority)
      VALUES (v_track, 'm153 checkin', 'checkin', 15) RETURNING id INTO v_q2;
    INSERT INTO public.lessons (track_id, lesson_name, kind, priority)
      VALUES (v_other, 'm153 other-track lesson', 'lesson', 99) RETURNING id INTO v_oth_l;

    -- Everything except priority and updated_at, to prove nothing else moves.
    SELECT jsonb_build_object(
             'lessons', (SELECT jsonb_agg(to_jsonb(l) - 'priority' - 'updated_at' ORDER BY l.id)
                           FROM public.lessons l WHERE l.track_id = v_track),
             'questionnaires', (SELECT jsonb_agg(to_jsonb(q) - 'priority' - 'updated_at' ORDER BY q.id)
                           FROM public.questionnaire q WHERE q.track_id = v_track))
      INTO v_before;
    SELECT archived_at INTO v_arch_at FROM public.lessons WHERE id = v_arch;

    -- A MIXED list, deliberately not in the current order: check-in, lesson,
    -- activity, questionnaire, lesson.
    v_items := jsonb_build_array(
      jsonb_build_object('kind', 'questionnaire', 'id', v_q2),
      jsonb_build_object('kind', 'lesson',        'id', v_l2),
      jsonb_build_object('kind', 'lesson',        'id', v_act),
      jsonb_build_object('kind', 'questionnaire', 'id', v_q1),
      jsonb_build_object('kind', 'lesson',        'id', v_l1));

    v_moved := public.renumber_track_items(v_track, v_items);
    IF v_moved <> 5 THEN
      RAISE EXCEPTION '153 VERIFY: expected 5 items moved, got %', v_moved;
    END IF;

    IF (SELECT priority FROM public.questionnaire WHERE id = v_q2) <> 300
       OR (SELECT priority FROM public.lessons WHERE id = v_l2)  <> 320
       OR (SELECT priority FROM public.lessons WHERE id = v_act)  <> 340
       OR (SELECT priority FROM public.questionnaire WHERE id = v_q1) <> 360
       OR (SELECT priority FROM public.lessons WHERE id = v_l1)  <> 380 THEN
      RAISE EXCEPTION '153 VERIFY: a mixed list did not re-space BOTH tables to 300/320/340/360/380 in the order sent (got q2=% l2=% act=% q1=% l1=%)',
        (SELECT priority FROM public.questionnaire WHERE id = v_q2),
        (SELECT priority FROM public.lessons WHERE id = v_l2),
        (SELECT priority FROM public.lessons WHERE id = v_act),
        (SELECT priority FROM public.questionnaire WHERE id = v_q1),
        (SELECT priority FROM public.lessons WHERE id = v_l1);
    END IF;
    v_report := v_report || 'a mixed list re-spaced both tables to 300/320/340/360/380 in the order sent (an activity among them); ';

    -- The archived lesson kept its number, its archived_at and its updated_at.
    IF (SELECT priority FROM public.lessons WHERE id = v_arch) <> 777
       OR (SELECT archived_at FROM public.lessons WHERE id = v_arch) IS DISTINCT FROM v_arch_at THEN
      RAISE EXCEPTION '153 VERIFY: the archived lesson was touched';
    END IF;
    IF (SELECT priority FROM public.lessons WHERE id = v_oth_l) <> 99 THEN
      RAISE EXCEPTION '153 VERIFY: another track''s lesson was touched';
    END IF;
    v_report := v_report || 'the archived lesson kept 777 and the other track''s lesson kept 99; ';

    -- Nothing but priority (and updated_at) changed on any row.
    SELECT jsonb_build_object(
             'lessons', (SELECT jsonb_agg(to_jsonb(l) - 'priority' - 'updated_at' ORDER BY l.id)
                           FROM public.lessons l WHERE l.track_id = v_track),
             'questionnaires', (SELECT jsonb_agg(to_jsonb(q) - 'priority' - 'updated_at' ORDER BY q.id)
                           FROM public.questionnaire q WHERE q.track_id = v_track))
      INTO v_after;
    IF v_after IS DISTINCT FROM v_before THEN
      RAISE EXCEPTION '153 VERIFY: a column other than priority changed. before: % after: %', v_before, v_after;
    END IF;
    v_report := v_report || 'no column but priority changed (review state, publish state and approvals included); ';

    -- Re-sending the same order writes nothing and stamps no updated_at.
    SELECT jsonb_agg(x.updated_at ORDER BY x.id) INTO v_stamps FROM (
      SELECT id, updated_at FROM public.lessons WHERE track_id = v_track
      UNION ALL SELECT id, updated_at FROM public.questionnaire WHERE track_id = v_track) x;
    v_moved := public.renumber_track_items(v_track, v_items);
    IF v_moved <> 0 THEN
      RAISE EXCEPTION '153 VERIFY: re-sending the same order moved % item(s)', v_moved;
    END IF;
    IF v_stamps IS DISTINCT FROM (SELECT jsonb_agg(x.updated_at ORDER BY x.id) FROM (
      SELECT id, updated_at FROM public.lessons WHERE track_id = v_track
      UNION ALL SELECT id, updated_at FROM public.questionnaire WHERE track_id = v_track) x) THEN
      RAISE EXCEPTION '153 VERIFY: re-sending the same order stamped updated_at';
    END IF;
    v_report := v_report || 'the same order again moved 0 and stamped no updated_at; ';

    -- REFUSAL 1 — a partial list (the activity left out).
    BEGIN
      PERFORM public.renumber_track_items(v_track, v_items - 2);
      RAISE EXCEPTION '153 VERIFY: a partial list was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: item(s) % are missing from the list%' THEN RAISE; END IF;
    END;

    -- REFUSAL 2 — an item of another track appended.
    BEGIN
      PERFORM public.renumber_track_items(v_track,
        v_items || jsonb_build_array(jsonb_build_object('kind', 'lesson', 'id', v_oth_l)));
      RAISE EXCEPTION '153 VERIFY: another track''s item was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: item(s) % are not unarchived items of track %' THEN RAISE; END IF;
    END;

    -- REFUSAL 3 — the archived lesson sent.
    BEGIN
      PERFORM public.renumber_track_items(v_track,
        v_items || jsonb_build_array(jsonb_build_object('kind', 'lesson', 'id', v_arch)));
      RAISE EXCEPTION '153 VERIFY: an archived lesson was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: item(s) % are not unarchived items of track %' THEN RAISE; END IF;
    END;

    -- REFUSAL 4 — a duplicate.
    BEGIN
      PERFORM public.renumber_track_items(v_track,
        v_items || jsonb_build_array(jsonb_build_object('kind', 'lesson', 'id', v_l1)));
      RAISE EXCEPTION '153 VERIFY: a duplicate was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: item(s) % appear more than once%' THEN RAISE; END IF;
    END;

    -- REFUSAL 5 — malformed payloads and an unknown track.
    BEGIN
      PERFORM public.renumber_track_items(v_track, jsonb_build_array(jsonb_build_object('kind', 'segment', 'id', v_l1)));
      RAISE EXCEPTION '153 VERIFY: an unknown kind was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: malformed item(s)%' THEN RAISE; END IF;
    END;
    BEGIN
      PERFORM public.renumber_track_items(v_track, '{}'::jsonb);
      RAISE EXCEPTION '153 VERIFY: a non-array payload was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: p_items must be a JSON array%' THEN RAISE; END IF;
    END;
    BEGIN
      PERFORM public.renumber_track_items(gen_random_uuid(), '[]'::jsonb);
      RAISE EXCEPTION '153 VERIFY: an unknown track was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got NOT LIKE 'renumber_track_items: no track %' THEN RAISE; END IF;
    END;

    -- Every refusal left the numbers exactly as the one good call set them.
    IF (SELECT priority FROM public.questionnaire WHERE id = v_q2) <> 300
       OR (SELECT priority FROM public.lessons WHERE id = v_l1) <> 380
       OR (SELECT priority FROM public.lessons WHERE id = v_arch) <> 777
       OR (SELECT priority FROM public.lessons WHERE id = v_oth_l) <> 99 THEN
      RAISE EXCEPTION '153 VERIFY: a refused call wrote something';
    END IF;
    v_report := v_report || 'seven refusals (missing, other track, archived, duplicate, bad kind, non-array, unknown track) each wrote nothing; ';

    -- A non-admin signed-in caller is refused by the guard.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid()::text)::text, true);
    BEGIN
      PERFORM public.renumber_track_items(v_track, v_items);
      RAISE EXCEPTION '153 VERIFY: a non-admin caller was NOT refused';
    EXCEPTION WHEN OTHERS THEN
      v_got := SQLERRM;
      IF v_got <> 'not authorized' THEN RAISE; END IF;
    END;
    v_report := v_report || 'a signed-in non-admin got "not authorized"';

    RAISE EXCEPTION 'ROLLBACK_THE_PROBE';
  EXCEPTION WHEN OTHERS THEN   -- the throwaway rows roll back; v_report survives
    IF SQLERRM <> 'ROLLBACK_THE_PROBE' THEN RAISE; END IF;
  END;

  PERFORM set_config('m153.report', v_report, true);
  RAISE NOTICE '153 VERIFY (2/3) ok on throwaway rows, all rolled back: %', v_report;
END $v2$;

-- ============================================================================ VERIFY 3 — anon is refused, and the probe left nothing behind
DO $v3$
BEGIN
  PERFORM set_config('request.jwt.claims', '', true);
END $v3$;

SET LOCAL ROLE anon;
DO $v3b$
DECLARE
  v_got text;
BEGIN
  BEGIN
    PERFORM public.renumber_track_items(gen_random_uuid(), '[]'::jsonb);
    RAISE EXCEPTION '153 VERIFY: anon was NOT refused';
  EXCEPTION WHEN OTHERS THEN
    v_got := SQLERRM;
    IF v_got <> 'not authorized' THEN
      RAISE EXCEPTION '153 VERIFY: anon was refused with "%", expected "not authorized"', v_got;
    END IF;
  END;
END $v3b$;
RESET ROLE;

DO $v3c$
DECLARE
  v_left int;
  v_role text;
BEGIN
  SELECT current_user INTO v_role;
  IF v_role <> session_user THEN
    RAISE EXCEPTION '153 VERIFY: the role was not reset (current_user is %)', v_role;
  END IF;

  SELECT (SELECT count(*) FROM public.tracks WHERE track_name LIKE 'm153 %')
       + (SELECT count(*) FROM public.lessons WHERE lesson_name LIKE 'm153 %')
       + (SELECT count(*) FROM public.questionnaire WHERE questionnaire_name LIKE 'm153 %')
    INTO v_left;
  IF v_left <> 0 THEN
    RAISE EXCEPTION '153 VERIFY: the probe left % row(s) behind', v_left;
  END IF;

  RAISE NOTICE '153 VERIFY (3/3) ok: anon holds EXECUTE and is still refused with "not authorized" by is_admin(); the role was reset; the probe left 0 rows behind (its track, 4 lessons, 2 questionnaires and the other track all rolled back). renumber_track_priorities is UNCHANGED and still present. This migration changed NO ROW on this project. VERIFY (2/3) proved: %',
    current_setting('m153.report', true);
END $v3c$;

COMMIT;
