// The import's lesson-identity rules: normalisation, the existence pairing, and the counts.
//
// WHY THESE EXIST. A re-import of one sheet into a track that already held its lessons created a
// second copy of every row. The handle matched RAW, so a title differing only in case, internal
// spacing or quote style was a different key — it missed the existence check and slipped past
// 134's raw index. These tests pin the three things that had to change together: what gets
// stored, what gets compared, and the arithmetic the response reports.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  canonicalInternalName,
  internalNameKey,
  indexExistingByKey,
  QUOTE_FOLD,
  QUOTE_FOLD_FROM,
  QUOTE_FOLD_TO,
} from "../importNormalise";
import { planImport, importLessonCounts, validateImportPayload, type ImportLesson, type ImportPayload } from "../trackImport";

// --- canonical form: what gets WRITTEN ----------------------------------------------------

test("canonicalInternalName trims, collapses internal whitespace, and KEEPS case", () => {
  assert.equal(canonicalInternalName("  Tummy Time  "), "Tummy Time");
  assert.equal(canonicalInternalName("Tummy    Time"), "Tummy Time");
  assert.equal(canonicalInternalName("Tummy\tTime"), "Tummy Time");
  assert.equal(canonicalInternalName("Tummy\n Time"), "Tummy Time");
  // case is the curator's and survives — only the COMPARISON ignores it
  assert.equal(canonicalInternalName("TUMMY time"), "TUMMY time");
});

test("canonicalInternalName folds every quote variant Excel substitutes", () => {
  assert.equal(canonicalInternalName("Baby’s Grip"), "Baby's Grip");
  assert.equal(canonicalInternalName("‘Tummy’"), "'Tummy'");
  assert.equal(canonicalInternalName("“Tummy”"), '"Tummy"');
  assert.equal(canonicalInternalName("90′ Lift"), "90' Lift");
  assert.equal(canonicalInternalName("`Tummy`"), "'Tummy'");
});

test("NBSP is folded to a space, so a web-pasted title collapses like any other", () => {
  // The invisible one. Not POSIX [[:space:]], so the SQL index folds it by name too — if this
  // ever stopped matching, a pasted title would duplicate and nothing on screen would show why.
  assert.equal(canonicalInternalName("Tummy Time"), "Tummy Time");
  assert.equal(canonicalInternalName("Tummy  Time"), "Tummy Time");
});

test("a blank or whitespace-only title canonicalises to the empty string", () => {
  assert.equal(canonicalInternalName(""), "");
  assert.equal(canonicalInternalName("   "), "");
  assert.equal(canonicalInternalName(" "), "", "NBSP alone is still blank");
});

// --- the comparison key: what the route AND the index use ---------------------------------

test("internalNameKey folds case on top of the canonical form", () => {
  assert.equal(internalNameKey("  TUMMY   Time "), "tummy time");
  assert.equal(internalNameKey("Tummy Time"), "tummy time");
});

test("the four kinds of difference all collapse to ONE key — the bug, pinned", () => {
  const variants = [
    "Tummy Time's",
    "tummy time's",
    "  Tummy   Time's  ",
    "Tummy Time’s",
    "TUMMY TIME’S",
  ];
  const keys = new Set(variants.map(internalNameKey));
  assert.equal(keys.size, 1, `expected one key, got ${[...keys].map((k) => JSON.stringify(k)).join(", ")}`);
  assert.equal([...keys][0], "tummy time's");
});

test("genuinely different titles keep different keys — the folding is not over-eager", () => {
  const keys = new Set(
    ["Tummy Time", "Tummy Times", "TummyTime", "Tummy Time 2"].map(internalNameKey)
  );
  assert.equal(keys.size, 4, "collapsing distinct titles would silently lose lessons");
});

test("QUOTE_FOLD_FROM / _TO are the same length — they are translate()'s two arguments", () => {
  // A mismatch here would make the SQL `translate()` in 141 drop characters instead of mapping
  // them, so it is asserted rather than assumed.
  assert.equal(QUOTE_FOLD_FROM.length, QUOTE_FOLD_TO.length);
  assert.equal(QUOTE_FOLD_FROM.length, QUOTE_FOLD.length);
  assert.equal(QUOTE_FOLD_TO, "'''''\"\"\"\" ");
});

