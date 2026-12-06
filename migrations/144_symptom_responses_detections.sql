-- ============================================================================
-- 144: the self-reported physical-symptom layer — two NEW tables
--   SHARED (moosii | financial | onward)   — DRAFT (pending apply)   — CLASS: ADDITIVE
-- ============================================================================
-- WHY (Mark, 2026-12-06; docs/FINDINGS-onward-freetext.md): onward's free-text updates come from
-- adults living after cancer, and a self-reported NEW or CHANGED physical symptom is its own
-- signal — not distress, not child health. The model extracts it; CODE decides what happens:
--   * EVERY proposed enrichment for that update is dropped (`applySymptomGate`), because a symptom
--     says something about a body, not about which support content someone needs. The specific
--     hazard is a symptom being read as "they are frightened" and routing them onto a worry track.
--     The gate ALSO closes when the assessment was unreadable after the retries
--     (suppressed_reason = 'symptom_unreadable'): no message is shown then, but no track gets
--     through either, because we cannot know the proposals are safe.
--   * ONE fixed response is shown: "contact your care team". It REPLACES the ack and sits below a
--     child's emergency, above a child's same_day (`orderResponses`).
--
-- WHAT: two tables and nothing else. No column on an existing table, no trigger, no data, no
-- change to any existing object. INERT until a project seeds the response row AND its active
-- `classify_update` prompt requires `physical_symptom` — neither is true anywhere when this runs.
-- The content seeds are SEPARATE, ONWARD-ONLY files (onward/009 copy, onward/010 the prompt).
--
-- WHY NOT AN EXISTING TABLE. The shape is identical to `distress_responses` / `health_responses`,
-- and reuse was considered and rejected:
--   * `health_responses` + a new band — would drag the CHILD-health layer back on (it also needs
--     health_red_flags + health_urgency_rules and `child_health` in the prompt schema), and onward
--     has child health deliberately OFF.
--   * `distress_responses` + a new tier — would put a physical symptom inside the distress
--     machinery: `narrowDistress` exists precisely to strip symptom wording OUT of distress, plus
--     `downgraded_from` auditing and invariant 11's never-downgrade rule. Backwards.
--   * `response_templates` + a new key — has no `resources`, no `is_provisional`, and
--     `selectVariant` deliberately ROTATES variants so acks don't repeat. A fixed safety-adjacent
--     response must be byte-identical every time.
-- So: a third sibling, one row, mirroring `health_responses` field for field.
--
-- RLS: BOTH tables are RLS-on with NO POLICY — backend-only, like `distress_detections` and
-- `health_detections`. This is DELIBERATELY TIGHTER than `distress_responses`/`health_responses`,
-- which carry a signed-in read policy: the backend serves the copy inside the `/classify-update`
-- response, so no client ever needs to read the table. These files also REVOKE the default
-- anon/authenticated table grants that Supabase hands every new table — moot under RLS-with-no-
-- policy, but the repo's convention for backend-only objects, and defence in depth if a policy is
-- ever added by mistake.
--
-- `is_provisional` DEFAULTS TO TRUE on the response table: every clinical threshold and copy row is
-- provisional pending the clinical owner (invariant 11).
--
-- HOW (psql only, no parameters):
--   psql "$<PROJECT>_DB_URL" -X -v ON_ERROR_STOP=1 -f migrations/144_symptom_responses_detections.sql
-- Idempotent: CREATE TABLE IF NOT EXISTS, and the PRE-CHECK asserts an existing table already has
-- the right shape rather than silently accepting a different one.
-- APPLY ORDER: FINANCIAL -> ONWARD -> MOOSII, each on its own go.
-- ============================================================================

BEGIN;

