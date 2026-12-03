-- ============================================================================
-- Migration 140: delete the JULY Fine Motor cohort (the duplicate half of a
--                double-imported track)
--
-- *** MOOSII ONLY ***  (these ids exist only on Moosii; financial and onward RAISE.)
-- ⚠ DESTRUCTIVE, AND NOT REVERSIBLE. 16 lessons and all their content are removed.
--   REVIEW THE PRE-CHECK BEFORE RUNNING.
-- ============================================================================
-- WHY. `Fine Motor | Typical Dev` (9f15b0ff-6d94-45da-90ae-0d37047b2aeb) holds 32 lessons
-- where the sheet has 16. It was imported TWICE:
--
--   JULY  batch 2026-07-25 12:23:54.976036+00  priority 110..260  <- THIS FILE DELETES THESE
--   DEC02 batch 2026-12-02 21:12:00.834635+00  priority 300..660  <- kept
--
-- Both cohorts are the SAME 16 skills in the SAME sheet order, each with a full generated
-- segment (98 cards + 16 quiz questions per cohort). Proven by a 1:1 pairing on sheet order:
-- July "Spotting the Baby Grip: Palmer Grasp Reflex" = Dec02 "Palmer Grasp Reflex", and so on
-- for all 16. Nothing in either cohort is published, approved or reviewed.
--
-- WHY NOTHING STOPPED THE SECOND IMPORT (not fixed here — see backlog). Invariant 9's
-- idempotency key is (track_id, lesson_name), and `lesson_name` is the parent-facing title the
-- LLM writes FRESH on every run — July wrote "Spotting the Baby Grip: Palmer Grasp Reflex",
-- Dec 2 wrote "Discovering the first baby grip". Different key, so 062's insert-or-select saw
-- no conflict and inserted all 16. The sheet's stable Short Title lands in `internal_name`,
-- which is NOT the conflict target (061), and July's rows do not even carry it (their
-- internal_name IS the generated title, because the July import supplied none and 062 falls
-- back to `coalesce(nullif(btrim(l.internal_name),''), l.lesson_name)`). No key could have
-- caught this, and a third import would add 16 more.
--
-- WHY JULY IS THE ONE THAT GOES. Dec02 is better on three counts:
--   * `internal_name` is the sheet's Short Title verbatim, so the row traces to Michelle's
--     sheet. July's internal_name is a generated title and traces to nothing.
--   * Dec02 carries the AGE BANDS from the sheet's weeks column (min_child_age 0,0,0,1 for
--     0/2/4/8 weeks). EVERY July lesson is min_child_age = 0 — the bands never made it in.
--   * Dec02 was generated on the current prompt stack.
-- The cost of dropping July is 3 approved images on ONE lesson (Palmer Grasp Reflex, cards
-- 1/3/5, generated 2026-07-25) and 6 content_findings. Both cohorts use the same tone row
-- (67a24417-f694-4cd7-bdea-3fe74d7f2f5f) and comparable card counts, so no voice difference.
--
-- WHAT IS DELETED (JULY cohort only, counts asserted at every step):
--      6  content_findings
--    101  content_images   (3 approved + 98 candidate)
--     64  quiz_answers
--     16  quiz_questions
--     98  sub_segments
--     16  segments
--     16  lessons
-- Every one of those FKs is ON DELETE CASCADE, so the explicit bottom-up order below is not
-- strictly required — it is used anyway so each step's row count can be ASSERTED, and so every
-- AFTER trigger fires while its parent row still exists (the direction those functions were
-- written for) rather than relying on cascade-with-missing-parent behaviour.
--
-- NOTHING USER-FACING IS TOUCHED. Measured 2026-12-02, all zero for this cohort:
-- completed_items, user_lesson_progress, starred_items, quiz_response, quiz_user_progress,
-- user_activity_followups, lesson_tags, lesson_source_documents, questions_legacy. The two
-- RESTRICT FKs on lessons/segments (fact_entry_map) are also zero — asserted in the PRE-CHECK,
-- so a 23503 is impossible rather than merely unlikely.
--
-- TRIGGERS THAT FIRE, all verified harmless on Moosii:
--   * `content_edit_policy_guard` (sub_segments/segments/quiz_* AFTER INS,DEL,UPD) RETURNS NULL
--     immediately unless the domain is financial or onward — so it is inert here. It would have
--     blocked this on those projects, and only for a PUBLISHED lesson (none are).
--   * `sub_segments_reset_review` (AFTER DELETE) sets siblings to 'draft' (already draft → 0
--     rows) then PERFORMs `recompute_seg_status`. With the last card gone `seg_status_derived`
--     takes the `NOT EXISTS (… sub_segments …)` arm and returns 'pending', which is what the
--     row already holds, so 131's derived-only guard is satisfied. On a missing segment the
--     `FOR UPDATE` finds nothing (no raise) and the UPDATE hits 0 rows.
--   * `quiz_questions_sync_with_quiz` / `segments_sync_with_quiz` recompute `lessons.with_quiz`
--     (invariant 10 — derived, never set by hand). All 32 lessons are with_quiz=false and no
--     question is approved, so these are no-ops.
--   * `content_images_recompute` (AFTER DELETE) — runs with the cards still present.
--   The P0001 storage trigger that invariant 5 warns about was DROPPED by migration 054, so a
--   plain SQL delete of content_images cannot raise here.
--
-- ⚠ ACCEPTED CONSEQUENCE — ORPHANED STORAGE. 101 image files under `illustrations/…` in the
-- `lessons` bucket, and 3 `image_assets` rows (the ones `sub_segments.image` pointed at), are
-- left behind. `sub_segments_image_fkey` is ON DELETE RESTRICT on the PARENT side
-- (sub_segments.image -> image_assets.url), so it does NOT block deleting the cards; the
-- image_assets rows simply stop being referenced. The tidy path is the backend's
-- `purgeImagesForSubSegments` (src/storage/purgeImages.ts), which removes the storage object
-- BEFORE the DB rows — but that is backend code, and an apply is the only sanctioned write to a
-- live database, so this file does the DB half only and the files are left as bloat with no
-- correctness impact. Filed in docs/backlog.md as a storage-orphan sweep.
--
-- UNDO: NONE. This is a hard delete of generated content; there is no archival flag to flip
-- back and no copy kept. The equivalent of the deleted cohort is re-generable only by importing
-- the Fine Motor sheet again into an EMPTY track (which would produce fresh titles, not these).
-- If that matters, stop and take a dump of the seven tables above before running this.
--
-- CLASSIFICATION: destructive, irreversible, DB-only. No DDL, no deploy needed before or after;
-- nothing in `src/` references these ids.
-- ============================================================================

