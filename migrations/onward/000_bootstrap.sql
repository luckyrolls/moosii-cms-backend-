-- ============================================================================
-- ONWARD 000: bootstrap a fresh `moosii-onward` project   *** ONWARD ONLY ***   — DRAFT (pending apply)
-- ============================================================================
-- RUN ON: a NEW onward Supabase project whose `public` schema was restored from a schema-only dump of
-- Moosii taken AFTER migration 137 was applied there (docs/onward-standup.md). Never on Moosii or
-- financial — the PRE-CHECK refuses both.
--
-- HOW (psql only; the Supabase SQL editor cannot pass the parameter):
--   psql "$ONWARD_DB_URL" -X -v ON_ERROR_STOP=1 -v onward_ref=<onward project ref> \
--        -f migrations/onward/000_bootstrap.sql
--   <onward project ref> = the 20-letter id in the project URL https://<ref>.supabase.co.
--   Omitting -v onward_ref makes psql fail on the first statement, before anything changes.
--
-- WHAT A SCHEMA DUMP DOES NOT CARRY (docs/FINDINGS-cancer-backend.md §1), added here — the onward
-- equivalent of financial's 087 + 088 + 128's seed row + the 064 domain row:
--   1. auth.users triggers  new_user_trigger / on_auth_user_verified / on_user_update — definitions
--      exactly as on Moosii. The functions they call came over in the dump (public schema).
--   2. sync_image_assets_from_storage() rebuilt with ONWARD's public URL. The dumped body hardcodes
--      Moosii's (https://szhihepbqzbbmxybluql.supabase.co/…/lessons/); left alone, every onward
--      image_assets.url would point at Moosii and image approval would 409 image_not_linkable.
--      Built from the dumped body with ONLY the project ref swapped; VERIFY proves that by hash.
--   3. storage.objects triggers  trg_sync_image_assets_from_storage_ins/_upd,
--      trg_delete_image_assets_on_storage_delete — exactly as on Moosii. (054's strict P0001 twin
--      stays dropped.)
--   4. The `lessons` bucket — public, 50 MB, no MIME limit — the ONLY bucket backend and CMS use.
--   5. Seed rows:
--        app_settings ('domain','onward')  — the backend exits at boot unless DOMAIN matches it.
--        consts (id 1)                     — Moosii's values (as financial's 088). Needed so the
--                                            sign-up trigger writes user_configurations. The fee /
--                                            trial / moosie values are Moosii's product values and
--                                            meaningless for onward: change the row if it matters.
--        catalog_mode_switches             — one seed row, mode 'live' (as financial). Without it
--                                            /admin/catalog-mode is 503 and track import is 500.
--
-- DELIBERATELY NOT HERE:
--   * No prompts / prompt_blocks / content_size_profiles rows — generation is OFF on onward (D4); a
--     generation job fails cleanly on the missing row. VERIFY asserts both tables are empty.
--   * No pg_cron job, no Vault secret, no pg_net (nothing on onward is scheduled yet).
--   * No storage policies (Moosii's blanket allow_all must never be copied).
--   * Mark's user row — it must exist in auth.users first (his sign-up). That is 001.
--   * The other app_settings keys (grounding_max_chars, followup_*): generation / app only.
--
-- Idempotent: DROP TRIGGER IF EXISTS + CREATE, ON CONFLICT DO NOTHING, seed rows only when absent,
-- the sync function rebuilt only while it still names Moosii.
-- ============================================================================

BEGIN;

-- The parameter. psql substitutes :'onward_ref' here (and only here); everything below reads it
-- back with current_setting, because psql does not substitute inside dollar-quoted DO bodies.
SELECT set_config('onward.project_ref', :'onward_ref', true);

-- ---------------------------------------------------------------------------
-- PRE-CHECK — RAISES on failure; nothing has been changed yet.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_ref    text := current_setting('onward.project_ref');
  v_other  int;
  v_dom    text;
  v_check  text;
  v_guard  text;
  bad      text;
BEGIN
  -- The parameter is a real project ref, and not one of the two existing projects'.
  IF v_ref !~ '^[a-z]{20}$' THEN
    RAISE EXCEPTION 'onward 000: onward_ref % is not a 20-letter Supabase project ref', v_ref;
  END IF;
  IF v_ref IN ('szhihepbqzbbmxybluql', 'gwxeaygksankbncptlle') THEN
    RAISE EXCEPTION 'onward 000: onward_ref % is the Moosii or financial project, not onward', v_ref;
  END IF;

  -- A fresh project: app_settings is EMPTY, or (re-run) holds onward's domain row and nothing else
  -- that names another domain. Moosii and financial both have a domain row, so both are refused.
  SELECT value INTO v_dom FROM public.app_settings WHERE key = 'domain';
  SELECT count(*) INTO v_other FROM public.app_settings WHERE key <> 'domain';
  IF v_dom IS NOT NULL AND v_dom <> 'onward' THEN
    RAISE EXCEPTION 'onward 000 is ONWARD ONLY: app_settings.domain is %', v_dom;
  END IF;
  IF v_dom IS NULL AND v_other > 0 THEN
    RAISE EXCEPTION 'onward 000: app_settings has % row(s) but no domain row — not a fresh dump', v_other;
  END IF;

  -- The schema is Moosii's at 136 + 137:
  --   136: jobs.stop_requested_at exists.
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema = 'public' AND table_name = 'jobs' AND column_name = 'stop_requested_at') THEN
    RAISE EXCEPTION 'onward 000: jobs.stop_requested_at missing — the dump predates migration 136';
  END IF;
  --   137: the domain CHECK admits onward, and the edit guard is 137's body (onward = BLOCK, D2).
  SELECT pg_get_constraintdef(oid) INTO v_check FROM pg_constraint
   WHERE conrelid = 'public.app_settings'::regclass AND conname = 'app_settings_domain_valid';
  IF v_check IS DISTINCT FROM $c$CHECK (((key <> 'domain'::text) OR (value = ANY (ARRAY['moosii'::text, 'financial'::text, 'onward'::text]))))$c$ THEN
    RAISE EXCEPTION 'onward 000: app_settings_domain_valid is % — re-dump Moosii AFTER migration 137', coalesce(v_check, 'MISSING');
  END IF;
  v_guard := md5(replace((SELECT prosrc FROM pg_proc
                           WHERE oid = 'public.content_edit_policy_guard()'::regprocedure), chr(13), ''));
  IF v_guard <> 'b5e3082372d185a5d34b68748500bee9' THEN
    RAISE EXCEPTION 'onward 000: content_edit_policy_guard() md5 % is not 137''s — re-dump Moosii AFTER migration 137', v_guard;
  END IF;

  -- The trigger functions are the bodies this file was written against (Moosii, read 2026-12-02 —
  -- the same hashes 087 guarded on). sync_image_assets_from_storage may already be onward's on a
  -- re-run; that case is checked in VERIFY by swapping the ref back.
  SELECT string_agg(e.fn || ' (md5 ' || coalesce(md5(replace(p.prosrc, chr(13), '')), 'MISSING') || ')', ', ')
    INTO bad
    FROM (VALUES
      ('create_new_user',                       '9f11a16799b58a6a5a9e571bc3a19a7c'),
      ('handle_user_verification_update',       '50f434cee2c121d293fce58239ab5861'),
      ('update_auth_provider',                  '124c91a363655811713fd42c5562fc4f'),
      ('delete_image_assets_on_storage_delete', 'a1172781c7652ec8b52d87a7922197ca'),
      ('sync_image_assets_from_storage',        'cda2100918eca999d23bb28c77069819')
    ) AS e(fn, ok)
    LEFT JOIN pg_proc p ON p.pronamespace = 'public'::regnamespace AND p.proname = e.fn
   WHERE p.oid IS NULL
      OR md5(replace(replace(p.prosrc, chr(13), ''),
                     'https://' || v_ref || '.supabase.co/', 'https://szhihepbqzbbmxybluql.supabase.co/')) <> e.ok;
  IF bad IS NOT NULL THEN
    RAISE EXCEPTION 'onward 000: unexpected trigger function body: % — re-base before applying', bad;
  END IF;

  -- Privileges this file needs (postgres has them on every Supabase project checked so far).
  IF NOT (has_table_privilege('auth.users', 'TRIGGER')
          AND has_table_privilege('storage.objects', 'TRIGGER')
          AND has_table_privilege('storage.buckets', 'INSERT')) THEN
    RAISE EXCEPTION 'onward 000: missing TRIGGER on auth.users/storage.objects or INSERT on storage.buckets';
  END IF;

  RAISE NOTICE 'onward 000 PRE-CHECK ok: ref %, domain row %', v_ref, coalesce(v_dom, '(none yet)');
