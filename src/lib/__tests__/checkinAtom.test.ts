import { test } from "node:test";
import assert from "node:assert/strict";
import {
  validateCheckinAtom,
  buildCheckinAtomPayload,
  CHECKIN_DEFAULT_POINTS,
  CHECKIN_QUESTION_TYPE,
  looksNeutral,
  ACTION_TARGET_COLUMN,
  CHECKIN_ACTION_TYPES,
  CHECKIN_STANCES,
  type CheckinAllow,
  type CheckinGenAtom,
  type CheckinGenAnswer,
} from "../checkinAtom";
import { crossGroupTargets } from "../catalogModes";

const TRACK_A = "11111111-1111-4111-8111-111111111111";
const TRACK_B = "22222222-2222-4222-8222-222222222222";
const TAG_A = "33333333-3333-4333-8333-333333333333";
const MS = "44444444-4444-4444-8444-444444444444";
const OTHER = "99999999-9999-4999-8999-999999999999";

const ALLOW: CheckinAllow = { track_ids: [TRACK_A, TRACK_B], tag_ids: [TAG_A], milestone_id: MS };
const ALLOW_NO_MS: CheckinAllow = { track_ids: [TRACK_A], tag_ids: [], milestone_id: null };

function answer(
  answer_text: string,
  stance: CheckinGenAnswer["stance"],
  actions: CheckinGenAnswer["actions"] = []
): CheckinGenAnswer {
  return { answer_text, stance, actions };
}

/** The canonical shape: "has your baby started crawling?" — yes records the milestone and
 *  adds a track, no adds a different track, not sure does nothing. */
function atom(answers: CheckinGenAnswer[]): CheckinGenAtom {
  return {
    questionnaire_name: "Crawling check-in",
    intro_text: "A quick check on how your baby is moving.",
    questions: [{ question_text: "Has your baby started crawling?", answers }],
  };
}

const GOOD = atom([
  answer("Yes, crawling confidently", "affirmative", [
    { action_type: "record_milestone", target_id: MS },
    { action_type: "add_track", target_id: TRACK_A },
  ]),
  answer("Not yet", "negative", [{ action_type: "add_track", target_id: TRACK_B }]),
  answer("Not sure", "neutral"),
]);

// --- the happy path, and the counts the handler reports --------------------------------

test("a well-formed check-in validates and reports per-type action counts", () => {
  const s = validateCheckinAtom(GOOD, ALLOW);
  assert.equal(s.questions, 1);
  assert.equal(s.answers, 3);
  assert.equal(s.actions, 3);
  assert.deepEqual(s.actions_by_type, { add_track: 2, add_tag: 0, record_milestone: 1 });
  assert.equal(s.milestone_recorded, MS);
});

test("a tag action validates when the tag was supplied", () => {
  const s = validateCheckinAtom(
    atom([
      answer("Yes", "affirmative", [{ action_type: "add_tag", target_id: TAG_A }]),
      answer("No", "negative"),
    ]),
    { ...ALLOW, milestone_id: null }
  );
  assert.equal(s.actions_by_type.add_tag, 1);
  assert.equal(s.milestone_recorded, null);
});

// --- shape ------------------------------------------------------------------------------

test("shape failures are each refused", () => {
  assert.throws(() => validateCheckinAtom({ ...GOOD, questionnaire_name: " " }, ALLOW), /questionnaire_name/);
  assert.throws(() => validateCheckinAtom({ ...GOOD, intro_text: "" }, ALLOW), /intro_text/);
  assert.throws(() => validateCheckinAtom({ ...GOOD, questions: [] }, ALLOW), /no questions/);
  assert.throws(
    () => validateCheckinAtom(atom([answer("Only one", "affirmative", [{ action_type: "add_track", target_id: TRACK_A }])]), ALLOW),
    />= 2 answers/
  );
});

// --- the allow-lists: nothing invented --------------------------------------------------

