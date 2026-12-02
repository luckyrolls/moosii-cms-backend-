-- ============================================================================
-- MIGRATION 137: admit the `onward` domain — widen the app_settings domain CHECK, and make the
--   published-content edit guard BLOCK on onward as it does on financial
--   — DRAFT (pending apply) · REVIEW REQUIRED (DROP/ADD CHECK + function replace)
--   BOTH EXISTING PROJECTS: financial first, then Moosii. Onward gets it via the Moosii schema dump
--   taken AFTER this is applied (docs/onward-standup.md), so it is never run on onward by hand.
-- ============================================================================
-- WHY (Mark, 2026-12-02; docs/FINDINGS-cancer-backend.md §3):
--   a. 064's CHECK `app_settings_domain_valid` accepts only moosii|financial, so the onward project
--      cannot hold its own `('domain','onward')` row — and the backend exits at boot without a
--      matching row being readable (src/lib/domainCheck.ts). Widened to moosii|financial|onward.
--   b. D2: editing a published lesson's content is BLOCKED on onward, like financial. The policy
--      lives in content_edit_policy_guard() (064, per-table branches since 086), which is inert on
--      every domain except financial. Its early-return branch is the ONLY change:
--
--        OLD (086):   IF v_domain IS DISTINCT FROM 'financial' THEN
--                       RETURN NULL;
--                     END IF;
--
--        NEW (137):   IF v_domain IS DISTINCT FROM 'financial'
--                        AND v_domain IS DISTINCT FROM 'onward' THEN
--                       RETURN NULL;
--                     END IF;
--
--      NULL semantics are preserved on purpose: an unseeded DB (no domain row) still returns early,
--      exactly as before. (`NOT IN ('financial','onward')` would NOT — NULL NOT IN … is NULL, the
--      IF would fall through and an unseeded DB would start blocking.) Every other line of the body
--      — lesson resolution, message, ERRCODE check_violation, HINT published_content_locked — is
--      byte-identical to 086; the VERIFY block proves it by hash.
--
-- EFFECT ON EXISTING PROJECTS: none. Rows affected: 0 (no data is written). Moosii still returns
--   early ('moosii' is distinct from both), financial still blocks. The CHECK is re-validated
--   against existing rows by ADD CONSTRAINT itself; both projects' domain rows (moosii, financial)
--   pass. app_settings is a 5-row table — the ACCESS EXCLUSIVE lock is momentary.
--
-- LIVE STATE (read-only, 2026-12-02, both projects identical):
--   content_edit_policy_guard()  md5(replace(prosrc, chr(13), '')) = ca26e28a0a0fb88b641485f6a0b5d961 (086)
--                                md5(pg_get_functiondef(...))      = ba31ffd7a734c96ed8065d59eb4b6249 (086)
--   app_settings_domain_valid    CHECK (key <> 'domain' OR value = ANY (ARRAY['moosii','financial']))
--
-- GUARD (CLAUDE.md "A migration that REPLACES a function body guards on an EXACT md5"): the body is
--   replaced only if it is exactly 086's (ca26e28a…) or exactly 137's (re-run, b5e3082372d185a5d34b68748500bee9 below).
--   Anything else RAISES and nothing changes.
--
-- OWNER / GRANTS / TRIGGERS: same signature and return type, so CREATE OR REPLACE keeps the owner,
--   the ACL and all five content_edit_policy_guard_trg triggers untouched (VERIFY checks the five).
--
-- Idempotent: re-running is a no-op (both guards accept their post-137 state). No CONCURRENTLY.
-- UNDO: see the commented block at the end of this file.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- PRE-CHECK — RAISES on failure; nothing has been changed yet.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_domain  text;
  v_body    text;
  v_check   text;
  v_trg     int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS NULL OR v_domain NOT IN ('moosii', 'financial', 'onward') THEN
    RAISE EXCEPTION '137 PRE-CHECK: app_settings.domain is %, expected moosii, financial or onward', coalesce(v_domain, 'NULL');
  END IF;

  v_body := md5(replace((SELECT prosrc FROM pg_proc
                          WHERE oid = 'public.content_edit_policy_guard()'::regprocedure), chr(13), ''));
  IF v_body NOT IN ('ca26e28a0a0fb88b641485f6a0b5d961',   -- 086 (live on both projects, 2026-12-02)
                    'b5e3082372d185a5d34b68748500bee9') THEN                    -- 137 (re-run)
    RAISE EXCEPTION '137 PRE-CHECK: content_edit_policy_guard() body md5 % is neither 086''s nor 137''s — re-base before applying', v_body;
  END IF;

  SELECT pg_get_constraintdef(oid) INTO v_check FROM pg_constraint
   WHERE conrelid = 'public.app_settings'::regclass AND conname = 'app_settings_domain_valid';
  IF v_check IS DISTINCT FROM $c$CHECK (((key <> 'domain'::text) OR (value = ANY (ARRAY['moosii'::text, 'financial'::text]))))$c$
     AND v_check IS DISTINCT FROM $c$CHECK (((key <> 'domain'::text) OR (value = ANY (ARRAY['moosii'::text, 'financial'::text, 'onward'::text]))))$c$ THEN
    RAISE EXCEPTION '137 PRE-CHECK: app_settings_domain_valid is unexpected: %', coalesce(v_check, 'MISSING');
  END IF;

  SELECT count(*) INTO v_trg FROM pg_trigger
   WHERE tgfoid = 'public.content_edit_policy_guard()'::regprocedure AND NOT tgisinternal;
  IF v_trg <> 5 THEN
    RAISE EXCEPTION '137 PRE-CHECK: expected 5 content_edit_policy_guard triggers, found %', v_trg;
  END IF;

  RAISE NOTICE '137 PRE-CHECK ok: domain=%, guard body=%, check=%', v_domain, v_body,
    CASE WHEN v_check LIKE '%onward%' THEN 'already widened' ELSE '064' END;
