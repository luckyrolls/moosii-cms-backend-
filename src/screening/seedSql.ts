// Turns one authored screening document (data/screening/*.json) into a Moosii-only seed migration.
// Pure: the same document and number always give the same SQL. The script that reads and writes the
// files is src/scripts/genScreeningSeed.ts. Nothing here is AI-generated and no model is called.
//
// The document's wording is clinical, human-authored text: it is copied verbatim, never edited here.
// Anything this does not understand (a missing key, an EXTRA key, a gap in the bands) throws, so a
// later document cannot lose a field silently.

import { createHash } from "node:crypto";

/** The placeholder both questionnaire generators write (a test keeps the two equal). */
export const ONBOARDING_IMAGE =
  "https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg";
export const POINTS = 7;

type RiskLevel = "low" | "moderate" | "high";
type Floor = "moderate" | "high";

export interface ScreeningDoc {
  source: { document: string; author: string; document_date: string; converted: string };
  defaults: {
    kind: string;
    is_published: boolean;
    question_answer_status: string;
    onboarding_text: string;
    onboarding_text_is_provisional: boolean;
  };
  answer_scale: { sequence: number; answer_text: string; score: number; risk_floor_if_red_flag: Floor | null }[];
  risk_bands: { score_min: number; score_max: number; risk_level: RiskLevel }[];
  questionnaires: {
    code: string;
    domain: string;
    window: string;
    window_label: string;
    age_days_min: number;
    age_days_max: number;
    host_track_id: string;
    questionnaire_name: string;
    age_months: number;
    priority: number;
    questions: { item_code: string; sequence: number; question_text: string; red_flag: boolean }[];
  }[];
}

const KEYS = {
  document: ["source", "defaults", "answer_scale", "risk_bands", "questionnaires"],
  source: ["document", "author", "document_date", "converted"],
  defaults: ["kind", "is_published", "question_answer_status", "onboarding_text", "onboarding_text_is_provisional"],
  answer: ["sequence", "answer_text", "score", "risk_floor_if_red_flag"],
  band: ["score_min", "score_max", "risk_level"],
  questionnaire: [
    "code", "domain", "window", "window_label", "age_days_min", "age_days_max",
    "host_track_id", "questionnaire_name", "age_months", "priority", "questions",
  ],
  question: ["item_code", "sequence", "question_text", "red_flag"],
};
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

function check(ok: boolean, message: string): asserts ok {
  if (!ok) throw new Error(`screening document: ${message}`);
}
function keys(value: object, expected: string[], where: string): void {
  check(value !== null && typeof value === "object", `${where} is not an object`);
  const got = Object.keys(value);
  const missing = expected.filter((k) => !got.includes(k));
  const extra = got.filter((k) => !expected.includes(k));
  check(!missing.length && !extra.length, `${where}: missing [${missing}], unknown [${extra}]`);
}
const text = (v: unknown, where: string) =>
  check(typeof v === "string" && v.length > 0 && v === v.trim(), `${where} must be non-empty text with no outer spaces`);
const int = (v: unknown, where: string) =>
  check(Number.isInteger(v) && (v as number) >= 0, `${where} must be a whole number, 0 or more`);
const oneToN = (rows: { sequence: number }[], where: string) =>
  check(rows.length > 0 && rows.every((r, i) => r.sequence === i + 1), `${where}: sequence must run 1..N in file order`);
const unique = (values: string[], where: string) =>
  check(new Set(values).size === values.length, `${where} must be unique`);

/** Every total a parent can reach: one answer per question, in any combination. */
export function achievableTotals(scores: number[], questionCount: number): number[] {
  let totals = new Set([0]);
  for (let i = 0; i < questionCount; i++) {
    totals = new Set([...totals].flatMap((t) => scores.map((s) => t + s)));
  }
  return [...totals].sort((a, b) => a - b);
}