-- ---- PRE-CHECK -----------------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_resp   int;
  v_det    int;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  -- Accepts ONWARD. Every shared file from 109 to 136 RAISEd on it; that was the bug, not the rule.
  IF v_domain IS NULL OR v_domain NOT IN ('moosii', 'financial', 'onward') THEN
    RAISE EXCEPTION '144 PRE-CHECK: app_settings.domain is %, expected one of moosii|financial|onward',
      coalesce(v_domain, '(null)');
  END IF;

  -- The FK target must exist: the audit row hangs off the event it came from.
  IF to_regclass('public.user_update_events') IS NULL THEN
    RAISE EXCEPTION '144 PRE-CHECK: public.user_update_events does not exist — this file links the audit rows to it';
  END IF;
  IF to_regclass('auth.users') IS NULL THEN
    RAISE EXCEPTION '144 PRE-CHECK: auth.users does not exist — symptom_detections.user_id references it (the 076 convention)';
  END IF;

  -- A re-run must find the right tables, not merely A table with those names.
  v_resp := (SELECT count(*) FROM information_schema.columns
              WHERE table_schema='public' AND table_name='symptom_responses');
  v_det  := (SELECT count(*) FROM information_schema.columns
              WHERE table_schema='public' AND table_name='symptom_detections');
  IF v_resp > 0 AND v_resp <> 7 THEN
    RAISE EXCEPTION '144 PRE-CHECK: public.symptom_responses already exists with % column(s), expected 7 — look before overwriting', v_resp;
  END IF;
  IF v_det > 0 AND v_det <> 11 THEN
    RAISE EXCEPTION '144 PRE-CHECK: public.symptom_detections already exists with % column(s), expected 11 — look before overwriting', v_det;
  END IF;

  RAISE NOTICE '144 PRE-CHECK ok: domain=%, user_update_events present; symptom_responses %, symptom_detections %',
    v_domain,
    CASE WHEN v_resp = 0 THEN 'absent' ELSE 'already present with the expected 7 columns' END,
    CASE WHEN v_det  = 0 THEN 'absent' ELSE 'already present with the expected 11 columns' END;
END $pre$;

-- ---- 1. symptom_responses — the ONE fixed response ----------------------------------------
CREATE TABLE IF NOT EXISTS public.symptom_responses (
  id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  kind           text        NOT NULL UNIQUE,
  message        text        NOT NULL,
  resources      jsonb       NOT NULL DEFAULT '[]'::jsonb,
  is_provisional boolean     NOT NULL DEFAULT true,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT symptom_responses_kind_valid CHECK (kind = 'self_reported')
);

COMMENT ON TABLE public.symptom_responses IS
  'The fixed response shown when a self-reported NEW or CHANGED physical symptom is extracted from '
  'a free-text update (migration 144). Exactly one row, kind = ''self_reported''. Mirrors '
  'health_responses field for field. Backend-only: RLS on, no policy; the copy reaches the client '
  'inside the /classify-update response, never by a direct read. is_provisional stays TRUE until '
  'the clinical owner signs the copy off (invariant 11).';
COMMENT ON COLUMN public.symptom_responses.resources IS
  'Array of { kind, label, value } — same convention as distress_responses.resources. May be '
  'EMPTY: the onward copy deliberately carries no tappable entry (onward/009).';

ALTER TABLE public.symptom_responses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.symptom_responses FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.symptom_responses TO service_role;

