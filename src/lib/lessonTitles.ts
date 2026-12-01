// ---------------------------------------------------------------------------
// The lesson-titles atom: what the model may return for a sheet of imported lessons.
//
// The spreadsheet import writes each row as a stub whose `lesson_name` is the sheet's Short
// Title ("Midline Breakthrough") and whose `description` is NULL. That is enough to identify a
// lesson and nowhere near enough to generate content from: the content batch shows the model
// `Lesson title:` and `Description:` and little else (contentContext.ts:13-27), so a bare
// Short Title plus an empty description is the whole brief it would get.
//
// This step writes the parent-facing title and the description, for a WHOLE TRACK IN ONE CALL
// so the titles read as a set — no two lessons opening with the same construction, and the
// descriptions able to divide the ground between them rather than overlapping.
//
// PURE. The handler loads, calls and writes; this decides only whether the reply is usable.
// ---------------------------------------------------------------------------

// ⚠ KEYED BY A SHORT ID, NOT BY THE NAME (fixed 2026-12-01). The first version asked the model
// to echo `internal_name` back, and the user message printed the name and its age window on one
// line — `- Reflexive Movements (primitive reflexes) (from 0 months)`. A real run failed 3/3
// attempts because the model echoed the WHOLE LINE as the key, age label included, and no
// strict match could find it. An earlier run on the same sheet had succeeded, which is the
// worst kind of bug: intermittent, and invisible until it is not.
//
// The user message now assigns L1..Ln and carries the name and the age as separate JSON
// fields, so there is no adjacency to copy. The key is a token the model has no reason to
// embellish, and a wrong key is REFUSED rather than fuzzily matched — a title silently written
// onto the wrong lesson is far worse than a failed job.

export type TitleSpec = {
  /** The SHORT ID the user message assigned — L1, L2, … in priority order. */
  id: string;
  lesson_name: string;
  description: string;
};

export type TitlesGenAtom = { lessons: TitleSpec[] };

/** What was asked about: the id the model must key by, and the shorthand it must NOT simply
 *  echo back as the title. */
export type TitlesRequest = { id: string; internal_name: string };

export type TitlesSummary = {
  /** id -> the title and description to write. The handler maps ids back to lessons. */
  byId: Map<string, { lesson_name: string; description: string }>;
  count: number;
};

const TITLE_MIN = 8;
const TITLE_MAX = 90;
const DESCRIPTION_MIN = 40;
const DESCRIPTION_MAX = 400;

/**
 * Validate the reply against the lessons that were ASKED about. THROWS with a message the
 * retry loop logs; returns the write map.
 *
 * The rules:
 *   1. one entry per requested ID — no extras, no unknown ids, none missing, no duplicates
 *   2. a title and a description on each, within sane lengths
 *   3. the title must not simply repeat that lesson's shorthand (that is the placeholder we
 *      are replacing; echoing it back means the step did nothing)
 *   4. titles must be distinct from each other — the point of one call per track
 */
export function validateTitlesAtom(
  atom: TitlesGenAtom,
  requested: readonly TitlesRequest[]
): TitlesSummary {
  if (!atom || typeof atom !== "object" || !Array.isArray(atom.lessons)) {
    throw new Error("atom.lessons must be an array");
  }

  const shorthandById = new Map(requested.map((r) => [r.id, r.internal_name]));
  const byId = new Map<string, { lesson_name: string; description: string }>();
  const titlesSeen = new Map<string, string>();

  for (const [i, spec] of atom.lessons.entries()) {
    const where = `lessons[${i}]`;
    const id = typeof spec?.id === "string" ? spec.id.trim() : "";
    if (id === "") throw new Error(`${where}: id is missing`);
    if (!shorthandById.has(id)) {
      // This is where the 2026-12-01 failure would now land: a model that echoed a NAME
      // (or a name plus the age label) instead of the id is refused with the id it should
      // have used, rather than silently matching the wrong lesson. NO fuzzy matching.
      throw new Error(
        `${where}: id ${JSON.stringify(id)} is not one of the ${requested.length} ids asked about ` +
        `(${requested.map((r) => r.id).join(", ")}) — key the reply by id, not by name`
      );
    }
    if (byId.has(id)) throw new Error(`${where}: id "${id}" appears twice`);

    const shorthand = shorthandById.get(id)!;
    const title = typeof spec.lesson_name === "string" ? spec.lesson_name.trim() : "";
    const description = typeof spec.description === "string" ? spec.description.trim() : "";

    if (title.length < TITLE_MIN || title.length > TITLE_MAX) {
      throw new Error(
        `${where} (${id}): lesson_name must be ${TITLE_MIN}-${TITLE_MAX} characters (got ${title.length})`
      );
    }
    if (description.length < DESCRIPTION_MIN || description.length > DESCRIPTION_MAX) {
      throw new Error(
        `${where} (${id}): description must be ${DESCRIPTION_MIN}-${DESCRIPTION_MAX} characters (got ${description.length})`
      );
    }
    if (title.toLowerCase() === shorthand.toLowerCase()) {
      throw new Error(
        `${where} (${id}): lesson_name just repeats the shorthand "${shorthand}" — it must be a parent-facing title`
      );
    }

    const clash = titlesSeen.get(title.toLowerCase());
    if (clash) {
      throw new Error(`${where}: "${title}" is also the title for ${clash} — titles must be distinct`);
    }
    titlesSeen.set(title.toLowerCase(), id);

    byId.set(id, { lesson_name: title, description });
  }

  const missing = requested.filter((r) => !byId.has(r.id)).map((r) => r.id);
  if (missing.length > 0) {
    throw new Error(
      `${missing.length} lesson(s) came back with no title: ${missing.join(", ")}. ` +
      `All ${requested.length} must be titled in one pass.`
    );
  }

  return { byId, count: byId.size };
}