export function validateScreeningDoc(doc: ScreeningDoc): void {
  keys(doc, KEYS.document, "document");
  keys(doc.source, KEYS.source, "source");
  for (const k of KEYS.source) {
    const v = doc.source[k as keyof ScreeningDoc["source"]];
    text(v, `source.${k}`);
    check(!/[\r\n]/.test(v), `source.${k} must be one line`); // it goes into a SQL comment
  }
  keys(doc.defaults, KEYS.defaults, "defaults");
  text(doc.defaults.onboarding_text, "defaults.onboarding_text");
  check(doc.defaults.kind === "diagnostic", "defaults.kind must be diagnostic");
  check(doc.defaults.is_published === false, "defaults.is_published must be false: a seed only writes drafts");
  check(doc.defaults.question_answer_status === "pending", "defaults.question_answer_status must be pending");

  for (const a of doc.answer_scale) {
    keys(a, KEYS.answer, "answer_scale");
    text(a.answer_text, "answer_text");
    int(a.score, "answer score");
    check([null, "moderate", "high"].includes(a.risk_floor_if_red_flag), `unknown floor ${a.risk_floor_if_red_flag}`);
  }
  oneToN(doc.answer_scale, "answer_scale");

  for (const b of doc.risk_bands) {
    keys(b, KEYS.band, "risk_bands");
    int(b.score_min, "score_min");
    int(b.score_max, "score_max");
    check(b.score_min <= b.score_max, `band ${b.score_min}-${b.score_max} is reversed`);
    check(["low", "moderate", "high"].includes(b.risk_level), `unknown risk level ${b.risk_level}`);
  }

  check(doc.questionnaires.length > 0, "no questionnaires");
  for (const q of doc.questionnaires) {
    keys(q, KEYS.questionnaire, "questionnaire");
    for (const k of ["code", "domain", "window", "window_label", "questionnaire_name"] as const) text(q[k], `${q.code}.${k}`);
    for (const k of ["age_days_min", "age_days_max", "age_months", "priority"] as const) int(q[k], `${q.code}.${k}`);
    check(UUID.test(q.host_track_id), `${q.code}: host_track_id is not a lower-case uuid`);
    check(q.age_days_min <= q.age_days_max, `${q.code}: the age window is reversed`);
    oneToN(q.questions, q.code);
    for (const item of q.questions) {
      keys(item, KEYS.question, `${q.code} question`);
      text(item.question_text, `${item.item_code} question_text`);
      check(typeof item.red_flag === "boolean", `${item.item_code}: red_flag must be true or false`);
      const expected = `${q.code}-${String(item.sequence).padStart(2, "0")}`;
      check(item.item_code === expected, `item code ${item.item_code} should be ${expected}`);
    }
    check(q.questions.length === doc.questionnaires[0].questions.length, `${q.code}: a different number of questions`);
  }
  unique(doc.questionnaires.map((q) => q.code), "questionnaire codes");
  unique(doc.questionnaires.map((q) => q.questionnaire_name), "questionnaire names");
  unique(doc.questionnaires.map((q) => `${q.host_track_id} ${q.priority}`), "track + priority pairs");

  for (const total of achievableTotals(doc.answer_scale.map((a) => a.score), doc.questionnaires[0].questions.length)) {
    const hits = doc.risk_bands.filter((b) => total >= b.score_min && total <= b.score_max).length;
    check(hits === 1, `total ${total} falls in ${hits} risk bands, it must be exactly one`);
  }
}

/** The create_questionnaire_atom payloads, one per questionnaire, in file order. */
export function buildAtoms(doc: ScreeningDoc) {
  return doc.questionnaires.map((q) => ({
    questionnaire: {
      questionnaire_name: q.questionnaire_name,
      track_id: q.host_track_id,
      priority: q.priority,
      age: q.age_months,
      kind: doc.defaults.kind,
      is_published: doc.defaults.is_published,
      with_quiz: false,
      points: POINTS,
      onboarding_text: doc.defaults.onboarding_text,
      onboarding_image: ONBOARDING_IMAGE,
    },
    questions: q.questions.map((item) => ({
      item_code: item.item_code,
      sequence: item.sequence,
      question_text: item.question_text,
      answer_status: doc.defaults.question_answer_status,
      answers: doc.answer_scale.map((a) => ({
        sequence: a.sequence,
        answer_text: a.answer_text,
        score: a.score,
        ...(item.red_flag && a.risk_floor_if_red_flag ? { risk_floor: a.risk_floor_if_red_flag } : {}),
      })),
    })),
    risk_bands: doc.risk_bands,
  }));
}