test("an action target outside the supplied lists is refused, naming the id", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([answer("Yes", "affirmative", [{ action_type: "add_track", target_id: OTHER }]), answer("No", "negative")]),
        ALLOW
      ),
    new RegExp(`add_track points at ${OTHER}`)
  );
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([answer("Yes", "affirmative", [{ action_type: "add_tag", target_id: OTHER }]), answer("No", "negative")]),
        ALLOW
      ),
    /add_tag points at/
  );
});

test("an action with no target_id is refused", () => {
  for (const bad of [undefined, "", "   "]) {
    assert.throws(
      () =>
        validateCheckinAtom(
          // eslint-disable-next-line @typescript-eslint/no-explicit-any
          atom([answer("Yes", "affirmative", [{ action_type: "add_track", target_id: bad as any }]), answer("No", "negative")]),
          ALLOW_NO_MS
        ),
      /has no target_id/
    );
  }
});

test("the target column each action_type writes is fixed, and covers the whole vocabulary", () => {
  // The handler fans `target_id` out through this map; the DB CHECK (qaa_payload_matches_type)
  // accepts exactly these pairings, so a drift here would be a 23514 at write time.
  assert.deepEqual(ACTION_TARGET_COLUMN, {
    add_track: "track_id",
    add_tag: "tag_id",
    record_milestone: "milestone_id",
  });
  for (const ty of CHECKIN_ACTION_TYPES) {
    assert.ok(ACTION_TARGET_COLUMN[ty], ty + " has no target column");
  }
});

test("an unknown action_type is refused", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        atom([answer("Yes", "affirmative", [{ action_type: "remove_track" as any, target_id: TRACK_A }]), answer("No", "negative")]),
        ALLOW
      ),
    /action_type must be one of/
  );
});

// --- neutral answers --------------------------------------------------------------------

test("a neutral answer carrying an action is refused", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([
          answer("Yes", "affirmative", [{ action_type: "add_track", target_id: TRACK_A }]),
          answer("Not sure", "neutral", [{ action_type: "add_track", target_id: TRACK_B }]),
        ]),
        ALLOW_NO_MS
      ),
    /must carry NO action/
  );
});

test("an opt-out mislabelled as affirmative is caught even before the action rules", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([
          answer("Not sure", "affirmative", [{ action_type: "record_milestone", target_id: MS }]),
          answer("No", "negative"),
        ]),
        ALLOW
      ),
    /is an opt-out and must be labelled stance "neutral"/
  );
});

test("looksNeutral matches opt-outs without swallowing real answers", () => {
  for (const s of ["Not sure", "not sure yet", "None of these", "I'd prefer not to say", "Unsure"]) {
    assert.equal(looksNeutral(s), true, s);
  }
  for (const s of [
    "Yes, crawling confidently",
    "Not yet",
    "I'm not sure we're ready to stop swaddling",
    "No, and I'm not worried",
  ]) {
    assert.equal(looksNeutral(s), false, s);
  }
});

test("an unlabelled or bogus stance is refused", () => {
  assert.throws(
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    () => validateCheckinAtom(atom([{ answer_text: "Yes", actions: [] } as any, answer("No", "negative")]), ALLOW_NO_MS),
    /stance must be one of/
  );
});

// --- record_milestone: the permanent one ------------------------------------------------

test("record_milestone on a non-affirmative answer is refused", () => {
  for (const stance of ["negative", "neutral"] as const) {
    assert.throws(
      () =>
        validateCheckinAtom(
          atom([
            answer("Yes", "affirmative", [{ action_type: "add_track", target_id: TRACK_A }]),
            answer("Not yet", stance, [{ action_type: "record_milestone", target_id: MS }]),
          ]),
          ALLOW
        ),
      stance === "neutral" ? /must carry NO action/ : /only sit on an AFFIRMATIVE/
    );
  }
});

