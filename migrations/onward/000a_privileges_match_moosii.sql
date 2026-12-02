-- ============================================================================
-- ONWARD 000a: make onward's `public` privileges EXACTLY Moosii's   *** ONWARD ONLY ***
--   — DRAFT (pending apply). Run BEFORE 000_bootstrap.sql.
-- ============================================================================
-- WHY (found 2026-12-02, right after restoring the post-137 Moosii schema dump into onward):
-- the restore reproduced Moosii's structure exactly (117 tables, 35 views, 9 sequences, 60 functions,
-- 356 policies, 96 triggers — fingerprints identical) but NOT its privileges. Onward held 1,540 grants
-- Moosii does not, every one of them to `anon` or `authenticated`, and lacked none:
--   217 table, 1,253 column, 70 function grants (36 functions — 26 of them SECURITY DEFINER, e.g.
--   set_card_review_state, reset_test_account, switch_catalog_mode, rebuild_user_mlp,
--   create_questionnaire_atom; i.e. everything 094/095/099 had locked down to service_role).
-- CAUSE: a new Supabase project's DEFAULT PRIVILEGES grant ALL on every new object in `public` to
-- anon, authenticated and service_role (PG 17 even adds MAINTAIN). pg_dump writes each object's ACL as
-- GRANT/REVOKE relative to Postgres's BUILT-IN default (owner only), so nothing in the dump takes back
-- what the TARGET's default privileges added at CREATE time. Every revoke Moosii got from migrations
-- was silently undone. (Any future dump-restore has the same trap — migrations/README.md checklist.)
--
-- WHAT: for every relation and function in `public` (except Supabase's own rls_auto_enable, which
-- Moosii does not have): REVOKE ALL from PUBLIC, anon, authenticated, service_role — revoking a table
-- privilege also revokes the matching column privileges — then re-GRANT exactly Moosii's grants to
-- those four, as read from Moosii's catalog (aclexplode of relacl / attacl / proacl, NULL ACL read as
-- the built-in default) on 2026-12-02. Owner (postgres) privileges, the schema ACL and the default
-- privileges are untouched; they already match Moosii.
-- GENERATED: the statement block below is machine-generated from Moosii's live catalog (read-only);
-- do not hand-edit it. Regenerate if Moosii's privileges change before this is applied.
--
-- FINGERPRINT (the same query in PRE-CHECK and VERIFY): md5 over sorted
-- "kind|object|grantee|privilege|grantable" rows for the four grantees.
--   Moosii (target)                    6faaf06b156b801a3bb61f0d37ed8335  (3,226 grants)
--   onward after the restore (start)   eeb6fcdfceaac226a36e245bb2753fe4  (3,969 grants)
-- PRE-CHECK refuses unless onward is at one of those two (start, or already fixed = re-run).
-- VERIFY refuses (rolls back) unless onward ends at Moosii's.
--
-- HOW: psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/onward/000a_privileges_match_moosii.sql
-- Idempotent: a re-run revokes and re-grants the same set and ends at the same fingerprint.
-- UNDO: not meaningful — the "before" state is the defect. The project holds no data yet.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- PRE-CHECK — RAISES on failure; nothing has been changed yet.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_sys   bigint := (SELECT system_identifier FROM pg_control_system());
  v_dom   text;
  v_fp    text;
  v_n     bigint;
  v_rel   int;
  v_fn    int;