// --- pairing against what the track already holds ------------------------------------------

test("indexExistingByKey pairs a stored title with a differently-typed sheet title", () => {
  const { byKey, collisions } = indexExistingByKey([
    { id: "a", internal_name: "Tummy Time" },
    { id: "b", internal_name: "Baby’s Grip" },
  ]);
  assert.equal(collisions.length, 0);
  assert.equal(byKey.get(internalNameKey("  TUMMY   time ")), "a");
  assert.equal(byKey.get(internalNameKey("Baby's Grip")), "b", "straight apostrophe finds the curly one");
});

test("indexExistingByKey skips NULL and blank handles rather than keying on them", () => {
  const { byKey } = indexExistingByKey([
    { id: "a", internal_name: null },
    { id: "b", internal_name: "   " },
    { id: "c", internal_name: "Real" },
  ]);
  assert.equal(byKey.size, 1);
  assert.equal(byKey.get("real"), "c");
});

test("pre-141 rows that collide are reported, first wins, nothing is silently dropped", () => {
  const { byKey, collisions } = indexExistingByKey([
    { id: "first", internal_name: "Tummy Time" },
    { id: "second", internal_name: "tummy  time" },
  ]);
  assert.equal(byKey.get("tummy time"), "first");
  assert.deepEqual(collisions, [{ key: "tummy time", kept: "first", also: "second" }]);
});

// --- the whole point: a re-import creates nothing ------------------------------------------

const SHEET: ImportLesson[] = [
  { internal_name: "Reflexive Movements", min_age_months: 0, priority: 300 },
  { internal_name: "Head Elevation", min_age_months: 0, priority: 420 },
  { internal_name: "Baby's Grip", min_age_months: 1, priority: 620 },
];

test("re-importing the SAME rows into the same track creates 0 lessons", () => {
  const existing = indexExistingByKey(
    SHEET.map((l, i) => ({ id: `lesson-${i}`, internal_name: l.internal_name }))
  ).byKey;
  const plan = planImport(SHEET, existing);
  assert.equal(plan.create.length, 0);
  assert.equal(plan.exists.length, 3);
});

test("re-importing WHITESPACE AND CASE VARIANTS of the same rows creates 0 lessons", () => {
  // Exactly the shape that duplicated Fine Motor: the stored titles and the sheet titles differ
  // only in ways a human would call identical.
  const stored = indexExistingByKey([
    { id: "l0", internal_name: "Reflexive Movements" },
    { id: "l1", internal_name: "Head Elevation" },
    { id: "l2", internal_name: "Baby’s Grip" },
  ]).byKey;

  const variants: ImportLesson[] = [
    { internal_name: "  reflexive   movements ", min_age_months: 0, priority: 300 },
    { internal_name: "HEAD ELEVATION", min_age_months: 0, priority: 420 },
    { internal_name: "Baby's Grip", min_age_months: 1, priority: 620 },
  ];

  const plan = planImport(variants, stored);
  assert.equal(plan.create.length, 0, "a case/spacing/quote variant must MATCH, not duplicate");
  assert.equal(plan.exists.length, 3);
  assert.deepEqual(plan.exists.map((e) => e.lesson_id), ["l0", "l1", "l2"]);
});

test("the stored internal_name is the CANONICAL form, so the next import compares cleanly", () => {
  const plan = planImport(
    [{ internal_name: "  Baby’s   Grip  ", min_age_months: 0, priority: 300 }],
    new Map()
  );
  assert.equal(plan.create[0]!.internal_name, "Baby's Grip");
  assert.equal(plan.create[0]!.lesson_name, "Baby's Grip", "the placeholder follows it");
});

test("planImport never emits two rows that would collide with each other", () => {
  // validateImportPayload refuses this payload outright, but planImport is exported and must not
  // be able to produce a batch that violates 141 on its own.
  const plan = planImport(
    [
      { internal_name: "Tummy Time", min_age_months: 0, priority: 300 },
      { internal_name: "tummy  time", min_age_months: 0, priority: 320 },
    ],
    new Map()
  );
  assert.equal(plan.create.length, 1);
});

