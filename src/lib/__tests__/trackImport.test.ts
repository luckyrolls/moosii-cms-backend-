import { test } from "node:test";
import assert from "node:assert/strict";
import {
  monthsFromWeeks,
  nameClash,
  isImportGroup,
  IMPORT_GROUPS,
  validateImportPayload,
  planImport,
  IMPORT_MAX_CHILD_AGE,
  type ImportLesson,
  type ImportPayload,
} from "../trackImport";
import { normalizeTopicName, topicIndex, resolveTopicId, topicMissMessage } from "../lessonStubs";
import { indexExistingByKey } from "../importNormalise";

// --- weeks -> months ---------------------------------------------------------------------

test("monthsFromWeeks is floor(weeks / 4.345)", () => {
  assert.equal(monthsFromWeeks(0), 0);
  assert.equal(monthsFromWeeks(4), 0);
  assert.equal(monthsFromWeeks(8), 1);
  assert.equal(monthsFromWeeks(13), 2);
  assert.equal(monthsFromWeeks(52), 11);
  assert.equal(monthsFromWeeks(53), 12);
});

test("sheet 1's onsets collapse to two months — the accepted precision loss, pinned", () => {
  // 0w/2w/4w all land in month 0 and only 8w reaches month 1. If this ever changes silently,
  // sixteen lessons change their age gate, so it is asserted rather than described.
  assert.deepEqual([0, 2, 4, 8].map(monthsFromWeeks), [0, 0, 0, 1]);
});

// --- payload validation ------------------------------------------------------------------

const ROW: ImportLesson = { internal_name: "Tummy Time Basics", min_age_months: 0, priority: 300 };
const OK: ImportPayload = { track: { name: "Gross Motor" }, topic_name: "development", lessons: [ROW] };

function fields(errs: ReturnType<typeof validateImportPayload>): string[] {
  return errs.map((e) => e.field);
}

test("a well-formed payload has no problems", () => {
  assert.deepEqual(validateImportPayload(OK), []);
  assert.deepEqual(validateImportPayload({ ...OK, track: { id: "t-1" } }), []);
});

test("the track must be exactly one of { id } or { name }", () => {
  assert.deepEqual(fields(validateImportPayload({ ...OK, track: {} as never })), ["track"]);
  assert.match(
    validateImportPayload({ ...OK, track: { id: "t", name: "n" } as never })[0]!.message,
    /not both/
  );
});

test("topic_name and a non-empty lessons array are required", () => {
  assert.ok(fields(validateImportPayload({ ...OK, topic_name: "  " })).includes("topic_name"));
  assert.ok(fields(validateImportPayload({ ...OK, lessons: [] })).includes("lessons"));
});

test("EVERY problem is reported at once, not the first one", () => {
  const errs = validateImportPayload({
    track: {} as never,
    topic_name: "",
    lessons: [
      { internal_name: "", min_age_months: -1, priority: 0 },
      { internal_name: "A", min_age_months: 1.5, priority: -20 },
    ],
  });
  // track + topic_name, then row 1's three and row 2's two (its internal_name is fine)
  assert.equal(errs.length, 7, JSON.stringify(errs, null, 1));
  assert.deepEqual(
    errs.filter((e) => e.row === 1).map((e) => e.field).sort(),
    ["internal_name", "min_age_months", "priority"]
  );
  assert.deepEqual(
    errs.filter((e) => e.row === 2).map((e) => e.field).sort(),
    ["min_age_months", "priority"]
  );
  assert.deepEqual(errs.filter((e) => e.row === null).map((e) => e.field).sort(), ["topic_name", "track"]);
});

test("a duplicate internal_name within the sheet is refused, naming the earlier row", () => {
  const errs = validateImportPayload({
    ...OK,
    lessons: [ROW, { ...ROW, priority: 320 }],
  });
  assert.equal(errs.length, 1);
  assert.equal(errs[0]!.row, 2);
  assert.match(errs[0]!.message, /already row 1 of this sheet/);
});

test("the duplicate check ignores case and surrounding space — the DB would collapse them", () => {
  const errs = validateImportPayload({
    ...OK,
    lessons: [ROW, { ...ROW, internal_name: "  tummy time basics  " }],
  });
  assert.equal(errs.length, 1);
  assert.match(errs[0]!.message, /must be unique within it/);
});

test("ages and priorities must be integers in range", () => {
  for (const bad of [-1, 1.5, Number.NaN, "0" as never, null as never]) {
    assert.ok(
      fields(validateImportPayload({ ...OK, lessons: [{ ...ROW, min_age_months: bad as number }] })).includes("min_age_months"),
      `min_age_months ${String(bad)}`
    );
  }
  for (const bad of [0, -20, 1.5, "300" as never]) {
    assert.ok(
      fields(validateImportPayload({ ...OK, lessons: [{ ...ROW, priority: bad as number }] })).includes("priority"),
      `priority ${String(bad)}`
    );
  }
  // month 0 is legitimate and must NOT be refused — most of sheet 1 lands there.
  assert.deepEqual(validateImportPayload({ ...OK, lessons: [{ ...ROW, min_age_months: 0 }] }), []);
});