-- ---- 2. symptom_detections — the audit trail ----------------------------------------------
-- Shaped like distress_detections WITHOUT child_id (there is no child here, by construction),
-- plus the two columns that record what the GATE did.
CREATE TABLE IF NOT EXISTS public.symptom_detections (
  id                   uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id             uuid        REFERENCES public.user_update_events(id) ON DELETE CASCADE,
  -- FK TO auth.users AND NOT public."user" (the 076 / decision-D1 convention): user_id is a
  -- Supabase auth uid, and public."user" only PARTIALLY covers that space -- an app user may have
  -- no row there. A FK to public."user" would reject the audit insert for exactly the users most
  -- likely to be missing one, and the insert is deliberately non-throwing, so the audit row would
  -- vanish SILENTLY. auth.users covers every signed-in user. Neither sibling (distress_detections,
  -- health_detections) has any FK on user_id -- that is the gap this closes, not a precedent.
  user_id              uuid        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind                 text        NOT NULL,
  present              boolean     NOT NULL,
  evidence_span        text,
  suppressed_track_ids uuid[]      NOT NULL DEFAULT '{}'::uuid[],
  suppressed_reason    text,
  parse_failed         boolean     NOT NULL DEFAULT false,
  correlation_id       uuid,
  created_at           timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT symptom_detections_kind_valid CHECK (kind = 'self_reported'),
  -- TWO reasons the gate can close (Mark, 2026-12-06): a symptom was reported, or the assessment
  -- was UNREADABLE after the retries. The second one matters because an unreadable answer must not
  -- let a track through -- we cannot know the proposals are safe. See src/classify/physicalSymptom.ts.
  CONSTRAINT symptom_detections_reason_valid
    CHECK (suppressed_reason IS NULL
           OR suppressed_reason IN ('symptom_reported', 'symptom_unreadable')),
  -- A row exists ONLY when something notable happened: a symptom was reported, or the assessment
  -- was unreadable. Never a silent "no symptom" row. (distress_detections_row_is_notable analog.)
  CONSTRAINT symptom_detections_row_is_notable CHECK (present OR parse_failed),
  -- The audit may not say "I dropped these" without saying why, nor claim a reason with nothing
  -- dropped. The two fields are written together or not at all.
  CONSTRAINT symptom_detections_suppression_coherent
    CHECK ((cardinality(suppressed_track_ids) = 0) = (suppressed_reason IS NULL))
);

COMMENT ON TABLE public.symptom_detections IS
  'Audit of every self-reported physical symptom extracted by classify_update, and of every '
  'unreadable assessment (migration 144). Backend-only: RLS on, no policy. Shaped like '
  'distress_detections minus child_id. suppressed_track_ids + suppressed_reason record the '
  'enrichments the symptom gate dropped — the only place that is written down.';
COMMENT ON COLUMN public.symptom_detections.suppressed_track_ids IS
  'The track_ids whose proposals the symptom gate dropped for this update (applySymptomGate). '
  'EMPTY when the gate had nothing to drop. These tracks were NOT added to the plan.';
