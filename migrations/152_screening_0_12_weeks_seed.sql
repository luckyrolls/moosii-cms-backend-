-- ============================================================================
-- MIGRATION 152: screening questionnaires, seed rows
--
--   CLASS: SEED.   *** MOOSII ONLY ***   *** DRAFT (pending apply). ***
--   On financial and onward it writes NOTHING and says so in a NOTICE.
--
-- GENERATED FILE, DO NOT EDIT. Edit the document and run again:
--   npm run gen:screening -- 152 151 data/screening/screening-0-12-weeks.json migrations/152_screening_0_12_weeks_seed.sql
-- ============================================================================
-- SOURCE: Infant Developmental Screening Questionnaire (0–12 Weeks), by Michelle, 2026-11-18 (converted 2026-12-14).
-- Human-authored. No prompt row, no model call.
--
-- WRITES, through create_questionnaire_atom, one call per questionnaire, in one transaction:
--   20 questionnaires, 120 questions, 360 answers, 60 risk bands, 72 red-flag floors.
-- All UNPUBLISHED drafts. No routing rule, no answer action, no topic, no milestone, no age ceiling.
-- The risk bands and floors are stored configuration: nothing reads them yet (contract section 17).
-- The onboarding text is PROVISIONAL in the source document; there is no column to say so.
--
-- REQUIRES 151. Not re-runnable: the item codes are unique and the PRE-CHECK refuses.
-- TO UNDO, before any parent has answered: DELETE the questionnaires that own these item codes. The
-- questions, answers, bands and floors cascade.
-- ============================================================================
BEGIN;

