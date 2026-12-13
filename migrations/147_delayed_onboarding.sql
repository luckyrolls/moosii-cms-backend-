-- ============================================================================
-- 147: delayed onboarding -- ask_on_visit / is_required, user_onboarding_asks,
--      due_onboarding_questions() + mark_onboarding_questions_shown()
--   SHARED (moosii | financial | onward)   -- DRAFT (pending apply)
--   CLASS: *** REVIEW REQUIRED *** -- it GRANTS EXECUTE to `authenticated` on two new
--   SECURITY DEFINER functions, and it REPLACES public.reset_test_account.
-- ============================================================================
-- ALL THREE PROJECTS, ONWARD INCLUDED, GET THE IDENTICAL OBJECTS. There is no per-domain
-- branch anywhere in this file: the new table is empty on apply, the two columns take
-- behaviour-preserving defaults, and the functions are inert until an app calls them.
--
-- WHY (backlog, quoted in Mark's brief 2026-12-13): "Delayed onboarding: each onboarding
-- (demographic) question gets an 'Ask on visit' number set in the CMS (1 = at signup; 2, 3, ...
-- = due from that visit). On a new visit the app asks the database which questions are due and
-- shows them on the home screen."
--
-- DECIDED BY MARK (2026-12-13), and this file is the only place the rules live:
--   * Each question is REQUIRED or SKIPPABLE, per question, set in the CMS.
--   * Questions due on the same visit are shown together, REQUIRED FIRST, then sort_order.
--   * A skippable question can be dismissed ("Not now" later, "Skip" at signup); it returns on
--     the next visit and stops being asked after a limit of tries. ONE global setting, default 3.
--     A skip at signup counts as one try.
--   * A MINIMUM GAP between asks of the same skippable question: onboarding_reask_min_hours,
--     default 20, in HOURS (design-partner review + Mark, 2026-12-13). NOT calendar days: there is
--     no reliable local time zone for a parent, and a UTC day boundary is 7pm US Eastern, so "the
--     next day" would mean "this evening" for much of the audience. WHY IT EXISTS: a visit is one
--     app_open row and 146's rule merges only 30 minutes, so two opens 31 minutes apart are two
--     visits -- without a gap a parent using their phone normally could spend all three tries in
--     about 90 minutes and never see the question again. 0 disables the gap (count-only).
--   * A required question stays due on EVERY visit until answered; the limit never applies.
--   * A VISIT is one app_open row in user_activity_events (146's 30-minute rule already merges
--     repeats). Visit count = the caller's app_open rows. During signup it is 0.
--
-- WHAT IS UNCHANGED, deliberately: answering a question. The app writes
-- user_demographic_responses and calls recompute exactly as signup does today. This file adds NO
-- write path for answers and does not touch how an answer grants a track -- that is still
-- user_demographic_responses -> demographic_track_rules, joined on `dq.is_active`, inside
-- user_active_tracks_for_user (037/074) and user_track_reasons_for_user (119). Those four readers
-- select named columns only, never SELECT *, so the two new columns are invisible to them
-- (measured read-only 2026-12-12). Invariants 1 and 8 are untouched: nothing here is an MLP input.
--
-- THE HOUSE PATTERNS THIS FOLLOWS:
--   * 113 (user_activity_followups) for a backend-only per-user table written only by functions,
--     and for where an ask LIMIT lives: an app_settings row + a key-scoped value CHECK + a
--     SECURITY DEFINER accessor, because app_settings is RLS-on with no policy and no client can
--     read it. followup_max_asks = 2 and followup_grace_days = 14 are read by
--     activity_followup_limits() in ONE call; onboarding_max_asks and onboarding_reask_min_hours
--     are read by onboarding_ask_limits() the same way.
--   * 146 (user_activity_events) for RLS-on-no-policy + revoked client privileges + an
--     `authenticated`-executable SECURITY DEFINER function the APP calls directly on Supabase,
--     and for the exact-md5 reset guard.
--
-- 147 MAKES user_activity_events A SECOND READER. Until now its only reader was
-- GET /users/:user_id/activity (contract 14a). due_onboarding_questions() now counts the caller's
-- app_open rows to get a visit number. That is a COUNT of opens and nothing else: the table still
-- must never feed distress or symptom detection, any clinical inference, or any MLP input. The
-- table comment is rewritten below to say exactly this.
--
-- HOW (psql only, no parameters):
--   psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/147_delayed_onboarding.sql
-- Idempotent: ADD COLUMN IF NOT EXISTS, CREATE TABLE IF NOT EXISTS + shape assertions in the
-- PRE-CHECK, ON CONFLICT DO NOTHING on the setting, CREATE OR REPLACE on the functions.
-- APPLY ORDER: FINANCIAL -> ONWARD -> MOOSII, each on its own go.
--
-- UNDO:
--   DROP FUNCTION public.due_onboarding_questions();
--   DROP FUNCTION public.mark_onboarding_questions_shown(uuid[]);
--   DROP FUNCTION public.onboarding_ask_limits();
--   DROP TABLE public.user_onboarding_asks;
--   ALTER TABLE public.demographic_questions DROP COLUMN ask_on_visit, DROP COLUMN is_required;
--   DELETE FROM public.app_settings WHERE key IN ('onboarding_max_asks', 'onboarding_reask_min_hours');
--   ALTER TABLE public.app_settings DROP CONSTRAINT app_settings_onboarding_positive;
--   ALTER TABLE public.app_settings DROP CONSTRAINT app_settings_onboarding_reask_valid;
--   -- and restore reset_test_account from migration 146 (the body in git is the prior version).
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain  text;
  v_n       int;
  v_cols    int;
  v_md5     text;
  v_applied boolean := false;
  v_fresh   boolean;
BEGIN
  -- The EXACT stored values are lowercase on all three projects (measured read-only 2026-12-11
  -- and again 2026-12-12): 'financial', 'onward', 'moosii'.
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('financial', 'onward', 'moosii') THEN
    RAISE EXCEPTION '147 PRE-CHECK: app_settings.domain is % -- expected financial | onward | moosii. ALL THREE PROJECTS GET THE IDENTICAL OBJECTS; there is no per-domain branch in this file',
      coalesce(quote_literal(v_domain), '(absent)');
  END IF;

  -- FK targets and read targets must exist before anything is created.
  IF to_regclass('auth.users') IS NULL THEN
    RAISE EXCEPTION '147 PRE-CHECK: auth.users is missing -- it is the user_id FK target';
  END IF;
  IF to_regclass('public.demographic_questions') IS NULL OR to_regclass('public.demographic_answers') IS NULL THEN
    RAISE EXCEPTION '147 PRE-CHECK: demographic_questions and/or demographic_answers are missing';
  END IF;
  IF to_regclass('public.user_demographic_responses') IS NULL THEN
    RAISE EXCEPTION '147 PRE-CHECK: user_demographic_responses is missing -- "has the caller answered" is read from it';
  END IF;
  -- 146 is a HARD prerequisite: the visit count IS the app_open row count.
  IF to_regclass('public.user_activity_events') IS NULL THEN
    RAISE EXCEPTION '147 PRE-CHECK: user_activity_events is missing -- apply 146 first; a visit is one app_open row';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema = 'public' AND table_name = 'user' AND column_name = 'onboarding_complete') THEN
    RAISE EXCEPTION '147 PRE-CHECK: public."user".onboarding_complete is missing -- it gates every due question';
  END IF;

  -- Is this the FIRST run? The "every existing row reads 1 / true" assertion in VERIFY is only
  -- meaningful on a fresh add: after the CMS starts setting ask_on_visit = 2 a re-run must still
  -- pass. The flag is carried to VERIFY in a temp table that dies with the transaction.
  v_fresh := NOT EXISTS (SELECT 1 FROM information_schema.columns
                          WHERE table_schema = 'public' AND table_name = 'demographic_questions'
                            AND column_name = 'ask_on_visit');
  CREATE TEMP TABLE _m147_state (fresh boolean NOT NULL) ON COMMIT DROP;
  INSERT INTO _m147_state VALUES (v_fresh);

  -- A half-made table is caught, never silently accepted.
  IF to_regclass('public.user_onboarding_asks') IS NOT NULL THEN
    SELECT count(*) INTO v_cols FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'user_onboarding_asks';
    IF v_cols <> 7 THEN
      RAISE EXCEPTION '147 PRE-CHECK: user_onboarding_asks already exists with % columns, expected 7 -- a 6-column copy is the PRE-REVIEW draft of this file and must not be left in place', v_cols;
    END IF;
  END IF;

  -- THE FUNCTION-REPLACEMENT GUARD (CLAUDE.md): an EXACT md5 of the WHOLE live body, never a
  -- substring. 118 reverted 115 for three days behind a `prosrc LIKE` check that two different
  -- bodies both satisfied. ONE known prior version is accepted -- 146's, measured identical on
  -- financial, onward and Moosii on 2026-12-11 -- and a body already at the NEW md5 is reported
  -- as already applied rather than rewritten.
  SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_n <> 1 THEN
    RAISE EXCEPTION '147 PRE-CHECK: expected exactly 1 public.reset_test_account, found %', v_n;
  END IF;
  SELECT md5(replace(p.prosrc, chr(13), '')) INTO v_md5
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'reset_test_account';
  IF v_md5 = '7ce795a32d42c6b57727bef821f1f4f6' THEN
    v_applied := true;
  ELSIF v_md5 <> '5e8f72b1effdd7f4f7a614886305fa56' THEN
    RAISE EXCEPTION '147 PRE-CHECK: reset_test_account body md5 is % -- expected 5e8f72b1effdd7f4f7a614886305fa56 (146, the only known prior version) or 7ce795a32d42c6b57727bef821f1f4f6 (this file, already applied). REFUSING to overwrite an unknown body',
      v_md5;
  END IF;

  RAISE NOTICE '147 PRE-CHECK ok: domain=%, 146 present, onboarding_complete present; demographic_questions columns %, user_onboarding_asks %, reset_test_account body %',
    v_domain,
    CASE WHEN v_fresh THEN 'being added by this run' ELSE 'ALREADY present (re-run)' END,
    CASE WHEN to_regclass('public.user_onboarding_asks') IS NULL THEN 'absent' ELSE 'already present (shape ok)' END,
    CASE WHEN v_applied THEN 'ALREADY at this file''s md5 (re-run)' ELSE 'is 146''s known version (md5 5e8f72b1effdd7f4f7a614886305fa56)' END;