// --- the plan ----------------------------------------------------------------------------

const SHEET: ImportLesson[] = [
  { internal_name: "Reflexive Movements", min_age_months: 0, priority: 300, curator_note: "wk0 — row 1" },
  { internal_name: "Head Elevation", min_age_months: 0, priority: 420 },
  { internal_name: "Foot Exploration", min_age_months: 1, priority: 620 },
];

test("planImport turns each row into a stub, with the placeholder name and no description", () => {
  const plan = planImport(SHEET, new Map());
  assert.equal(plan.create.length, 3);
  assert.equal(plan.exists.length, 0);
  const first = plan.create[0]!;
  assert.equal(first.internal_name, "Reflexive Movements");
  assert.equal(first.lesson_name, "Reflexive Movements", "lesson_name is a PLACEHOLDER = internal_name");
  assert.equal(first.description, null, "the titles job writes the description");
  assert.equal(first.min_child_age, 0);
  assert.equal(first.max_child_age, IMPORT_MAX_CHILD_AGE);
  assert.equal(first.max_child_age, 999);
  assert.equal(first.priority, 300);
  assert.equal(first.curator_note, "wk0 — row 1");
});

test("a missing or blank curator_note becomes null, not an empty string", () => {
  const plan = planImport([{ ...SHEET[1]!, curator_note: "   " }], new Map());
  assert.equal(plan.create[0]!.curator_note, null);
});

// `existing` is keyed by internalNameKey, NOT by the raw title (141). Built here the same way
// the route builds it, so the tests exercise the real pairing rather than a hand-made map that
// happens to agree.
const existingFrom = (rows: Array<[string, string]>): Map<string, string> =>
  indexExistingByKey(rows.map(([internal_name, id]) => ({ id, internal_name }))).byKey;

test("a row whose internal_name is already live is reported as existing and NOT recreated", () => {
  const existing = existingFrom([["Head Elevation", "lesson-abc"]]);
  const plan = planImport(SHEET, existing);
  assert.deepEqual(plan.create.map((r) => r.internal_name), ["Reflexive Movements", "Foot Exploration"]);
  assert.deepEqual(plan.exists, [{ internal_name: "Head Elevation", lesson_id: "lesson-abc" }]);
});

test("re-importing an unchanged sheet creates nothing — the idempotence that matters", () => {
  const existing = existingFrom(SHEET.map((l, i) => [l.internal_name, `lesson-${i}`]));
  const plan = planImport(SHEET, existing);
  assert.equal(plan.create.length, 0);
  assert.equal(plan.exists.length, 3);
});

test("internal_name is trimmed on the way into the plan", () => {
  const plan = planImport([{ internal_name: "  Spaced Out  ", min_age_months: 0, priority: 300 }], new Map());
  assert.equal(plan.create[0]!.internal_name, "Spaced Out");
  assert.equal(plan.create[0]!.lesson_name, "Spaced Out");
});

// --- the shared topic resolver ------------------------------------------------------------

const TOPICS = [
  { id: "t-dev", name: "development" },
  { id: "t-safety", name: "safety" },
  { id: "t-null", name: null },
];

test("the topic resolver matches on name, trimmed and case-insensitive", () => {
  const idx = topicIndex(TOPICS);
  assert.equal(resolveTopicId("development", idx), "t-dev");
  assert.equal(resolveTopicId("  Development  ", idx), "t-dev");
  assert.equal(resolveTopicId("SAFETY", idx), "t-safety");
});

test("a topic outside the vocabulary resolves to null, never to a default", () => {
  const idx = topicIndex(TOPICS);
  for (const bad of ["gross motor", "", "   ", null, undefined]) {
    assert.equal(resolveTopicId(bad, idx), null, String(bad));
  }
});

test("normalizeTopicName is the one normalisation both former copies used", () => {
  assert.equal(normalizeTopicName("  Mixed Case  "), "mixed case");
  assert.equal(normalizeTopicName(null), "");
  assert.equal(normalizeTopicName(undefined), "");
});

test("the miss message names the offenders, the allowed set, and that nothing was written", () => {
  const msg = topicMissMessage(['"X" → topic "gross motor"'], TOPICS);
  assert.match(msg, /1 item\(s\)/);
  assert.match(msg, /gross motor/);
  assert.match(msg, /Allowed: development, safety/);
  assert.match(msg, /Nothing inserted\./);
});

// --- the name clash, and the mode-hidden track that used to slip through -----------------