END $$;

-- ---- 1. Sign-up: the three auth.users triggers (definitions exactly as on Moosii) ----
DROP TRIGGER IF EXISTS new_user_trigger ON auth.users;
CREATE TRIGGER new_user_trigger
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.create_new_user();

DROP TRIGGER IF EXISTS on_auth_user_verified ON auth.users;
CREATE TRIGGER on_auth_user_verified
  AFTER UPDATE ON auth.users
  FOR EACH ROW
  WHEN (old.email_confirmed_at IS NULL AND new.email_confirmed_at IS NOT NULL)
  EXECUTE FUNCTION public.handle_user_verification_update();

DROP TRIGGER IF EXISTS on_user_update ON auth.users;
CREATE TRIGGER on_user_update
  AFTER UPDATE ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.update_auth_provider();

-- ---- 2. Image sync: ONWARD's public URL (the parameter) ----
-- The dumped definition with only the project ref replaced — same body, owner, SECURITY DEFINER.
DO $$
DECLARE
  v_ref text := current_setting('onward.project_ref');
  v_def text := pg_get_functiondef('public.sync_image_assets_from_storage()'::regprocedure);
BEGIN
  IF position('https://szhihepbqzbbmxybluql.supabase.co/' IN v_def) > 0 THEN
    EXECUTE replace(v_def, 'https://szhihepbqzbbmxybluql.supabase.co/', 'https://' || v_ref || '.supabase.co/');
    RAISE NOTICE 'onward 000: sync_image_assets_from_storage now targets https://%.supabase.co', v_ref;
  ELSE
    RAISE NOTICE 'onward 000: sync_image_assets_from_storage already rebuilt (re-run)';
  END IF;