test("record_milestone with no milestone supplied is refused", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([answer("Yes", "affirmative", [{ action_type: "record_milestone", target_id: MS }]), answer("No", "negative")]),
        ALLOW_NO_MS
      ),
    /no milestone_id was supplied/
  );
});

test("record_milestone pointing at a different milestone is refused", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([answer("Yes", "affirmative", [{ action_type: "record_milestone", target_id: OTHER }]), answer("No", "negative")]),
        ALLOW
      ),
    /but the supplied milestone is/
  );
});

test("two record_milestone actions on ONE answer are refused (051's shape)", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([
          answer("Yes", "affirmative", [
            { action_type: "record_milestone", target_id: MS },
            { action_type: "record_milestone", target_id: MS },
          ]),
          answer("No", "negative"),
        ]),
        ALLOW
      ),
    /at most ONE record_milestone per answer/
  );
});

test("the same milestone recorded on two DIFFERENT answers is allowed", () => {
  // Legitimate: "yes, crawling" and "yes, and also pulling up" both mean reached.
  const s = validateCheckinAtom(
    atom([
      answer("Yes, crawling", "affirmative", [{ action_type: "record_milestone", target_id: MS }]),
      answer("Yes, and cruising furniture", "affirmative", [{ action_type: "record_milestone", target_id: MS }]),
      answer("Not yet", "negative"),
    ]),
    ALLOW
  );
  assert.equal(s.actions_by_type.record_milestone, 2);
  assert.equal(s.milestone_recorded, MS);
});

// --- the two rules that stop a useless check-in -----------------------------------------

test("an atom where no answer carries an action is refused", () => {
  assert.throws(
    () => validateCheckinAtom(atom([answer("Yes", "affirmative"), answer("No", "negative")]), ALLOW_NO_MS),
    /would ask a question and change nothing/
  );
});

test("a supplied milestone that no answer records is refused — it could never retire", () => {
  assert.throws(
    () =>
      validateCheckinAtom(
        atom([answer("Yes", "affirmative", [{ action_type: "add_track", target_id: TRACK_A }]), answer("No", "negative")]),
        ALLOW
      ),
    /could never retire, so it would ask forever/
  );
});

// --- the vocabularies are the DB's ------------------------------------------------------

test("the action and stance vocabularies match the schema and the prompt contract", () => {
  assert.deepEqual([...CHECKIN_ACTION_TYPES], ["add_track", "add_tag", "record_milestone"]);
  assert.deepEqual([...CHECKIN_STANCES], ["affirmative", "negative", "neutral"]);
});

// --- the multi-target same-group rule ---------------------------------------------------

test("crossGroupTargets names every offender, and its tag route", () => {
  const host = { id: "h", track_name: "New Parents", test_group: "live" };
  const bad = crossGroupTargets(host, [
    { id: TRACK_A, track_name: "Adoption", test_group: "live" },
    { id: TRACK_B, track_name: "Baby Is Crawling", test_group: "mem" },
    { id: OTHER, track_name: "Old Thing", test_group: "legacy", via_tag: TAG_A },
  ]);
  assert.equal(bad.length, 2);
  assert.deepEqual(
    bad.map((b) => [b.target_name, b.target_group, b.via_tag]),
    [
      ["Baby Is Crawling", "mem", null],
      ["Old Thing", "legacy", TAG_A],
    ]
  );
});

test("crossGroupTargets is clean when every target shares the host's group, and empty for no targets", () => {
  const host = { id: "h", test_group: "mem" };
  assert.deepEqual(crossGroupTargets(host, [{ id: TRACK_A, test_group: "mem" }]), []);
  assert.deepEqual(crossGroupTargets(host, []), []);
});

test("crossGroupTargets never treats an unknown group as a match", () => {
  const host = { id: "h", test_group: null };
  assert.equal(crossGroupTargets(host, [{ id: TRACK_A, test_group: "live" }]).length, 1);
  assert.equal(crossGroupTargets({ id: "h", test_group: "live" }, [{ id: TRACK_A, test_group: null }]).length, 1);
});