END $$;

-- ---------------------------------------------------------------------------
-- a. Widen the domain CHECK. ADD CONSTRAINT validates every existing row.
-- ---------------------------------------------------------------------------
ALTER TABLE public.app_settings DROP CONSTRAINT app_settings_domain_valid;
ALTER TABLE public.app_settings
  ADD CONSTRAINT app_settings_domain_valid
  CHECK (key <> 'domain' OR value IN ('moosii', 'financial', 'onward'));

COMMENT ON TABLE public.app_settings IS
  'Per-project settings (migration 064). key = ''domain'' holds which deployment this database '
  'belongs to: moosii | financial | onward (137). The backend refuses to boot if its DOMAIN env '
  'disagrees.';

-- ---------------------------------------------------------------------------
-- b. Edit guard: onward BLOCKS like financial. 086's body with ONE changed condition.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.content_edit_policy_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_domain    text;
  v_lesson_id uuid;
  v_name      text;
BEGIN
  SELECT value INTO v_domain FROM app_settings WHERE key = 'domain';

  -- WARN DOMAINS (and an unseeded DB) do nothing here. published_unreviewed is derived; the
  -- CMS has already obtained the editor's choice, and option A means it unpublished first.
  -- BLOCK domains: financial (064) and onward (137, D2 2026-12-02).
  IF v_domain IS DISTINCT FROM 'financial'
     AND v_domain IS DISTINCT FROM 'onward' THEN
    RETURN NULL;
  END IF;

  -- Resolve the owning lesson for whichever content table fired this. One branch per table
  -- (migration 086): each names only that table's columns. A single CASE expression is prepared
  -- whole, so it needs every NEW.<field> it mentions to exist on the firing table.
  IF TG_TABLE_NAME = 'sub_segments' THEN
    SELECT s.lesson_id INTO v_lesson_id FROM segments s
     WHERE s.id = COALESCE(NEW.seg_id, OLD.seg_id);
  ELSIF TG_TABLE_NAME = 'segments' THEN
    v_lesson_id := COALESCE(NEW.lesson_id, OLD.lesson_id);
  ELSIF TG_TABLE_NAME = 'quiz_questions' THEN
    SELECT s.lesson_id INTO v_lesson_id FROM segments s
     WHERE s.id = COALESCE(NEW.segment_id, OLD.segment_id);
  ELSIF TG_TABLE_NAME = 'quiz_answers' THEN
    SELECT s.lesson_id INTO v_lesson_id FROM segments s
      JOIN quiz_questions q ON q.segment_id = s.id
     WHERE q.question_id = COALESCE(NEW.question_id, OLD.question_id);
  ELSIF TG_TABLE_NAME = 'lessons' THEN
    -- DECIDED 2026-09-10: `description` and `safety_sensitive` are CONTENT, so the lesson row
    -- itself is a guarded surface. Scoped by column on the trigger, so publish / unpublish /
    -- archival / priority stay editable while published.
    v_lesson_id := COALESCE(NEW.id, OLD.id);
  END IF;

  IF v_lesson_id IS NULL THEN
    RETURN NULL;   -- orphan / unresolvable: nothing published to protect
  END IF;

  SELECT l.lesson_name INTO v_name
  FROM lessons l WHERE l.id = v_lesson_id AND l.is_published;

  IF FOUND THEN
    -- ERRCODE is STABLE and is the thing the CMS dialog keys off (see §D). Do not change it
    -- without updating docs/api-contract.md and the CMS error handler together.
    RAISE EXCEPTION
      'content of published lesson % (%) cannot be edited in this domain; unpublish it first',
      v_lesson_id, COALESCE(v_name, '?')
      USING ERRCODE = 'check_violation',
            HINT = 'published_content_locked';
  END IF;

  RETURN NULL;