END
$pre$;

-- ---- 1. the two CMS-set columns on demographic_questions ------------------------------------
-- BOTH DEFAULTS PRESERVE TODAY'S BEHAVIOUR EXACTLY. ask_on_visit = 1 means "at signup", which is
-- what every existing question already is. is_required = true because the app forces an answer at
-- signup today -- and note that NOTHING IN THE DATABASE ENFORCES THAT, now or after this file:
-- user_demographic_responses has no completeness constraint, and the four track readers treat a
-- missing answer as "no tracks from that question", not an error. The invariant lives in
-- moosii-rn. This column records the INTENT so the delayed ask can honour it; it does not become
-- an enforcement point.
ALTER TABLE public.demographic_questions
  ADD COLUMN IF NOT EXISTS ask_on_visit integer NOT NULL DEFAULT 1;
ALTER TABLE public.demographic_questions
  ADD COLUMN IF NOT EXISTS is_required  boolean NOT NULL DEFAULT true;

DO $c$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid = 'public.demographic_questions'::regclass
                    AND conname = 'demographic_questions_ask_on_visit_valid') THEN
    ALTER TABLE public.demographic_questions
      ADD CONSTRAINT demographic_questions_ask_on_visit_valid CHECK (ask_on_visit >= 1);
  END IF;
END $c$;

COMMENT ON COLUMN public.demographic_questions.ask_on_visit IS
  'CMS-set: the visit this question is first due. 1 = at signup (the default, and what every '
  'question was before 147). 2, 3, ... = due from that visit onward. A visit is one app_open row '
  'in user_activity_events; during signup the visit count is 0. NOTE that an UNANSWERED '
  'ask_on_visit = 1 question becomes due again from visit 2 -- due_onboarding_questions uses '
  'greatest(ask_on_visit, 2), because visit 1 is the session in which signup itself happened.';
COMMENT ON COLUMN public.demographic_questions.is_required IS
  'CMS-set: true = the parent must answer; it stays due on EVERY visit until answered and the ask '
  'limit never applies to it. false = skippable ("Not now" / "Skip"); it returns next visit and '
  'stops being asked once shown_count reaches app_settings.onboarding_max_asks. Required '
  'questions sort before skippable ones. Default true preserves pre-147 behaviour; the database '
  'does NOT enforce that an answer exists, before or after 147.';

-- ---- 2. the per-user, per-question ask counter ----------------------------------------------
-- BACKEND/FUNCTION-ONLY, the same posture as user_activity_events (146), distress_detections and
-- symptom_detections: RLS on with NO policy, client table privileges revoked, written only by
-- mark_onboarding_questions_shown() below. The app never reads it -- it reads
-- due_onboarding_questions(), which has already applied the limit.
CREATE TABLE IF NOT EXISTS public.user_onboarding_asks (
  -- auth.users, not public."user": the house convention (076/113/144/146) for a per-user FK that
  -- must cover every signed-in user, because public."user" only PARTIALLY covers the auth-uid
  -- space and a parent with no profile row is still a real auth.uid().
  user_id          uuid        NOT NULL REFERENCES auth.users(id)                  ON DELETE CASCADE,
  question_id      uuid        NOT NULL REFERENCES public.demographic_questions(id) ON DELETE CASCADE,
  shown_count      integer     NOT NULL DEFAULT 0,
  -- The visit on which this question was last shown. NOT NULL with no default: every writer
  -- supplies it from the live visit count, so there is no "unknown visit" state.
  last_shown_visit integer     NOT NULL,
  -- WHEN it was last shown, for the minimum gap. NOT NULL with no default, like last_shown_visit:
  -- every writer supplies server now(), so there is no "shown at an unknown time" state. The gap is
  -- measured from THIS, not from created_at, so it moves with every counted show.
  last_shown_at    timestamptz NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT user_onboarding_asks_pkey PRIMARY KEY (user_id, question_id),
  CONSTRAINT user_onboarding_asks_shown_count_valid      CHECK (shown_count >= 0),
  CONSTRAINT user_onboarding_asks_last_shown_visit_valid CHECK (last_shown_visit >= 0)
  -- No CHECK on last_shown_at: it is always server now() from the function, never a parameter.
);

