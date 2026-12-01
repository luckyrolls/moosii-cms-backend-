import { test } from "node:test";
import assert from "node:assert/strict";
import { validateTitlesAtom, type TitlesGenAtom, type TitlesRequest } from "../lessonTitles";

// The shape the handler builds: L1..Ln in priority order, each carrying its shorthand.
const REQUESTED: TitlesRequest[] = [
  { id: "L1", internal_name: "Reflexive Movements (primitive reflexes)" },
  { id: "L2", internal_name: "Midline Breakthrough" },
  { id: "L3", internal_name: "Foot Exploration" },
];

const DESC = "What you will notice in your baby this month, and a few simple things you can try during everyday play.";

const good = (over: Record<string, { lesson_name?: string; description?: string }> = {}): TitlesGenAtom => ({
  lessons: REQUESTED.map((r) => ({
    id: r.id,
    lesson_name: over[r.id]?.lesson_name ?? `Helping your baby with ${r.internal_name.toLowerCase()}`.slice(0, 80),
    description: over[r.id]?.description ?? DESC,
  })),
});

test("a complete reply validates and maps by id", () => {
  const s = validateTitlesAtom(good(), REQUESTED);
  assert.equal(s.count, 3);
  assert.deepEqual([...s.byId.keys()], ["L1", "L2", "L3"]);
  assert.match(s.byId.get("L3")!.lesson_name, /foot exploration/i);
});

test("the id is trimmed when matched", () => {
  const atom = good();
  atom.lessons[0]!.id = "  L1  ";
  assert.equal(validateTitlesAtom(atom, REQUESTED).count, 3);
});

// --- THE REGRESSION: a name-shaped key -------------------------------------------------

test("a NAME used as the key is refused, and the message says to key by id", () => {
  // The exact 2026-12-01 failure: the model echoed the whole input line, age label included.
  const atom = good();
  atom.lessons[0]!.id = "Reflexive Movements (primitive reflexes) (from 0 months)";
  assert.throws(
    () => validateTitlesAtom(atom, REQUESTED),
    /is not one of the 3 ids asked about \(L1, L2, L3\) — key the reply by id, not by name/
  );
});

test("even the EXACT shorthand is refused as a key — no fuzzy matching", () => {
  // A title silently written onto the wrong lesson is worse than a failed job, so a key that
  // "obviously means L2" is still refused.
  const atom = good();
  atom.lessons[1]!.id = "Midline Breakthrough";
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /is not one of the 3 ids/);
});

test("an unknown id is refused", () => {
  const atom = good();
  atom.lessons[2]!.id = "L9";
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /"L9" is not one of the 3 ids/);
});

test("an extra entry with an unknown id is refused", () => {
  const atom = good();
  atom.lessons.push({ id: "L4", lesson_name: "A plausible looking title here", description: DESC });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /"L4" is not one of the 3 ids/);
});

test("a duplicate id is refused", () => {
  const atom = good();
  atom.lessons.push({ id: "L1", lesson_name: "A different title for the same lesson", description: DESC });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /id "L1" appears twice/);
});

test("a missing id is refused, naming the ids that came back empty", () => {
  const atom = good();
  atom.lessons.pop();
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /came back with no title: L3/);
});

test("a blank or absent id is refused before anything else", () => {
  for (const bad of ["", "   ", undefined, 1 as never]) {
    const atom = good();
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    atom.lessons[1]!.id = bad as any;
    assert.throws(() => validateTitlesAtom(atom, REQUESTED), /id is missing/, JSON.stringify(bad));
  }
});

// --- the round trip ---------------------------------------------------------------------

test("ids round-trip: every requested lesson gets exactly its own title back", () => {
  const atom: TitlesGenAtom = {
    lessons: [
      { id: "L3", lesson_name: "Discovering their own feet", description: DESC },
      { id: "L1", lesson_name: "The reflexes your newborn is born with", description: DESC },
      { id: "L2", lesson_name: "Reaching across the middle", description: DESC },
    ],
  };
  // Deliberately OUT OF ORDER: the mapping is by id, so order must not matter.
  const s = validateTitlesAtom(atom, REQUESTED);
  assert.equal(s.byId.get("L1")!.lesson_name, "The reflexes your newborn is born with");
  assert.equal(s.byId.get("L2")!.lesson_name, "Reaching across the middle");
  assert.equal(s.byId.get("L3")!.lesson_name, "Discovering their own feet");
  // …and the handler's own mapping, reproduced: requested[i] belongs to scope[i].
  assert.deepEqual(
    REQUESTED.map((r) => s.byId.get(r.id)!.lesson_name),
    ["The reflexes your newborn is born with", "Reaching across the middle", "Discovering their own feet"]
  );
});

// --- the rules that survived the re-keying ----------------------------------------------

test("a title that just repeats THAT lesson's shorthand is refused", () => {
  const atom = good({ L2: { lesson_name: "Midline Breakthrough" } });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /just repeats the shorthand "Midline Breakthrough"/);
});

test("the repeat check ignores case", () => {
  const atom = good({ L3: { lesson_name: "foot exploration" } });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /just repeats the shorthand/);
});

test("two lessons with the same title are refused, naming the id it clashes with", () => {
  const same = { lesson_name: "Helping your baby move more freely" };
  const atom = good({ L1: same, L3: same });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /is also the title for L1 — titles must be distinct/);
});

test("titles and descriptions outside sane lengths are refused, naming the id", () => {
  assert.throws(() => validateTitlesAtom(good({ L1: { lesson_name: "Tiny" } }), REQUESTED),
    /\(L1\): lesson_name must be 8-90 characters/);
  assert.throws(() => validateTitlesAtom(good({ L1: { lesson_name: "A".repeat(91) } }), REQUESTED),
    /lesson_name must be 8-90 characters/);
  assert.throws(() => validateTitlesAtom(good({ L2: { description: "Too short." } }), REQUESTED),
    /\(L2\): description must be 40-400 characters/);
  assert.throws(() => validateTitlesAtom(good({ L2: { description: "x".repeat(401) } }), REQUESTED),
    /description must be 40-400 characters/);
});

test("a malformed atom is refused rather than throwing a type error", () => {
  for (const bad of [null, undefined, {}, { lessons: "nope" }, { lessons: {} }]) {
    assert.throws(() => validateTitlesAtom(bad as never, REQUESTED), /atom\.lessons must be an array/);
  }
});