END $$;

-- ---- 3. The three storage.objects triggers (definitions exactly as on Moosii) ----
DROP TRIGGER IF EXISTS trg_sync_image_assets_from_storage_ins ON storage.objects;
CREATE TRIGGER trg_sync_image_assets_from_storage_ins
  AFTER INSERT ON storage.objects
  FOR EACH ROW EXECUTE FUNCTION public.sync_image_assets_from_storage();

DROP TRIGGER IF EXISTS trg_sync_image_assets_from_storage_upd ON storage.objects;
CREATE TRIGGER trg_sync_image_assets_from_storage_upd
  AFTER UPDATE OF name, bucket_id ON storage.objects
  FOR EACH ROW EXECUTE FUNCTION public.sync_image_assets_from_storage();

DROP TRIGGER IF EXISTS trg_delete_image_assets_on_storage_delete ON storage.objects;
CREATE TRIGGER trg_delete_image_assets_on_storage_delete
  AFTER DELETE ON storage.objects
  FOR EACH ROW EXECUTE FUNCTION public.delete_image_assets_on_storage_delete();

-- ---- 4. The `lessons` bucket (as on Moosii and financial: public, 50 MB, no MIME restriction) ----
INSERT INTO storage.buckets (id, name, public, file_size_limit)
VALUES ('lessons', 'lessons', true, 52428800)
ON CONFLICT (id) DO NOTHING;

-- ---- 5. Seed rows ----
INSERT INTO public.app_settings (key, value) VALUES ('domain', 'onward')
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.consts
  (id, weight_factor, mlp_limit, daily_limit, moosi_to_add, monthly_fee, yearly_fee, free_trial_days)