const MANUALLY_ARCHIVED = {
  id: "t-shelved",
  track_name: "Gross Motor | Typical Dev",
  archived_at: "2026-06-01T00:00:00Z",
  mode_archived: false,
};
const HIDDEN_BY_MODE = {
  id: "t-hidden",
  track_name: "Gross Motor | Typical Dev",
  archived_at: "2026-11-01T00:00:00Z",
  mode_archived: true,
};
const LIVE = {
  id: "t-live",
  track_name: "Gross Motor | Typical Dev",
  archived_at: null,
  mode_archived: false,
};

test("a free name clashes with nothing", () => {
  assert.equal(nameClash([]), null);
});

test("a LIVE same-name track blocks the name", () => {
  assert.deepEqual(nameClash([LIVE]), { id: "t-live", track_name: LIVE.track_name, reason: "live" });
});

test("a MODE-HIDDEN same-name track blocks the name — the bug this fixes", () => {
  // It carries an archived_at (the mode switch set it) but it is still a real track that
  // returns the moment someone switches group. The first version filtered on
  // `archived_at IS NULL`, so this was invisible and an import in Live or Michelle mode
  // created a second, hidden copy with the sheet's lessons split across the two.
  assert.deepEqual(nameClash([HIDDEN_BY_MODE]), {
    id: "t-hidden",
    track_name: HIDDEN_BY_MODE.track_name,
    reason: "hidden_by_mode",
  });
});

test("a MANUALLY archived same-name track does NOT block the name", () => {
  // A human shelved it, so reusing the name is a deliberate act — the same distinction
  // trackExcludedFromBatch draws between the two kinds of archived.
  assert.equal(nameClash([MANUALLY_ARCHIVED]), null);
});

test("mode_archived wins over a manually archived sibling, whatever the order", () => {
  assert.equal(nameClash([MANUALLY_ARCHIVED, HIDDEN_BY_MODE])!.reason, "hidden_by_mode");
  assert.equal(nameClash([HIDDEN_BY_MODE, MANUALLY_ARCHIVED])!.reason, "hidden_by_mode");
});

test("a null mode_archived is treated as not-mode-archived", () => {
  // The column is NOT NULL in the DB; if a read ever yields null, fall back to the
  // archived_at reading rather than guessing it is hidden.
  assert.equal(nameClash([{ ...MANUALLY_ARCHIVED, mode_archived: null }]), null);
  assert.equal(nameClash([{ ...LIVE, mode_archived: null }])!.reason, "live");
});

// --- the target group -------------------------------------------------------------------

test("the importable groups are live / mem / mdm — never legacy", () => {
  assert.deepEqual([...IMPORT_GROUPS], ["live", "mem", "mdm"]);
  assert.equal(isImportGroup("live"), true);
  assert.equal(isImportGroup("mem"), true);
  assert.equal(isImportGroup("mdm"), true);
  assert.equal(isImportGroup("legacy"), false);
  for (const bad of ["", "LIVE", "Live", null, undefined, 1, {}]) {
    assert.equal(isImportGroup(bad), false, JSON.stringify(bad));
  }
});

test("an omitted test_group is fine — the route falls back to the current mode", () => {
  assert.deepEqual(validateImportPayload(OK), []);
  assert.equal("test_group" in OK, false);
});

test("an explicit importable group passes", () => {
  for (const g of IMPORT_GROUPS) {
    assert.deepEqual(validateImportPayload({ ...OK, test_group: g }), [], g);
  }
});

test("test_group 'legacy' is refused, and the message says why it is unrecoverable", () => {
  const errs = validateImportPayload({ ...OK, test_group: "legacy" });
  assert.equal(errs.length, 1);
  assert.equal(errs[0]!.field, "test_group");
  assert.match(errs[0]!.message, /never bring a legacy track back/);
});

test("an unknown test_group is refused, and the message offers the fallback", () => {
  const errs = validateImportPayload({ ...OK, test_group: "staging" });
  assert.equal(errs.length, 1);
  assert.match(errs[0]!.message, /must be one of live \| mem \| mdm/);
  assert.match(errs[0]!.message, /omit it to use the current catalog mode/);
});

// --- generate_titles --------------------------------------------------------------------

test("generate_titles is optional and must be a boolean when present", () => {
  assert.deepEqual(validateImportPayload({ ...OK, generate_titles: true }), []);
  assert.deepEqual(validateImportPayload({ ...OK, generate_titles: false }), []);
  const errs = validateImportPayload({ ...OK, generate_titles: "yes" as never });
  assert.equal(errs.length, 1);
  assert.equal(errs[0]!.field, "generate_titles");
  assert.match(errs[0]!.message, /must be a boolean/);
});

test("a bad group and a bad generate_titles are both reported, with the row problems", () => {
  const errs = validateImportPayload({
    ...OK,
    test_group: "legacy",
    generate_titles: 1 as never,
    lessons: [{ internal_name: "A", min_age_months: -1, priority: 300 }],
  });
  assert.deepEqual(
    errs.map((e) => e.field).sort(),
    ["generate_titles", "min_age_months", "test_group"]
  );
});
