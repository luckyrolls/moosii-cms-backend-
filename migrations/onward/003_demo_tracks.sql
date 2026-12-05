-- ============================================================================
-- MIGRATION onward/003: demo tracks — DATA ONLY — DRAFT (pending apply)   *** ONWARD ONLY ***
-- ============================================================================
-- WHAT: the 29 demo tracks from the onward workbook, plus T01 registered as the default track
-- every new member gets. Data only, no schema. Refuses any database whose app_settings.domain
-- is not 'onward', and refuses to run if any of the 29 names is already present.
--
-- SOURCE: docs/cancer/onward-tracks-insert.xlsx, sheet "Tracks", rows 2-30 (insert = Y on all 29).
-- The BLUE columns are the data; the GREY columns (journey_phase, safety_level, clinical_reviewer,
-- pilot_priority, example_lessons, example_activities, retires_when, comes_back_when, notes,
-- hold_reason) are reference only and are NOT stored — the schema has nowhere to put them and the
-- brief says reference only. Every name and description below is byte-for-byte from the sheet
-- (generated from the file, not retyped); all values are plain ASCII.
--
-- COLUMN MAPPING (sheet -> tracks):
--   track_code    -> NOT STORED. `tracks` has no internal-name/code/slug column (14 columns,
--                    checked read-only 2026-12-04), so per the brief the code is skipped. It
--                    survives here as the `slot`/comment in the seed table below, and as the
--                    deterministic uuid 0d030000-...-0000000000NN where NN = the T-number.
--   track_name    -> tracks.track_name
--   description   -> tracks.description    (T18 and T29 begin "HOLD:" and go in exactly as written)
--   track_type    -> tracks.track_type, as the EXACT value the onward CMS registry offers:
--                    foundations / transition / physical / emotional / life (lowercase values,
--                    Capitalized labels — moosii-cms src/domains/onward.ts trackTypes, read-only
--                    2026-12-04). The sheet's Capitalized text is the label, not the stored value.
--   order         -> tracks."order"         (numeric, reserved word, needs the quotes)
--   (sequence)    -> tracks.priority = slot * 50, i.e. T01=50 … T29=1450. This is the CMS
--                    reorder convention, not an invention: renumber_track_priority_order sets
--                    `priority = u.ord * 50` for the ids in displayed order, and the CMS lists
--                    tracks `.order('priority', { ascending: true, nullsFirst: false })`
--                    (moosii-cms src/data/tracks.ts:200, RPC at :250 — "Re-space ALL ordered
--                    tracks to 50,100,150…"). LOWER priority sorts FIRST, so T01 leads the list.
--   created_by    -> tracks.created_by     ('onward-workbook' on all 29)
--   test_group    -> tracks.test_group     ('live' on all 29; NOT NULL, no default, CHECK in
--                    (live, mem, mdm, legacy))
--   default_track -> public.new_user_tracks (one row, T01). That table IS the default-track
--                    registry: (id, created_at, track_id FK->tracks(id), updated_at,
--                    reason_label). Same shape and the same insert pattern as financial's 084 §7.
--   insert        -> control column only (Y on every row); not stored.
--
-- LEFT AT THEIR DEFAULTS, deliberately: weight (30), mode_archived (false), archived_at (null),
-- created_at/updated_at (now()), last_updated (null — the renumber RPC would set it, a plain
-- insert does not), and new_user_tracks.reason_label (null, as 084 left it — nothing in this
-- backend reads it).
--
-- FLAGS (reported with the draft; none of them blocks the insert):
--   1. BOTH `order` and `priority` carry the sheet's sequence, on purpose and by different
--      conventions. "order" holds the sheet's literal 1-29 (nothing in this backend reads it; on
--      Moosii 48 of ~70 tracks still sit on the default order = 2). `priority` holds slot * 50,
--      which is what the CMS list actually sorts by and what its reorder RPC writes. Note that
--      `priority` is ALSO what the MLP reads as track_priority
--      (src/jobs/handlers/rebuildMlp.ts:487), so this sequence is not purely cosmetic — it is the
--      track ordering the plan builder sees. That is Mark's instruction (2026-12-04), and the
--      values are the same ones the CMS would write the first time anyone drags a row.
--   2. track_type is stored LOWERCASE, matching the CMS registry's `value` (the sheet's
--      Capitalized text is that registry's `label`). This also agrees with onward's one
--      pre-existing track, which is 'emotional' — so the project ends up with one spelling per
--      type, and every row's type resolves in the CMS dropdown. The column itself is free text
--      with no CHECK (Moosii holds 15 distinct values, junk included); only the exact string
--      'Age' changes behaviour (src/mlp/generateFullMLP.ts:209, the age tilt), and none of these
--      five is 'Age', which is right for a domain with no age axis.
--   3. tracks.track_name has NO unique index (only track_pkey on id), unlike lessons since 061.
--      The PRE-CHECK below is therefore the ONLY duplicate protection — re-running this file after
--      a successful apply is refused by that check, not by the schema.
--   4. The HOLD text is a note to the team sitting in a reader-facing column. Mark's instruction
--      is explicit ("insert them exactly as written") and onward has no real members, but the app
--      and CMS both show tracks.description, so T18/T29 must not go live with that text.
--   5. The pre-existing onward track ("Preparing for a checkup") is left untouched, so it keeps
--      order = 2 and priority = 100 — the defaults — which now TIE with T02 on both columns.
--      Neither column is unique, so a tie just means those two sort in an undefined order
--      relative to each other; everything else is strictly ordered. One drag-and-drop in the CMS
--      re-spaces all 30 cleanly (that is what renumber_track_priority_order is for).
-- ============================================================================