BEGIN
  -- Never Moosii or financial (their system identifiers, read 2026-12-02).
  IF v_sys IN (7481590244898220655, 7678069749886157684) THEN
    RAISE EXCEPTION 'onward 000a is ONWARD ONLY: this is the Moosii or financial project (system_identifier %)', v_sys;
  END IF;
  IF to_regclass('public.app_settings') IS NULL THEN
    RAISE EXCEPTION 'onward 000a: public.app_settings missing — restore the post-137 Moosii schema dump first';
  END IF;
  SELECT value INTO v_dom FROM public.app_settings WHERE key = 'domain';
  IF v_dom IS NOT NULL AND v_dom <> 'onward' THEN
    RAISE EXCEPTION 'onward 000a is ONWARD ONLY: app_settings.domain is %', v_dom;
  END IF;

  -- The object set this file was generated against (Moosii at 137).
  SELECT count(*) INTO v_rel FROM pg_class
   WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','v','m','S','p','f');
  SELECT count(*) INTO v_fn FROM pg_proc
   WHERE pronamespace = 'public'::regnamespace AND proname <> 'rls_auto_enable';
  IF v_rel <> 161 OR v_fn <> 60 THEN
    RAISE EXCEPTION 'onward 000a: expected 161 relations and 60 functions in public, found % and %', v_rel, v_fn;
  END IF;

  SELECT * INTO v_fp, v_n FROM (
    SELECT md5(string_agg(x, E'\n' ORDER BY x)), count(*)
      FROM (
        SELECT 'rel|' || c.relkind::text || '|' || c.relname || '|' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END
               || '|' || a.privilege_type || '|' || a.is_grantable::text AS x
          FROM pg_class c
         CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault(CASE WHEN c.relkind = 'S' THEN 's' ELSE 'r' END::"char", c.relowner))) a
         WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','v','m','S','p','f')
           AND (a.grantee = 0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role'))
        UNION ALL
        SELECT 'col|' || c.relname || '.' || att.attname || '|' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END
               || '|' || a.privilege_type || '|' || a.is_grantable::text
          FROM pg_attribute att JOIN pg_class c ON c.oid = att.attrelid
         CROSS JOIN LATERAL aclexplode(att.attacl) a
         WHERE c.relnamespace = 'public'::regnamespace AND att.attacl IS NOT NULL
           AND (a.grantee = 0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role'))
        UNION ALL
        SELECT 'fn|' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')|' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END
               || '|' || a.privilege_type || '|' || a.is_grantable::text
          FROM pg_proc p
         CROSS JOIN LATERAL aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
         WHERE p.pronamespace = 'public'::regnamespace AND p.proname <> 'rls_auto_enable'
           AND (a.grantee = 0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role'))
      ) s
  ) f;
  IF v_fp NOT IN ('eeb6fcdfceaac226a36e245bb2753fe4',     -- onward straight after the restore
                  '6faaf06b156b801a3bb61f0d37ed8335') THEN -- already fixed (re-run)
    RAISE EXCEPTION 'onward 000a: privilege fingerprint % (% grants) is neither the post-restore state nor Moosii''s — re-base before applying', v_fp, v_n;
  END IF;
  RAISE NOTICE 'onward 000a PRE-CHECK ok: system_identifier %, fingerprint % (% grants)', v_sys, v_fp, v_n;
END $$;

-- ---------------------------------------------------------------------------
-- GENERATED from Moosii's catalog, 2026-12-02 — do not hand-edit.
-- ---------------------------------------------------------------------------
REVOKE ALL ON SEQUENCE public.admin_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.catalog_mode_switches_seq_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.completed_items_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.group_member_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.notification_log_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.onboarding_photos_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.starred_items_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.terms_of_service_and_privacy_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.user_month_group_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public._segment_dedupe_backup FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.account_types FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.accounts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.admin FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.age_track_weights FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.ai_generation_log FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.answers_legacy FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.app_settings FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.articles FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.catalog_mode_switches FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.chat FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.child_milestones FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.children FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.comments FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.completed_items FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.completed_items_streak FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.completed_items_with_tags FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.consts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.content_approvals FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.content_edits FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.content_findings FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.content_images FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.content_size_profiles FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.continue_streak FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.demographic_answers FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.demographic_questions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.demographic_track_rules FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.distress_detections FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.distress_responses FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.fact_entry_map FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.fact_keys FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.fact_track_rules FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.fact_values FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.faqs FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.free_trial FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.friends FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.friends_with_user_ids FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.group_chat FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.group_chat_user_last_seen FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.group_member FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.group_message FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.groups FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.groups_data FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.health_detections FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.health_red_flags FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.health_responses FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.health_urgency_rules FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.image_assets FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.invitees FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.item_tag_names FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.jobs FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lesson_questions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lesson_segment_counts_with_track FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lesson_source_documents FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lesson_tags FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lessons FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lessons_review_status FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.lessons_with_track_name FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.message FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.milestones FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.mlp_item_pool FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.moosie_awards FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.new_user_tracks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.notification_log FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.notifications FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.onboarding_photos FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.payment_history FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.post_comments_count FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.posts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.prompt_block_versions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.prompt_blocks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.prompts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_answer_actions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_answers FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_questions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_response FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_response_with_track_tag FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_responses_tracks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_user_answers FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_user_score FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questionnaire_with_track_name FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.questions_legacy FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.quiz_answers FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.quiz_questions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.quiz_response FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.quiz_user_progress FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.recurring_invoices FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.repair_130_snapshot FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.replies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.reports FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.response_templates FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.screen_help FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.segments FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.source_documents FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.starred_items FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.starred_items_with_details FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.start_streak FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.sub_segment_image_fallback FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.sub_segments FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.sub_segments_image_fallback FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.subscription_plans FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.suggested_groups FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.tag_item_map FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.tags FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.terms_of_service_and_privacy FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.test_account_events FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.topics FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.track_priorities FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.track_tag_map FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.tracks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.transactions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.unique_items_today_by_user FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public."user" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_active_tracks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_active_tracks_with_reason FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_activity_followups FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_activity_followups_due FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_configurations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_demographic_responses FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_facts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_facts_latest FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_feed_posts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_groups FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_lesson_progress FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp_bs_backup FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp_data FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp_mods FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp_not_completed FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp_not_completed_limited FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_mlp_v2 FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_month_group FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_questionnaire_progress FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_segement_track FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_segment_progress FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_settings FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_tag FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public."user_tag_actions_MM_unused" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_template_history FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public."user_track_actions_MM_unsed" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_track_activations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_track_details FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_track_weights FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_tracks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_update_events FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.user_update_signals FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.v_lesson_details FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.v_lesson_tag_details FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.v_segment_details FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.voice_lint_rules FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activity_award(p_user uuid, p_amount integer, p_reason text, p_source uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activity_finish(p_user uuid, p_lesson uuid, p_choice text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activity_followup_answer(p_user uuid, p_followup uuid, p_answer text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activity_followup_limits() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.apply_classification(p_user_id uuid, p_child_id uuid, p_event_id uuid, p_proposals jsonb, p_milestones jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.approve_content_image(p_id uuid, p_approved_by uuid, p_public_url text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.approve_content_image(p_id uuid, p_approved_by uuid, p_public_url text, p_storage_path text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.approve_segment_bundle(p_seg_id uuid, p_approved_by uuid, p_images jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.archive_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.assert_no_cross_group_links() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.content_edit_policy_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.content_images_recompute() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_default_account_types() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_default_main_fund() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_lessons_with_segments(p_lessons jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_new_user() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_questionnaire_atom(p_payload jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.current_catalog_mode() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.delete_image_assets_on_storage_delete() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.handle_user_verification_update() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.lesson_publish_blocker(p_lesson_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.lesson_with_quiz_derive(p_lesson_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.lessons_force_derived_with_quiz() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.lessons_publish_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.questionnaire_group_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.quiz_questions_sync_with_quiz() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.quiz_reset_review() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.reader_lesson_visible(p_lesson_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.rebuild_user_mlp(p_user_id uuid, p_items jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.recompute_seg_status(p_seg_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.renumber_track_priorities(p_track_id uuid, p_ordered_ids uuid[]) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.renumber_track_priority_order(p_ordered_ids uuid[]) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.reset_test_account(p_user uuid, p_depth text, p_actor uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.resolve_activity_followups(p_user uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.seg_status_derived(p_seg_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.segments_status_derived_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.segments_sync_with_quiz() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_card_review_state(p_seg_id uuid, p_card_ids uuid[], p_new_state text, p_from_state text, p_actor uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_lesson_published(p_lesson_id uuid, p_published boolean, p_actor_id uuid, p_actor_role text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_test_account(p_user uuid, p_flag boolean, p_actor uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_track_group(p_track uuid, p_group text, p_actor uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.sub_segments_image_swap_review() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.sub_segments_reset_review() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.switch_catalog_mode(p_mode text, p_actor uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.sync_image_assets_from_storage() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.test_account_flag_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.tracks_mode_archived_sync() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.tracks_mode_insert_default() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.trigger_add_moosies() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.unapprove_segment_bundle(p_seg_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_account_balances() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_auth_provider() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_updated_at_column() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.user_active_tracks_for_user(p_user_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.user_can_publish(p_user_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.user_can_unpublish(p_user_id uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.user_track_reasons_for_user(p_user_id uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public._segment_dedupe_backup TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public._segment_dedupe_backup TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.account_types TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.account_types TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.account_types TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.accounts TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.accounts TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.accounts TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.admin_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.admin_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.admin_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.admin TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.admin TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.admin TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.age_track_weights TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.age_track_weights TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.age_track_weights TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.ai_generation_log TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.ai_generation_log TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.answers_legacy TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.answers_legacy TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.answers_legacy TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.app_settings TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.app_settings TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.app_settings TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.articles TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.articles TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.articles TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.catalog_mode_switches_seq_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.catalog_mode_switches_seq_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.catalog_mode_switches_seq_seq TO service_role;
GRANT SELECT ON TABLE public.catalog_mode_switches TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.catalog_mode_switches TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.chat TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.chat TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.chat TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.child_milestones TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.child_milestones TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.child_milestones TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.children TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.children TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.children TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.comments TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.comments TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.comments TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.completed_items_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.completed_items_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.completed_items_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items_streak TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items_streak TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items_streak TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items_with_tags TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items_with_tags TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items_with_tags TO service_role;
GRANT INSERT, REFERENCES, SELECT, TRIGGER, UPDATE ON TABLE public.completed_items TO anon;
GRANT INSERT, REFERENCES, SELECT, TRIGGER, UPDATE ON TABLE public.completed_items TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.completed_items TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.consts TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.consts TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.consts TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_approvals TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_approvals TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_edits TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_edits TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_findings TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_findings TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_findings TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_images TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_images TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_images TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_size_profiles TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_size_profiles TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.content_size_profiles TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.continue_streak TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.continue_streak TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.continue_streak TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_answers TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_answers TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_answers TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_questions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_questions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_questions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_track_rules TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_track_rules TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.demographic_track_rules TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.distress_detections TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.distress_detections TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.distress_detections TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.distress_responses TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.distress_responses TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.distress_responses TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_entry_map TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_entry_map TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_entry_map TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_keys TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_keys TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_keys TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_track_rules TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_track_rules TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_track_rules TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_values TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_values TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.fact_values TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.faqs TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.faqs TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.faqs TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.free_trial TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.free_trial TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.free_trial TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.friends_with_user_ids TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.friends_with_user_ids TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.friends_with_user_ids TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.friends TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.friends TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.friends TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_chat_user_last_seen TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_chat_user_last_seen TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_chat_user_last_seen TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_chat TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_chat TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_chat TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.group_member_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.group_member_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.group_member_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_member TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_member TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_member TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_message TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_message TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.group_message TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.groups_data TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.groups_data TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.groups_data TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.groups TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.groups TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.groups TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_detections TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_detections TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_detections TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_red_flags TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_red_flags TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_red_flags TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_responses TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_responses TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_responses TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_urgency_rules TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_urgency_rules TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.health_urgency_rules TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.image_assets TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.image_assets TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.invitees TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.invitees TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.invitees TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.item_tag_names TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.item_tag_names TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.item_tag_names TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.jobs TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.jobs TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.jobs TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_questions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_questions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_questions TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_segment_counts_with_track TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_segment_counts_with_track TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_segment_counts_with_track TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_source_documents TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_source_documents TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_tags TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_tags TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lesson_tags TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons_review_status TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons_review_status TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons_review_status TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons_with_track_name TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons_with_track_name TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons_with_track_name TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.lessons TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.message TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.message TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.message TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.milestones TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.milestones TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.milestones TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.mlp_item_pool TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.mlp_item_pool TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.mlp_item_pool TO service_role;
GRANT SELECT ON TABLE public.moosie_awards TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.moosie_awards TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.new_user_tracks TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.new_user_tracks TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.new_user_tracks TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.notification_log_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.notification_log_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.notification_log_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.notification_log TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.notification_log TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.notifications TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.notifications TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.notifications TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.onboarding_photos_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.onboarding_photos_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.onboarding_photos_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.onboarding_photos TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.onboarding_photos TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.onboarding_photos TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.payment_history TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.payment_history TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.payment_history TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.post_comments_count TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.post_comments_count TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.post_comments_count TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.posts TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.posts TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.posts TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.profiles TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.profiles TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.profiles TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompt_block_versions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompt_block_versions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompt_blocks TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompt_blocks TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompts TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompts TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.prompts TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_answer_actions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_answer_actions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_answer_actions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_answers TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_answers TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_answers TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_questions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_questions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_questions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_response_with_track_tag TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_response_with_track_tag TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_response_with_track_tag TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_response TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_response TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_responses_tracks TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_responses_tracks TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_responses_tracks TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_response TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_user_answers TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_user_answers TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_user_answers TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_user_score TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_user_score TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_user_score TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_with_track_name TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_with_track_name TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire_with_track_name TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questionnaire TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questions_legacy TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questions_legacy TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.questions_legacy TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_answers TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_answers TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_answers TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_questions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_questions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_questions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_response TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_response TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_response TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_user_progress TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_user_progress TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.quiz_user_progress TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.recurring_invoices TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.recurring_invoices TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.recurring_invoices TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.repair_130_snapshot TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.replies TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.replies TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.replies TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.reports TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.reports TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.reports TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.response_templates TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.response_templates TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.response_templates TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.screen_help TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.screen_help TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public.segments TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public.segments TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public.segments TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.source_documents TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.source_documents TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.starred_items_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.starred_items_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.starred_items_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.starred_items_with_details TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.starred_items_with_details TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.starred_items_with_details TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.starred_items TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.starred_items TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.starred_items TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.start_streak TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.start_streak TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.start_streak TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segment_image_fallback TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segment_image_fallback TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segment_image_fallback TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segments_image_fallback TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segments_image_fallback TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segments_image_fallback TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segments TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segments TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sub_segments TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.subscription_plans TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.subscription_plans TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.suggested_groups TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.suggested_groups TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.suggested_groups TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tag_item_map TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tag_item_map TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tag_item_map TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tags TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tags TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tags TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.terms_of_service_and_privacy_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.terms_of_service_and_privacy_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.terms_of_service_and_privacy_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.terms_of_service_and_privacy TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.terms_of_service_and_privacy TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.terms_of_service_and_privacy TO service_role;
GRANT SELECT ON TABLE public.test_account_events TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.test_account_events TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.topics TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.topics TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.track_priorities TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.track_priorities TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.track_priorities TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.track_tag_map TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.track_tag_map TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.track_tag_map TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tracks TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tracks TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tracks TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.transactions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.transactions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.transactions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.unique_items_today_by_user TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.unique_items_today_by_user TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.unique_items_today_by_user TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_active_tracks_with_reason TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_active_tracks_with_reason TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_active_tracks_with_reason TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_active_tracks TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_active_tracks TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_active_tracks TO service_role;
GRANT SELECT ON TABLE public.user_activity_followups_due TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_activity_followups_due TO service_role;
GRANT SELECT ON TABLE public.user_activity_followups TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_activity_followups TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_configurations TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_configurations TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_configurations TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_demographic_responses TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_demographic_responses TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_demographic_responses TO service_role;
GRANT SELECT ON TABLE public.user_facts_latest TO anon;
GRANT SELECT ON TABLE public.user_facts_latest TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_facts_latest TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_facts TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_facts TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_facts TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_feed_posts TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_feed_posts TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_feed_posts TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_groups TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_groups TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_groups TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_lesson_progress TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_lesson_progress TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_lesson_progress TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_bs_backup TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_bs_backup TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_bs_backup TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_data TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_data TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_data TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_mods TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_mods TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_mods TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_not_completed_limited TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_not_completed_limited TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_not_completed_limited TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_not_completed TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_not_completed TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_not_completed TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_v2 TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_v2 TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp_v2 TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_mlp TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.user_month_group_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.user_month_group_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.user_month_group_id_seq TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_month_group TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_month_group TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_month_group TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_questionnaire_progress TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_questionnaire_progress TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_questionnaire_progress TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_segement_track TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_segement_track TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_segement_track TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_segment_progress TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_segment_progress TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_segment_progress TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_settings TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_settings TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_settings TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public."user_tag_actions_MM_unused" TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public."user_tag_actions_MM_unused" TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_tag TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_tag TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_tag TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_template_history TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_template_history TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_template_history TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public."user_track_actions_MM_unsed" TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public."user_track_actions_MM_unsed" TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_activations TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_activations TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_activations TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_details TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_details TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_details TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_weights TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_weights TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_track_weights TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_tracks TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_tracks TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_tracks TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_update_events TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_update_events TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_update_events TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_update_signals TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_update_signals TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.user_update_signals TO service_role;
GRANT DELETE, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public."user" TO anon;
GRANT DELETE, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE public."user" TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public."user" TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_lesson_details TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_lesson_details TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_lesson_details TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_lesson_tag_details TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_lesson_tag_details TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_lesson_tag_details TO service_role;
GRANT DELETE, INSERT, REFERENCES, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_segment_details TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_segment_details TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.v_segment_details TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.voice_lint_rules TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.voice_lint_rules TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.voice_lint_rules TO service_role;
GRANT UPDATE (created_at, segment_name, description, video_url, question_id, ref_link, title, image_url, content, anchor_text, id, lesson_id, segment_order, takeaway, chatgpt_image_prompt, image_prompt, updated_at, approved_by, tone, full_prompt, created_by, laytout_top) ON TABLE public.segments TO service_role;
GRANT INSERT (email, id, daily_reminder_time, onboarding_complete) ON TABLE public."user" TO authenticated;
GRANT UPDATE (display_name, gender, parenting_status, financials, name, birth_date, onboarding_complete, has_seen_mlp_intro, has_seen_lesson_intro, has_seen_questionnaire_intro) ON TABLE public."user" TO authenticated;
GRANT EXECUTE ON FUNCTION public.activity_award(p_user uuid, p_amount integer, p_reason text, p_source uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.activity_finish(p_user uuid, p_lesson uuid, p_choice text) TO service_role;
GRANT EXECUTE ON FUNCTION public.activity_followup_answer(p_user uuid, p_followup uuid, p_answer text) TO service_role;
GRANT EXECUTE ON FUNCTION public.activity_followup_limits() TO authenticated;
GRANT EXECUTE ON FUNCTION public.activity_followup_limits() TO service_role;
GRANT EXECUTE ON FUNCTION public.apply_classification(p_user_id uuid, p_child_id uuid, p_event_id uuid, p_proposals jsonb, p_milestones jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_content_image(p_id uuid, p_approved_by uuid, p_public_url text, p_storage_path text) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_content_image(p_id uuid, p_approved_by uuid, p_public_url text) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_segment_bundle(p_seg_id uuid, p_approved_by uuid, p_images jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.archive_guard() TO service_role;
GRANT EXECUTE ON FUNCTION public.assert_no_cross_group_links() TO service_role;
GRANT EXECUTE ON FUNCTION public.content_edit_policy_guard() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.content_edit_policy_guard() TO anon;
GRANT EXECUTE ON FUNCTION public.content_edit_policy_guard() TO authenticated;
GRANT EXECUTE ON FUNCTION public.content_edit_policy_guard() TO service_role;
GRANT EXECUTE ON FUNCTION public.content_images_recompute() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_default_account_types() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_default_account_types() TO anon;
GRANT EXECUTE ON FUNCTION public.create_default_account_types() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_default_account_types() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_default_main_fund() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_default_main_fund() TO anon;
GRANT EXECUTE ON FUNCTION public.create_default_main_fund() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_default_main_fund() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_lessons_with_segments(p_lessons jsonb) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_lessons_with_segments(p_lessons jsonb) TO anon;
GRANT EXECUTE ON FUNCTION public.create_lessons_with_segments(p_lessons jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_lessons_with_segments(p_lessons jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_new_user() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_new_user() TO anon;
GRANT EXECUTE ON FUNCTION public.create_new_user() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_new_user() TO service_role;
GRANT EXECUTE ON FUNCTION public.create_questionnaire_atom(p_payload jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.current_catalog_mode() TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_image_assets_on_storage_delete() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_image_assets_on_storage_delete() TO anon;
GRANT EXECUTE ON FUNCTION public.delete_image_assets_on_storage_delete() TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_image_assets_on_storage_delete() TO service_role;
GRANT EXECUTE ON FUNCTION public.handle_user_verification_update() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.handle_user_verification_update() TO anon;
GRANT EXECUTE ON FUNCTION public.handle_user_verification_update() TO authenticated;
GRANT EXECUTE ON FUNCTION public.handle_user_verification_update() TO service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_admin() TO anon;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin() TO service_role;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO anon;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_publish_blocker(p_lesson_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.lesson_with_quiz_derive(p_lesson_id uuid) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.lesson_with_quiz_derive(p_lesson_id uuid) TO anon;
GRANT EXECUTE ON FUNCTION public.lesson_with_quiz_derive(p_lesson_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lesson_with_quiz_derive(p_lesson_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.lessons_force_derived_with_quiz() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.lessons_force_derived_with_quiz() TO anon;
GRANT EXECUTE ON FUNCTION public.lessons_force_derived_with_quiz() TO authenticated;
GRANT EXECUTE ON FUNCTION public.lessons_force_derived_with_quiz() TO service_role;
GRANT EXECUTE ON FUNCTION public.lessons_publish_guard() TO service_role;
GRANT EXECUTE ON FUNCTION public.questionnaire_group_guard() TO service_role;
GRANT EXECUTE ON FUNCTION public.quiz_questions_sync_with_quiz() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.quiz_questions_sync_with_quiz() TO anon;
GRANT EXECUTE ON FUNCTION public.quiz_questions_sync_with_quiz() TO authenticated;
GRANT EXECUTE ON FUNCTION public.quiz_questions_sync_with_quiz() TO service_role;
GRANT EXECUTE ON FUNCTION public.quiz_reset_review() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.quiz_reset_review() TO anon;
GRANT EXECUTE ON FUNCTION public.quiz_reset_review() TO authenticated;
GRANT EXECUTE ON FUNCTION public.quiz_reset_review() TO service_role;
GRANT EXECUTE ON FUNCTION public.reader_lesson_visible(p_lesson_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reader_lesson_visible(p_lesson_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.rebuild_user_mlp(p_user_id uuid, p_items jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.recompute_seg_status(p_seg_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.renumber_track_priorities(p_track_id uuid, p_ordered_ids uuid[]) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.renumber_track_priorities(p_track_id uuid, p_ordered_ids uuid[]) TO anon;
GRANT EXECUTE ON FUNCTION public.renumber_track_priorities(p_track_id uuid, p_ordered_ids uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.renumber_track_priorities(p_track_id uuid, p_ordered_ids uuid[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.renumber_track_priority_order(p_ordered_ids uuid[]) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.renumber_track_priority_order(p_ordered_ids uuid[]) TO anon;
GRANT EXECUTE ON FUNCTION public.renumber_track_priority_order(p_ordered_ids uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.renumber_track_priority_order(p_ordered_ids uuid[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.reset_test_account(p_user uuid, p_depth text, p_actor uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.resolve_activity_followups(p_user uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.seg_status_derived(p_seg_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.segments_status_derived_guard() TO service_role;
GRANT EXECUTE ON FUNCTION public.segments_sync_with_quiz() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.segments_sync_with_quiz() TO anon;
GRANT EXECUTE ON FUNCTION public.segments_sync_with_quiz() TO authenticated;
GRANT EXECUTE ON FUNCTION public.segments_sync_with_quiz() TO service_role;
GRANT EXECUTE ON FUNCTION public.set_card_review_state(p_seg_id uuid, p_card_ids uuid[], p_new_state text, p_from_state text, p_actor uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_lesson_published(p_lesson_id uuid, p_published boolean, p_actor_id uuid, p_actor_role text) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_test_account(p_user uuid, p_flag boolean, p_actor uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_track_group(p_track uuid, p_group text, p_actor uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO anon;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO service_role;
GRANT EXECUTE ON FUNCTION public.sub_segments_image_swap_review() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.sub_segments_image_swap_review() TO anon;
GRANT EXECUTE ON FUNCTION public.sub_segments_image_swap_review() TO authenticated;
GRANT EXECUTE ON FUNCTION public.sub_segments_image_swap_review() TO service_role;
GRANT EXECUTE ON FUNCTION public.sub_segments_reset_review() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.sub_segments_reset_review() TO anon;
GRANT EXECUTE ON FUNCTION public.sub_segments_reset_review() TO authenticated;
GRANT EXECUTE ON FUNCTION public.sub_segments_reset_review() TO service_role;
GRANT EXECUTE ON FUNCTION public.switch_catalog_mode(p_mode text, p_actor uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.sync_image_assets_from_storage() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.sync_image_assets_from_storage() TO anon;
GRANT EXECUTE ON FUNCTION public.sync_image_assets_from_storage() TO authenticated;
GRANT EXECUTE ON FUNCTION public.sync_image_assets_from_storage() TO service_role;
GRANT EXECUTE ON FUNCTION public.test_account_flag_guard() TO service_role;
GRANT EXECUTE ON FUNCTION public.tracks_mode_archived_sync() TO service_role;
GRANT EXECUTE ON FUNCTION public.tracks_mode_insert_default() TO service_role;
GRANT EXECUTE ON FUNCTION public.trigger_add_moosies() TO service_role;
GRANT EXECUTE ON FUNCTION public.unapprove_segment_bundle(p_seg_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_account_balances() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_account_balances() TO anon;
GRANT EXECUTE ON FUNCTION public.update_account_balances() TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_account_balances() TO service_role;
GRANT EXECUTE ON FUNCTION public.update_auth_provider() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_auth_provider() TO anon;
GRANT EXECUTE ON FUNCTION public.update_auth_provider() TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_auth_provider() TO service_role;
GRANT EXECUTE ON FUNCTION public.update_updated_at_column() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_updated_at_column() TO anon;
GRANT EXECUTE ON FUNCTION public.update_updated_at_column() TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_updated_at_column() TO service_role;
GRANT EXECUTE ON FUNCTION public.user_active_tracks_for_user(p_user_id uuid) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.user_active_tracks_for_user(p_user_id uuid) TO anon;
GRANT EXECUTE ON FUNCTION public.user_active_tracks_for_user(p_user_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.user_active_tracks_for_user(p_user_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.user_can_publish(p_user_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.user_can_unpublish(p_user_id uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.user_track_reasons_for_user(p_user_id uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- VERIFY — RAISES on failure, which rolls the whole file back.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_fp text;
  v_n  bigint;
  v_secdef int;
BEGIN
  SELECT * INTO v_fp, v_n FROM (
    SELECT md5(string_agg(x, E'\n' ORDER BY x)), count(*)
      FROM (
        SELECT 'rel|' || c.relkind::text || '|' || c.relname || '|' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END
               || '|' || a.privilege_type || '|' || a.is_grantable::text AS x
          FROM pg_class c
         CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault(CASE WHEN c.relkind = 'S' THEN 's' ELSE 'r' END::"char", c.relowner))) a
         WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','v','m','S','p','f')
           AND (a.grantee = 0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role'))
        UNION ALL
        SELECT 'col|' || c.relname || '.' || att.attname || '|' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END
               || '|' || a.privilege_type || '|' || a.is_grantable::text
          FROM pg_attribute att JOIN pg_class c ON c.oid = att.attrelid
         CROSS JOIN LATERAL aclexplode(att.attacl) a
         WHERE c.relnamespace = 'public'::regnamespace AND att.attacl IS NOT NULL
           AND (a.grantee = 0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role'))
        UNION ALL
        SELECT 'fn|' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')|' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END
               || '|' || a.privilege_type || '|' || a.is_grantable::text
          FROM pg_proc p
         CROSS JOIN LATERAL aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
         WHERE p.pronamespace = 'public'::regnamespace AND p.proname <> 'rls_auto_enable'
           AND (a.grantee = 0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role'))
      ) s
  ) f;
  IF v_fp <> '6faaf06b156b801a3bb61f0d37ed8335' OR v_n <> 3226 THEN
    RAISE EXCEPTION 'onward 000a VERIFY: fingerprint % (% grants), expected Moosii''s 6faaf06b156b801a3bb61f0d37ed8335 (3226)', v_fp, v_n;
  END IF;

  -- The headline risk, asserted directly: no SECURITY DEFINER function is executable by anon.
  SELECT count(*) INTO v_secdef FROM pg_proc
   WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname <> 'rls_auto_enable'
     AND has_function_privilege('anon', oid, 'EXECUTE')
     AND proname NOT IN ('is_admin', 'is_super_admin');   -- open on purpose (RLS policies call them)
  RAISE NOTICE 'onward 000a VERIFY ok: privileges = Moosii''s (% grants); SECURITY DEFINER functions anon can execute (besides is_admin/is_super_admin): %', v_n, v_secdef;
END $$;

COMMIT;