function renderAtom(atom: ReturnType<typeof buildAtoms>[number]): string {
  const questions = atom.questions.map((q) => `    ${JSON.stringify(q)}`).join(",\n");
  return [
    `  {"questionnaire": ${JSON.stringify(atom.questionnaire)},`,
    `   "questions": [\n${questions}\n   ],`,
    `   "risk_bands": ${JSON.stringify(atom.risk_bands)}}`,
  ].join("\n");
}

function wrapList(items: string[], perLine: number, indent: string): string {
  const lines: string[] = [];
  for (let i = 0; i < items.length; i += perLine) lines.push(indent + items.slice(i, i + perLine).join(", "));
  return lines.join(",\n");
}

/** md5 of all stored wording; the SQL computes the same over the rows it wrote. */
export function wordingMd5(doc: ScreeningDoc): string {
  const all = doc.questionnaires
    .flatMap((q) => q.questions.map((i) => [q.questionnaire_name, doc.defaults.onboarding_text, i.item_code, i.question_text].join("|")))
    .join("\n");
  return createHash("md5").update(all, "utf8").digest("hex");
}

export interface SeedOptions {
  /** e.g. "152" */ number: string;
  /** the schema migration this needs, e.g. "151" */ requires: string;
  /** repo path of the document, for the header */ input: string;
  /** repo path of the migration, for the header */ output: string;
}

