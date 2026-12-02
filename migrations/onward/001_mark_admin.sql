-- ============================================================================
-- ONWARD 001: Mark's CMS profile on onward — super_admin, NOTHING PUBLISHABLE (D1)
--   *** ONWARD ONLY ***   — DRAFT (pending apply)
-- ============================================================================
-- WHY A SEPARATE STEP: the `user` row needs Mark's auth uid, and he has no onward auth account until
-- he is created in the onward project (Authentication → Users → Add user, auto-confirm). With 000's
-- new_user_trigger in place that creates `public."user"` with role 'user' and every capability false;
-- this file then raises the role. So: 000 → Mark's account → 001.
--
-- WHAT (Mark, 2026-12-02):
--   role                 = 'super_admin'  — catalog mode and test accounts need it (127/128).
--   can_review_editorial = true            — he can move cards draft → editorial_reviewed.
--   can_approve_clinical = false           — D1: nobody on onward can clinically approve, so no
--   can_publish          = false           — D1:   segment reaches 'complete' and no lesson or
--                                               questionnaire can be published through the backend.
--   (Known gaps that bypass the backend — direct PostgREST writes of review_state / is_published by
--   any admin — are recorded in docs/FINDINGS-cancer-backend.md §6 and are out of scope here.)
--
-- HOW (psql only):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -v mark_uid=<Mark's onward auth uid> \
--        -f migrations/onward/001_mark_admin.sql
-- The uid is the only input. No email is written (the repo does not commit account emails).
-- Idempotent: ON CONFLICT (id) DO UPDATE sets the same four values.
-- ============================================================================

BEGIN;

SELECT set_config('onward.mark_uid', :'mark_uid', true);

-- PRE-CHECK
DO $$
DECLARE v text := current_setting('onward.mark_uid');
BEGIN
  IF (SELECT value FROM public.app_settings WHERE key = 'domain') IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 001 is ONWARD ONLY: app_settings.domain is %',
      coalesce((SELECT value FROM public.app_settings WHERE key = 'domain'), '<unset> — run 000 first');
  END IF;
  IF v !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RAISE EXCEPTION 'onward 001: mark_uid % is not a uuid', v;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v::uuid) THEN
    RAISE EXCEPTION 'onward 001: no auth user % on this project — create Mark''s account first', v;
  END IF;
END $$;

-- daily_reminder_time is NOT NULL with no default; create_new_user normally supplies it, so this
-- INSERT branch only runs if the trigger did not (it should have — 000 attached it).
INSERT INTO public."user" (id, role, can_review_editorial, can_approve_clinical, can_publish, daily_reminder_time)
VALUES (current_setting('onward.mark_uid')::uuid, 'super_admin', true, false, false, time '09:00')
ON CONFLICT (id) DO UPDATE
  SET role                 = 'super_admin',
      can_review_editorial = true,
      can_approve_clinical = false,
      can_publish          = false;

-- VERIFY — RAISES on failure (rolls back).
DO $$
DECLARE r record; n_clin int; n_pub int;
BEGIN
  SELECT role, can_review_editorial, can_approve_clinical, can_publish INTO r
    FROM public."user" WHERE id = current_setting('onward.mark_uid')::uuid;
  IF r.role IS DISTINCT FROM 'super_admin' OR r.can_review_editorial IS DISTINCT FROM true
     OR r.can_approve_clinical IS DISTINCT FROM false OR r.can_publish IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'onward 001 VERIFY: Mark''s row is % / % / % / %',
      r.role, r.can_review_editorial, r.can_approve_clinical, r.can_publish;
  END IF;
  -- D1 is a property of the whole project, not just Mark's row.
  SELECT count(*) FILTER (WHERE can_approve_clinical), count(*) FILTER (WHERE can_publish)
    INTO n_clin, n_pub FROM public."user";
  IF n_clin <> 0 OR n_pub <> 0 THEN
    RAISE EXCEPTION 'onward 001 VERIFY: % clinical approver(s) and % publisher(s) on onward — D1 says none', n_clin, n_pub;
  END IF;
  RAISE NOTICE 'onward 001 VERIFY ok: super_admin, editorial only; 0 clinical approvers, 0 publishers';
END $$;

COMMIT;

-- Then: sign in to the onward CMS → any admin screen loads (200, not 403); publishing a lesson or a
-- questionnaire answers 403 publish_not_permitted.
