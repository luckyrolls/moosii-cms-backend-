// GET /users/:user_id/activity — the pure shaping (limit parsing, UTC active days, the
// completion match, order, truncation) and assembleActivity over FAKE deps. api-contract §14a.
//
// Fixtures, not a live table: user_activity_events is EMPTY on moosii, financial and onward, and
// completed_items holds no item_type='questionnaire' row on any of them — so the recurring
// check-in cases below exist ONLY here and are the only coverage of a questionnaire completion
// (Mark, 2026-12-11).
//
// Run: `npm test`.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  ACTIVE_DAYS_SCAN_MAX,
  ACTIVITY_LIMIT_DEFAULT,
  ACTIVITY_LIMIT_MAX,
  activeDays,
  activeDaysSince,
  assembleActivity,
  completionKey,
  indexCompletions,
  itemOf,
  parseActivityLimit,
  resolveCompletion,
  toActivityEvents,
  utcDay,
  type ActivityDeps,
  type ActivityEventRaw,
  type CompletionRaw,
} from "../activity";

const USER = "11111111-1111-4111-8111-111111111111";
const LESSON = "22222222-2222-4222-8222-222222222222";
const QUESTIONNAIRE = "33333333-3333-4333-8333-333333333333";
const NOW = new Date("2026-12-11T12:00:00.000Z");

type EventSpec = Partial<ActivityEventRaw> & { id: string; event_type: string; occurred_at: string };

const appOpen = (o: EventSpec): ActivityEventRaw => ({
  platform: "ios",
  app_version: "1.4.2",
  lesson_id: null,
  questionnaire_id: null,
  lesson: null,
  questionnaire: null,
  ...o,
});

const lessonOpen = (o: EventSpec): ActivityEventRaw =>
  appOpen({ lesson_id: LESSON, lesson: { lesson_name: "Safe Sleep Setup", kind: "lesson" }, ...o });

const qOpen = (o: EventSpec): ActivityEventRaw =>
  appOpen({
    questionnaire_id: QUESTIONNAIRE,
    questionnaire: { questionnaire_name: "Weekly check-in", kind: "checkin" },
    ...o,
  });

const completion = (itemType: string, itemId: string, createdAt: string): CompletionRaw => ({
  item_type: itemType,
  item_id: itemId,
  created_at: createdAt,
});

// Deps that behave like the real queries: count over ALL rows, a newest-first page cut to `limit`,
// the 30-day window, and completions restricted to the items on that page.
function fakeDeps(
  events: ActivityEventRaw[],
  completions: CompletionRaw[],
  opts: { exists?: boolean } = {}
): ActivityDeps & { calls: string[] } {
  const calls: string[] = [];
  return {
    calls,
    async userExists() {
      calls.push("userExists");
      return opts.exists !== false;
    },
    async countEvents() {
      calls.push("countEvents");
      return events.length;
    },
    async listEvents(_u, limit) {
      calls.push(`listEvents:${limit}`);
      return [...events]
        .sort((a, b) => Date.parse(b.occurred_at) - Date.parse(a.occurred_at) || (a.id < b.id ? 1 : -1))
        .slice(0, limit);
    },
    async listWindowTimestamps(_u, sinceIso) {
      calls.push("listWindowTimestamps");
      return events.filter((e) => e.occurred_at >= sinceIso).map((e) => e.occurred_at);
    },
    async listCompletions(_u, items) {
      calls.push(`listCompletions:${items.length}`);
      const ids = new Set(items.map((i) => i.id));
      const types = new Set<string>(items.map((i) => i.type));
      return completions.filter((c) => ids.has(c.item_id ?? "") && types.has(c.item_type ?? ""));
    },
  };
}

// ---------------------------------------------------------------- parseActivityLimit

test("parseActivityLimit: absent is the default, 1..500 pass, nothing is coerced", () => {
  assert.deepEqual(parseActivityLimit(undefined), { ok: true, limit: ACTIVITY_LIMIT_DEFAULT });
  assert.equal(ACTIVITY_LIMIT_DEFAULT, 100);
  assert.equal(ACTIVITY_LIMIT_MAX, 500);
  assert.deepEqual(parseActivityLimit("1"), { ok: true, limit: 1 });
  assert.deepEqual(parseActivityLimit("500"), { ok: true, limit: 500 });
  assert.deepEqual(parseActivityLimit("007"), { ok: true, limit: 7 });

  for (const bad of ["0", "501", "-1", "", " ", "12.0", "1e2", "100abc", "abc", "9999999999999999999999"]) {
    const out = parseActivityLimit(bad);
    assert.equal(out.ok, false, `${JSON.stringify(bad)} must be refused`);
    assert.equal(!out.ok && out.message, "limit must be an integer between 1 and 500");
  }
  // a non-string (an array from ?limit=1&limit=2, say) is refused rather than guessed at
  assert.equal(parseActivityLimit(["1", "2"]).ok, false);
  assert.equal(parseActivityLimit(5).ok, false);
  assert.equal(parseActivityLimit(null).ok, false);
});