COMMENT ON TABLE public.user_onboarding_asks IS
  'One row per (user, demographic question): how many times a delayed onboarding question has been '
  'SHOWN to that parent, and on which visit it was last shown (147). Written ONLY by '
  'mark_onboarding_questions_shown() (SECURITY DEFINER, EXECUTE authenticated); RLS on with NO '
  'policy, and the client holds no table privileges. It counts SHOWS, never answers -- answers '
  'live in user_demographic_responses and are untouched by this table. Cleared at BOTH '
  'test-account reset depths. Not an MLP input, and never a clinical signal.';
COMMENT ON COLUMN public.user_onboarding_asks.shown_count IS
  'Times shown, including a "Skip" at signup (visit count 0), which counts as one try. Compared '
  'against app_settings.onboarding_max_asks for SKIPPABLE questions only; a required question is '
  'never withheld for having been shown too often.';
COMMENT ON COLUMN public.user_onboarding_asks.last_shown_at IS
  'SERVER timestamp of the last counted show. The MINIMUM GAP for a skippable question is measured '
  'from here: due_onboarding_questions withholds it until now() - last_shown_at >= '
  'app_settings.onboarding_reask_min_hours. Hours, not calendar days, because a parent has no '
  'reliable local time zone here and a UTC day boundary is 7pm US Eastern. Required questions '
  'ignore it, and so does a question that has never been shown.';
COMMENT ON COLUMN public.user_onboarding_asks.last_shown_visit IS
  'The visit count at the last show. due_onboarding_questions excludes a question whose '
  'last_shown_visit equals the current visit count, which is what stops the same visit asking '
  'twice; a signup skip records 0 here, so the question is due again from visit 2.';

-- The PRIMARY KEY (user_id, question_id) is the only index needed: every read and every write is
-- keyed by the caller, and the leading column serves the per-user lookup on its own.
ALTER TABLE public.user_onboarding_asks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.user_onboarding_asks FROM PUBLIC, anon, authenticated;
-- service_role for parity with every other backend-only table (144/146): the functions do not need
-- it (SECURITY DEFINER runs as the owner), but a future backend reader or teardown would.
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_onboarding_asks TO service_role;

-- ---- 3. the limit, where the follow-up limit lives ------------------------------------------
-- 113 put followup_max_asks / followup_grace_days in app_settings behind a key-scoped value CHECK
-- and read them through a SECURITY DEFINER accessor, because app_settings is RLS-on with NO policy
-- and no client can read it. This is the same arrangement for one key.
INSERT INTO public.app_settings (key, value) VALUES
  ('onboarding_max_asks', '3'), ('onboarding_reask_min_hours', '20')
ON CONFLICT (key) DO NOTHING;

DO $s$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.app_settings'::regclass
                  AND conname = 'app_settings_onboarding_positive') THEN
    -- Its OWN named constraint rather than widening 113's app_settings_followup_positive: the two
    -- families of limit are unrelated and must stay independently changeable.
    ALTER TABLE public.app_settings ADD CONSTRAINT app_settings_onboarding_positive
      CHECK (key <> 'onboarding_max_asks' OR value ~ '^[1-9][0-9]*$');
  END IF;
  -- A SECOND constraint because this key allows ZERO (0 disables the gap) and the one above does
  -- not. Exactly how 113 splits app_settings_followup_positive from app_settings_followup_bonus_valid.
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.app_settings'::regclass
                  AND conname = 'app_settings_onboarding_reask_valid') THEN
    ALTER TABLE public.app_settings ADD CONSTRAINT app_settings_onboarding_reask_valid
      CHECK (key <> 'onboarding_reask_min_hours' OR value ~ '^(0|[1-9][0-9]*)$');
  END IF;
END $s$;

-- THE ACCESSOR SHAPE, chosen now that there are TWO settings: ONE function returning BOTH, which is
-- exactly activity_followup_limits() (113) -- `RETURNS TABLE (max_asks, grace_days)`, read in one
-- call. The pre-review draft of this file had a scalar onboarding_ask_limit(), which only fitted
-- while there was one setting; two scalars would mean two SECURITY DEFINER functions and two
-- grants for one concept. It stays `EXECUTE service_role` only -- narrower than
-- activity_followup_limits(), which also grants `authenticated` because its DUE VIEW cross-joins it
-- as the invoking client. Here the only caller is due_onboarding_questions(), which runs as the
-- owner, so per 094's rule the client is granted nothing: it asks for questions, not for limits.
--
-- The DROP is defensive only: the scalar never shipped (147 was applied nowhere before this
-- revision), but if a pre-review copy of this file was ever run by hand, the stale function would
-- otherwise sit there executable.
DROP FUNCTION IF EXISTS public.onboarding_ask_limit();

CREATE OR REPLACE FUNCTION public.onboarding_ask_limits()
 RETURNS TABLE (max_asks integer, reask_min_hours integer)
 LANGUAGE sql STABLE SECURITY DEFINER
 SET search_path = public, pg_temp
AS $lim$
  SELECT (SELECT value::int FROM public.app_settings WHERE key = 'onboarding_max_asks'),
         (SELECT value::int FROM public.app_settings WHERE key = 'onboarding_reask_min_hours')
$lim$;
REVOKE ALL ON FUNCTION public.onboarding_ask_limits() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.onboarding_ask_limits() TO service_role;
COMMENT ON FUNCTION public.onboarding_ask_limits() IS
  'The two global delayed-onboarding settings, read in one call the way 113 reads followup_max_asks '
  '/ followup_grace_days: max_asks (app_settings.onboarding_max_asks, default 3) and '
  'reask_min_hours (onboarding_reask_min_hours, default 20; 0 disables the gap). SECURITY DEFINER, '
  'because app_settings is RLS-on with no policy. BOTH apply to SKIPPABLE questions only. '
  'Migration 147.';