DO $seed$
DECLARE
  v_domain    text;
  v_atoms     jsonb := $atoms$[
  {"questionnaire": {"questionnaire_name":"Fine Motor: 0–2 weeks","track_id":"9f15b0ff-6d94-45da-90ae-0d37047b2aeb","priority":380,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"FM-W1-01","sequence":1,"question_text":"When you press your finger into your baby's palm, does your baby close their fingers around it? (Check both hands.)","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"FM-W1-02","sequence":2,"question_text":"Does your baby bring a hand to or near the mouth?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W1-03","sequence":3,"question_text":"Do your baby's hands open at least sometimes, rather than staying tightly fisted all day?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W1-04","sequence":4,"question_text":"Does your baby move both arms about the same amount, with neither arm noticeably still or limp?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"FM-W1-05","sequence":5,"question_text":"Does your baby wiggle the fingers on both hands?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W1-06","sequence":6,"question_text":"When a hand reaches the mouth, does your baby suck on the fist or fingers?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Fine Motor: 2–4 weeks","track_id":"9f15b0ff-6d94-45da-90ae-0d37047b2aeb","priority":480,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"FM-W2-01","sequence":1,"question_text":"When you press your finger into each palm, does your baby grip it firmly with both hands?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"FM-W2-02","sequence":2,"question_text":"Does your baby keep hold of your finger for a few seconds before letting go?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W2-03","sequence":3,"question_text":"Does your baby bring a hand to the mouth several times a day?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W2-04","sequence":4,"question_text":"When calm or drowsy, do your baby's hands relax and open loosely?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W2-05","sequence":5,"question_text":"When you stroke the back of your baby's hand, do the fingers spread or open?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W2-06","sequence":6,"question_text":"Does your baby use both arms and hands about equally?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Fine Motor: 4–8 weeks","track_id":"9f15b0ff-6d94-45da-90ae-0d37047b2aeb","priority":580,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"FM-W3-01","sequence":1,"question_text":"When your baby is calm, are the hands open or loosely closed more than half the time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W3-02","sequence":2,"question_text":"Does your baby bring one or both hands to the mouth and suck on them?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W3-03","sequence":3,"question_text":"When you place a light rattle or toy ring in your baby's hand, does your baby hold it for a few seconds?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W3-04","sequence":4,"question_text":"When excited by a face or toy, does your baby wave or swipe the arms toward it?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W3-05","sequence":5,"question_text":"Does your baby open and close the hands, or move the fingers, while looking at something?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W3-06","sequence":6,"question_text":"Does your baby use both arms and hands about equally?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Fine Motor: 8–12 weeks","track_id":"9f15b0ff-6d94-45da-90ae-0d37047b2aeb","priority":680,"age":1,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"FM-W4-01","sequence":1,"question_text":"When your baby is awake and calm, are the hands open or loosely closed most of the time (not tightly fisted)?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"FM-W4-02","sequence":2,"question_text":"Lying on the back, does your baby bring both hands together over the chest or to the mouth?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W4-03","sequence":3,"question_text":"When you place a rattle in your baby's hand, does your baby hold it and wave or shake it a little?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W4-04","sequence":4,"question_text":"When you dangle a toy within reach, does your baby swipe or bat at it?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W4-05","sequence":5,"question_text":"Does your baby bring a toy or hand to the mouth to explore it?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"FM-W4-06","sequence":6,"question_text":"Does your baby use both hands about equally, with no clear preference for one hand yet?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Gross Motor: 0–2 weeks","track_id":"b27a8728-6266-427c-ac41-5827f14389cf","priority":380,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"GM-W1-01","sequence":1,"question_text":"Lying on the back, does your baby kick both legs and wave both arms, about equally on each side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W1-02","sequence":2,"question_text":"Lying on the tummy (while awake and watched), does your baby turn the head to one side to clear the nose?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W1-03","sequence":3,"question_text":"On the tummy, does your baby lift the head off the surface, even for a moment?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W1-04","sequence":4,"question_text":"When startled by a noise or sudden movement, does your baby fling both arms out and then pull them back in?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W1-05","sequence":5,"question_text":"Held upright with feet touching a firm surface, does your baby make stepping movements?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W1-06","sequence":6,"question_text":"When you pick your baby up, does the body feel neither very floppy nor very stiff?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Gross Motor: 2–4 weeks","track_id":"b27a8728-6266-427c-ac41-5827f14389cf","priority":480,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"GM-W2-01","sequence":1,"question_text":"Lying on the back, does your baby move both arms and both legs about equally?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W2-02","sequence":2,"question_text":"On the tummy, does your baby lift the head briefly and turn it from one side to the other?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W2-03","sequence":3,"question_text":"Lying on the back, does your baby turn the head to both the left and the right, without always favoring one side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W2-04","sequence":4,"question_text":"When you gently pull your baby by the hands toward sitting, does your baby try to bring the head along, even if it lags behind?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W2-05","sequence":5,"question_text":"Does your baby kick the legs one after the other, as if pedaling?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W2-06","sequence":6,"question_text":"When you hold your baby, does the body feel neither very floppy nor very stiff, and does your baby not arch backward most of the time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Gross Motor: 4–8 weeks","track_id":"b27a8728-6266-427c-ac41-5827f14389cf","priority":580,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"GM-W3-01","sequence":1,"question_text":"On the tummy, does your baby lift the head partway up (about 45°) for a few seconds?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W3-02","sequence":2,"question_text":"Held upright against your shoulder, does your baby hold the head up for a few seconds before it bobs?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W3-03","sequence":3,"question_text":"Held upright with feet on a firm surface, does your baby push down with the legs?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W3-04","sequence":4,"question_text":"Lying on the back, does your baby kick both legs and move both arms about equally?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W3-05","sequence":5,"question_text":"Does your baby turn the head equally to both sides, with no flat spot or tilt developing?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W3-06","sequence":6,"question_text":"When you hold your baby, does the body feel neither very floppy nor very stiff?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Gross Motor: 8–12 weeks","track_id":"b27a8728-6266-427c-ac41-5827f14389cf","priority":680,"age":1,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"GM-W4-01","sequence":1,"question_text":"On the tummy, does your baby push up on the forearms and lift the head and upper chest?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W4-02","sequence":2,"question_text":"Held upright in a sitting or standing position, does your baby hold the head steady with only a little bobbing?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W4-03","sequence":3,"question_text":"Held upright with feet on a firm surface, does your baby push down and bear some weight on the legs?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W4-04","sequence":4,"question_text":"When gently pulled toward sitting, does your baby's head come up with the body, with only slight lag?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"GM-W4-05","sequence":5,"question_text":"Does your baby move both sides of the body equally and turn the head easily in both directions?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"GM-W4-06","sequence":6,"question_text":"When you hold your baby, does the body feel neither very floppy nor very stiff?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Speech & Language: 0–2 weeks","track_id":"3caf78fa-f40b-4c3b-8b3a-013106ac5d40","priority":380,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SL-W1-01","sequence":1,"question_text":"Does your baby cry to signal hunger or discomfort?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W1-02","sequence":2,"question_text":"When there is a sudden loud sound, does your baby startle, blink, cry, or stop moving?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SL-W1-03","sequence":3,"question_text":"When you talk softly near your baby, does your baby quiet or become still for a moment?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W1-04","sequence":4,"question_text":"Does your baby make small sounds other than crying, such as grunts, sighs, or squeaks?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W1-05","sequence":5,"question_text":"Is your baby's cry strong, rather than very weak, hoarse, or unusually high-pitched?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SL-W1-06","sequence":6,"question_text":"During feeds, does your baby suck and swallow in a steady rhythm without frequent choking or coughing?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Speech & Language: 2–4 weeks","track_id":"3caf78fa-f40b-4c3b-8b3a-013106ac5d40","priority":480,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SL-W2-01","sequence":1,"question_text":"Does your baby startle, blink, or cry at a sudden loud sound?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SL-W2-02","sequence":2,"question_text":"Does your baby quiet or stop fussing for a moment when hearing a familiar voice?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W2-03","sequence":3,"question_text":"Does your baby make small throaty or gurgling sounds when content?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W2-04","sequence":4,"question_text":"Does your baby's cry change (louder, softer, more urgent) depending on what is wrong?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W2-05","sequence":5,"question_text":"When you talk from the side, do your baby's eyes shift or move toward your voice?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W2-06","sequence":6,"question_text":"During feeds, does your baby suck and swallow steadily without frequent choking, coughing, or milk leaking from the mouth?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Speech & Language: 4–8 weeks","track_id":"3caf78fa-f40b-4c3b-8b3a-013106ac5d40","priority":580,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SL-W3-01","sequence":1,"question_text":"Does your baby react to sounds, by startling, blinking, stilling, or changing activity?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SL-W3-02","sequence":2,"question_text":"Does your baby make soft vowel sounds, like \"ooh\" or \"aah\" (cooing)?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W3-03","sequence":3,"question_text":"When you talk to your baby face to face, does your baby make sounds back?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W3-04","sequence":4,"question_text":"Does your baby quiet, brighten, or smile when hearing your voice?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W3-05","sequence":5,"question_text":"Do your baby's eyes or head turn toward a voice or sound coming from the side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W3-06","sequence":6,"question_text":"Can you tell different cries apart, such as a hungry cry and a tired cry?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Speech & Language: 8–12 weeks","track_id":"3caf78fa-f40b-4c3b-8b3a-013106ac5d40","priority":680,"age":1,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SL-W4-01","sequence":1,"question_text":"Does your baby coo or make vowel sounds such as \"ooh,\" \"aah,\" or \"eh\"?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SL-W4-02","sequence":2,"question_text":"Does your baby turn the head toward a sound or voice coming from the side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SL-W4-03","sequence":3,"question_text":"When you talk and then pause, does your baby make sounds back, taking turns with you?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W4-04","sequence":4,"question_text":"Does your baby make happy sounds, such as squeals, gurgles, or chuckles, when playing?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W4-05","sequence":5,"question_text":"Does your baby quiet or look toward you when you start talking from across the room?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SL-W4-06","sequence":6,"question_text":"Does your baby use different cries or fussy sounds for different needs?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Social-Emotional + Sensory: 0–2 weeks","track_id":"351aaa24-c8e0-46f1-804d-80436bcafea5","priority":380,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SE-W1-01","sequence":1,"question_text":"When upset, does your baby calm, at least sometimes, when picked up, rocked, or spoken to?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W1-02","sequence":2,"question_text":"When held close (about 8–12 inches from your face), does your baby look at your face, even briefly?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W1-03","sequence":3,"question_text":"Does your baby settle with swaddling, skin-to-skin contact, or being held snugly?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W1-04","sequence":4,"question_text":"Does your baby wake for feeds and have short quiet, alert periods with eyes open?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W1-05","sequence":5,"question_text":"Does your baby handle diaper changes, baths, and being moved without extreme distress every single time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W1-06","sequence":6,"question_text":"Does your baby blink, squint, or turn away from a bright light?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Social-Emotional + Sensory: 2–4 weeks","track_id":"351aaa24-c8e0-46f1-804d-80436bcafea5","priority":480,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SE-W2-01","sequence":1,"question_text":"When upset, does your baby calm within a few minutes of being held, fed, or rocked?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W2-02","sequence":2,"question_text":"Does your baby look at your face for a few seconds when you are close?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SE-W2-03","sequence":3,"question_text":"Do your baby's eyes follow your face or a black-and-white picture a short way to one side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W2-04","sequence":4,"question_text":"Does your baby relax into your body when held, rather than stiffening or pulling away?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W2-05","sequence":5,"question_text":"Does your baby have quiet, alert times when looking around?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W2-06","sequence":6,"question_text":"Does your baby handle bathing, dressing, and new textures without extreme distress every time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Social-Emotional + Sensory: 4–8 weeks","track_id":"351aaa24-c8e0-46f1-804d-80436bcafea5","priority":490,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SE-W3-01","sequence":1,"question_text":"Does your baby smile back when you smile and talk to them? (Often first seen around 6 weeks.)","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W3-02","sequence":2,"question_text":"Does your baby watch your face and follow it as you move slowly from side to side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SE-W3-03","sequence":3,"question_text":"Does your baby look at you when you talk?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W3-04","sequence":4,"question_text":"Can your baby briefly calm themselves, for example by sucking on a hand or looking around?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W3-05","sequence":5,"question_text":"Does your baby handle bathing, dressing, and different textures without extreme distress every time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W3-06","sequence":6,"question_text":"Are your baby's sleep and awake times starting to follow a rough pattern?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Social-Emotional + Sensory: 8–12 weeks","track_id":"351aaa24-c8e0-46f1-804d-80436bcafea5","priority":580,"age":1,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"SE-W4-01","sequence":1,"question_text":"Does your baby smile at people when they talk or smile to them?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SE-W4-02","sequence":2,"question_text":"Do your baby's eyes follow a moving face or toy from one side, across the middle, to the other side?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"SE-W4-03","sequence":3,"question_text":"Does your baby seem to enjoy face-to-face play, and fuss or look for you when it stops?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W4-04","sequence":4,"question_text":"Can your baby calm themselves for a short time, for example by sucking on hands or looking around?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W4-05","sequence":5,"question_text":"When very upset, does your baby usually calm within about 10 minutes with your comfort?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"SE-W4-06","sequence":6,"question_text":"Does your baby handle bathing, clothing, being held in different positions, and household noise without extreme distress every time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Cognitive: 0–2 weeks","track_id":"c13d8112-9822-42c8-91bf-e157dafb0e46","priority":380,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"CG-W1-01","sequence":1,"question_text":"When awake and alert, does your baby focus on a bold black-and-white card held 8–12 inches away, even briefly?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"CG-W1-02","sequence":2,"question_text":"Does your baby look longer at a face or bold pattern than at a plain, blank surface?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W1-03","sequence":3,"question_text":"Does your baby become quiet and still for a moment to take in a new sound or sight?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W1-04","sequence":4,"question_text":"When the same gentle sound repeats several times (like a rattle), does your baby react less each time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W1-05","sequence":5,"question_text":"Does your baby calm more easily with a parent's voice, smell, or touch than with someone unfamiliar?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W1-06","sequence":6,"question_text":"When placed in the usual feeding position, does your baby quiet, root, or start sucking, as if recognizing it?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Cognitive: 2–4 weeks","track_id":"c13d8112-9822-42c8-91bf-e157dafb0e46","priority":480,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"CG-W2-01","sequence":1,"question_text":"Does your baby fix their eyes on a high-contrast picture or your face for several seconds?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"CG-W2-02","sequence":2,"question_text":"Does your baby look longer at a new picture or toy than at one they have seen many times?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W2-03","sequence":3,"question_text":"Does your baby stop sucking or moving for a moment to pay attention to a new sound?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W2-04","sequence":4,"question_text":"Does your baby get used to a repeated household noise and react less to it over time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W2-05","sequence":5,"question_text":"Does your baby settle faster for a parent or main caregiver than for other people?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W2-06","sequence":6,"question_text":"Does your baby quiet or begin rooting when you get ready to feed, before the feed starts?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Cognitive: 4–8 weeks","track_id":"c13d8112-9822-42c8-91bf-e157dafb0e46","priority":580,"age":0,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"CG-W3-01","sequence":1,"question_text":"Does your baby pay attention to faces or toys, watching them for several seconds at a time?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"CG-W3-02","sequence":2,"question_text":"Does your baby look back and forth between two objects or two people?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W3-03","sequence":3,"question_text":"Does your baby get excited (kicking, waving, breathing faster) on seeing a familiar person, breast, or bottle?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W3-04","sequence":4,"question_text":"When the same activity goes on a long time, does your baby fuss or look away, then perk up with something new?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W3-05","sequence":5,"question_text":"Does your baby sometimes look at their own hands?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W3-06","sequence":6,"question_text":"When a toy moves slowly away from the center, does your baby keep watching it?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]},
  {"questionnaire": {"questionnaire_name":"Cognitive: 8–12 weeks","track_id":"c13d8112-9822-42c8-91bf-e157dafb0e46","priority":680,"age":1,"kind":"diagnostic","is_published":false,"with_quiz":false,"points":7,"onboarding_text":"Try each of these with your baby when they are calm, fed and alert, ideally over a day or two, rather than answering from memory. Choose Yes if your baby does it regularly, Sometimes if it is just starting or comes and goes, or Not yet.","onboarding_image":"https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg"},
   "questions": [
    {"item_code":"CG-W4-01","sequence":1,"question_text":"Does your baby show interest in faces and toys, watching them for 10 seconds or more?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5,"risk_floor":"moderate"},{"sequence":3,"answer_text":"Not yet","score":0,"risk_floor":"high"}]},
    {"item_code":"CG-W4-02","sequence":2,"question_text":"Does your baby recognize familiar people from across the room, brightening or getting excited?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W4-03","sequence":3,"question_text":"Does your baby expect parts of the daily routine, such as getting excited when the bottle or bath comes out?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W4-04","sequence":4,"question_text":"Does your baby watch their hands as they move them?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W4-05","sequence":5,"question_text":"When a toy makes a sound out of sight, does your baby look around for it?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]},
    {"item_code":"CG-W4-06","sequence":6,"question_text":"Does your baby look longer at a new toy than at a familiar one?","answer_status":"pending","answers":[{"sequence":1,"answer_text":"Yes","score":10},{"sequence":2,"answer_text":"Sometimes","score":5},{"sequence":3,"answer_text":"Not yet","score":0}]}
   ],
   "risk_bands": [{"score_min":45,"score_max":60,"risk_level":"low"},{"score_min":30,"score_max":40,"risk_level":"moderate"},{"score_min":0,"score_max":25,"risk_level":"high"}]}
]$atoms$::jsonb;
  v_red_flags text[] := ARRAY[
    'FM-W1-01', 'FM-W1-04', 'FM-W2-01', 'FM-W2-06', 'FM-W3-06', 'FM-W4-01', 'FM-W4-06', 'GM-W1-01',
    'GM-W1-02', 'GM-W1-04', 'GM-W1-06', 'GM-W2-01', 'GM-W2-03', 'GM-W2-06', 'GM-W3-04', 'GM-W3-05',
    'GM-W3-06', 'GM-W4-02', 'GM-W4-05', 'GM-W4-06', 'SL-W1-02', 'SL-W1-05', 'SL-W2-01', 'SL-W2-06',
    'SL-W3-01', 'SL-W4-01', 'SL-W4-02', 'SE-W1-06', 'SE-W2-02', 'SE-W3-02', 'SE-W4-01', 'SE-W4-02',
    'CG-W1-01', 'CG-W2-01', 'CG-W3-01', 'CG-W4-01'];
  v_tracks    uuid[] := ARRAY[
    '9f15b0ff-6d94-45da-90ae-0d37047b2aeb',
    'b27a8728-6266-427c-ac41-5827f14389cf',
    '3caf78fa-f40b-4c3b-8b3a-013106ac5d40',
    '351aaa24-c8e0-46f1-804d-80436bcafea5',
    'c13d8112-9822-42c8-91bf-e157dafb0e46']::uuid[];
  v_totals    int[]  := ARRAY[0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60];   -- every total a parent can reach
  v_atom      jsonb;
  v_ids       uuid[] := '{}';
  v_list      text;
  v_counts    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IN ('financial', 'onward') THEN
    RAISE NOTICE '152: this is %. The screening seed is Moosii only: nothing was written.', v_domain;
    RETURN;
  END IF;
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '152 PRE-CHECK: app_settings.domain is %, expected moosii, financial or onward', coalesce(v_domain, '(absent)');
  END IF;

  -- ==================================================================== PRE-CHECK
  IF to_regclass('public.questionnaire_risk_bands') IS NULL
     OR to_regclass('public.questionnaire_answer_risk_floors') IS NULL THEN
    RAISE EXCEPTION '152 PRE-CHECK: apply 151 first';
  END IF;

  -- By id, never by name: several tracks can share a name.
  SELECT string_agg(w.id::text, ', ') INTO v_list
    FROM unnest(v_tracks) w(id)
   WHERE NOT EXISTS (SELECT 1 FROM public.tracks t
                      WHERE t.id = w.id AND t.test_group = 'live' AND t.archived_at IS NULL);
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 PRE-CHECK: host track missing, archived or not in the live group: %', v_list;
  END IF;

  SELECT string_agg(q.item_code, ', ' ORDER BY q.item_code) INTO v_list
    FROM public.questionnaire_questions q
   WHERE q.item_code IN (SELECT i ->> 'item_code' FROM jsonb_array_elements(v_atoms) a,
                                jsonb_array_elements(a -> 'questions') i);
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 PRE-CHECK: these item codes already exist: %', v_list;
  END IF;

  -- Archived lessons count too: unarchiving one must not land it on a screening slot.
  SELECT string_agg(format('%s at %s (%s)', a #>> '{questionnaire,questionnaire_name}', x.priority, x.what), ', ') INTO v_list
    FROM jsonb_array_elements(v_atoms) a
    JOIN (SELECT track_id, priority, 'lesson' AS what FROM public.lessons
          UNION ALL SELECT track_id, priority, 'questionnaire' FROM public.questionnaire) x
      ON x.track_id = (a #>> '{questionnaire,track_id}')::uuid
     AND x.priority = (a #>> '{questionnaire,priority}')::int;
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 PRE-CHECK: a target priority is already taken: %', v_list;
  END IF;

  -- ==================================================================== WRITE
  FOR v_atom IN SELECT a FROM jsonb_array_elements(v_atoms) WITH ORDINALITY t(a, i) ORDER BY i LOOP
    v_ids := v_ids || (public.create_questionnaire_atom(v_atom) ->> 'questionnaire_id')::uuid;
  END LOOP;

  -- ==================================================================== VERIFY
  -- A. exact counts.
  SELECT concat_ws('/',
    (SELECT count(*) FROM public.questionnaire WHERE id = ANY(v_ids)),
    (SELECT count(*) FROM public.questionnaire_questions WHERE questionnaire_id = ANY(v_ids)),
    (SELECT count(*) FROM public.questionnaire_answers a JOIN public.questionnaire_questions q USING (question_id)
      WHERE q.questionnaire_id = ANY(v_ids)),
    (SELECT count(*) FROM public.questionnaire_risk_bands WHERE questionnaire_id = ANY(v_ids)),
    (SELECT count(*) FROM public.questionnaire_answer_risk_floors f JOIN public.questionnaire_answers a ON a.id = f.answer_id
       JOIN public.questionnaire_questions q USING (question_id) WHERE q.questionnaire_id = ANY(v_ids)))
    INTO v_counts;
  IF v_counts <> '20/120/360/60/72' THEN
    RAISE EXCEPTION '152 VERIFY: questionnaires/questions/answers/bands/floors are %, expected 20/120/360/60/72', v_counts;
  END IF;

  -- B. every questionnaire row holds what the document says, as an unpublished draft.
  SELECT string_agg(a #>> '{questionnaire,questionnaire_name}', ', ') INTO v_list
    FROM jsonb_array_elements(v_atoms) WITH ORDINALITY t(a, i)
   WHERE NOT EXISTS (SELECT 1 FROM public.questionnaire q
     WHERE q.id = v_ids[i]
       AND q.questionnaire_name = a #>> '{questionnaire,questionnaire_name}'
       AND q.track_id = (a #>> '{questionnaire,track_id}')::uuid
       AND q.priority = (a #>> '{questionnaire,priority}')::int
       AND q.age = (a #>> '{questionnaire,age}')::int
       AND q.kind = 'diagnostic' AND q.is_published IS FALSE AND q.with_quiz IS FALSE AND q.points = 7
       AND q.onboarding_image = a #>> '{questionnaire,onboarding_image}'
       AND q.topic_id IS NULL AND q.milestone_id IS NULL AND q.age_max IS NULL);
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 VERIFY: wrong questionnaire row for: %', v_list;
  END IF;

  -- C. the wording, byte for byte. Also catches a psql session that read this file in the wrong encoding.
  IF (SELECT md5(string_agg(concat_ws('|', q.questionnaire_name, q.onboarding_text, i.item_code, i.question_text), E'\n'
                 ORDER BY array_position(v_ids, q.id), i.sequence))
        FROM public.questionnaire q JOIN public.questionnaire_questions i ON i.questionnaire_id = q.id
       WHERE q.id = ANY(v_ids)) IS DISTINCT FROM 'a08feb0cb41423476de0415e3a31aa9e' THEN
    RAISE EXCEPTION '152 VERIFY: the stored wording differs from the document (check PGCLIENTENCODING=UTF8)';
  END IF;

  -- D. sequences run 1-6 per questionnaire and 1-3 per question.
  SELECT string_agg(q.id::text, ', ') INTO v_list FROM unnest(v_ids) q(id)
   WHERE (SELECT array_agg(i.sequence ORDER BY i.sequence) FROM public.questionnaire_questions i
           WHERE i.questionnaire_id = q.id) IS DISTINCT FROM ARRAY[1, 2, 3, 4, 5, 6];
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 VERIFY: question sequences are not 1-6 in: %', v_list;
  END IF;
  SELECT string_agg(i.item_code, ', ') INTO v_list FROM public.questionnaire_questions i
   WHERE i.questionnaire_id = ANY(v_ids)
     AND ((SELECT array_agg(a.sequence ORDER BY a.sequence) FROM public.questionnaire_answers a
            WHERE a.question_id = i.question_id) IS DISTINCT FROM ARRAY[1, 2, 3]
          OR i.answer_status IS DISTINCT FROM 'pending');
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 VERIFY: answer sequences are not 1-3, or answer_status is not pending, in: %', v_list;
  END IF;

  -- E. each question has exactly the document's answers; only a red-flag question has floors, exactly its own.
  SELECT string_agg(i.item_code, ', ') INTO v_list
    FROM public.questionnaire_questions i
   WHERE i.questionnaire_id = ANY(v_ids)
     AND (SELECT string_agg(concat_ws(':', a.sequence, a.answer_text, a.score, coalesce(f.risk_floor, '-')), ',' ORDER BY a.sequence)
            FROM public.questionnaire_answers a
            LEFT JOIN public.questionnaire_answer_risk_floors f ON f.answer_id = a.id
           WHERE a.question_id = i.question_id)
         IS DISTINCT FROM CASE WHEN i.item_code = ANY(v_red_flags)
           THEN '1:Yes:10:-,2:Sometimes:5:moderate,3:Not yet:0:high'
           ELSE '1:Yes:10:-,2:Sometimes:5:-,3:Not yet:0:-' END;
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 VERIFY: wrong answers or red-flag floors in: %', v_list;
  END IF;

  -- F. the bands are the document's, and every achievable total falls in exactly one.
  SELECT string_agg(format('%s at %s', q.id, s.total), ', ') INTO v_list
    FROM unnest(v_ids) q(id) CROSS JOIN unnest(v_totals) s(total)
   WHERE (SELECT count(*) FROM public.questionnaire_risk_bands b
           WHERE b.questionnaire_id = q.id AND s.total BETWEEN b.score_min AND b.score_max) <> 1;
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 VERIFY: totals in no band or in two: %', v_list;
  END IF;
  SELECT string_agg(q.id::text, ', ') INTO v_list FROM unnest(v_ids) q(id)
   WHERE (SELECT string_agg(format('%s-%s:%s', b.score_min, b.score_max, b.risk_level), ',' ORDER BY b.score_min)
            FROM public.questionnaire_risk_bands b WHERE b.questionnaire_id = q.id)
         IS DISTINCT FROM '0-25:high,30-40:moderate,45-60:low';
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '152 VERIFY: wrong risk bands in: %', v_list;
  END IF;

  -- G. nothing routes.
  IF EXISTS (SELECT 1 FROM public.questionnaire_response WHERE questionnaire_id = ANY(v_ids))
     OR EXISTS (SELECT 1 FROM public.questionnaire_answer_actions x
                  JOIN public.questionnaire_answers a ON a.id = x.answer_id
                  JOIN public.questionnaire_questions q USING (question_id)
                 WHERE q.questionnaire_id = ANY(v_ids)) THEN
    RAISE EXCEPTION '152 VERIFY: a screening questionnaire has a routing rule or an answer action';
  END IF;

  RAISE NOTICE '152 VERIFY ok: 20 questionnaires, 120 questions, 360 answers, 60 bands, 72 floors; all unpublished, wording matches the document, every achievable total in exactly one band, no routing.';
END
$seed$;

COMMIT;
