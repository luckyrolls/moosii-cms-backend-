-- ============================================================================
-- ONWARD 005: this project is an explicit DEMO database — demo_mode + Mark's approve/publish
--   *** ONWARD ONLY ***   — DRAFT (pending apply)   — CLASS: REVIEW REQUIRED (capability change)
-- ============================================================================
-- WHY (Mark, 2026-12-05): the current onward project (ref kgidcpuvsktqwwrzyvne, FREE Supabase org)
-- is DEMO-ONLY. Mark approves and publishes the demo content himself; nobody else sees it. The real
-- pilot database will be created fresh later with D1 intact (nobody can clinically approve or
-- publish) and is rebuilt from `000a` + `000` + `001` in the PAID org. THIS project is wiped, never
-- promoted — so the capability it hands out cannot leak into the pilot by being "already there".
--
-- WHAT THIS CHANGES — and it is the first file to loosen a clinical gate, hence REVIEW REQUIRED:
--   1. app_settings: a new row `demo_mode = 'true'`. It is the DATABASE's own record that this
--      project is a demo, so the fact survives any conversation, dashboard or doc. Nothing in the
--      backend reads it yet (see "PROPOSED, NOT BUILT" at the foot).
--   2. `public."user"`: Mark's existing super_admin row gets `can_approve_clinical = true` and
--      `can_publish = true` — the exact two flags onward/001 deliberately set to FALSE under D1.
--      ONE row, named by uid on the command line. Nothing else is touched.
--
-- WHAT THIS DOES **NOT** CHANGE: `role` (already super_admin), `can_review_editorial` (already
-- true, and VERIFY asserts it did not move), migration 137's published-content edit block (D2 — a
-- published lesson is still edit-locked on onward), and every other row in every other table.
--
-- D1 AFTER THIS FILE: D1 no longer holds on THIS project, by decision. It still governs the pilot
-- database, where 001 is applied and 005 is NOT. onward/001's VERIFY asserts "0 clinical approvers
-- and 0 publishers" — that assertion was true at 001's apply and this file is the sanctioned,
-- reviewed exception to it. The two files disagree on purpose; see the boot-check proposal below
-- for how that disagreement is made loud rather than silent.
--
-- WHAT GOVERNS app_settings KEYS (asked at brief time — answered from the live catalog, onward
-- 2026-12-06): NOTHING restricts WHICH keys may exist. `app_settings` carries
-- `app_settings_pkey PRIMARY KEY (key)` and four per-key VALUE checks, every one of the shape
-- `key <> '<name>' OR value <matches>`:
--     app_settings_domain_valid               key <> 'domain' OR value IN (moosii, financial, onward)
--     app_settings_grounding_max_chars_valid  key <> 'grounding_max_chars' OR value ~ '^[1-9][0-9]*$'
--     app_settings_followup_positive          key <> ANY(followup_max_asks, followup_grace_days) OR …
--     app_settings_followup_bonus_valid       key <> 'followup_verified_bonus' OR value ~ '^(0|[1-9][0-9]*)$'
-- So a new key needs NO constraint change — there is no key whitelist to join. This file adds a
-- VALUE check for the new key in the same house shape (110/113 did exactly this for theirs), so
-- "demo_mode is the word true or the word false" is structural rather than a convention. It is
-- INERT on financial and Moosii (neither has a demo_mode row), and it is the one line in this file
-- that is pure hygiene — strike it in review and nothing else changes.
--
-- HOW (psql only — the uid is the only input, and no uid or email is committed to the repo):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -v mark_uid=<Mark's onward auth uid> \
--        -f migrations/onward/005_demo_mode.sql
-- Idempotent: the app_settings row is INSERT … ON CONFLICT DO UPDATE and the capability UPDATE is
-- a fixed assignment, so a second run is a no-op.
--
-- PRE-CHECK (all four refuse the run): app_settings.domain = 'onward'; THIS project by
-- pg_control_system().system_identifier = 7709921036448056681 (a domain row can be edited, a
-- system identifier cannot — so this is the check that a Moosii or financial connection string
-- cannot sneak past); exactly ONE super_admin, and it is the uid passed in; ZERO non-admin users
-- (a real app parent on this project would mean it is not a demo any more).
--
-- VERIFY (RAISEs, so a failure rolls the whole file back): demo_mode = 'true'; EXACTLY one clinical
-- approver and EXACTLY one publisher and both are that uid; Mark's role and can_review_editorial
-- unchanged; the domain row untouched; every other user row byte-identical (fingerprinted before
-- the writes, compared after).
--
-- PROPOSED, NOT BUILT (both are code, deliberately not in this migration — see the report):
--   (a) A BOOT CHECK that refuses to start when `demo_mode` is absent but 001's "zero approvers"
--       no longer holds, i.e. the next pilot database cannot quietly acquire a publisher.
--   (b) A visible DEMO banner in the CMS, keyed off demo_mode. NOTE for whoever builds it:
--       app_settings has RLS ON with ZERO policies on onward (checked 2026-12-06), so the CMS's
--       anon/authenticated client CANNOT read this row. The flag has to reach the browser through
--       the backend — `GET /version` already carries `domain` and the CMS already reads it at
--       bootstrap, so that is the cheap door.
-- ============================================================================