BEGIN;

-- ---- 1. The sheet's blue columns, one row per track ---------------------------------
CREATE TEMP TABLE seed_003_tracks (
  slot        int  PRIMARY KEY,       -- the T-number from track_code
  id          uuid NOT NULL,
  track_name  text NOT NULL,
  description text NOT NULL,
  track_type  text NOT NULL,
  ord         numeric NOT NULL,
  prio        integer NOT NULL      -- slot * 50 (renumber_track_priority_order)
) ON COMMIT DROP;
INSERT INTO seed_003_tracks (slot, id, track_name, description, track_type, ord, prio) VALUES
  (1, '0d030000-0000-4000-8000-000000000001', $d$Getting Started$d$,
      $d$For anyone just starting with the app. How their path works, that they set the pace, and that low-energy days still count. Welcoming and practical; no health content.$d$,
      $d$foundations$d$, 1, 50),   -- T01
  (2, '0d030000-0000-4000-8000-000000000002', $d$After the Bell: What Now?$d$,
      $d$For people in the first months after treatment ends. The mixed feelings and loss of structure that can come when appointments stop, and small ways to rebuild a routine. Name the feelings without assessing mood.$d$,
      $d$transition$d$, 2, 100),   -- T02
  (3, '0d030000-0000-4000-8000-000000000003', $d$Your Follow-up Care$d$,
      $d$For people who have finished treatment and are moving into follow-up care. What a survivorship care plan is, who to call for what, and how to keep track of follow-up dates. Always point to their own care team for anything specific to them.$d$,
      $d$transition$d$, 3, 150),   -- T03
  (4, '0d030000-0000-4000-8000-000000000004', $d$Rebuilding Energy$d$,
      $d$For people living with lingering tiredness after treatment. Why cancer-related fatigue can last, and pacing and energy-budgeting ideas for everyday life. No medical advice; mention checking with the care team once.$d$,
      $d$physical$d$, 4, 200),   -- T04
  (5, '0d030000-0000-4000-8000-000000000005', $d$Moving Again: Gentle Start$d$,
      $d$For people who want to start moving again after treatment. Why gentle movement can help with tiredness, and starting smaller than you think. Gentle and at your own pace only; no exercise prescriptions; check with the care team before anything strenuous.$d$,
      $d$physical$d$, 5, 250),   -- T05
  (6, '0d030000-0000-4000-8000-000000000006', $d$Building Strength and Stamina$d$,
      $d$For people already moving gently who want to build strength and stamina over time. Building up safely and gradually. No specific targets, weights or intensities; check with the care team before stepping up.$d$,
      $d$physical$d$, 6, 300),   -- T06
  (7, '0d030000-0000-4000-8000-000000000007', $d$Sleeping Better$d$,
      $d$For people whose sleep has been disrupted since treatment. Common sleep changes after cancer, wind-down routines and a steady wake time. No sleep medication or supplement advice.$d$,
      $d$physical$d$, 7, 350),   -- T07
  (8, '0d030000-0000-4000-8000-000000000008', $d$Eating Well After Treatment$d$,
      $d$For people who want to eat well for recovery and long-term health. Building a balanced plate, easy meals, and common food myths. Never weight, calorie or diet targets; no supplements; not a cure or prevention claim.$d$,
      $d$physical$d$, 8, 400),   -- T08
  (9, '0d030000-0000-4000-8000-000000000009', $d$Appetite and Taste Changes$d$,
      $d$For people whose appetite or sense of taste has changed. Why food can taste different and small practical ways to make eating easier, like smaller, more frequent meals. No medical or supplement advice.$d$,
      $d$physical$d$, 9, 450),   -- T09
  (10, '0d030000-0000-4000-8000-000000000010', $d$Nerve Changes (Numbness and Tingling)$d$,
      $d$For people living with numbness or tingling (neuropathy) after chemotherapy. What it is and staying safe at home. Education only: any new or worsening symptoms go to the care team.$d$,
      $d$physical$d$, 10, 500),   -- T10
  (11, '0d030000-0000-4000-8000-000000000011', $d$Brain Fog$d$,
      $d$For people noticing memory or concentration changes, sometimes called chemo brain. That it's real, and simple tools that help, like lists and focus time. Reassuring and practical; no medical advice.$d$,
      $d$physical$d$, 11, 550),   -- T11
  (12, '0d030000-0000-4000-8000-000000000012', $d$Living with Long-term Treatment$d$,
      $d$For people on long-term treatment such as hormonal therapy. Why long-term therapy matters and how to talk with the care team about side effects. Never suggest changing, skipping or stopping medication.$d$,
      $d$physical$d$, 12, 600),   -- T12
  (13, '0d030000-0000-4000-8000-000000000013', $d$Lymphedema Awareness$d$,
      $d$For people who have had treatment that can affect the lymph system. What lymphedema is and the early signs to report. Signs always go to the care team; no self-management advice.$d$,
      $d$physical$d$, 13, 650),   -- T13
  (14, '0d030000-0000-4000-8000-000000000014', $d$Body Changes and Self-Image$d$,
      $d$For people adjusting to changes in their body after treatment: scars, hair, weight and self-image. Self-compassion and small kind steps. Gentle, never judgmental about bodies.$d$,
      $d$emotional$d$, 14, 700),   -- T14
  (15, '0d030000-0000-4000-8000-000000000015', $d$Living with Fear of Recurrence$d$,
      $d$For people who worry the cancer might come back. Why the fear happens, when worry helps and when it doesn't, and knowing which signs to report. Never discuss recurrence risk or statistics; this is coping, not prediction.$d$,
      $d$emotional$d$, 15, 750),   -- T15
  (16, '0d030000-0000-4000-8000-000000000016', $d$Before Your Scan$d$,
      $d$For people facing an upcoming scan or waiting for results. Getting through the wait, planning something for afterwards, and simple calming ideas. Never predict results.$d$,
      $d$emotional$d$, 16, 800),   -- T16
  (17, '0d030000-0000-4000-8000-000000000017', $d$Managing Stress and Worry$d$,
      $d$For people dealing with everyday stress and worry. How stress shows up and simple coping skills like short breathing breaks. Practical skills, not therapy.$d$,
      $d$emotional$d$, 17, 850),   -- T17
  (18, '0d030000-0000-4000-8000-000000000018', $d$When Mood Is Low$d$,
      $d$HOLD: do not generate content for this track until distress handling is clinically signed off. For people going through a stretch of low mood after treatment, and finding support. Must always run alongside the safety path, never instead of it.$d$,
      $d$emotional$d$, 18, 900),   -- T18
  (19, '0d030000-0000-4000-8000-000000000019', $d$Feeling Less Alone$d$,
      $d$For people who feel isolated since treatment ended. Why people sometimes drift away and gentle ways to reconnect or find others who've been there.$d$,
      $d$emotional$d$, 19, 950),   -- T19
  (20, '0d030000-0000-4000-8000-000000000020', $d$Going Back to Work$d$,
      $d$For people planning or managing a return to work. Phased returns, what to tell colleagues, and adjustments to ask for. Rights vary by country and state: point to official sources, never give legal advice.$d$,
      $d$life$d$, 20, 1000),   -- T20
  (21, '0d030000-0000-4000-8000-000000000021', $d$Talking with Family and Friends$d$,
      $d$For people navigating conversations with family and friends. What to say when people ask, changed roles, and asking for specific help.$d$,
      $d$life$d$, 21, 1050),   -- T21
  (22, '0d030000-0000-4000-8000-000000000022', $d$Intimacy and Relationships$d$,
      $d$For people with questions about intimacy and relationships after treatment. That it's common and okay to ask, and how to raise it with a partner or the care team. Opt-in only; never added or suggested automatically. Respectful and non-explicit.$d$,
      $d$life$d$, 22, 1100),   -- T22
  (23, '0d030000-0000-4000-8000-000000000023', $d$Money and Insurance Worries$d$,
      $d$For people stressed by treatment costs or time off work. Understanding bills and where to find help, like a hospital financial counselor. No financial or legal advice; never state amounts.$d$,
      $d$life$d$, 23, 1150),   -- T23
  (24, '0d030000-0000-4000-8000-000000000024', $d$Getting Back to What You Love$d$,
      $d$For people ready to get back to hobbies, social life and travel. Reclaiming time and planning one thing they used to enjoy.$d$,
      $d$life$d$, 24, 1200),   -- T24
  (25, '0d030000-0000-4000-8000-000000000025', $d$Healthy Habits for the Long Run$d$,
      $d$For people further out from treatment thinking about long-term health: alcohol, smoking, sun safety and other screenings. Supportive and never blaming; no risk statistics.$d$,
      $d$life$d$, 25, 1250),   -- T25
  (26, '0d030000-0000-4000-8000-000000000026', $d$Marking Milestones$d$,
      $d$For people marking treatment anniversaries and progress. Ways to mark the day, and that some people find anniversaries hard. Offer both framings.$d$,
      $d$foundations$d$, 26, 1300),   -- T26
  (27, '0d030000-0000-4000-8000-000000000027', $d$Welcome Back$d$,
      $d$For people coming back to the app after time away. A warm welcome and an easy way to pick up where they are. Never mention missed streaks or lost progress.$d$,
      $d$foundations$d$, 27, 1350),   -- T27
  (28, '0d030000-0000-4000-8000-000000000028', $d$Getting Through Treatment Days$d$,
      $d$For people currently in active treatment (outside the pilot's main focus). Practical coping on treatment days, like packing a treatment-day bag, and working with the care team on side effects. No medical advice.$d$,
      $d$physical$d$, 28, 1400),   -- T28
  (29, '0d030000-0000-4000-8000-000000000029', $d$Facing a Recurrence$d$,
      $d$HOLD: do not generate content for this track until it has its own clinical design. For people whose cancer has come back, and the support they need.$d$,
      $d$emotional$d$, 29, 1450);   -- T29

-- Row count before the insert, so VERIFY can prove nothing else was touched.
CREATE TEMP TABLE seed_003_before (tracks_before int NOT NULL, nut_before int NOT NULL) ON COMMIT DROP;

-- ---- 2. PRE-CHECK ------------------------------------------------------------------
DO $pre$
DECLARE
  v_domain text;
  v_n      int;
  v_txt    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'onward' THEN
    RAISE EXCEPTION 'onward 003 PRE-CHECK: this file is ONWARD ONLY, but app_settings.domain = %', coalesce(v_domain, '(null)');
  END IF;

  SELECT count(*) INTO v_n FROM seed_003_tracks;
  IF v_n <> 29 THEN
    RAISE EXCEPTION 'onward 003 PRE-CHECK: expected 29 seed rows, found %', v_n;
  END IF;
  SELECT count(DISTINCT lower(btrim(track_name))) INTO v_n FROM seed_003_tracks;
  IF v_n <> 29 THEN
    RAISE EXCEPTION 'onward 003 PRE-CHECK: the 29 seed rows carry only % distinct names', v_n;
  END IF;

  -- Nothing already live under any of these names (there is no unique index to lean on).
  SELECT string_agg(t.track_name, ', ' ORDER BY t.track_name) INTO v_txt
    FROM public.tracks t
    JOIN seed_003_tracks s ON lower(btrim(s.track_name)) = lower(btrim(t.track_name));
  IF v_txt IS NOT NULL THEN
    RAISE EXCEPTION 'onward 003 PRE-CHECK: these track names already exist, nothing inserted: %', v_txt;
  END IF;

  INSERT INTO seed_003_before
  SELECT (SELECT count(*) FROM public.tracks), (SELECT count(*) FROM public.new_user_tracks);
  SELECT tracks_before INTO v_n FROM seed_003_before;
  RAISE NOTICE 'onward 003 PRE-CHECK ok: domain=onward; 29 seed rows, 29 distinct names, none of them already live; % existing track(s) will be left untouched', v_n;
END
$pre$;

-- ---- 3. The tracks -----------------------------------------------------------------
INSERT INTO public.tracks (id, track_name, description, track_type, "order", priority, created_by, test_group)
SELECT s.id, s.track_name, s.description, s.track_type, s.ord, s.prio, 'onward-workbook', 'live'
  FROM seed_003_tracks s;

-- ---- 4. T01 as the default track every new member gets (as 084 §7 did on financial) --
INSERT INTO public.new_user_tracks (track_id)
SELECT s.id FROM seed_003_tracks s
 WHERE s.slot = 1
   AND NOT EXISTS (SELECT 1 FROM public.new_user_tracks n WHERE n.track_id = s.id);

-- ---- 5. VERIFY ---------------------------------------------------------------------
DO $ver$
DECLARE
  v_n    int;
  v_txt  text;
  v_t01  uuid;
BEGIN
  -- 5a. All 29 in, stamped as the workbook's, all live.
  SELECT count(*) INTO v_n FROM public.tracks WHERE created_by = 'onward-workbook';
  IF v_n <> 29 THEN
    RAISE EXCEPTION 'onward 003 VERIFY: expected 29 tracks with created_by onward-workbook, found %', v_n;
  END IF;
  SELECT count(*) INTO v_n FROM public.tracks WHERE created_by = 'onward-workbook' AND test_group <> 'live';
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'onward 003 VERIFY: % of the 29 tracks are not test_group live', v_n;
  END IF;

  -- 5b. Every seeded row matches the sheet exactly, field by field.
  SELECT string_agg('T' || lpad(s.slot::text, 2, '0'), ', ' ORDER BY s.slot) INTO v_txt
    FROM seed_003_tracks s
    LEFT JOIN public.tracks t ON t.id = s.id
   WHERE t.id IS NULL
      OR t.track_name  IS DISTINCT FROM s.track_name
      OR t.description IS DISTINCT FROM s.description
      OR t.track_type  IS DISTINCT FROM s.track_type
      OR t."order"     IS DISTINCT FROM s.ord
      OR t.priority    IS DISTINCT FROM s.prio
      OR t.created_by  IS DISTINCT FROM 'onward-workbook'
      OR t.test_group  IS DISTINCT FROM 'live'
      OR t.archived_at IS NOT NULL;
  IF v_txt IS NOT NULL THEN
    RAISE EXCEPTION 'onward 003 VERIFY: these tracks do not match the sheet: %', v_txt;
  END IF;

  -- 5c. No carriage returns: this file applied from a CRLF checkout would seed CR into every
  --     text column (the 002 trap; .gitattributes pins it to LF).
  SELECT string_agg(DISTINCT src, ', ') INTO v_txt FROM (
    SELECT 'track_name' AS src, track_name AS body FROM public.tracks WHERE created_by = 'onward-workbook'
    UNION ALL SELECT 'description', description FROM public.tracks WHERE created_by = 'onward-workbook'
    UNION ALL SELECT 'track_type',  track_type  FROM public.tracks WHERE created_by = 'onward-workbook'
  ) t WHERE t.body LIKE '%' || chr(13) || '%';
  IF v_txt IS NOT NULL THEN
    RAISE EXCEPTION 'onward 003 VERIFY: carriage returns in seeded text (%) — this file was applied from a CRLF checkout', v_txt;
  END IF;

  -- 5d. The two HOLD descriptions survived verbatim.
  SELECT string_agg('T' || lpad(s.slot::text, 2, '0'), ', ' ORDER BY s.slot) INTO v_txt
    FROM seed_003_tracks s JOIN public.tracks t ON t.id = s.id
   WHERE s.slot IN (18, 29) AND t.description NOT LIKE 'HOLD:%';
  IF v_txt IS NOT NULL THEN
    RAISE EXCEPTION 'onward 003 VERIFY: these descriptions should begin "HOLD:" and do not: %', v_txt;
  END IF;
  SELECT count(*) INTO v_n FROM public.tracks
   WHERE created_by = 'onward-workbook' AND description LIKE 'HOLD:%';
  IF v_n <> 2 THEN
    RAISE EXCEPTION 'onward 003 VERIFY: expected exactly 2 HOLD descriptions, found %', v_n;
  END IF;

  -- 5e. T01 is the default track, once.
  SELECT id INTO v_t01 FROM seed_003_tracks WHERE slot = 1;
  SELECT count(*) INTO v_n FROM public.new_user_tracks WHERE track_id = v_t01;
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'onward 003 VERIFY: T01 Getting Started is registered as default % time(s), expected 1', v_n;
  END IF;
  IF (SELECT count(*) FROM public.new_user_tracks) <> (SELECT nut_before + 1 FROM seed_003_before) THEN
    RAISE EXCEPTION 'onward 003 VERIFY: new_user_tracks gained more than the one T01 row';
  END IF;

  -- 5f. The tracks that were already there are still there, and still 1..29 ordering for ours.
  IF (SELECT count(*) FROM public.tracks) <> (SELECT tracks_before + 29 FROM seed_003_before) THEN
    RAISE EXCEPTION 'onward 003 VERIFY: tracks row count is not (before + 29) — something else changed';
  END IF;
  SELECT count(DISTINCT "order") INTO v_n FROM public.tracks WHERE created_by = 'onward-workbook';
  IF v_n <> 29 THEN
    RAISE EXCEPTION 'onward 003 VERIFY: the 29 tracks carry only % distinct order values', v_n;
  END IF;
  SELECT count(DISTINCT priority) INTO v_n FROM public.tracks WHERE created_by = 'onward-workbook';
  IF v_n <> 29 THEN
    RAISE EXCEPTION 'onward 003 VERIFY: the 29 tracks carry only % distinct priority values', v_n;
  END IF;
  -- The CMS sorts tracks by priority ASC, so ours must come out in workbook order T01..T29.
  SELECT string_agg('T' || lpad(s.slot::text, 2, '0'), ', ' ORDER BY s.slot) INTO v_txt
    FROM seed_003_tracks s JOIN public.tracks t ON t.id = s.id
   WHERE t.priority <> s.slot * 50;
  IF v_txt IS NOT NULL THEN
    RAISE EXCEPTION 'onward 003 VERIFY: these tracks are not at priority = slot * 50: %', v_txt;
  END IF;
  SELECT string_agg(t.track_name, ' < ' ORDER BY t.priority) INTO v_txt
    FROM public.tracks t WHERE t.created_by = 'onward-workbook' AND t.priority <= 150;
  IF v_txt IS DISTINCT FROM 'Getting Started < After the Bell: What Now? < Your Follow-up Care' THEN
    RAISE EXCEPTION 'onward 003 VERIFY: priority ASC does not start T01 < T02 < T03, it gives: %', coalesce(v_txt, '(nothing)');
  END IF;

  RAISE NOTICE 'onward 003 VERIFY ok: 29 tracks created_by onward-workbook, all test_group live, every field matching the sheet (track_type lowercase per the onward CMS registry, priority = slot * 50 so priority ASC gives workbook order); T01 Getting Started registered in new_user_tracks exactly once; T18 and T29 descriptions begin HOLD:; no carriage returns; pre-existing rows untouched';
END
$ver$;

COMMIT;