// --- a row with no title is refused -------------------------------------------------------

const payload = (lessons: unknown[]): ImportPayload =>
  ({ track: { id: "t1" }, topic_name: "development", lessons }) as ImportPayload;

test("a row without a title is REFUSED, and the error names the row and the field", () => {
  for (const bad of [undefined, null, "", "   ", " ", 42]) {
    const errs = validateImportPayload(
      payload([{ internal_name: bad, min_age_months: 0, priority: 300 }])
    );
    const hit = errs.find((e) => e.field === "internal_name" && e.row === 1);
    assert.ok(hit, `expected a refusal for internal_name = ${JSON.stringify(bad)}`);
    assert.match(hit!.message, /required/);
  }
});

test("a titled row alongside an untitled one still refuses, naming only the bad row", () => {
  const errs = validateImportPayload(
    payload([
      { internal_name: "Fine", min_age_months: 0, priority: 300 },
      { internal_name: "  ", min_age_months: 0, priority: 320 },
    ])
  );
  const rows = errs.filter((e) => e.field === "internal_name").map((e) => e.row);
  assert.deepEqual(rows, [2]);
});

test("within-sheet duplicates are refused on the NORMALISED key, not raw-lowercase", () => {
  // Before 141 this compared raw.toLowerCase(), so "Tummy  Time" passed beside "Tummy Time" and
  // became a duplicate row. Now it collides here, where it is cheap to refuse.
  const errs = validateImportPayload(
    payload([
      { internal_name: "Tummy Time", min_age_months: 0, priority: 300 },
      { internal_name: "tummy  time", min_age_months: 0, priority: 320 },
      { internal_name: "Baby’s Grip", min_age_months: 0, priority: 340 },
      { internal_name: "Baby's Grip", min_age_months: 0, priority: 360 },
    ])
  );
  const dupRows = errs.filter((e) => /already row/.test(e.message)).map((e) => e.row);
  assert.deepEqual(dupRows, [2, 4]);
});

// --- the counts ---------------------------------------------------------------------------

test("counts: a fresh track, three rows created", () => {
  assert.deepEqual(
    importLessonCounts({ before: { live: 0, archived: 0 }, created: 3, exists: 0 }),
    {
      lessons_before: { live: 0, archived: 0 },
      created: 3,
      exists_matched: 0,
      lessons_after: { live: 3 },
    }
  );
});

test("counts: a re-import of an unchanged sheet moves nothing", () => {
  const c = importLessonCounts({ before: { live: 16, archived: 0 }, created: 0, exists: 16 });
  assert.equal(c.lessons_after.live, 16, "matched rows are skipped, not duplicated or revived");
  assert.equal(c.created, 0);
  assert.equal(c.exists_matched, 16);
});

test("counts: archived rows are reported but never move the live total", () => {
  const c = importLessonCounts({ before: { live: 16, archived: 7 }, created: 2, exists: 14 });
  assert.deepEqual(c.lessons_before, { live: 16, archived: 7 });
  assert.equal(c.lessons_after.live, 18, "16 live + 2 created; the 7 archived stay archived");
});

test("counts: the field is exists_matched, because `exists` is the array the CMS reads", () => {
  const c = importLessonCounts({ before: { live: 1, archived: 0 }, created: 0, exists: 1 });
  assert.ok(!("exists" in c), "a number called `exists` would overwrite the existing array field");
  assert.equal(c.exists_matched, 1);
});

test("counts: a dry run's prediction equals the real run's report for the same plan", () => {
  // The two are computed by ONE function for exactly this reason — a preview that promises a
  // number the run then contradicts is the bug a preview exists to prevent.
  const before = { live: 4, archived: 1 };
  const dry = importLessonCounts({ before, created: 3, exists: 1 });
  const real = importLessonCounts({ before, created: 3, exists: 1 });
  assert.deepEqual(dry, real);
  assert.equal(dry.lessons_after.live, 7);
});