BEGIN;

-- The uid arrives as a psql variable. onward/001 did `SELECT set_config(...)`, which ECHOES the
-- uid to stdout (and so into any pasted log); it is carried through a temp table and loaded by a
-- DO block instead, so nothing prints it. psql does not interpolate variables inside
-- dollar-quoted text, which is why the interpolation and the set_config are two steps.
CREATE TEMP TABLE demo_005_arg ON COMMIT DROP AS SELECT :'mark_uid'::text AS mark_uid;
DO $arg$ BEGIN PERFORM set_config('onward.mark_uid', (SELECT mark_uid FROM demo_005_arg), true); END $arg$;

-- ---- Fingerprint BEFORE the writes, so VERIFY can prove nothing else moved ----------------
CREATE TEMP TABLE demo_005_user_before ON COMMIT DROP AS
SELECT id, role, can_review_editorial, can_approve_clinical, can_publish, is_test_account
FROM public."user";

CREATE TEMP TABLE demo_005_settings_before ON COMMIT DROP AS
SELECT key, value FROM public.app_settings;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_uid    text := current_setting('onward.mark_uid');
  v_domain text;
  v_sysid  text;
  v_super  int;
  v_other  int;
  v_rows   int;
BEGIN
  -- (1) the domain row
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %',
      coalesce(v_domain, '<unset> — run onward/000 first');
  END IF;

  -- (2) THIS project, not merely a project claiming to be onward. A connection string can be
  --     wrong in a way the domain row cannot detect; the system identifier cannot be edited.
  SELECT system_identifier::text INTO v_sysid FROM pg_control_system();
  IF v_sysid IS DISTINCT FROM '7709921036448056681' THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: system_identifier is %, expected 7709921036448056681 (the demo onward project, ref kgidcpuvsktqwwrzyvne). This file grants publish rights and must never run on the pilot database, financial (7678069749886157684) or Moosii (7481590244898220655)', v_sysid;
  END IF;

  -- (3) the uid is a uuid, exists in auth, and IS the one super_admin
  IF v_uid !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: mark_uid % is not a uuid', v_uid;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v_uid::uuid) THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: no auth user with that uid on this project';
  END IF;

  SELECT count(*) INTO v_super FROM public."user" WHERE role = 'super_admin';
  IF v_super <> 1 THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: % super_admin(s) on this project, expected exactly 1 — a demo database has one operator, so stop and look before granting publish', v_super;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public."user" WHERE id = v_uid::uuid AND role = 'super_admin') THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: the uid passed in is not the super_admin row — wrong uid, or the capability would land on the wrong account';
  END IF;

  -- (4) zero non-admin users: a real app parent here means this is not a demo
  SELECT count(*) INTO v_other FROM public."user" WHERE role NOT IN ('admin', 'super_admin');
  IF v_other <> 0 THEN
    RAISE EXCEPTION 'onward 005 PRE-CHECK: % non-admin user row(s) on this project — demo mode assumes nobody but the operator, so this needs a human decision, not a migration', v_other;
  END IF;

  SELECT count(*) INTO v_rows FROM demo_005_user_before;
  RAISE NOTICE 'onward 005 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, 1 super_admin (the uid passed in), 0 non-admin users; % user row(s) and % app_settings row(s) fingerprinted',
    v_rows, (SELECT count(*) FROM demo_005_settings_before);