END $$;

COMMENT ON FUNCTION public.content_edit_policy_guard() IS
  'Migration 064 (per-table branches since 086, onward since 137): per-domain published-content '
  'edit policy. Inert unless app_settings.domain is financial or onward, where it refuses any '
  'content write touching a published lesson (HINT published_content_locked). Warn domains need '
  'no trigger — the published_unreviewed state is derived (see 065).';

-- ---------------------------------------------------------------------------
-- VERIFY — RAISES on failure, which rolls the whole migration back.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_src     text := replace((SELECT prosrc FROM pg_proc
                              WHERE oid = 'public.content_edit_policy_guard()'::regprocedure), chr(13), '');
  v_old_br  text := E'  -- CMS has already obtained the editor''s choice, and option A means it unpublished first.\n'
                 || E'  IF v_domain IS DISTINCT FROM ''financial'' THEN\n';
  v_new_br  text := E'  -- CMS has already obtained the editor''s choice, and option A means it unpublished first.\n'
                 || E'  -- BLOCK domains: financial (064) and onward (137, D2 2026-12-02).\n'
                 || E'  IF v_domain IS DISTINCT FROM ''financial''\n'
                 || E'     AND v_domain IS DISTINCT FROM ''onward'' THEN\n';
  v_bad     int;
  v_check   text;
  v_valid   boolean;
  v_trg     int;
  d         text;
  v_returns boolean;