// ---------------------------------------------------------------- active days (UTC)

test("activeDays counts DISTINCT UTC calendar days, and the day boundary is UTC midnight", () => {
  assert.equal(utcDay("2026-12-10T23:30:00.000Z"), "2026-12-10");
  // same instant written in another offset: still the UTC day
  assert.equal(utcDay("2026-12-11T00:30:00.000+01:00"), "2026-12-10");

  assert.equal(
    activeDays(["2026-12-10T23:30:00.000Z", "2026-12-11T00:30:00.000Z"], NOW),
    2,
    "half an hour apart, but either side of UTC midnight"
  );
  assert.equal(
    activeDays(["2026-12-11T00:01:00.000Z", "2026-12-11T09:00:00.000Z", "2026-12-11T23:59:00.000Z"], NOW),
    1,
    "three opens in one UTC day is one active day"
  );
  assert.equal(activeDays([], NOW), 0);
});

test("activeDays window: exactly 30 days back is IN, a minute earlier is OUT", () => {
  assert.equal(activeDaysSince(NOW), "2026-11-11T12:00:00.000Z");
  assert.equal(activeDays(["2026-11-11T12:00:00.000Z"], NOW), 1);
  assert.equal(activeDays(["2026-11-11T11:59:00.000Z"], NOW), 0);
  assert.equal(activeDays(["2026-11-11T11:59:00.000Z", "2026-12-01T00:00:00.000Z"], NOW), 1);
  // an unparseable timestamp is ignored, never counted as a day
  assert.equal(activeDays(["not-a-date", "2026-12-01T00:00:00.000Z"], NOW), 1);
  assert.equal(ACTIVE_DAYS_SCAN_MAX, 5000);
});

// ---------------------------------------------------------------- the item and the key

test("itemOf: app_open has no item; lesson_open and questionnaire_open carry name + kind", () => {
  assert.equal(itemOf(appOpen({ id: "a", event_type: "app_open", occurred_at: "2026-12-11T10:00:00.000Z" })), null);
  assert.deepEqual(itemOf(lessonOpen({ id: "l", event_type: "lesson_open", occurred_at: "2026-12-11T10:00:00.000Z" })), {
    type: "lesson",
    id: LESSON,
    name: "Safe Sleep Setup",
    kind: "lesson",
  });
  assert.deepEqual(itemOf(qOpen({ id: "q", event_type: "questionnaire_open", occurred_at: "2026-12-11T10:00:00.000Z" })), {
    type: "questionnaire",
    id: QUESTIONNAIRE,
    name: "Weekly check-in",
    kind: "checkin",
  });
  // the embed missing (impossible under the FK) degrades to a null name, never a throw
  assert.deepEqual(
    itemOf(lessonOpen({ id: "l", event_type: "lesson_open", occurred_at: "2026-12-11T10:00:00.000Z", lesson: null })),
    { type: "lesson", id: LESSON, name: null, kind: null }
  );
  // an id with no matching event type is not an item
  assert.equal(
    itemOf(appOpen({ id: "x", event_type: "lesson_open", occurred_at: "2026-12-11T10:00:00.000Z" })),
    null
  );
});

test("the completion key is (item_type, item_id): the same uuid under another type never matches", () => {
  assert.equal(completionKey("lesson", LESSON), "lesson:" + LESSON);
  const index = indexCompletions([completion("lesson", QUESTIONNAIRE, "2026-12-11T09:00:00.000Z")]);
  // a LESSON completion whose item_id happens to equal the questionnaire's id
  assert.deepEqual(
    resolveCompletion({ type: "questionnaire", id: QUESTIONNAIRE, name: null, kind: null }, "2026-12-11T08:00:00.000Z", index),
    { completed_at: null, completed_before: false }
  );
  assert.deepEqual(
    resolveCompletion({ type: "lesson", id: QUESTIONNAIRE, name: null, kind: null }, "2026-12-11T08:00:00.000Z", index),
    { completed_at: "2026-12-11T09:00:00.000Z", completed_before: false }
  );
});