BEGIN;

-- The JULY cohort, FROZEN as an explicit id list rather than a `created_at <` predicate, so
-- what runs cannot drift if a row is touched between writing and applying. Order is by
-- priority (110..260); the comment is each row's internal_name as it stood 2026-12-02.
CREATE TEMP TABLE _july_fine_motor(id uuid PRIMARY KEY) ON COMMIT DROP;
INSERT INTO _july_fine_motor(id) VALUES
  ('80ba3d67-72f9-408e-9f7b-3200f4f579a9'), -- Spotting the Baby Grip: Palmer Grasp Reflex
  ('40b8fa87-46b9-406e-9533-31cb74fd5598'), -- Tiny Fists: Why Babies Clench Their Hands
  ('141109d1-b798-4416-ace5-47609607d0de'), -- Hands to Mouth: Baby's First Sensory Journey
  ('0866c429-5f73-4bce-b19e-9011c92b6c48'), -- Mouth Movements: The Scoop on Oral Reflexes
  ('510413f4-cd50-4125-acf6-e7a1fbda9b4c'), -- Unclenching Fists: When Baby Hands Start to Relax
  ('7fa9349d-9a68-4070-b33e-ec5c5a091230'), -- Aiming for the Mouth: Baby's First Hand Targeting
  ('402be81f-c35e-4b04-9556-0fc2a5a68c9e'), -- Touch and Track: Building Early Object Awareness
  ('ec0ff8d6-d0dc-47e2-bcaa-e53b84edbfbd'), -- Look, It's My Hand! Visual-Motor Fun
  ('4bd6be8a-6d99-45d6-a2b1-20eeb84999d8'), -- Hands Together: The Midline Milestone
  ('10457f94-860a-4128-a262-2398d0553a25'), -- From Reflex to Intent: Baby's Grasping Evolution
  ('57f5d9a4-61bb-479d-ad87-e845a4a6c9ff'), -- Swipe Right: Baby's Intro to Trajectory Tracking
  ('db6c29f4-d6ca-4853-a8a3-17a78233c1ec'), -- Suck It Up: Advanced Oral Skills in Babies
  ('240f4e06-8d1b-4bad-a9bf-5f5bbb5e4853'), -- Grab and Let Go: Mastering Baby's Grip
  ('49000ffb-48d1-4d84-8538-17b8a3a74ddd'), -- Reach for It: Baby's Direct Targeting Skills
  ('fb74d431-80e4-47bb-b8a2-b469187486ea'), -- Texture Time: Exploring with Baby's Hands
  ('4e2743df-3ad0-4289-8163-ee3b5ced129b'); -- Two Hands Together: Symmetrical Holding Fun

