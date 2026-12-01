import { test } from "node:test";
import assert from "node:assert/strict";
import { validateTitlesAtom, type TitlesGenAtom } from "../lessonTitles";

const REQUESTED = ["Tummy Time Basics", "Midline Breakthrough", "Foot Exploration"];

const good = (over: Partial<Record<string, { lesson_name: string; description: string }>> = {}): TitlesGenAtom => ({
  lessons: REQUESTED.map((internal_name) => ({
    internal_name,
    lesson_name: over[internal_name]?.lesson_name ?? `Helping your baby with ${internal_name.toLowerCase()}`,
    description:
      over[internal_name]?.description ??
      "What you will notice in your baby this month, and a few simple things you can try during everyday play.",
  })),
});

test("a complete reply validates and maps every lesson by its shorthand", () => {
  const s = validateTitlesAtom(good(), REQUESTED);
  assert.equal(s.count, 3);
  assert.deepEqual([...s.byInternalName.keys()].sort(), [...REQUESTED].sort());
  assert.match(s.byInternalName.get("Foot Exploration")!.lesson_name, /foot exploration/i);
});

test("the shorthand is trimmed when matched", () => {
  const atom = good();
  atom.lessons[0]!.internal_name = "  Tummy Time Basics  ";
  assert.equal(validateTitlesAtom(atom, REQUESTED).count, 3);
});

test("a missing lesson is refused, naming it — all of them must be titled in one pass", () => {
  const atom = good();
  atom.lessons.pop();
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /Foot Exploration.*no title|no title.*Foot Exploration/s);
});

test("an invented lesson is refused", () => {
  const atom = good();
  atom.lessons.push({
    internal_name: "Something Michelle never wrote",
    lesson_name: "A plausible looking title",
    description: "A description long enough to pass the length check without any trouble at all.",
  });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /was not one of the 3 lessons asked about/);
});

test("the same lesson twice is refused", () => {
  const atom = good();
  atom.lessons.push({ ...atom.lessons[0]!, lesson_name: "A different title for the same lesson" });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /appears twice/);
});

test("a title that just repeats the shorthand is refused — the step would have done nothing", () => {
  const atom = good({ "Midline Breakthrough": { lesson_name: "Midline Breakthrough", description: "A perfectly adequate description of what this lesson covers for you." } });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /just repeats the Short Title/);
});

test("the repeat check ignores case", () => {
  const atom = good({ "Foot Exploration": { lesson_name: "foot exploration", description: "A perfectly adequate description of what this lesson covers for you." } });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /just repeats the Short Title/);
});

test("two lessons with the same title are refused — that is the point of one call per track", () => {
  const same = { lesson_name: "Helping your baby move more freely", description: "A perfectly adequate description of what this lesson covers for you." };
  const atom = good({ "Tummy Time Basics": same, "Foot Exploration": same });
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /titles must be distinct/);
});

test("titles and descriptions outside sane lengths are refused", () => {
  assert.throws(
    () => validateTitlesAtom(good({ "Tummy Time Basics": { lesson_name: "Tiny", description: "A perfectly adequate description of what this lesson covers for you." } }), REQUESTED),
    /lesson_name must be 8-90 characters/
  );
  assert.throws(
    () => validateTitlesAtom(good({ "Tummy Time Basics": { lesson_name: "A".repeat(91), description: "A perfectly adequate description of what this lesson covers for you." } }), REQUESTED),
    /lesson_name must be 8-90 characters/
  );
  assert.throws(
    () => validateTitlesAtom(good({ "Tummy Time Basics": { lesson_name: "A reasonable title here", description: "Too short." } }), REQUESTED),
    /description must be 40-400 characters/
  );
  assert.throws(
    () => validateTitlesAtom(good({ "Tummy Time Basics": { lesson_name: "A reasonable title here", description: "x".repeat(401) } }), REQUESTED),
    /description must be 40-400 characters/
  );
});

test("a malformed atom is refused rather than throwing a type error", () => {
  for (const bad of [null, undefined, {}, { lessons: "nope" }, { lessons: {} }]) {
    assert.throws(() => validateTitlesAtom(bad as never, REQUESTED), /atom\.lessons must be an array/);
  }
});

test("a blank shorthand is refused before it can match anything", () => {
  const atom = good();
  atom.lessons[1]!.internal_name = "   ";
  assert.throws(() => validateTitlesAtom(atom, REQUESTED), /internal_name is missing/);
});