// --- the write payload -----------------------------------------------------------------

const CTX = {
  host_track_id: "host-1",
  priority: 120,
  age_months: 9,
  points: CHECKIN_DEFAULT_POINTS,
  topic_id: null,
  onboarding_image: "https://example.test/q.jpg",
};

test("the payload is a DRAFT check-in with no routing rule and explicit points", () => {
  const p = buildCheckinAtomPayload(GOOD, validateCheckinAtom(GOOD, ALLOW), CTX) as any;
  assert.equal(p.questionnaire.kind, "checkin");
  assert.equal(p.questionnaire.is_published, false);
  assert.equal(p.questionnaire.track_id, "host-1");
  assert.equal(p.questionnaire.age, 9);
  assert.equal(p.questionnaire.points, 7, "written explicitly, never inherited from the column");
  assert.equal(p.questionnaire.priority, 120);
  assert.ok(!("response" in p), "a check-in must carry NO routing rule");
});

test("the questionnaire is mapped to exactly the milestone its answers record", () => {
  // The FINDINGS trap: suppression reads questionnaire.milestone_id, never the action's.
  const mapped = buildCheckinAtomPayload(GOOD, validateCheckinAtom(GOOD, ALLOW), CTX) as any;
  assert.equal(mapped.questionnaire.milestone_id, MS);

  const noMs = atom([
    answer("Yes", "affirmative", [{ action_type: "add_track", target_id: TRACK_A }]),
    answer("No", "negative"),
  ]);
  const unmapped = buildCheckinAtomPayload(noMs, validateCheckinAtom(noMs, ALLOW_NO_MS), CTX) as any;
  assert.equal(unmapped.questionnaire.milestone_id, null);
});

test("every answer scores an explicit 0, and no repeat_after_days is written anywhere", () => {
  const p = buildCheckinAtomPayload(GOOD, validateCheckinAtom(GOOD, ALLOW), CTX) as any;
  const answers = p.questions.flatMap((q: any) => q.answers);
  assert.equal(answers.length, 3);
  for (const a of answers) {
    assert.equal(a.score, 0);
    assert.ok(!("repeat_after_days" in a), "no recurrence in v1");
  }
  assert.ok(!JSON.stringify(p).includes("repeat_after_days"));
});

test("questions are single-choice draft rows carrying the check-in type convention", () => {
  const p = buildCheckinAtomPayload(GOOD, validateCheckinAtom(GOOD, ALLOW), CTX) as any;
  for (const q of p.questions) {
    assert.equal(q.type, CHECKIN_QUESTION_TYPE);
    assert.equal(q.answer_status, "pending");
  }
});

test("each action sets exactly ONE target column — the one its type requires", () => {
  const p = buildCheckinAtomPayload(GOOD, validateCheckinAtom(GOOD, ALLOW), CTX) as any;
  const actions = p.questions.flatMap((q: any) => q.answers.flatMap((a: any) => a.actions));
  assert.equal(actions.length, 3);
  for (const a of actions) {
    const set = ["track_id", "tag_id", "milestone_id"].filter((c) => a[c] !== null);
    assert.deepEqual(set.length, 1, JSON.stringify(a));
    assert.equal(set[0], ACTION_TARGET_COLUMN[a.action_type as keyof typeof ACTION_TARGET_COLUMN]);
  }
  const ms = actions.find((a: any) => a.action_type === "record_milestone");
  assert.equal(ms.milestone_id, MS);
  assert.equal(ms.track_id, null);
  assert.equal(ms.tag_id, null);
});

test("a neutral answer reaches the payload with an empty action list, not a missing one", () => {
  const p = buildCheckinAtomPayload(GOOD, validateCheckinAtom(GOOD, ALLOW), CTX) as any;
  const neutral = p.questions[0].answers.find((a: any) => a.answer_text === "Not sure");
  assert.deepEqual(neutral.actions, []);
});