VALUES
  (1, 1.5, 20, 50, 10, 9.99, 99.9, 7)          -- Moosii's row, read 2026-12-02 (same as financial's 088)
ON CONFLICT (id) DO NOTHING;

-- Same seed 128 writes, with financial's mode: a brand-new catalog is live; nothing was backfilled.
INSERT INTO public.catalog_mode_switches (mode, previous_mode, actor_id, actor_role,
                                          tracks_archived, tracks_unarchived,
                                          backfill_archived_ids, backfill_unarchived_ids)
SELECT 'live', NULL, NULL, 'migration', 0, 0, '[]'::jsonb, '[]'::jsonb
 WHERE NOT EXISTS (SELECT 1 FROM public.catalog_mode_switches);

-- ---------------------------------------------------------------------------
-- VERIFY — RAISES on failure, which rolls the whole bootstrap back.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_ref  text := current_setting('onward.project_ref');
  v_src  text := replace((SELECT prosrc FROM pg_proc
                           WHERE oid = 'public.sync_image_assets_from_storage()'::regprocedure), chr(13), '');
  v_defs text[];
  v_want text[] := ARRAY[
    'CREATE TRIGGER new_user_trigger AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION create_new_user()',
    'CREATE TRIGGER on_auth_user_verified AFTER UPDATE ON auth.users FOR EACH ROW WHEN (((old.email_confirmed_at IS NULL) AND (new.email_confirmed_at IS NOT NULL))) EXECUTE FUNCTION handle_user_verification_update()',
    'CREATE TRIGGER on_user_update AFTER UPDATE ON auth.users FOR EACH ROW EXECUTE FUNCTION update_auth_provider()',
    'CREATE TRIGGER trg_delete_image_assets_on_storage_delete AFTER DELETE ON storage.objects FOR EACH ROW EXECUTE FUNCTION delete_image_assets_on_storage_delete()',
    'CREATE TRIGGER trg_sync_image_assets_from_storage_ins AFTER INSERT ON storage.objects FOR EACH ROW EXECUTE FUNCTION sync_image_assets_from_storage()',
    'CREATE TRIGGER trg_sync_image_assets_from_storage_upd AFTER UPDATE OF name, bucket_id ON storage.objects FOR EACH ROW EXECUTE FUNCTION sync_image_assets_from_storage()'
  ];
  r record;
  v_any  boolean;