END $pre$;

-- ---- 1. demo_mode -------------------------------------------------------------------------
-- The value check first, so the INSERT below is validated by it rather than trusted.
ALTER TABLE public.app_settings DROP CONSTRAINT IF EXISTS app_settings_demo_mode_valid;
ALTER TABLE public.app_settings
  ADD CONSTRAINT app_settings_demo_mode_valid
  CHECK (key <> 'demo_mode' OR value IN ('true', 'false'));

INSERT INTO public.app_settings (key, value) VALUES ('demo_mode', 'true')
ON CONFLICT (key) DO UPDATE SET value = 'true', updated_at = now();

COMMENT ON TABLE public.app_settings IS
  'Deployment-scoped settings the DATABASE itself needs (migration 064). domain = moosii | '
  'financial | onward MUST match the backend DOMAIN env — src/lib/domain.ts fails the boot if '
  'they differ. demo_mode = true marks a DEMO database whose content is approved and published '
  'by its own operator (onward/005); absent means a real deployment.';

-- ---- 2. Mark's capabilities ---------------------------------------------------------------
-- ONE row, by uid. `role` and `can_review_editorial` are deliberately NOT in the SET list.
-- (`is_test_account` is not either, so 127's BEFORE UPDATE OF trigger never fires.)
UPDATE public."user"
   SET can_approve_clinical = true,
       can_publish          = true
 WHERE id = current_setting('onward.mark_uid')::uuid;

DO $upd$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public."user"
                  WHERE id = current_setting('onward.mark_uid')::uuid
                    AND can_approve_clinical AND can_publish) THEN
    RAISE EXCEPTION 'onward 005: the capability UPDATE did not take on the uid passed in';
  END IF;
END $upd$;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_uid    uuid := current_setting('onward.mark_uid')::uuid;
  v_demo   text;
  v_domain text;
  v_clin   int;
  v_pub    int;
  v_clin_m boolean;
  v_pub_m  boolean;
  v_moved  int;
  r        record;
  b        record;