COMMENT ON COLUMN public.symptom_detections.suppressed_reason IS
  'Why the gate closed: ''symptom_reported'' (a new or changed symptom was extracted) or '
  '''symptom_unreadable'' (the assessment could not be read after the retries, so the proposals '
  'could not be shown to be safe). NULL exactly when suppressed_track_ids is empty.';
COMMENT ON COLUMN public.symptom_detections.parse_failed IS
  'TRUE when the prompt asked for physical_symptom and it was still unreadable after the retries. '
  'The marked default is present=false, so a JSON glitch never tells someone to contact their care '
  'team about a symptom they did not report — but it is never silent either, which is this row, '
  'and the gate still drops every proposal (suppressed_reason = ''symptom_unreadable'').';

ALTER TABLE public.symptom_detections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.symptom_detections FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.symptom_detections TO service_role;

CREATE INDEX IF NOT EXISTS symptom_detections_event_idx     ON public.symptom_detections (event_id);
CREATE INDEX IF NOT EXISTS symptom_detections_user_idx      ON public.symptom_detections (user_id);
CREATE INDEX IF NOT EXISTS symptom_detections_present_idx   ON public.symptom_detections (present) WHERE present;
CREATE INDEX IF NOT EXISTS symptom_detections_parsefail_idx ON public.symptom_detections (parse_failed) WHERE parse_failed;

-- ---- VERIFY — RAISES on failure (rolls everything back) -----------------------------------
DO $ver$
DECLARE
  v_rls_r   boolean;  v_rls_d   boolean;
  v_pol     int;      v_rows_r  int;   v_rows_d int;
  v_bad     text;
  v_idx     int;
  v_fk      int;
  v_grant   text;
BEGIN
  -- Both tables exist with the expected column sets.
  SELECT string_agg(x.msg, '; ') INTO v_bad FROM (
    SELECT format('symptom_responses has %s column(s), expected 7',
             (SELECT count(*) FROM information_schema.columns
               WHERE table_schema='public' AND table_name='symptom_responses')) AS msg
     WHERE (SELECT count(*) FROM information_schema.columns
             WHERE table_schema='public' AND table_name='symptom_responses') <> 7
    UNION ALL
    SELECT format('symptom_detections has %s column(s), expected 11',
             (SELECT count(*) FROM information_schema.columns
               WHERE table_schema='public' AND table_name='symptom_detections'))
     WHERE (SELECT count(*) FROM information_schema.columns
             WHERE table_schema='public' AND table_name='symptom_detections') <> 11
  ) x;
  IF v_bad IS NOT NULL THEN RAISE EXCEPTION '144 VERIFY: %', v_bad; END IF;

  -- RLS on, and NO POLICY on either (backend-only).
  SELECT c.relrowsecurity INTO v_rls_r FROM pg_class c
   WHERE c.oid = 'public.symptom_responses'::regclass;
  SELECT c.relrowsecurity INTO v_rls_d FROM pg_class c
   WHERE c.oid = 'public.symptom_detections'::regclass;
  IF NOT v_rls_r OR NOT v_rls_d THEN
    RAISE EXCEPTION '144 VERIFY: RLS is not enabled on both tables (responses=%, detections=%)', v_rls_r, v_rls_d;
  END IF;
  SELECT count(*) INTO v_pol FROM pg_policy
   WHERE polrelid IN ('public.symptom_responses'::regclass, 'public.symptom_detections'::regclass);
  IF v_pol <> 0 THEN
    RAISE EXCEPTION '144 VERIFY: expected ZERO policies on the two new tables (backend-only), found %', v_pol;
  END IF;

  -- anon and authenticated hold NOTHING on either table; service_role holds SELECT and INSERT.
  SELECT string_agg(format('%s can %s on %s', r.role, r.priv, r.tbl), '; ') INTO v_grant
    FROM (
      SELECT 'anon' AS role, p.priv, t.tbl FROM (VALUES ('SELECT'),('INSERT'),('UPDATE'),('DELETE')) p(priv),
             (VALUES ('public.symptom_responses'),('public.symptom_detections')) t(tbl)
       WHERE has_table_privilege('anon', t.tbl, p.priv)
      UNION ALL
      SELECT 'authenticated', p.priv, t.tbl FROM (VALUES ('SELECT'),('INSERT'),('UPDATE'),('DELETE')) p(priv),
             (VALUES ('public.symptom_responses'),('public.symptom_detections')) t(tbl)
       WHERE has_table_privilege('authenticated', t.tbl, p.priv)
    ) r;
  IF v_grant IS NOT NULL THEN
    RAISE EXCEPTION '144 VERIFY: anon/authenticated still hold privileges — %', v_grant;
  END IF;
  IF NOT has_table_privilege('service_role', 'public.symptom_responses', 'SELECT')
     OR NOT has_table_privilege('service_role', 'public.symptom_detections', 'INSERT') THEN
    RAISE EXCEPTION '144 VERIFY: service_role cannot read symptom_responses or write symptom_detections — the backend would fail';
  END IF;

  -- Both tables are EMPTY: this file creates structure, never content.
  SELECT count(*) INTO v_rows_r FROM public.symptom_responses;
  SELECT count(*) INTO v_rows_d FROM public.symptom_detections;
  IF v_rows_r <> 0 OR v_rows_d <> 0 THEN
    RAISE EXCEPTION '144 VERIFY: the new tables are not empty (responses=%, detections=%) — this file seeds nothing', v_rows_r, v_rows_d;
  END IF;

  -- The CHECKs that carry the semantics, by name.
  SELECT string_agg(n.name, ', ') INTO v_bad FROM (VALUES
    ('symptom_responses_kind_valid'), ('symptom_detections_kind_valid'),
    ('symptom_detections_reason_valid'), ('symptom_detections_row_is_notable'),
    ('symptom_detections_suppression_coherent')
  ) n(name)
   WHERE NOT EXISTS (
     SELECT 1 FROM pg_constraint
      WHERE conname = n.name AND convalidated
        AND conrelid IN ('public.symptom_responses'::regclass, 'public.symptom_detections'::regclass));
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION '144 VERIFY: missing or unvalidated constraint(s): %', v_bad;
  END IF;

  -- ...and the reason CHECK accepts BOTH gate reasons. Existence by name is not enough here: the
  -- whole point of the widening is the second value, and a typo in it would fail closed in the
  -- worst way -- the audit insert would 23514 and the gate's record of what it dropped would be
  -- LOST (the insert is deliberately non-throwing), while the proposals stayed dropped.
  SELECT pg_get_constraintdef(oid) INTO v_bad FROM pg_constraint
   WHERE conname = 'symptom_detections_reason_valid'
     AND conrelid = 'public.symptom_detections'::regclass;
  IF v_bad IS NULL
     OR strpos(v_bad, 'symptom_reported') = 0
     OR strpos(v_bad, 'symptom_unreadable') = 0 THEN
    RAISE EXCEPTION '144 VERIFY: symptom_detections_reason_valid does not accept both gate reasons — def is %',
      coalesce(v_bad, '(missing)');
  END IF;

  -- The ON DELETE CASCADEs -- one to the event, one to the auth user -- and the four indexes.
  SELECT count(*) INTO v_fk FROM pg_constraint
   WHERE conrelid = 'public.symptom_detections'::regclass AND contype = 'f'
     AND confrelid = 'public.user_update_events'::regclass AND confdeltype = 'c';
  IF v_fk <> 1 THEN
    RAISE EXCEPTION '144 VERIFY: expected exactly 1 FK to user_update_events with ON DELETE CASCADE, found %', v_fk;
  END IF;
  SELECT count(*) INTO v_fk FROM pg_constraint
   WHERE conrelid = 'public.symptom_detections'::regclass AND contype = 'f'
     AND confrelid = 'auth.users'::regclass AND confdeltype = 'c';
  IF v_fk <> 1 THEN
    RAISE EXCEPTION '144 VERIFY: expected exactly 1 FK on user_id to auth.users with ON DELETE CASCADE, found % — deleting an auth user must take its symptom audit with it', v_fk;
  END IF;
  -- ...and NOT to public."user", which does not cover every auth uid (076 / decision D1).
  IF EXISTS (SELECT 1 FROM pg_constraint
              WHERE conrelid = 'public.symptom_detections'::regclass AND contype = 'f'
                AND confrelid = 'public."user"'::regclass) THEN
    RAISE EXCEPTION '144 VERIFY: a FK to public."user" would reject the audit insert for a user with no row there — it must target auth.users';
  END IF;
  SELECT count(*) INTO v_idx FROM pg_indexes
   WHERE schemaname='public' AND tablename='symptom_detections'
     AND indexname IN ('symptom_detections_event_idx','symptom_detections_user_idx',
                       'symptom_detections_present_idx','symptom_detections_parsefail_idx');
  IF v_idx <> 4 THEN
    RAISE EXCEPTION '144 VERIFY: expected 4 named indexes on symptom_detections, found %', v_idx;
  END IF;

  RAISE NOTICE '144 VERIFY ok: symptom_responses (7 cols) + symptom_detections (11 cols) created EMPTY; RLS on with 0 policies on both (backend-only); anon and authenticated hold nothing, service_role reads the copy and writes the audit; 5 semantic CHECKs validated (suppressed_reason accepts symptom_reported | symptom_unreadable); FK to user_update_events AND to auth.users, both ON DELETE CASCADE, and none to public."user"; 4 indexes. Inert until a project seeds the response row AND its prompt requires physical_symptom.';
END $ver$;

COMMIT;

-- ---------------------------------------------------------------------------
-- AFTER THE APPLY: nothing changes anywhere. `loadResponseCopyInventory` stops warning about a
-- missing table and simply reports the row as absent; the readiness check still passes on every
-- project, because no active prompt requires `physical_symptom` yet.
-- TYPES REGEN REQUIRED after the MOOSII apply (two new tables; gen:types reads Moosii).
-- READ-BACK (read-only):
--   SELECT count(*) FROM symptom_responses;   -- 0
--   SELECT relname, relrowsecurity FROM pg_class WHERE relname LIKE 'symptom_%';
-- UNDO: DROP TABLE public.symptom_detections; DROP TABLE public.symptom_responses;
-- ---------------------------------------------------------------------------
