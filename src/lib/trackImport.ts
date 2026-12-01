// ---------------------------------------------------------------------------
// The spreadsheet import's PURE rules: what a payload must look like, what each row becomes,
// and which rows are new versus already there.
//
// Michelle keeps one sheet per track. The CMS parses the .xlsx client-side (the file never
// reaches the backend) and sends the rows it parsed; this module decides whether that payload
// is coherent and what it would write. Nothing here touches a database or an LLM, so every
// rule below is unit-tested directly.
//
// THE STABLE KEY IS `internal_name`, and the reason is worth stating where it is used:
// `lesson_name` holds the sheet's Short Title only as a PLACEHOLDER, and the titles job
// rewrites it to a parent-facing title. So `lesson_name` cannot identify a row across imports,
// while `internal_name` — the sheet's Short Title, never rewritten by anything — can.
// Migration 134 makes that unique per track among live lessons.
// ---------------------------------------------------------------------------

/** One parsed sheet row, as the CMS sends it. */
export type ImportLesson = {
  internal_name: string;
  min_age_months: number;
  priority: number;
  curator_note?: string | null;
};

export type ImportTrackRef = { id: string } | { name: string };

export type ImportPayload = {
  dry_run?: boolean;
  track: ImportTrackRef;
  topic_name: string;
  lessons: ImportLesson[];
};

/** Weeks → months, the agreed conversion (Mark, 2026-12-01). 4.345 = 52/12 weeks per month.
 *
 *  ⚠ THIS LOSES THE SHEET'S PRECISION AND THAT IS ACCEPTED, NOT OVERLOOKED. Sheet 1's onsets
 *  0/2/4/8 weeks collapse to months 0/0/0/1, so twelve lessons land at 0 and four at 1; inside
 *  month 0 the only remaining order is `priority`. The weeks survive ONLY in the curator_note
 *  stamp, which is why the stamp is not optional in practice. Kept here, exported and tested,
 *  so the conversion has one definition rather than one per caller. */
export function monthsFromWeeks(weeks: number): number {
  return Math.floor(weeks / 4.345);
}

/** `max_child_age` for every imported lesson: the "no max" sentinel the catalog already uses
 *  (15 Moosii lessons carry it). Not NULL — the column defaults to 999 and the age gate reads
 *  it as an upper bound, so NULL would be a different thing entirely. */
export const IMPORT_MAX_CHILD_AGE = 999;

export type ImportValidationError = { row: number | null; field: string; message: string };

/** The import always creates into this group (Mark, 2026-12-01). */
export const IMPORT_TEST_GROUP = "mem";

/** The three columns that decide whether an existing track blocks its name. */
export type NameClashCandidate = {
  id: string;
  track_name: string | null;
  archived_at: string | null;
  mode_archived: boolean | null;
};

/**
 * PURE. Does an existing same-name track in the target group block creating a new one?
 *
 * ⚠ THE DISTINCTION THAT MATTERS, and that the first version of this got wrong: a track hidden
 * by the CATALOG MODE (`mode_archived`, migration 128) is NOT free to reuse. It carries an
 * `archived_at` — the mode switch set it — but it is still a live track that comes back the
 * moment someone switches to its group. Filtering on `archived_at IS NULL` therefore made it
 * INVISIBLE to the clash check, so importing while in Live or Michelle mode would have
 * created a SECOND, hidden copy of a track that already existed, with the sheet's lessons
 * split across the two and nothing to indicate it.
 *
 * Only a MANUALLY archived track frees its name: `archived_at IS NOT NULL AND
 * mode_archived = false` — a human shelved it, so reusing the name is a deliberate act.
 * (Same `archived_at` + `mode_archived` reading as `trackExcludedFromBatch` in
 * approvalSafety.ts, for the same reason: the two kinds of "archived" mean different things.)
 *
 * Returns the blocking track, or null when the name is free.
 */
export function nameClash(
  candidates: readonly NameClashCandidate[]
): { id: string; track_name: string | null; reason: "live" | "hidden_by_mode" } | null {
  for (const c of candidates) {
    if (c.mode_archived === true) {
      return { id: c.id, track_name: c.track_name, reason: "hidden_by_mode" };
    }
    if (c.archived_at === null) {
      return { id: c.id, track_name: c.track_name, reason: "live" };
    }
    // archived_at set AND not mode_archived = manually shelved: the name is free.
  }
  return null;
}

