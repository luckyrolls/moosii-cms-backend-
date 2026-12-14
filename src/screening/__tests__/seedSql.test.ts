import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { achievableTotals, buildAtoms, ONBOARDING_IMAGE, renderSeedSql, validateScreeningDoc, type ScreeningDoc } from "../seedSql";

const INPUT = "data/screening/screening-0-12-weeks.json";
const OUTPUT = "migrations/152_screening_0_12_weeks_seed.sql";
const load = (): ScreeningDoc => JSON.parse(readFileSync(INPUT, "utf8"));

test("the data file is the authored original, byte for byte", () => {
  assert.equal(
    createHash("sha256").update(readFileSync(INPUT)).digest("hex"),
    "f08366115d04efbef76342d2277f1e2ad3678827c2637776800011939b1b8250"
  );
});

test("migration 152 is exactly what the script generates", () => {
  const sql = renderSeedSql(load(), { number: "152", requires: "151", input: INPUT, output: OUTPUT });
  assert.equal(readFileSync(OUTPUT, "utf8").replace(/\r\n/g, "\n"), sql);
});

test("20 questionnaires, 120 questions, 360 answers, 60 bands, 72 floors", () => {
  const atoms = buildAtoms(load());
  const questions = atoms.flatMap((a) => a.questions);
  const answers = questions.flatMap((q) => q.answers);
  assert.deepEqual(
    [atoms.length, questions.length, answers.length, atoms.flatMap((a) => a.risk_bands).length, answers.filter((a) => a.risk_floor).length],
    [20, 120, 360, 60, 72]
  );
});

test("floors go on Sometimes (moderate) and Not yet (high) of a red-flag question, nowhere else", () => {
  const doc = load();
  const atoms = buildAtoms(doc);
  doc.questionnaires.forEach((q, i) =>
    q.questions.forEach((item, j) =>
      assert.deepEqual(
        atoms[i].questions[j].answers.map((a) => [a.answer_text, a.score, a.risk_floor ?? null]),
        [["Yes", 10, null], ["Sometimes", 5, item.red_flag ? "moderate" : null], ["Not yet", 0, item.red_flag ? "high" : null]]
      )
    )
  );
});

test("the placeholder image is the one the questionnaire generators write", () => {
  assert.ok(readFileSync("src/jobs/handlers/generateQuestionnaire.ts", "utf8").includes(`"${ONBOARDING_IMAGE}"`));
});

test("six answers of 10/5/0 reach every multiple of 5 up to 60", () => {
  assert.deepEqual(achievableTotals([10, 5, 0], 6), Array.from({ length: 13 }, (_, i) => i * 5));
});

test("a document it cannot represent faithfully is refused", () => {
  const cases: [RegExp, (d: ScreeningDoc) => void][] = [
    [/unknown \[note\]/, (d) => Object.assign(d.questionnaires[0].questions[0], { note: "x" })],
    [/missing \[red_flag\]/, (d) => delete (d.questionnaires[0].questions[0] as Partial<{ red_flag: boolean }>).red_flag],
    [/total 40 falls in 0/, (d) => (d.risk_bands[1].score_max = 39)],
    [/total 45 falls in 2/, (d) => (d.risk_bands[1].score_max = 45)],
    [/sequence must run/, (d) => d.questionnaires[3].questions.reverse()],
    [/item code/, (d) => (d.questionnaires[1].questions[0].item_code = "FM-W1-01")],
    [/track \+ priority/, (d) => (d.questionnaires[1].priority = 380)],
    [/only writes drafts/, (d) => (d.defaults.is_published = true)],
    [/outer spaces/, (d) => (d.questionnaires[0].questions[0].question_text += " ")],
  ];
  for (const [message, spoil] of cases) {
    const doc = load();
    spoil(doc);
    assert.throws(() => validateScreeningDoc(doc), message);
  }
});