BEGIN
  -- Triggers: exactly Moosii's six definitions (pg_get_triggerdef as read on Moosii, 2026-12-02).
  SELECT array_agg(pg_get_triggerdef(t.oid) ORDER BY t.tgname) INTO v_defs
    FROM pg_trigger t
   WHERE NOT t.tgisinternal
     AND t.tgrelid IN ('auth.users'::regclass, 'storage.objects'::regclass)
     AND t.tgname IN ('new_user_trigger', 'on_auth_user_verified', 'on_user_update',
                      'trg_sync_image_assets_from_storage_ins', 'trg_sync_image_assets_from_storage_upd',
                      'trg_delete_image_assets_on_storage_delete');
  IF v_defs IS DISTINCT FROM v_want THEN
    RAISE EXCEPTION 'onward 000 VERIFY: trigger definitions differ from Moosii''s: %', v_defs;
  END IF;

  -- Sync function: names onward, not Moosii or financial, and is Moosii's body with only the ref swapped.
  IF position('https://' || v_ref || '.supabase.co/storage/v1/object/public/lessons/' IN v_src) = 0
     OR position('szhihepbqzbbmxybluql' IN v_src) > 0
     OR position('gwxeaygksankbncptlle' IN v_src) > 0
     OR md5(replace(v_src, 'https://' || v_ref || '.supabase.co/', 'https://szhihepbqzbbmxybluql.supabase.co/'))
        <> 'cda2100918eca999d23bb28c77069819' THEN
    RAISE EXCEPTION 'onward 000 VERIFY: sync_image_assets_from_storage is not Moosii''s body with onward''s ref';
  END IF;

  -- Bucket.
  SELECT id, public, file_size_limit INTO r FROM storage.buckets WHERE id = 'lessons';
  IF r.id IS NULL OR NOT r.public OR r.file_size_limit IS DISTINCT FROM 52428800 THEN
    RAISE EXCEPTION 'onward 000 VERIFY: lessons bucket missing or wrong (public %, limit %)', r.public, r.file_size_limit;
  END IF;

  -- Seed rows.
  IF (SELECT value FROM public.app_settings WHERE key = 'domain') IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 000 VERIFY: app_settings.domain is not onward';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.consts WHERE id = 1 AND mlp_limit = 20 AND daily_limit = 50 AND moosi_to_add = 10) THEN
    RAISE EXCEPTION 'onward 000 VERIFY: consts row 1 missing or unexpected';
  END IF;
  IF public.current_catalog_mode() IS DISTINCT FROM 'live' THEN
    RAISE EXCEPTION 'onward 000 VERIFY: catalog mode is %, expected live', public.current_catalog_mode();
  END IF;

  -- Generation OFF (D4): no prompt rows of any kind.
  IF EXISTS (SELECT 1 FROM public.prompts) OR EXISTS (SELECT 1 FROM public.prompt_blocks) THEN
    RAISE EXCEPTION 'onward 000 VERIFY: prompts/prompt_blocks are not empty — generation must stay off on onward';
  END IF;

  -- Nothing scheduled, no secrets (where those extensions exist at all).
  -- ⚠ The guard MUST be nested and the read MUST be dynamic. A single
  --     IF to_regclass('cron.job') IS NOT NULL AND EXISTS (SELECT 1 FROM cron.job)
  -- raises `relation "cron.job" does not exist`: PL/pgSQL PLANS the whole IF condition before
  -- evaluating it, so the static reference has to resolve even though the guard is false — `AND`
  -- does not short-circuit at plan time. pg_cron is deliberately NOT enabled on onward (stand-up
  -- step 4), so cron.job is absent there and present on financial and Moosii, which is why this
  -- onward-only file is where it surfaced (rehearsal, 2026-12-04). supabase_vault IS a new-project
  -- default so vault.secrets exists today, but it gets the same shape rather than relying on that.
  IF to_regclass('cron.job') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (SELECT 1 FROM cron.job)' INTO v_any;
    IF v_any THEN
      RAISE EXCEPTION 'onward 000 VERIFY: cron.job is not empty — nothing should be scheduled on onward';
    END IF;
  END IF;
  IF to_regclass('vault.secrets') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (SELECT 1 FROM vault.secrets)' INTO v_any;
    IF v_any THEN
      RAISE EXCEPTION 'onward 000 VERIFY: vault.secrets is not empty';
    END IF;
  END IF;

  RAISE NOTICE 'onward 000 VERIFY ok: 6 triggers, sync → %, lessons bucket, domain/consts/catalog seeded, no prompts', v_ref;
END $$;

COMMIT;

-- ============================================================================
-- AFTER APPLYING (rolled back — proves the triggers fire; writes nothing):
--   BEGIN;
--     INSERT INTO auth.users (id, email, created_at, raw_app_meta_data, aud, role)
--       VALUES ('0a000000-0000-4000-8000-000000000001', 'zz-verify-onward@example.invalid', now(),
--               '{"provider":"email"}', 'authenticated', 'authenticated');
--     SELECT role, can_publish, can_approve_clinical FROM public."user"
--      WHERE id = '0a000000-0000-4000-8000-000000000001';                         -- EXPECT user | f | f
--     SELECT count(*) FROM user_configurations WHERE user_id = '0a000000-0000-4000-8000-000000000001';  -- EXPECT 1
--     INSERT INTO storage.objects (bucket_id, name) VALUES ('lessons', 'zz_verify_onward/zz.webp');
--     SELECT url FROM image_assets WHERE path = 'zz_verify_onward/zz.webp';
--       -- EXPECT https://<onward ref>.supabase.co/storage/v1/object/public/lessons/zz_verify_onward/zz.webp
--   ROLLBACK;
--
-- UNDO: this is a fresh project with nothing else in it — delete and recreate the project rather than
-- unpicking the file.
-- ============================================================================