-- ---------------------------------------------------------------- PRE-CHECK
DO $$
DECLARE
  v_domain  text;
  v_tid     uuid := '9f15b0ff-6d94-45da-90ae-0d37047b2aeb';
  v_july    timestamptz := '2026-07-25 12:23:54.976036+00';
  v_dec     timestamptz := '2026-12-02 21:12:00.834635+00';
  v_name    text;
  v_n       bigint;
  v_extra   text := '';
  r         record;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '140 is MOOSII ONLY — this database reports domain=%', coalesce(v_domain,'(null)');
  END IF;

  -- the track, by id AND name, so a wrong database cannot satisfy this by id alone
  SELECT track_name INTO v_name FROM public.tracks WHERE id = v_tid;
  IF NOT FOUND THEN
    RAISE EXCEPTION '140: track % not found', v_tid;
  END IF;
  IF v_name IS DISTINCT FROM 'Fine Motor | Typical Dev' THEN
    RAISE EXCEPTION '140: track % is named "%", expected "Fine Motor | Typical Dev"', v_tid, v_name;
  END IF;

  -- the id list must be complete and must be exactly the JULY cohort
  SELECT count(*) INTO v_n FROM _july_fine_motor;
  IF v_n <> 16 THEN
    RAISE EXCEPTION '140: the frozen id list holds % rows, expected 16', v_n;
  END IF;

  SELECT count(*) INTO v_n
    FROM public.lessons l JOIN _july_fine_motor j ON j.id = l.id
   WHERE l.track_id = v_tid AND l.created_at = v_july;
  IF v_n <> 16 THEN
    RAISE EXCEPTION '140: only % of the 16 frozen ids are lessons on % created at % — the cohort has changed, REFUSING',
      v_n, v_tid, v_july;
  END IF;

  -- the track must still hold BOTH cohorts and NOTHING ELSE: 32 lessons, 16 + 16
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_tid;
  IF v_n <> 32 THEN
    RAISE EXCEPTION '140: track % holds % lessons, expected 32 (16 July + 16 Dec02) — REFUSING', v_tid, v_n;
  END IF;
  SELECT count(*) INTO v_n FROM public.lessons
   WHERE track_id = v_tid AND created_at = v_dec;
  IF v_n <> 16 THEN
    RAISE EXCEPTION '140: the Dec02 cohort (the one being KEPT) has % lessons at %, expected 16 — REFUSING',
      v_n, v_dec;
  END IF;

  -- the kept cohort must carry the sheet's Short Titles. If this fails, the WRONG cohort is
  -- about to survive and the whole premise of the file is wrong.
  SELECT count(*) INTO v_n FROM public.lessons
   WHERE track_id = v_tid AND created_at = v_dec
     AND internal_name IN (
       'Palmer Grasp Reflex','Fisting','Tactile Awareness and Hand to Mouth Desensitization',
       'Oral Motor Reflexes','Loosening Grip-Beginnings of Hand Opening',
       'Emerging Hand-to-Mouth Targeting','Tactile Tracking and Object Awareness',
       'Visual-Motor Integration (Staring at Hands)','Hands Open at Midline',
       'Transition from Reflexive to Voluntary Grasping','Intentional Swiping and Trajectory Tracking',
       'Advanced Sucking & Volitional Oral-Motor Skills','Intentional Grasping and Voluntary Release',
       'Visually Guided Reaching (Direct Targeting)','Tactile and Textural Exploration',
       'Symmetrical Two-Handed Holds');
  IF v_n <> 16 THEN
    RAISE EXCEPTION '140: only % of the KEPT cohort match the sheet Short Titles, expected 16 — REFUSING', v_n;
  END IF;

  -- nothing in the doomed cohort may be published (a published lesson is a different decision)
  SELECT count(*) INTO v_n
    FROM public.lessons l JOIN _july_fine_motor j ON j.id = l.id
   WHERE l.is_published;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140: % of the July lessons are PUBLISHED — unpublish deliberately first, REFUSING', v_n;
  END IF;

  -- ... nor clinically approved at the card level, nor past pending at the segment level
  SELECT count(*) INTO v_n
    FROM public.sub_segments ss JOIN public.segments s ON s.id = ss.seg_id
    JOIN _july_fine_motor j ON j.id = s.lesson_id
   WHERE ss.review_state IS DISTINCT FROM 'draft';
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140: % July cards have moved past draft (review work would be lost) — REFUSING', v_n;
  END IF;
  SELECT count(*) INTO v_n
    FROM public.segments s JOIN _july_fine_motor j ON j.id = s.lesson_id
   WHERE s.seg_status IS DISTINCT FROM 'pending';
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140: % July segments are not pending — REFUSING', v_n;
  END IF;

  -- GENERIC sweep: every FK pointing at lessons, other than the two tables this file deletes
  -- from directly by lesson_id. Anything else with rows means a dependency appeared since
  -- 2026-12-02 and the step counts below would be wrong.
  FOR r IN
    SELECT c.conrelid::regclass::text AS tbl, a.attname AS col
      FROM pg_constraint c
      JOIN unnest(c.conkey) k(attnum) ON true
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
     WHERE c.contype = 'f' AND c.confrelid = 'public.lessons'::regclass
  LOOP
    EXECUTE format(
      'SELECT count(*) FROM %s x JOIN _july_fine_motor j ON j.id = x.%I', r.tbl, r.col)
      INTO v_n;
    IF v_n > 0
       AND NOT (r.tbl = 'segments'         AND r.col = 'lesson_id')
       AND NOT (r.tbl = 'content_findings' AND r.col = 'lesson_id')
    THEN
      v_extra := v_extra || format('%s.%s=%s ', r.tbl, r.col, v_n);
    END IF;
  END LOOP;
  IF v_extra <> '' THEN
    RAISE EXCEPTION '140: unexpected rows reference the July lessons: % — REFUSING', v_extra;
  END IF;

  -- the two RESTRICT FKs, explicitly (a 23503 mid-delete would abort the transaction anyway,
  -- but failing HERE names the table)
  SELECT count(*) INTO v_n FROM public.fact_entry_map x JOIN _july_fine_motor j ON j.id = x.lesson_id;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140: fact_entry_map.lesson_id has % RESTRICT rows — REFUSING', v_n;
  END IF;
  SELECT count(*) INTO v_n
    FROM public.fact_entry_map x
    JOIN public.segments s ON s.id = x.segment_id
    JOIN _july_fine_motor j ON j.id = s.lesson_id;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140: fact_entry_map.segment_id has % RESTRICT rows — REFUSING', v_n;
  END IF;

  RAISE NOTICE '140 PRE-CHECK ok: domain=moosii, Fine Motor | Typical Dev holds 32 lessons (16 July @ % + 16 Dec02 @ %); July cohort is 16 frozen ids, none published, all cards draft, all segments pending, no unexpected or RESTRICT references',
    v_july, v_dec;