-- ---- 4. the reader the app calls on every visit ---------------------------------------------
-- The app calls it directly on Supabase:
--   supabase.rpc('due_onboarding_questions')
-- and shows the rows IN THE ORDER RETURNED: required first, then sort_order.
CREATE OR REPLACE FUNCTION public.due_onboarding_questions()
RETURNS TABLE (question_id uuid, is_required boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $due$
DECLARE
  v_user     uuid;
  v_visits   integer;
  v_limit    integer;
  v_hours    integer;
  v_complete boolean;
BEGIN
  -- The caller is the token, never a parameter (invariant 7's spirit). `auth` is schema-qualified
  -- because search_path is pinned to public.
  v_user := auth.uid();
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'onboarding:no_user: due_onboarding_questions requires a signed-in caller'
      USING ERRCODE = '28000';
  END IF;

  -- GATE 1: signup must be finished. A parent mid-signup is being asked everything by the signup
  -- flow itself; nothing is "delayed" until that is done. A caller with NO public."user" row
  -- (possible: the profile row is created by a trigger, and the FK here is auth.users) returns
  -- nothing rather than raising -- there is no onboarding state to act on.
  SELECT u.onboarding_complete INTO v_complete FROM public."user" u WHERE u.id = v_user;
  IF NOT coalesce(v_complete, false) THEN
    RETURN;
  END IF;

  -- THE VISIT COUNT: app_open rows for this caller (146). The 30-minute rule in
  -- log_activity_event already merges repeats within a session, so this is a count of sessions,
  -- not of launches. During signup it is 0. This is a COUNT of opens and nothing more -- 147 reads
  -- the activity log only for this number.
  SELECT count(*) INTO v_visits
    FROM public.user_activity_events e
   WHERE e.user_id = v_user AND e.event_type = 'app_open';

  -- BOTH settings must EXIST. No fallback number in code (CLAUDE.md, the grounding-cap rule): a
  -- missing setting is a configuration fault that would otherwise silently stop every skippable
  -- question from ever being asked again (max_asks) or silently remove the gap (reask_min_hours).
  SELECT l.max_asks, l.reask_min_hours INTO v_limit, v_hours FROM public.onboarding_ask_limits() l;
  IF v_limit IS NULL THEN
    RAISE EXCEPTION 'onboarding:limit_missing: app_settings.onboarding_max_asks is absent'
      USING ERRCODE = '22023';
  END IF;
  IF v_hours IS NULL THEN
    RAISE EXCEPTION 'onboarding:reask_gap_missing: app_settings.onboarding_reask_min_hours is absent'
      USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT q.id, q.is_required
    FROM public.demographic_questions q
    LEFT JOIN public.user_onboarding_asks a
           ON a.user_id = v_user AND a.question_id = q.id
   WHERE q.is_active
     -- An answerable question only: a question with no ACTIVE answer cannot be shown.
     AND EXISTS (SELECT 1 FROM public.demographic_answers da
                  WHERE da.question_id = q.id AND da.is_active)
     -- Already answered -> never due again. The answer, not the ask counter, is what ends it.
     AND NOT EXISTS (SELECT 1 FROM public.user_demographic_responses r
                      WHERE r.user_id = v_user AND r.question_id = q.id)
     -- greatest(ask_on_visit, 2): visit 1 is the session signup happened in, so nothing is EVER
     -- due at visit 0 or 1 -- including an unanswered ask_on_visit = 1 question, which comes back
     -- from visit 2.
     AND v_visits >= greatest(q.ask_on_visit, 2)
     -- Not already shown on THIS visit. No row = never shown.
     AND (a.last_shown_visit IS NULL OR a.last_shown_visit < v_visits)
     -- The limit applies to SKIPPABLE questions only; a required one is due however often shown.
     AND (q.is_required OR coalesce(a.shown_count, 0) < v_limit)
     -- THE MINIMUM GAP, skippable questions only, and only once there IS a counter row: a question
     -- never shown is unaffected, and a required question ignores it entirely. With
     -- reask_min_hours = 0 the comparison is `now() - last_shown_at >= interval '0'`, which is
     -- always true, so the behaviour collapses back to count-only -- that is what 0 means.
     AND (q.is_required
          OR a.last_shown_at IS NULL
          OR now() - a.last_shown_at >= make_interval(hours => v_hours))
   ORDER BY q.is_required DESC, q.sort_order, q.id;
END
$due$;

COMMENT ON FUNCTION public.due_onboarding_questions() IS
  'The delayed onboarding questions due for the CALLER (auth.uid()) on this visit, required first '
  'then sort_order -- show them in the order returned. A question is due when: onboarding is '
  'complete, the question is active and has an active answer, the caller has not answered it, the '
  'visit count (app_open rows, 146) >= greatest(ask_on_visit, 2), it was not already shown on this '
  'visit, and it is required OR (shown below onboarding_max_asks AND either never shown or last '
  'shown at least onboarding_reask_min_hours ago). Returns no rows (never an error) '
  'when onboarding is incomplete. SECURITY DEFINER because user_onboarding_asks and '
  'user_activity_events both have RLS on with no policy. Migration 147.';

REVOKE ALL ON FUNCTION public.due_onboarding_questions() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.due_onboarding_questions() TO authenticated;

-- ---- 5. the writer: record that a question was shown -----------------------------------------
--   supabase.rpc('mark_onboarding_questions_shown', { p_question_ids: [uuid, ...] })
-- Called when the questions are PUT ON SCREEN, and for a skip at signup.
CREATE OR REPLACE FUNCTION public.mark_onboarding_questions_shown(p_question_ids uuid[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $mark$
DECLARE
  v_user   uuid;
  v_visits integer;
  v_n      integer;
BEGIN
  v_user := auth.uid();
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'onboarding:no_user: mark_onboarding_questions_shown requires a signed-in caller'
      USING ERRCODE = '28000';
  END IF;

  IF p_question_ids IS NULL OR cardinality(p_question_ids) = 0 THEN
    RETURN 0;
  END IF;

  SELECT count(*) INTO v_visits
    FROM public.user_activity_events e
   WHERE e.user_id = v_user AND e.event_type = 'app_open';

  -- IT DOES NOT REQUIRE THE QUESTION TO BE DUE, and that is the point: a "Skip" at SIGNUP happens
  -- at visit count 0, when nothing is due by definition, and must still count as one try. The
  -- filters are only: a real, ACTIVE question the caller has NOT answered. Unknown, inactive and
  -- already-answered ids are ignored silently -- no error, and they are not counted in the return.
  -- Duplicate ids in the array collapse here (one row per question), so ON CONFLICT never sees the
  -- same key twice in one statement.
  INSERT INTO public.user_onboarding_asks AS t
    (user_id, question_id, shown_count, last_shown_visit, last_shown_at)
  SELECT v_user, q.id, 1, v_visits, now()
    FROM public.demographic_questions q
   WHERE q.id = ANY(p_question_ids)
     AND q.is_active
     AND NOT EXISTS (SELECT 1 FROM public.user_demographic_responses r
                      WHERE r.user_id = v_user AND r.question_id = q.id)
  ON CONFLICT ON CONSTRAINT user_onboarding_asks_pkey DO UPDATE
     SET shown_count      = t.shown_count + 1,
         last_shown_visit = EXCLUDED.last_shown_visit,
         -- Stamped on EVERY counted show, so the gap is measured from the latest ask, not the first.
         last_shown_at    = EXCLUDED.last_shown_at,
         updated_at       = now()
     -- ALREADY SHOWN ON THIS VISIT -> change nothing. The row is left exactly as it is and is NOT
     -- counted, so a screen that re-renders cannot inflate the count and burn a try.
     WHERE t.last_shown_visit < EXCLUDED.last_shown_visit;

  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END
$mark$;

COMMENT ON FUNCTION public.mark_onboarding_questions_shown(uuid[]) IS
  'Record one show, on the current visit, for each given question that is ACTIVE and UNANSWERED by '
  'the CALLER (auth.uid()); returns how many rows were recorded. Inserts with shown_count 1 or '
  'increments it, setting last_shown_visit to the caller''s app_open count and last_shown_at to '
  'server now(); if last_shown_visit already equals that count it changes nothing and does not count '
  'the row. It does NOT require '
  'the question to be due -- that is how a signup skip (visit count 0) is recorded. Unknown, '
  'inactive and already-answered ids are ignored silently. Migration 147.';

REVOKE ALL ON FUNCTION public.mark_onboarding_questions_shown(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_onboarding_questions_shown(uuid[]) TO authenticated;

-- ---- 6. user_activity_events gains a SECOND reader ------------------------------------------
-- The 146 comment said "Nothing reads it yet". 147 reads it, for a COUNT of app_open rows and
-- nothing else, so the comment is rewritten rather than left to go stale. The prohibition is
-- unchanged and restated.
COMMENT ON TABLE public.user_activity_events IS
  'Append-only app-activity log (146): one row per app_open / lesson_open / questionnaire_open. '
  'Written ONLY by log_activity_event() (SECURITY DEFINER, EXECUTE authenticated); RLS on with NO '
  'policy, and the client holds no table privileges. NO FREE-TEXT COLUMN BY CONSTRUCTION. It MUST '
  'NEVER feed distress or symptom detection, or any clinical inference: it records that a screen '
  'was opened, never anything a person wrote, and it is NOT an MLP input. READERS (147): '
  'GET /users/:user_id/activity (the CMS Activity panel, read-only) and '
  'due_onboarding_questions() / mark_onboarding_questions_shown(), which COUNT the caller''s '
  'app_open rows to get a visit number -- a count of opens, nothing else.';

-- ---- 7. the test-account reset clears the new table at BOTH depths --------------------------
-- GENERATED FROM THE LIVE BODY, not re-typed: the text below is 146's applied body -- md5
-- 5e8f72b1effdd7f4f7a614886305fa56, confirmed against pg_proc on financial on 2026-12-13 and
-- measured identical on all three projects on 2026-12-11 -- with ONE line added to v_activity.
-- Everything else (the signature, SECURITY DEFINER, the pinned search_path, the interlock, the
-- denylist, every other DELETE) is byte-identical to what is running now.
--
-- ONE line covers BOTH depths: step 2 loops v_activity unconditionally, and 'full' runs step 2 and
-- THEN v_onboarding, so an entry in v_activity is deleted at 'activity' AND at 'full'.
--
-- WORTH KNOWING about both depths: 'full' also clears user_demographic_responses AND sets
-- onboarding_complete = false, so afterwards due_onboarding_questions returns NOTHING until the
-- account completes signup again (gate 1). 'activity' clears the ask counters and the app_open
-- rows together, taking the visit count back to 0, so nothing is due there either until the app
-- has been opened twice.
CREATE OR REPLACE FUNCTION public.reset_test_account(p_user uuid, p_depth text, p_actor uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $reset$
DECLARE
  v_flag     boolean;
  v_kids     uuid[];
  v_deleted  jsonb := '{}'::jsonb;
  v_n        bigint;
  v_tbl      text;
  v_col      text;
  v_pair     text[];
  -- ACTIVITY depth: what the parent DID. {table, user-keyed column}
  v_activity text[][] := ARRAY[
    ['user_activity_events','user_id'],   -- 146: the app-activity log; BOTH depths
    ['user_onboarding_asks','user_id'],   -- 147: delayed-onboarding ask counter; BOTH depths
    ['moosie_awards','user_id'],
    ['completed_items','user_id'],
    ['user_lesson_progress','user_id'],
    ['user_segement_track','user_id'],
    ['starred_items','user id'],
    ['user_activity_followups','user_id'],
    ['user_questionnaire_progress','user_id'],
    ['questionnaire_user_answers','user_id'],
    ['user_mlp','user_id'],
    ['user_mlp_v2','user_id'],
    ['user_mlp_bs_backup','user_id'],
    ['user_mlp_mods','user_id'],
    ['user_track_activations','user_id'],
    ['user_template_history','user_id'],
    ['notifications','user_id'],
    ['notification_log','user_id'],
    ['user_tag','user_id'],
    ['quiz_user_progress', NULL]          -- NULL column = known to have no user key; skipped, reported
  ];
  -- FULL depth, additionally: onboarding. `children` is handled separately, after its child rows.
  v_onboarding text[][] := ARRAY[
    ['user_demographic_responses','user_id'],
    ['user_configurations','user_id'],
    ['user_settings','user_id'],
    ['user_tracks','user_id'],
    ['user_track_weights','user_id']
  ];
BEGIN
  IF p_depth IS NULL OR p_depth NOT IN ('activity','full') THEN
    RAISE EXCEPTION 'reset_test_account: depth must be activity or full, got %', coalesce(p_depth,'(null)')
      USING ERRCODE = 'check_violation', HINT = 'bad_depth';
  END IF;

  SELECT u.is_test_account INTO v_flag FROM public."user" u WHERE u.id = p_user;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  -- THE SAFETY INTERLOCK. A reset is only ever possible against a deliberately flagged account.
  IF NOT coalesce(v_flag, false) THEN
    RAISE EXCEPTION 'reset_test_account: user % is not a test account', p_user
      USING ERRCODE = 'check_violation', HINT = 'not_test_account';
  END IF;

  -- CAPABILITY, as in set_test_account: p_actor or nothing.
  IF p_actor IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public."user" a WHERE a.id = p_actor AND a.role = 'super_admin') THEN
    RAISE EXCEPTION 'reset_test_account: actor % is not a super_admin', p_actor
      USING ERRCODE = 'check_violation', HINT = 'test_account_not_permitted';
  END IF;

  SELECT coalesce(array_agg(c.id), '{}'::uuid[]) INTO v_kids
    FROM public.children c WHERE c.parent_id = p_user;

  -- ---- 1. the classify subtree, explicitly: signals -> detections -> events ----------------
  -- user_update_signals has no user key at all (only event_id), and the detections are keyed by
  -- BOTH user_id and child_id. Deleting the events would cascade all three (016/025/081), but we
  -- delete them by hand so the counts are reported and nothing depends on cascade (invariant 5's
  -- lesson). Child-keyed rows are removed by child_id as well, because child_milestones and the
  -- detections carry NO FK to children -- deleting a child would orphan them, not fail.
  IF to_regclass('public.user_update_signals') IS NOT NULL THEN
    DELETE FROM public.user_update_signals s
     WHERE s.event_id IN (SELECT e.id FROM public.user_update_events e
                           WHERE e.user_id = p_user OR e.child_id = ANY(v_kids));
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_update_signals', v_n);
  END IF;

  FOREACH v_tbl IN ARRAY ARRAY['distress_detections','health_detections'] LOOP
    IF to_regclass('public.' || quote_ident(v_tbl)) IS NOT NULL THEN
      EXECUTE format('DELETE FROM public.%I WHERE user_id = $1 OR child_id = ANY($2)', v_tbl)
        USING p_user, v_kids;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_deleted := v_deleted || jsonb_build_object(v_tbl, v_n);
    END IF;
  END LOOP;

  -- symptom_detections (migration 144): user-keyed ONLY -- there is no child_id on it by
  -- construction, so it cannot join the loop above (the shared WHERE names child_id). Deleted BY
  -- NAME and COUNTED, not left to the FK cascade from user_update_events: the cascade reaches only
  -- rows whose event_id is set, and this function deliberately depends on no cascade anywhere
  -- (invariant 5's lesson, and the reason the two detections above are deleted by hand too).
  IF to_regclass('public.symptom_detections') IS NOT NULL THEN
    DELETE FROM public.symptom_detections d WHERE d.user_id = p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('symptom_detections', v_n);
  END IF;

  IF to_regclass('public.user_update_events') IS NOT NULL THEN
    DELETE FROM public.user_update_events e WHERE e.user_id = p_user OR e.child_id = ANY(v_kids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_update_events', v_n);
  END IF;

  -- child_milestones: child-keyed only, no FK (019). "Milestone facts" in the brief's wording.
  IF to_regclass('public.child_milestones') IS NOT NULL THEN
    DELETE FROM public.child_milestones m WHERE m.child_id = ANY(v_kids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('child_milestones', v_n);
  END IF;

  -- ---- 2. the plain user-keyed activity tables, leaf-first ---------------------------------
  FOREACH v_pair SLICE 1 IN ARRAY v_activity LOOP
    v_tbl := v_pair[1];
    v_col := v_pair[2];
    IF to_regclass('public.' || quote_ident(v_tbl)) IS NULL THEN
      CONTINUE;                                        -- absent on this project
    END IF;
    IF v_col IS NULL THEN
      -- quiz_user_progress has NO user column (FINDINGS-test-mode.md section B1): it cannot be
      -- reset per user and must not be emptied wholesale. Reported so the gap stays visible.
      v_deleted := v_deleted || jsonb_build_object(v_tbl, 'skipped_no_user_column');
      CONTINUE;
    END IF;
    EXECUTE format('DELETE FROM public.%I WHERE %I = $1', v_tbl, v_col) USING p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object(v_tbl, v_n);
  END LOOP;

  -- ---- 3. facts, by SOURCE ------------------------------------------------------------------
  -- One table, six provenances (101, 104). 'derived' and 'manual' are what the parent produced.
  -- 'seed' is the demo outcome story and is NEVER deleted at either depth; 'platform_api' (the
  -- partner intake) and 'estimated' survive an activity reset because they are not parent actions.
  -- user_activity_followups.verified_fact_id is ON DELETE SET NULL, and the followups are already
  -- gone by now anyway, so no ordering hazard either way.
  IF to_regclass('public.user_facts') IS NOT NULL THEN
    DELETE FROM public.user_facts f
     WHERE f.user_id = p_user
       AND f.source IN ('derived','manual');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_facts_derived_manual', v_n);
  END IF;

  -- ---- 4. the moosies balance --------------------------------------------------------------
  -- moosie_awards rows were deleted in step 2. The ledger is the source of truth and
  -- "user".moosies is its running total (111), so it must be zeroed explicitly -- the award
  -- trigger fires on INSERT only and nothing reverses it on DELETE. `moosies` is deliberately NOT
  -- in the denylist below.
  UPDATE public."user" SET moosies = 0 WHERE id = p_user AND moosies <> 0;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_deleted := v_deleted || jsonb_build_object('user_moosies_zeroed', v_n);

  -- ---- 5. FULL depth only ------------------------------------------------------------------
  IF p_depth = 'full' THEN
    FOREACH v_pair SLICE 1 IN ARRAY v_onboarding LOOP
      v_tbl := v_pair[1];
      v_col := v_pair[2];
      IF to_regclass('public.' || quote_ident(v_tbl)) IS NULL THEN CONTINUE; END IF;
      EXECUTE format('DELETE FROM public.%I WHERE %I = $1', v_tbl, v_col) USING p_user;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_deleted := v_deleted || jsonb_build_object(v_tbl, v_n);
    END LOOP;

    -- facts that are not parent actions, but are onboarding-shaped. 'seed' still excluded.
    IF to_regclass('public.user_facts') IS NOT NULL THEN
      DELETE FROM public.user_facts f
       WHERE f.user_id = p_user
         AND f.source IN ('platform_api','estimated');
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_deleted := v_deleted || jsonb_build_object('user_facts_platform_estimated', v_n);
    END IF;

    -- children LAST of the deletes: their child-keyed rows went in step 1, and those tables carry
    -- no FK to children, so this order is about not leaving orphans rather than about 23503.
    DELETE FROM public.children c WHERE c.parent_id = p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('children', v_n);

    -- The "user" row: onboarding columns only.
    --
    -- DENYLIST, never written by this function at either depth:
    --   id, email, role, can_review_editorial, can_approve_clinical, can_publish, is_verified,
    --   auth_provider, is_test_account.
    -- That is what keeps Mark's and Michelle's super_admin CMS logins intact through a reset.
    --
    -- onboarding_complete is set to FALSE and never NULL: moosii-rn coerces a NULL to `true`
    -- (`onboarding_complete ?? true`, src/hooks/useUserProfile.ts:42), so a NULL here would read as
    -- "already onboarded" and silently turn a full reset into an activity one. Step (f) below makes
    -- that structurally impossible as well.
    --
    -- NOT NULL columns must go back to their DEFAULT, never to NULL. Measured on both projects
    -- 2026-11-17: `birth_date` is NOT NULL DEFAULT now() and `name` is nullable DEFAULT ''. The
    -- first version of this function nulled birth_date and raised 23502 on every real account --
    -- caught by docs/drafts/127-test-accounts (the fixture has a profile; an empty table would
    -- have hidden it). `SET col = DEFAULT` keeps this correct even if a default changes later.
    --
    -- daily_reminder_time is deliberately LEFT ALONE: NOT NULL with NO default, so there is
    -- nothing to reset it to. Notification preferences, fcm_token and user_offset are
    -- device/consent settings, not onboarding, and are also left.
    UPDATE public."user" SET
        onboarding_complete          = false,   -- explicit false, never NULL (see above)
        has_seen_mlp_intro           = false,
        has_seen_lesson_intro        = false,
        has_seen_questionnaire_intro = false,
        birth_date      = DEFAULT,              -- NOT NULL DEFAULT now()
        name            = DEFAULT,              -- DEFAULT ''::text
        display_name    = NULL,
        gender          = NULL,
        birth_month     = NULL,
        birth_year      = NULL,
        parenting_status = NULL,
        financials      = NULL,
        image_url       = NULL,
        image_blur_hash = NULL,
        phone           = NULL,
        region          = NULL
      WHERE id = p_user;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_deleted := v_deleted || jsonb_build_object('user_onboarding_cleared', v_n);
  END IF;

  -- ---- 6. audit, same transaction ----------------------------------------------------------
  INSERT INTO public.test_account_events (user_id, action, actor_id, actor_role, detail)
  VALUES (p_user,
          'reset_' || p_depth,
          p_actor,
          coalesce((SELECT a.role FROM public."user" a WHERE a.id = p_actor), coalesce(auth.role(), 'service')),
          v_deleted);

  RETURN jsonb_build_object('found', true, 'depth', p_depth, 'deleted', v_deleted);
END $reset$;

REVOKE ALL ON FUNCTION public.reset_test_account(uuid,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_test_account(uuid,text,uuid) TO service_role;

-- ---- VERIFY -- RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_n      int;
  v_rls    boolean;
  v_pol    int;
  v_md5    text;
  v_secdef boolean;
  v_bad    text;
  v_priv   text := '';
  v_cons   int;
  v_fresh  boolean;
  v_q      bigint;
  v_off    bigint;
  v_asks   bigint;
  v_lim    int;
  v_hrs    int;
  v_fn     text;
BEGIN
  SELECT fresh INTO v_fresh FROM _m147_state;

  -- (a) the two columns, with the behaviour-preserving defaults
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema='public' AND table_name='demographic_questions'
                    AND column_name='ask_on_visit' AND data_type='integer'
                    AND is_nullable='NO' AND column_default='1') THEN
    RAISE EXCEPTION '147 VERIFY: demographic_questions.ask_on_visit is missing or not integer NOT NULL DEFAULT 1';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema='public' AND table_name='demographic_questions'
                    AND column_name='is_required' AND data_type='boolean'
                    AND is_nullable='NO' AND column_default='true') THEN
    RAISE EXCEPTION '147 VERIFY: demographic_questions.is_required is missing or not boolean NOT NULL DEFAULT true';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid='public.demographic_questions'::regclass AND contype='c' AND convalidated
                    AND conname='demographic_questions_ask_on_visit_valid') THEN
    RAISE EXCEPTION '147 VERIFY: demographic_questions_ask_on_visit_valid (ask_on_visit >= 1) is missing or not validated';
  END IF;

  -- (a2) EVERY EXISTING ROW keeps today's behaviour -- asserted only on the run that ADDS the
  -- columns. Once the CMS starts setting ask_on_visit = 2 a re-run must still pass, so on a re-run
  -- the distribution is REPORTED instead (the same lesson as 146's VERIFY (a) row count).
  SELECT count(*) INTO v_q FROM public.demographic_questions;
  SELECT count(*) INTO v_off FROM public.demographic_questions
   WHERE ask_on_visit <> 1 OR is_required IS NOT TRUE;
  IF v_fresh AND v_off <> 0 THEN
    RAISE EXCEPTION '147 VERIFY: % of % demographic_questions rows do NOT read ask_on_visit = 1 / is_required = true immediately after the columns were added -- the defaults did not take',
      v_off, v_q;
  END IF;

  -- (b) the counter table
  IF to_regclass('public.user_onboarding_asks') IS NULL THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks does not exist';
  END IF;
  SELECT count(*) INTO v_n FROM information_schema.columns
   WHERE table_schema='public' AND table_name='user_onboarding_asks';
  IF v_n <> 7 THEN RAISE EXCEPTION '147 VERIFY: user_onboarding_asks has % columns, expected 7', v_n; END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema='public' AND table_name='user_onboarding_asks'
                    AND column_name='last_shown_at' AND data_type='timestamp with time zone'
                    AND is_nullable='NO') THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks.last_shown_at is missing or not timestamptz NOT NULL -- the minimum gap has nothing to measure from';
  END IF;
  EXECUTE 'SELECT count(*) FROM public.user_onboarding_asks' INTO v_asks;

  -- primary key on the PAIR, in that order
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint c
     WHERE c.conrelid='public.user_onboarding_asks'::regclass AND c.contype='p'
       AND c.conname='user_onboarding_asks_pkey'
       AND (SELECT array_agg(a.attname::text ORDER BY k.ord)
              FROM unnest(c.conkey) WITH ORDINALITY k(attnum, ord)
              JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=k.attnum)
           = ARRAY['user_id','question_id']) THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks primary key is not (user_id, question_id)';
  END IF;

  SELECT count(*) INTO v_cons FROM pg_constraint
   WHERE conrelid='public.user_onboarding_asks'::regclass AND contype='c' AND convalidated
     AND conname IN ('user_onboarding_asks_shown_count_valid','user_onboarding_asks_last_shown_visit_valid');
  IF v_cons <> 2 THEN
    RAISE EXCEPTION '147 VERIFY: % of 2 named CHECK constraints present and validated on user_onboarding_asks', v_cons;
  END IF;

  -- both FKs, both ON DELETE CASCADE, and user_id targets auth.users (NOT public."user")
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid='public.user_onboarding_asks'::regclass AND contype='f'
                    AND confrelid='auth.users'::regclass AND confdeltype='c') THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks.user_id is not an FK to auth.users ON DELETE CASCADE';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid='public.user_onboarding_asks'::regclass AND contype='f'
                    AND confrelid='public.demographic_questions'::regclass AND confdeltype='c') THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks.question_id is not an FK to demographic_questions ON DELETE CASCADE';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_constraint
              WHERE conrelid='public.user_onboarding_asks'::regclass AND contype='f'
                AND confrelid='public."user"'::regclass) THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks has an FK to public."user" -- the house convention is auth.users';
  END IF;

  -- RLS on, ZERO policies
  SELECT c.relrowsecurity INTO v_rls FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname='public' AND c.relname='user_onboarding_asks';
  IF NOT v_rls THEN RAISE EXCEPTION '147 VERIFY: RLS is NOT enabled on user_onboarding_asks'; END IF;
  SELECT count(*) INTO v_pol FROM pg_policies WHERE schemaname='public' AND tablename='user_onboarding_asks';
  IF v_pol <> 0 THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks carries % policy(ies), expected 0 (function-only)', v_pol;
  END IF;

  -- anon and authenticated hold NO table privilege at all, per privilege per role
  FOR v_bad IN
    SELECT r || ':' || p FROM unnest(ARRAY['anon','authenticated']) r
      CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
     WHERE has_table_privilege(r, 'public.user_onboarding_asks', p)
  LOOP
    v_priv := v_priv || v_bad || ' ';
  END LOOP;
  IF v_priv <> '' THEN
    RAISE EXCEPTION '147 VERIFY: client roles hold user_onboarding_asks privileges they must not: %', v_priv;
  END IF;

  -- (c) BOTH settings and BOTH CHECKs
  SELECT value::int INTO v_lim FROM public.app_settings WHERE key='onboarding_max_asks';
  IF v_lim IS NULL OR v_lim < 1 THEN
    RAISE EXCEPTION '147 VERIFY: app_settings.onboarding_max_asks is absent or not a positive integer';
  END IF;
  SELECT value::int INTO v_hrs FROM public.app_settings WHERE key='onboarding_reask_min_hours';
  IF v_hrs IS NULL OR v_hrs < 0 THEN
    RAISE EXCEPTION '147 VERIFY: app_settings.onboarding_reask_min_hours is absent or negative (0 is allowed and means no gap)';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.app_settings'::regclass
                  AND conname='app_settings_onboarding_positive' AND convalidated) THEN
    RAISE EXCEPTION '147 VERIFY: app_settings_onboarding_positive is missing or not validated';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.app_settings'::regclass
                  AND conname='app_settings_onboarding_reask_valid' AND convalidated) THEN
    RAISE EXCEPTION '147 VERIFY: app_settings_onboarding_reask_valid is missing or not validated';
  END IF;
  IF (SELECT l.max_asks FROM public.onboarding_ask_limits() l) IS DISTINCT FROM v_lim
     OR (SELECT l.reask_min_hours FROM public.onboarding_ask_limits() l) IS DISTINCT FROM v_hrs THEN
    RAISE EXCEPTION '147 VERIFY: onboarding_ask_limits() does not return the two stored settings';
  END IF;
  -- The pre-review scalar must not survive alongside the new accessor.
  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
              WHERE n.nspname='public' AND p.proname='onboarding_ask_limit') THEN
    RAISE EXCEPTION '147 VERIFY: the pre-review onboarding_ask_limit() still exists -- it was replaced by onboarding_ask_limits()';
  END IF;

  -- (d) all three functions: exactly one each, SECURITY DEFINER, search_path pinned
  FOREACH v_fn IN ARRAY ARRAY['onboarding_ask_limits','due_onboarding_questions','mark_onboarding_questions_shown'] LOOP
    SELECT count(*) INTO v_n FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname=v_fn;
    IF v_n <> 1 THEN RAISE EXCEPTION '147 VERIFY: expected exactly 1 public.%, found %', v_fn, v_n; END IF;
    SELECT p.prosecdef INTO v_secdef FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname=v_fn;
    IF NOT v_secdef THEN RAISE EXCEPTION '147 VERIFY: % is NOT SECURITY DEFINER', v_fn; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                    WHERE n.nspname='public' AND p.proname=v_fn
                      AND 'search_path=public, pg_temp' = ANY(p.proconfig)) THEN
      RAISE EXCEPTION '147 VERIFY: % does not pin search_path to public, pg_temp', v_fn;
    END IF;
    -- A NULL proacl means DEFAULT privileges, which for a NEW function INCLUDE PUBLIC EXECUTE --
    -- so a NULL acl is itself a failure, not a pass.
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                WHERE n.nspname='public' AND p.proname=v_fn AND p.proacl IS NULL) THEN
      RAISE EXCEPTION '147 VERIFY: % has default privileges (NULL acl) -- PUBLIC implicitly holds EXECUTE', v_fn;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                CROSS JOIN aclexplode(p.proacl) a
                WHERE n.nspname='public' AND p.proname=v_fn AND a.grantee=0 AND a.privilege_type='EXECUTE') THEN
      RAISE EXCEPTION '147 VERIFY: PUBLIC still holds EXECUTE on %', v_fn;
    END IF;
  END LOOP;

  -- (e) EXECUTE, per function: the two app-facing ones are authenticated-only; the limit reader is
  -- service_role-only and NOT reachable by any client.
  IF NOT has_function_privilege('authenticated', 'public.due_onboarding_questions()', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: authenticated CANNOT execute due_onboarding_questions -- the app could not ask';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.mark_onboarding_questions_shown(uuid[])', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: authenticated CANNOT execute mark_onboarding_questions_shown';
  END IF;
  IF has_function_privilege('anon', 'public.due_onboarding_questions()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.mark_onboarding_questions_shown(uuid[])', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: anon CAN execute an onboarding function -- it must not';
  END IF;
  IF has_function_privilege('authenticated', 'public.onboarding_ask_limits()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.onboarding_ask_limits()', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: a client role can execute onboarding_ask_limits -- it is service_role only';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.onboarding_ask_limits()', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: service_role cannot execute onboarding_ask_limits';
  END IF;

  -- (f) the reset function: new body exact, the new table is in v_activity, nothing else removed
  SELECT md5(replace(p.prosrc, chr(13), '')) INTO v_md5
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='public' AND p.proname='reset_test_account';
  IF v_md5 <> '7ce795a32d42c6b57727bef821f1f4f6' THEN
    RAISE EXCEPTION '147 VERIFY: reset_test_account body md5 is %, expected 7ce795a32d42c6b57727bef821f1f4f6', v_md5;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname='reset_test_account'
                  AND p.prosrc LIKE '%[''user_onboarding_asks'',''user_id'']%') THEN
    RAISE EXCEPTION '147 VERIFY: user_onboarding_asks is not in the v_activity array (it would clear at neither depth)';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname='reset_test_account'
                  AND p.prosrc LIKE '%user_activity_events%'
                  AND p.prosrc LIKE '%distress_detections%' AND p.prosrc LIKE '%symptom_detections%') THEN
    RAISE EXCEPTION '147 VERIFY: an earlier subtree delete is missing -- this file adds a table, it never removes one';
  END IF;
  SELECT p.prosecdef INTO v_secdef FROM pg_proc p WHERE p.proname='reset_test_account';
  IF NOT v_secdef THEN RAISE EXCEPTION '147 VERIFY: reset_test_account is no longer SECURITY DEFINER'; END IF;
  IF has_function_privilege('authenticated', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: a client role can execute reset_test_account';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.reset_test_account(uuid,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION '147 VERIFY: service_role cannot execute reset_test_account';
  END IF;

  -- (g) 146 must still be intact: the visit count depends on it
  IF to_regclass('public.user_activity_events') IS NULL THEN
    RAISE EXCEPTION '147 VERIFY: user_activity_events disappeared -- the visit count has no source';
  END IF;

  RAISE NOTICE '147 VERIFY ok: demographic_questions has ask_on_visit (int NOT NULL DEFAULT 1, CHECK >= 1) and is_required (bool NOT NULL DEFAULT true); % question row(s), % of them off the defaults (%). user_onboarding_asks (7 cols incl. last_shown_at timestamptz NOT NULL, PK (user_id, question_id)) holds % row(s) (this file seeds none), RLS on with 0 policies, anon and authenticated hold NO table privilege, 2 named CHECKs validated, FKs to auth.users and demographic_questions both ON DELETE CASCADE and NONE to public."user". onboarding_max_asks = % and onboarding_reask_min_hours = % behind app_settings_onboarding_positive and app_settings_onboarding_reask_valid, read in ONE call by onboarding_ask_limits() (service_role only, no client; the pre-review scalar onboarding_ask_limit() is gone). due_onboarding_questions() and mark_onboarding_questions_shown(uuid[]) are SECURITY DEFINER with search_path pinned, executable by authenticated and NOT by anon or PUBLIC. reset_test_account body md5 7ce795a32d42c6b57727bef821f1f4f6 (was 5e8f72b1effdd7f4f7a614886305fa56) and now clears user_onboarding_asks at BOTH depths via v_activity, with the 146 and classify subtrees untouched. user_activity_events now has a SECOND reader -- a COUNT of app_open rows, nothing else.',
    v_q, v_off,
    CASE WHEN v_fresh THEN 'asserted zero: this run added the columns' ELSE 'reported only: re-run, the CMS may have set some' END,
    v_asks, v_lim, v_hrs;
END
$ver$;

COMMIT;