BEGIN
  -- 1. The new body is exactly 137's.
  IF md5(v_src) <> 'b5e3082372d185a5d34b68748500bee9' THEN
    RAISE EXCEPTION '137 VERIFY: guard body md5 % is not 137''s', md5(v_src);
  END IF;

  -- 2. The ONLY difference from 086 is the domain branch: swapping the new branch back for the old
  --    one reproduces 086's body hash exactly. So lesson resolution, message, ERRCODE and HINT —
  --    everything financial's BLOCK behaviour depends on — are unchanged.
  IF position(v_new_br IN v_src) = 0
     OR md5(replace(v_src, v_new_br, v_old_br)) <> 'ca26e28a0a0fb88b641485f6a0b5d961' THEN
    RAISE EXCEPTION '137 VERIFY: the body differs from 086 in more than the domain branch';
  END IF;

  -- 3. Truth table of the early-return condition, evaluated with the exact expression in the body:
  --    moosii and an unseeded DB RETURN early (warn, as before); financial and onward fall through
  --    to the block.
  FOREACH d IN ARRAY ARRAY['moosii', 'financial', 'onward', NULL] LOOP
    v_returns := (d IS DISTINCT FROM 'financial' AND d IS DISTINCT FROM 'onward');
    IF v_returns IS DISTINCT FROM (d IS NULL OR d = 'moosii') THEN
      RAISE EXCEPTION '137 VERIFY: early-return for domain % is %, wrong', coalesce(d, 'NULL'), v_returns;
    END IF;
  END LOOP;

  -- 4. The five triggers still call it.
  SELECT count(*) INTO v_trg FROM pg_trigger
   WHERE tgfoid = 'public.content_edit_policy_guard()'::regprocedure AND NOT tgisinternal;
  IF v_trg <> 5 THEN
    RAISE EXCEPTION '137 VERIFY: expected 5 content_edit_policy_guard triggers, found %', v_trg;
  END IF;

  -- 5. The CHECK is the widened one, validated, and every existing domain row passes it.
  SELECT pg_get_constraintdef(oid), convalidated INTO v_check, v_valid FROM pg_constraint
   WHERE conrelid = 'public.app_settings'::regclass AND conname = 'app_settings_domain_valid';
  IF v_check IS DISTINCT FROM $c$CHECK (((key <> 'domain'::text) OR (value = ANY (ARRAY['moosii'::text, 'financial'::text, 'onward'::text]))))$c$
     OR NOT v_valid THEN
    RAISE EXCEPTION '137 VERIFY: app_settings_domain_valid is % (validated=%)', v_check, v_valid;
  END IF;
  SELECT count(*) INTO v_bad FROM public.app_settings
   WHERE key = 'domain' AND value NOT IN ('moosii', 'financial', 'onward');
  IF v_bad <> 0 THEN
    RAISE EXCEPTION '137 VERIFY: % domain row(s) fail the new CHECK', v_bad;
  END IF;

  -- 6. This project's domain row is unchanged (137 writes no data).
  IF (SELECT value FROM public.app_settings WHERE key = 'domain') NOT IN ('moosii', 'financial', 'onward') THEN
    RAISE EXCEPTION '137 VERIFY: domain row changed';
  END IF;

  RAISE NOTICE '137 VERIFY ok: body %, branch-only diff from 086, 5 triggers, CHECK widened and validated',
    md5(v_src);
END $$;

COMMIT;

-- ============================================================================
-- UNDO (only on a project with NO ('domain','onward') row — i.e. financial or Moosii; the restored
-- CHECK would refuse onward's row). Restores 064's CHECK and 086's body verbatim. Guarded the same way.
--
-- BEGIN;
-- DO $$ BEGIN
--   IF md5(replace((SELECT prosrc FROM pg_proc WHERE oid = 'public.content_edit_policy_guard()'::regprocedure), chr(13), ''))
--      <> 'b5e3082372d185a5d34b68748500bee9' THEN RAISE EXCEPTION 'undo 137: guard body is not 137''s'; END IF;
--   IF EXISTS (SELECT 1 FROM public.app_settings WHERE key = 'domain' AND value = 'onward') THEN
--     RAISE EXCEPTION 'undo 137: this is the onward project — do not undo here'; END IF;
-- END $$;
-- ALTER TABLE public.app_settings DROP CONSTRAINT app_settings_domain_valid;
-- ALTER TABLE public.app_settings ADD CONSTRAINT app_settings_domain_valid
--   CHECK (key <> 'domain' OR value IN ('moosii', 'financial'));
-- -- then re-run the CREATE OR REPLACE FUNCTION + COMMENT ON FUNCTION from
-- -- migrations/086_fix_content_edit_guard_financial.sql (lines between its BEGIN and COMMIT,
-- -- skipping its own md5 DO-block, which would refuse 137's body), and check:
-- --   SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc
-- --    WHERE oid = 'public.content_edit_policy_guard()'::regprocedure;   -- EXPECT ca26e28a0a0fb88b641485f6a0b5d961
-- COMMIT;
-- ============================================================================