BEGIN
  -- (a) demo_mode is set, and the domain row is untouched
  SELECT value INTO v_demo   FROM public.app_settings WHERE key = 'demo_mode';
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_demo IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'onward 005 VERIFY: app_settings.demo_mode is %, expected true', coalesce(v_demo, '<missing>');
  END IF;
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 005 VERIFY: app_settings.domain is now % — this file must not touch it', coalesce(v_domain, '<missing>');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid = 'public.app_settings'::regclass
                    AND conname = 'app_settings_demo_mode_valid' AND convalidated) THEN
    RAISE EXCEPTION 'onward 005 VERIFY: app_settings_demo_mode_valid is missing or not validated';
  END IF;
  -- no OTHER settings key changed value, and only demo_mode was added
  SELECT count(*) INTO v_moved
    FROM demo_005_settings_before b2
    LEFT JOIN public.app_settings a ON a.key = b2.key
   WHERE a.value IS DISTINCT FROM b2.value;
  IF v_moved <> 0 THEN
    RAISE EXCEPTION 'onward 005 VERIFY: % pre-existing app_settings row(s) changed value', v_moved;
  END IF;
  IF (SELECT count(*) FROM public.app_settings) <> (SELECT count(*) FROM demo_005_settings_before) + 1 THEN
    RAISE EXCEPTION 'onward 005 VERIFY: app_settings row count moved by more than the one new key';
  END IF;

  -- (b) EXACTLY one clinical approver and one publisher, and both are that uid
  -- `min(uuid)` does not exist in PostgreSQL, and the question is not "which is the smallest id"
  -- anyway: it is "is there exactly one, and is EVERY one of them that uid". bool_and says so
  -- directly. coalesce covers the empty set, which v_clin <> 1 catches first.
  SELECT count(*), coalesce(bool_and(id = v_uid), false) INTO v_clin, v_clin_m
    FROM public."user" WHERE can_approve_clinical;
  SELECT count(*), coalesce(bool_and(id = v_uid), false) INTO v_pub, v_pub_m
    FROM public."user" WHERE can_publish;
  IF v_clin <> 1 OR NOT v_clin_m THEN
    RAISE EXCEPTION 'onward 005 VERIFY: % clinical approver(s) on this project (all of them the uid passed in: %), expected exactly 1 and that uid', v_clin, v_clin_m;
  END IF;
  IF v_pub <> 1 OR NOT v_pub_m THEN
    RAISE EXCEPTION 'onward 005 VERIFY: % publisher(s) on this project (all of them the uid passed in: %), expected exactly 1 and that uid', v_pub, v_pub_m;
  END IF;

  -- (c) Mark's row: role and editorial review did NOT move
  SELECT role, can_review_editorial, is_test_account INTO r FROM public."user" WHERE id = v_uid;
  SELECT role, can_review_editorial, is_test_account INTO b FROM demo_005_user_before WHERE id = v_uid;
  IF r.role IS DISTINCT FROM b.role
     OR r.can_review_editorial IS DISTINCT FROM b.can_review_editorial
     OR r.is_test_account IS DISTINCT FROM b.is_test_account THEN
    RAISE EXCEPTION 'onward 005 VERIFY: role/can_review_editorial/is_test_account moved (% / % / % → % / % / %) — this file changes two capability columns and nothing else',
      b.role, b.can_review_editorial, b.is_test_account, r.role, r.can_review_editorial, r.is_test_account;
  END IF;
  IF r.role IS DISTINCT FROM 'super_admin' THEN
    RAISE EXCEPTION 'onward 005 VERIFY: the row is %, expected super_admin', r.role;
  END IF;

  -- (d) no OTHER user row moved at all, and none was added or removed
  SELECT count(*) INTO v_moved
    FROM demo_005_user_before b2
    JOIN public."user" u ON u.id = b2.id
   WHERE b2.id <> v_uid
     AND (u.role, u.can_review_editorial, u.can_approve_clinical, u.can_publish, u.is_test_account)
      IS DISTINCT FROM
         (b2.role, b2.can_review_editorial, b2.can_approve_clinical, b2.can_publish, b2.is_test_account);
  IF v_moved <> 0 THEN
    RAISE EXCEPTION 'onward 005 VERIFY: % other user row(s) changed', v_moved;
  END IF;
  IF (SELECT count(*) FROM public."user") <> (SELECT count(*) FROM demo_005_user_before) THEN
    RAISE EXCEPTION 'onward 005 VERIFY: the user row count changed';
  END IF;

  RAISE NOTICE 'onward 005 VERIFY ok: demo_mode = true (value CHECK present and validated, domain row untouched); exactly 1 clinical approver and 1 publisher, both the uid passed in; role still super_admin and can_review_editorial unchanged; no other user row and no other setting moved';
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY (the CMS, Mark's own login):
--   • clinical approve is now AVAILABLE on a card that is editorially reviewed;
--   • a fully approved lesson can be PUBLISHED (126's other preconditions still apply: every
--     card approved, no pending quiz question, not archived, and an approved image where 129
--     requires one) — publish is no longer a flat 403 publish_not_permitted;
--   • a published lesson is still EDIT-BLOCKED (137, D2) — demo mode does not touch that.
-- READ-BACK (read-only, any time):
--   SELECT key, value FROM app_settings ORDER BY key;
--   SELECT count(*) FILTER (WHERE can_approve_clinical) AS clin,
--          count(*) FILTER (WHERE can_publish) AS pub FROM "user";
-- ---------------------------------------------------------------------------
