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

export type TitleSpec = {
  /** The stable key — the sheet's Short Title. The model echoes it back so each title can be
   *  matched to its lesson by identity rather than by array position, which a model that drops
   *  or reorders an item would silently corrupt. */
  internal_name: string;
  lesson_name: string;
  description: string;
};

export type TitlesGenAtom = { lessons: TitleSpec[] };

export type TitlesSummary = {
  /** internal_name -> the title and description to write. */
  byInternalName: Map<string, { lesson_name: string; description: string }>;
  count: number;
};

// Sanity bounds, not style rules. A title the length of a paragraph or a one-word description
// is a malformed reply, and the retry loop should get another go rather than the CMS getting a
// lesson called "Movement".
const TITLE_MIN = 8;
const TITLE_MAX = 90;
const DESCRIPTION_MIN = 40;
const DESCRIPTION_MAX = 400;

/**
 * Validate the reply against the lessons that were ASKED about. THROWS with a message the
 * retry loop logs; returns the write map.
 *
 * The rules:
 *   1. one entry per requested internal_name — no extras, none missing, no duplicates
 *   2. a title and a description on each, within sane lengths
 *   3. the title must not simply repeat the Short Title (that is the placeholder we are
 *      replacing; echoing it back means the step did nothing)
 *   4. titles must be distinct from each other — the point of one call per track
 */
export function validateTitlesAtom(atom: TitlesGenAtom, requested: readonly string[]): TitlesSummary {
  if (!atom || typeof atom !== "object" || !Array.isArray(atom.lessons)) {
    throw new Error("atom.lessons must be an array");
  }

  const want = new Set(requested);
  const byInternalName = new Map<string, { lesson_name: string; description: string }>();
  const titlesSeen = new Map<string, string>();

  for (const [i, spec] of atom.lessons.entries()) {
    const where = `lessons[${i}]`;
    const key = typeof spec?.internal_name === "string" ? spec.internal_name.trim() : "";
    if (key === "") throw new Error(`${where}: internal_name is missing`);
    if (!want.has(key)) {
      throw new Error(
        `${where}: internal_name "${key}" was not one of the ${requested.length} lessons asked about`
      );
    }
    if (byInternalName.has(key)) throw new Error(`${where}: "${key}" appears twice`);

    const title = typeof spec.lesson_name === "string" ? spec.lesson_name.trim() : "";
    const description = typeof spec.description === "string" ? spec.description.trim() : "";

    if (title.length < TITLE_MIN || title.length > TITLE_MAX) {
      throw new Error(
        `${where} ("${key}"): lesson_name must be ${TITLE_MIN}-${TITLE_MAX} characters (got ${title.length})`
      );
    }
    if (description.length < DESCRIPTION_MIN || description.length > DESCRIPTION_MAX) {
      throw new Error(
        `${where} ("${key}"): description must be ${DESCRIPTION_MIN}-${DESCRIPTION_MAX} characters (got ${description.length})`
      );
    }
    if (title.toLowerCase() === key.toLowerCase()) {
      throw new Error(
        `${where}: lesson_name just repeats the Short Title "${key}" — it must be a parent-facing title`
      );
    }

    const clash = titlesSeen.get(title.toLowerCase());
    if (clash) {
      throw new Error(`${where}: "${title}" is also the title for "${clash}" — titles must be distinct`);
    }
    titlesSeen.set(title.toLowerCase(), key);

    byInternalName.set(key, { lesson_name: title, description });
  }

  const missing = requested.filter((k) => !byInternalName.has(k));
  if (missing.length > 0) {
    throw new Error(
      `${missing.length} lesson(s) came back with no title: ${missing.join(", ")}. ` +
      `All ${requested.length} must be titled in one pass.`
    );
  }

  return { byInternalName, count: byInternalName.size };
}