/**
 * PURE. Everything wrong with a payload, all of it at once — a spreadsheet import that fails
 * one row at a time is a bad afternoon. `row` is the 1-based index within `lessons`, or null
 * for a payload-level problem.
 */
export function validateImportPayload(payload: ImportPayload): ImportValidationError[] {
  const errors: ImportValidationError[] = [];

  if (!payload || typeof payload !== "object") {
    return [{ row: null, field: "body", message: "body must be an object" }];
  }

  // The track: exactly one of id | name. Both is ambiguous (which wins?), neither is unanswerable.
  const t = payload.track as { id?: unknown; name?: unknown } | undefined;
  const hasId = typeof t?.id === "string" && t.id.trim() !== "";
  const hasName = typeof t?.name === "string" && t.name.trim() !== "";
  if (!t || (!hasId && !hasName)) {
    errors.push({ row: null, field: "track", message: "track must be { id } (add to an existing track) or { name } (create one)" });
  } else if (hasId && hasName) {
    errors.push({ row: null, field: "track", message: "track takes { id } OR { name }, not both — one creates, the other adds" });
  }

  if (typeof payload.topic_name !== "string" || payload.topic_name.trim() === "") {
    errors.push({ row: null, field: "topic_name", message: "topic_name is required (one topic for the whole sheet)" });
  }

  if (!Array.isArray(payload.lessons) || payload.lessons.length === 0) {
    errors.push({ row: null, field: "lessons", message: "lessons must be a non-empty array" });
    return errors;
  }

  const seen = new Map<string, number>();
  payload.lessons.forEach((l, i) => {
    const row = i + 1;

    const name = typeof l?.internal_name === "string" ? l.internal_name.trim() : "";
    if (name === "") {
      errors.push({ row, field: "internal_name", message: "internal_name is required (the sheet's Short Title)" });
    } else {
      // Duplicates WITHIN the payload. The database would collapse them silently (the RPC's
      // DISTINCT ON), so N copies of a row would quietly become one — a lost lesson that
      // nobody notices. Refuse instead.
      const first = seen.get(name.toLowerCase());
      if (first !== undefined) {
        errors.push({
          row,
          field: "internal_name",
          message: `"${name}" is already row ${first} of this sheet — internal_name is the import's key and must be unique within it`,
        });
      } else {
        seen.set(name.toLowerCase(), row);
      }
    }

    if (!Number.isInteger(l?.min_age_months) || (l.min_age_months as number) < 0) {
      errors.push({ row, field: "min_age_months", message: `min_age_months must be an integer >= 0 (got ${JSON.stringify(l?.min_age_months)})` });
    }

    if (!Number.isInteger(l?.priority) || (l.priority as number) <= 0) {
      errors.push({ row, field: "priority", message: `priority must be a positive integer (got ${JSON.stringify(l?.priority)})` });
    }
  });

  return errors;
}

export type ImportRow = {
  internal_name: string;
  lesson_name: string;
  description: null;
  min_child_age: number;
  max_child_age: number;
  priority: number;
  curator_note: string | null;
};

export type ImportPlan = {
  create: ImportRow[];
  /** Rows whose internal_name is already live in the target track — reported, never touched. */
  exists: Array<{ internal_name: string; lesson_id: string }>;
};

/**
 * PURE. Split the payload into what would be created and what is already there, against the
 * internal_names the target track already holds (live rows only — an archived lesson does not
 * hold its handle, per 134's predicate and invariant 9).
 *
 * `lesson_name` is seeded from `internal_name` as a PLACEHOLDER, and `description` is left
 * NULL: the titles job writes both, and a wrong-but-plausible description is worse than an
 * obviously empty one. (Note that the DB column defaults to the string 'missing description'
 * when omitted entirely — so NULL is passed explicitly, and it is what the dry run shows.)
 */
export function planImport(
  lessons: ImportLesson[],
  existing: ReadonlyMap<string, string>
): ImportPlan {
  const create: ImportRow[] = [];
  const exists: Array<{ internal_name: string; lesson_id: string }> = [];

  for (const l of lessons) {
    const internal_name = l.internal_name.trim();
    const already = existing.get(internal_name);
    if (already) {
      exists.push({ internal_name, lesson_id: already });
      continue;
    }
    create.push({
      internal_name,
      lesson_name: internal_name,
      description: null,
      min_child_age: l.min_age_months,
      max_child_age: IMPORT_MAX_CHILD_AGE,
      priority: l.priority,
      curator_note: l.curator_note?.trim() ? l.curator_note.trim() : null,
    });
  }

  return { create, exists };
}