END $$;

-- ---------------------------------------------------------------- THE CHANGE
-- Bottom-up, with every row count asserted. A mismatch aborts the whole transaction.
DO $$
DECLARE v_n bigint;
BEGIN
  -- 1. content_findings (6) — reached by BOTH lesson_id and sub_segment_id on the same rows
  DELETE FROM public.content_findings cf
   USING _july_fine_motor j WHERE j.id = cf.lesson_id;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 6 THEN RAISE EXCEPTION '140 step 1: deleted % content_findings, expected 6', v_n; END IF;
  RAISE NOTICE '140 step 1: % content_findings', v_n;

  -- 2. content_images (101: 3 approved + 98 candidate) — before the cards, so
  --    content_images_recompute runs while its sub_segment still exists
  DELETE FROM public.content_images ci
   WHERE ci.sub_segment_id IN (
     SELECT ss.id FROM public.sub_segments ss
       JOIN public.segments s ON s.id = ss.seg_id
       JOIN _july_fine_motor j ON j.id = s.lesson_id);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 101 THEN RAISE EXCEPTION '140 step 2: deleted % content_images, expected 101', v_n; END IF;
  RAISE NOTICE '140 step 2: % content_images (3 approved + 98 candidate)', v_n;

  -- 3. quiz_answers (64)
  DELETE FROM public.quiz_answers qa
   WHERE qa.question_id IN (
     SELECT q.question_id FROM public.quiz_questions q
       JOIN public.segments s ON s.id = q.segment_id
       JOIN _july_fine_motor j ON j.id = s.lesson_id);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 64 THEN RAISE EXCEPTION '140 step 3: deleted % quiz_answers, expected 64', v_n; END IF;
  RAISE NOTICE '140 step 3: % quiz_answers', v_n;

  -- 4. quiz_questions (16)
  DELETE FROM public.quiz_questions q
   WHERE q.segment_id IN (
     SELECT s.id FROM public.segments s JOIN _july_fine_motor j ON j.id = s.lesson_id);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 16 THEN RAISE EXCEPTION '140 step 4: deleted % quiz_questions, expected 16', v_n; END IF;
  RAISE NOTICE '140 step 4: % quiz_questions', v_n;

  -- 5. sub_segments (98) — fires sub_segments_reset_review per row; the segment and lesson are
  --    still present, and the final recompute lands on 'pending', which is already the value
  DELETE FROM public.sub_segments ss
   WHERE ss.seg_id IN (
     SELECT s.id FROM public.segments s JOIN _july_fine_motor j ON j.id = s.lesson_id);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 98 THEN RAISE EXCEPTION '140 step 5: deleted % sub_segments, expected 98', v_n; END IF;
  RAISE NOTICE '140 step 5: % sub_segments', v_n;

  -- 6. segments (16)
  DELETE FROM public.segments s USING _july_fine_motor j WHERE j.id = s.lesson_id;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 16 THEN RAISE EXCEPTION '140 step 6: deleted % segments, expected 16', v_n; END IF;
  RAISE NOTICE '140 step 6: % segments', v_n;

  -- 7. lessons (16)
  DELETE FROM public.lessons l USING _july_fine_motor j WHERE j.id = l.id;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 16 THEN RAISE EXCEPTION '140 step 7: deleted % lessons, expected 16', v_n; END IF;
  RAISE NOTICE '140 step 7: % lessons', v_n;