test("indexCompletions drops rows with no type or no id, and sorts each item ascending", () => {
  const index = indexCompletions([
    completion("lesson", LESSON, "2026-12-11T09:00:00.000Z"),
    completion("lesson", LESSON, "2026-12-01T09:00:00.000Z"),
    { item_type: null, item_id: LESSON, created_at: "2026-12-05T09:00:00.000Z" },
    { item_type: "lesson", item_id: null, created_at: "2026-12-05T09:00:00.000Z" },
    { item_type: "lesson", item_id: LESSON, created_at: "nonsense" },
  ]);
  assert.deepEqual(index.get("lesson:" + LESSON)?.map((c) => c.iso), [
    "2026-12-01T09:00:00.000Z",
    "2026-12-11T09:00:00.000Z",
  ]);
  assert.equal(index.size, 1);
});

test("a completion at the SAME instant as the open counts as at-or-after, never before", () => {
  const at = "2026-12-11T09:00:00.000Z";
  const index = indexCompletions([completion("lesson", LESSON, at)]);
  assert.deepEqual(resolveCompletion({ type: "lesson", id: LESSON, name: null, kind: null }, at, index), {
    completed_at: at,
    completed_before: false,
  });
});

// ---------------------------------------------------------------- assembleActivity

test("no events: 200-shaped, empty list, last_active_at null — NOT a 404", async () => {
  const deps = fakeDeps([], []);
  const out = await assembleActivity(USER, 100, deps, () => NOW);
  assert.deepEqual(out, {
    user_id: USER,
    last_active_at: null,
    active_days_30: 0,
    total_events: 0,
    truncated: false,
    events: [],
  });
  assert.equal(deps.calls.includes("listCompletions:0"), false, "no items on the page -> no completions query");
});

test("unknown user: null, which the route turns into a 404", async () => {
  const deps = fakeDeps([], [], { exists: false });
  assert.equal(await assembleActivity(USER, 100, deps, () => NOW), null);
  assert.deepEqual(deps.calls, ["userExists"], "nothing else is queried for a user who does not exist");
});

test("a malformed user_id is the 404 too, decided before any query", async () => {
  for (const bad of ["not-a-uuid", "", "11111111-1111-4111-8111", `${USER} `]) {
    const deps = fakeDeps([], []);
    assert.equal(await assembleActivity(bad, 100, deps, () => NOW), null, JSON.stringify(bad));
    assert.deepEqual(deps.calls, [], "nothing is queried for an id that cannot name a user");
  }
});

test("app_open only: no item, no completion, and the platform/version pass through", async () => {
  const events = [
    appOpen({ id: "e2", event_type: "app_open", occurred_at: "2026-12-11T09:00:00.000Z" }),
    appOpen({ id: "e1", event_type: "app_open", occurred_at: "2026-12-10T22:00:00.000Z", platform: "android", app_version: "1.4.1" }),
  ];
  const out = await assembleActivity(USER, 100, fakeDeps(events, []), () => NOW);
  assert.ok(out);
  assert.equal(out.last_active_at, "2026-12-11T09:00:00.000Z");
  assert.equal(out.active_days_30, 2);
  assert.equal(out.total_events, 2);
  assert.equal(out.truncated, false);
  assert.deepEqual(out.events[0], {
    id: "e2",
    event_type: "app_open",
    occurred_at: "2026-12-11T09:00:00.000Z",
    platform: "ios",
    app_version: "1.4.2",
    item: null,
    completed_at: null,
    completed_before: false,
  });
  assert.deepEqual(out.events.map((e) => [e.platform, e.app_version]), [["ios", "1.4.2"], ["android", "1.4.1"]]);
  assert.deepEqual(Object.keys(out), ["user_id", "last_active_at", "active_days_30", "total_events", "truncated", "events"]);
});

test("a lesson opened and then completed: completed_at is that completion, completed_before false", async () => {
  const events = [lessonOpen({ id: "open", event_type: "lesson_open", occurred_at: "2026-12-11T08:00:00.000Z" })];
  const out = await assembleActivity(USER, 100, fakeDeps(events, [completion("lesson", LESSON, "2026-12-11T08:20:00.000Z")]), () => NOW);
  assert.ok(out);
  assert.equal(out.events[0].completed_at, "2026-12-11T08:20:00.000Z");
  assert.equal(out.events[0].completed_before, false);
  assert.deepEqual(out.events[0].item, { type: "lesson", id: LESSON, name: "Safe Sleep Setup", kind: "lesson" });
});

test("a lesson completed and then re-opened: completed_before true, completed_at null", async () => {
  const events = [lessonOpen({ id: "reopen", event_type: "lesson_open", occurred_at: "2026-12-11T08:00:00.000Z" })];
  const out = await assembleActivity(USER, 100, fakeDeps(events, [completion("lesson", LESSON, "2026-12-04T10:00:00.000Z")]), () => NOW);
  assert.ok(out);
  assert.equal(out.events[0].completed_at, null, "the completion came BEFORE this open");
  assert.equal(out.events[0].completed_before, true);
});