export function renderSeedSql(doc: ScreeningDoc, opt: SeedOptions): string {
  validateScreeningDoc(doc);
  const n = opt.number;
  const atoms = buildAtoms(doc);
  const questions = doc.questionnaires.flatMap((q) => q.questions);
  const redFlags = questions.filter((q) => q.red_flag);
  const floorsPerFlag = doc.answer_scale.filter((a) => a.risk_floor_if_red_flag).length;
  const tracks = [...new Set(doc.questionnaires.map((q) => q.host_track_id))];
  const perQ = doc.questionnaires[0].questions.length;
  const scale = doc.answer_scale.length;
  const totals = achievableTotals(doc.answer_scale.map((a) => a.score), perQ);
  const count = {
    questionnaires: atoms.length,
    questions: questions.length,
    answers: questions.length * scale,
    bands: atoms.length * doc.risk_bands.length,
    floors: redFlags.length * floorsPerFlag,
  };
  const payload = `[\n${atoms.map(renderAtom).join(",\n")}\n]`;
  check(!payload.includes("$atoms$") && !payload.includes("$seed$"), "the wording contains a SQL dollar-quote tag");

  return `-- ============================================================================
-- MIGRATION ${n}: screening questionnaires, seed rows
--
--   CLASS: SEED.   *** MOOSII ONLY ***   *** DRAFT (pending apply). ***
--   On financial and onward it writes NOTHING and says so in a NOTICE.
--
-- GENERATED FILE, DO NOT EDIT. Edit the document and run again:
--   npm run gen:screening -- ${n} ${opt.requires} ${opt.input} ${opt.output}
-- ============================================================================
-- SOURCE: ${doc.source.document}, by ${doc.source.author}, ${doc.source.document_date} (converted ${doc.source.converted}).
-- Human-authored. No prompt row, no model call.
--
-- WRITES, through create_questionnaire_atom, one call per questionnaire, in one transaction:
--   ${count.questionnaires} questionnaires, ${count.questions} questions, ${count.answers} answers, ${count.bands} risk bands, ${count.floors} red-flag floors.
-- All UNPUBLISHED drafts. No routing rule, no answer action, no topic, no milestone, no age ceiling.
-- The risk bands and floors are stored configuration: nothing reads them yet (contract section 17).
-- The onboarding text is ${doc.defaults.onboarding_text_is_provisional ? "PROVISIONAL in the source document; there is no column to say so" : "final in the source document"}.
--
-- REQUIRES ${opt.requires}. Not re-runnable: the item codes are unique and the PRE-CHECK refuses.
-- TO UNDO, before any parent has answered: DELETE the questionnaires that own these item codes. The
-- questions, answers, bands and floors cascade.
-- ============================================================================
BEGIN;

DO $seed$
DECLARE
  v_domain    text;
  v_atoms     jsonb := $atoms$${payload}$atoms$::jsonb;
  v_red_flags text[] := ARRAY[
${wrapList(redFlags.map((q) => `'${q.item_code}'`), 8, "    ")}];
  v_tracks    uuid[] := ARRAY[
${wrapList(tracks.map((t) => `'${t}'`), 1, "    ")}]::uuid[];
  v_totals    int[]  := ARRAY[${totals.join(", ")}];   -- every total a parent can reach
  v_atom      jsonb;
  v_ids       uuid[] := '{}';
  v_list      text;
  v_counts    text;
BEGIN
  SELECT value INTO v_domain FROM public.app_settings WHERE key = 'domain';
  IF v_domain IN ('financial', 'onward') THEN
    RAISE NOTICE '${n}: this is %. The screening seed is Moosii only: nothing was written.', v_domain;
    RETURN;
  END IF;
  IF v_domain IS DISTINCT FROM 'moosii' THEN
    RAISE EXCEPTION '${n} PRE-CHECK: app_settings.domain is %, expected moosii, financial or onward', coalesce(v_domain, '(absent)');
  END IF;

  -- ==================================================================== PRE-CHECK
  IF to_regclass('public.questionnaire_risk_bands') IS NULL
     OR to_regclass('public.questionnaire_answer_risk_floors') IS NULL THEN
    RAISE EXCEPTION '${n} PRE-CHECK: apply ${opt.requires} first';
  END IF;

  -- By id, never by name: several tracks can share a name.
  SELECT string_agg(w.id::text, ', ') INTO v_list
    FROM unnest(v_tracks) w(id)
   WHERE NOT EXISTS (SELECT 1 FROM public.tracks t
                      WHERE t.id = w.id AND t.test_group = 'live' AND t.archived_at IS NULL);
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} PRE-CHECK: host track missing, archived or not in the live group: %', v_list;
  END IF;

  SELECT string_agg(q.item_code, ', ' ORDER BY q.item_code) INTO v_list
    FROM public.questionnaire_questions q
   WHERE q.item_code IN (SELECT i ->> 'item_code' FROM jsonb_array_elements(v_atoms) a,
                                jsonb_array_elements(a -> 'questions') i);
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} PRE-CHECK: these item codes already exist: %', v_list;
  END IF;

  -- Archived lessons count too: unarchiving one must not land it on a screening slot.
  SELECT string_agg(format('%s at %s (%s)', a #>> '{questionnaire,questionnaire_name}', x.priority, x.what), ', ') INTO v_list
    FROM jsonb_array_elements(v_atoms) a
    JOIN (SELECT track_id, priority, 'lesson' AS what FROM public.lessons
          UNION ALL SELECT track_id, priority, 'questionnaire' FROM public.questionnaire) x
      ON x.track_id = (a #>> '{questionnaire,track_id}')::uuid
     AND x.priority = (a #>> '{questionnaire,priority}')::int;
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} PRE-CHECK: a target priority is already taken: %', v_list;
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
  IF v_counts <> '${count.questionnaires}/${count.questions}/${count.answers}/${count.bands}/${count.floors}' THEN
    RAISE EXCEPTION '${n} VERIFY: questionnaires/questions/answers/bands/floors are %, expected ${count.questionnaires}/${count.questions}/${count.answers}/${count.bands}/${count.floors}', v_counts;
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
       AND q.kind = 'diagnostic' AND q.is_published IS FALSE AND q.with_quiz IS FALSE AND q.points = ${POINTS}
       AND q.onboarding_image = a #>> '{questionnaire,onboarding_image}'
       AND q.topic_id IS NULL AND q.milestone_id IS NULL AND q.age_max IS NULL);
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} VERIFY: wrong questionnaire row for: %', v_list;
  END IF;

  -- C. the wording, byte for byte. Also catches a psql session that read this file in the wrong encoding.
  IF (SELECT md5(string_agg(concat_ws('|', q.questionnaire_name, q.onboarding_text, i.item_code, i.question_text), E'\\n'
                 ORDER BY array_position(v_ids, q.id), i.sequence))
        FROM public.questionnaire q JOIN public.questionnaire_questions i ON i.questionnaire_id = q.id
       WHERE q.id = ANY(v_ids)) IS DISTINCT FROM '${wordingMd5(doc)}' THEN
    RAISE EXCEPTION '${n} VERIFY: the stored wording differs from the document (check PGCLIENTENCODING=UTF8)';
  END IF;

  -- D. sequences run 1-${perQ} per questionnaire and 1-${scale} per question.
  SELECT string_agg(q.id::text, ', ') INTO v_list FROM unnest(v_ids) q(id)
   WHERE (SELECT array_agg(i.sequence ORDER BY i.sequence) FROM public.questionnaire_questions i
           WHERE i.questionnaire_id = q.id) IS DISTINCT FROM ARRAY[${Array.from({ length: perQ }, (_, i) => i + 1).join(", ")}];
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} VERIFY: question sequences are not 1-${perQ} in: %', v_list;
  END IF;
  SELECT string_agg(i.item_code, ', ') INTO v_list FROM public.questionnaire_questions i
   WHERE i.questionnaire_id = ANY(v_ids)
     AND ((SELECT array_agg(a.sequence ORDER BY a.sequence) FROM public.questionnaire_answers a
            WHERE a.question_id = i.question_id) IS DISTINCT FROM ARRAY[${doc.answer_scale.map((a) => a.sequence).join(", ")}]
          OR i.answer_status IS DISTINCT FROM 'pending');
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} VERIFY: answer sequences are not 1-${scale}, or answer_status is not pending, in: %', v_list;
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
           THEN '${doc.answer_scale.map((a) => `${a.sequence}:${a.answer_text}:${a.score}:${a.risk_floor_if_red_flag ?? "-"}`).join(",").replace(/'/g, "''")}'
           ELSE '${doc.answer_scale.map((a) => `${a.sequence}:${a.answer_text}:${a.score}:-`).join(",").replace(/'/g, "''")}' END;
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} VERIFY: wrong answers or red-flag floors in: %', v_list;
  END IF;

  -- F. the bands are the document's, and every achievable total falls in exactly one.
  SELECT string_agg(format('%s at %s', q.id, s.total), ', ') INTO v_list
    FROM unnest(v_ids) q(id) CROSS JOIN unnest(v_totals) s(total)
   WHERE (SELECT count(*) FROM public.questionnaire_risk_bands b
           WHERE b.questionnaire_id = q.id AND s.total BETWEEN b.score_min AND b.score_max) <> 1;
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} VERIFY: totals in no band or in two: %', v_list;
  END IF;
  SELECT string_agg(q.id::text, ', ') INTO v_list FROM unnest(v_ids) q(id)
   WHERE (SELECT string_agg(format('%s-%s:%s', b.score_min, b.score_max, b.risk_level), ',' ORDER BY b.score_min)
            FROM public.questionnaire_risk_bands b WHERE b.questionnaire_id = q.id)
         IS DISTINCT FROM '${[...doc.risk_bands].sort((a, b) => a.score_min - b.score_min).map((b) => `${b.score_min}-${b.score_max}:${b.risk_level}`).join(",")}';
  IF v_list IS NOT NULL THEN
    RAISE EXCEPTION '${n} VERIFY: wrong risk bands in: %', v_list;
  END IF;

  -- G. nothing routes.
  IF EXISTS (SELECT 1 FROM public.questionnaire_response WHERE questionnaire_id = ANY(v_ids))
     OR EXISTS (SELECT 1 FROM public.questionnaire_answer_actions x
                  JOIN public.questionnaire_answers a ON a.id = x.answer_id
                  JOIN public.questionnaire_questions q USING (question_id)
                 WHERE q.questionnaire_id = ANY(v_ids)) THEN
    RAISE EXCEPTION '${n} VERIFY: a screening questionnaire has a routing rule or an answer action';
  END IF;

  RAISE NOTICE '${n} VERIFY ok: ${count.questionnaires} questionnaires, ${count.questions} questions, ${count.answers} answers, ${count.bands} bands, ${count.floors} floors; all unpublished, wording matches the document, every achievable total in exactly one band, no routing.';
END
$seed$;

COMMIT;
`;
}