END $$;

-- ---------------------------------------------------------------- VERIFY
DO $$
DECLARE
  v_tid   uuid := '9f15b0ff-6d94-45da-90ae-0d37047b2aeb';
  v_dec   timestamptz := '2026-12-02 21:12:00.834635+00';
  v_n     bigint;
  v_cards bigint;
  v_quiz  bigint;
BEGIN
  -- the track now holds exactly the kept cohort
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_tid;
  IF v_n <> 16 THEN
    RAISE EXCEPTION '140 VERIFY: track holds % lessons, expected 16', v_n;
  END IF;
  SELECT count(*) INTO v_n FROM public.lessons
   WHERE track_id = v_tid AND created_at = v_dec;
  IF v_n <> 16 THEN
    RAISE EXCEPTION '140 VERIFY: only % of the surviving 16 are the Dec02 cohort', v_n;
  END IF;

  -- not one frozen id survives, anywhere
  SELECT count(*) INTO v_n FROM public.lessons l JOIN _july_fine_motor j ON j.id = l.id;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140 VERIFY: % July lessons still present', v_n;
  END IF;

  -- and no orphan left behind by any of the seven steps
  SELECT count(*) INTO v_n FROM public.segments s JOIN _july_fine_motor j ON j.id = s.lesson_id;
  IF v_n <> 0 THEN RAISE EXCEPTION '140 VERIFY: % orphan segments', v_n; END IF;
  SELECT count(*) INTO v_n FROM public.content_findings cf JOIN _july_fine_motor j ON j.id = cf.lesson_id;
  IF v_n <> 0 THEN RAISE EXCEPTION '140 VERIFY: % orphan content_findings', v_n; END IF;

  -- the KEPT cohort is intact and untouched: 98 cards, 16 quiz questions, all draft/pending
  SELECT count(*) INTO v_cards
    FROM public.sub_segments ss JOIN public.segments s ON s.id = ss.seg_id
   WHERE s.lesson_id IN (SELECT id FROM public.lessons WHERE track_id = v_tid);
  IF v_cards <> 98 THEN
    RAISE EXCEPTION '140 VERIFY: kept cohort has % cards, expected 98', v_cards;
  END IF;
  SELECT count(*) INTO v_quiz
    FROM public.quiz_questions q JOIN public.segments s ON s.id = q.segment_id
   WHERE s.lesson_id IN (SELECT id FROM public.lessons WHERE track_id = v_tid);
  IF v_quiz <> 16 THEN
    RAISE EXCEPTION '140 VERIFY: kept cohort has % quiz questions, expected 16', v_quiz;
  END IF;
  SELECT count(*) INTO v_n
    FROM public.segments s
   WHERE s.lesson_id IN (SELECT id FROM public.lessons WHERE track_id = v_tid)
     AND s.seg_status IS DISTINCT FROM 'pending';
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140 VERIFY: % kept segments left a non-pending seg_status', v_n;
  END IF;

  -- invariant 10: with_quiz stays derived and false (no approved question anywhere here)
  SELECT count(*) INTO v_n FROM public.lessons WHERE track_id = v_tid AND with_quiz;
  IF v_n <> 0 THEN
    RAISE EXCEPTION '140 VERIFY: % kept lessons report with_quiz=true', v_n;
  END IF;

  -- the track itself is untouched: live, unarchived, still in the default arm
  SELECT count(*) INTO v_n FROM public.tracks
   WHERE id = v_tid AND test_group = 'live' AND archived_at IS NULL;
  IF v_n <> 1 THEN
    RAISE EXCEPTION '140 VERIFY: track is no longer live+unarchived';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.new_user_tracks WHERE track_id = v_tid) THEN
    RAISE EXCEPTION '140 VERIFY: new_user_tracks row for % vanished', v_tid;
  END IF;

  RAISE NOTICE '140 VERIFY ok: Fine Motor | Typical Dev now holds 16 lessons (the Dec02 sheet cohort), 98 cards, 16 quiz questions, all draft/pending, with_quiz false; track still live+unarchived and in new_user_tracks; no July row or orphan remains';
  RAISE NOTICE '140 NOTE: 101 storage files under illustrations/ and 3 image_assets rows are now orphaned — see the header and docs/backlog.md';
END $$;

COMMIT;