test("two opens around one completion: the earlier open owns it, the later one reads as a re-read", async () => {
  const events = [
    lessonOpen({ id: "first", event_type: "lesson_open", occurred_at: "2026-12-11T08:00:00.000Z" }),
    lessonOpen({ id: "second", event_type: "lesson_open", occurred_at: "2026-12-11T10:00:00.000Z" }),
  ];
  const out = await assembleActivity(USER, 100, fakeDeps(events, [completion("lesson", LESSON, "2026-12-11T09:00:00.000Z")]), () => NOW);
  assert.ok(out);
  assert.deepEqual(
    out.events.map((e) => [e.id, e.completed_at, e.completed_before]),
    [
      ["second", null, true],
      ["first", "2026-12-11T09:00:00.000Z", false],
    ]
  );
});

// item_type = 'questionnaire' exists on NO project today — these two are its only coverage.
test("a recurring check-in opened, completed, opened again (item_type questionnaire)", async () => {
  const events = [
    qOpen({ id: "q1", event_type: "questionnaire_open", occurred_at: "2026-11-20T08:00:00.000Z" }),
    qOpen({ id: "q2", event_type: "questionnaire_open", occurred_at: "2026-12-11T08:00:00.000Z" }),
  ];
  const completions = [completion("questionnaire", QUESTIONNAIRE, "2026-11-20T08:05:00.000Z")];
  const out = await assembleActivity(USER, 100, fakeDeps(events, completions), () => NOW);
  assert.ok(out);
  assert.deepEqual(
    out.events.map((e) => [e.id, e.completed_at, e.completed_before]),
    [
      ["q2", null, true],
      ["q1", "2026-11-20T08:05:00.000Z", false],
    ]
  );
  assert.deepEqual(out.events[0].item, {
    type: "questionnaire",
    id: QUESTIONNAIRE,
    name: "Weekly check-in",
    kind: "checkin",
  });
  assert.equal(out.active_days_30, 2);
});

test("a recurring check-in completed TWICE: each open takes the completion that followed IT", async () => {
  const events = [
    qOpen({ id: "q1", event_type: "questionnaire_open", occurred_at: "2026-11-20T08:00:00.000Z" }),
    qOpen({ id: "q2", event_type: "questionnaire_open", occurred_at: "2026-12-11T08:00:00.000Z" }),
  ];
  const completions = [
    completion("questionnaire", QUESTIONNAIRE, "2026-12-11T08:04:00.000Z"),
    completion("questionnaire", QUESTIONNAIRE, "2026-11-20T08:05:00.000Z"),
  ];
  const out = await assembleActivity(USER, 100, fakeDeps(events, completions), () => NOW);
  assert.ok(out);
  assert.deepEqual(
    out.events.map((e) => [e.id, e.completed_at, e.completed_before]),
    [
      ["q2", "2026-12-11T08:04:00.000Z", true],
      ["q1", "2026-11-20T08:05:00.000Z", false],
    ]
  );
});

test("limit and truncated: the page is cut, the totals are not", async () => {
  const events = Array.from({ length: 7 }, (_, i) =>
    appOpen({ id: `e${i}`, event_type: "app_open", occurred_at: `2026-12-${String(4 + i).padStart(2, "0")}T08:00:00.000Z` })
  );
  const deps = fakeDeps(events, []);
  const out = await assembleActivity(USER, 3, deps, () => NOW);
  assert.ok(out);
  assert.equal(out.events.length, 3);
  assert.equal(out.total_events, 7, "the count is over ALL the user's rows");
  assert.equal(out.truncated, true);
  assert.equal(out.last_active_at, "2026-12-10T08:00:00.000Z", "still the newest event overall");
  assert.equal(out.active_days_30, 7, "active days are counted over the window, not the page");
  assert.deepEqual(out.events.map((e) => e.id), ["e6", "e5", "e4"]);
  assert.ok(deps.calls.includes("listEvents:3"));

  const whole = await assembleActivity(USER, 7, fakeDeps(events, []), () => NOW);
  assert.equal(whole?.truncated, false, "a page that holds every row is not truncated");
  const bigger = await assembleActivity(USER, 500, fakeDeps(events, []), () => NOW);
  assert.equal(bigger?.truncated, false);
});

test("a mixed timeline is newest first, id descending on a tie", () => {
  const rows = [
    appOpen({ id: "a", event_type: "app_open", occurred_at: "2026-12-11T08:00:00.000Z" }),
    lessonOpen({ id: "c", event_type: "lesson_open", occurred_at: "2026-12-11T08:00:00.000Z" }),
    qOpen({ id: "b", event_type: "questionnaire_open", occurred_at: "2026-12-10T08:00:00.000Z" }),
  ];
  assert.deepEqual(toActivityEvents(rows, []).map((e) => e.id), ["c", "a", "b"]);
});
