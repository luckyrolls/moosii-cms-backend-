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
import { pipelineRequestProblems } from "./pipelineRequest";
import { canonicalInternalName, internalNameKey } from "./importNormalise";

export type ImportLesson = {
  internal_name: string;
  min_age_months: number;
  priority: number;
  curator_note?: string | null;
};

/** `{ name }` CREATES the track, `{ id }` adds to an existing one. `is_activity_track` (A1,
 *  migration 142) is only meaningful on the creating form: everything imported onto the new track
 *  is stamped lessons.kind = 'activity'. On the `{ id }` form it is REFUSED rather than ignored —
 *  the flag is immutable once a track has lessons (tracks_activity_flag_guard), so accepting it
 *  there could only ever mislead. */
export type ImportTrackRef =
  | { id: string }
  | { name: string; is_activity_track?: boolean };

export type ImportPayload = {
  dry_run?: boolean;
  track: ImportTrackRef;
  topic_name: string;
  lessons: ImportLesson[];
  /** Which catalog group to create the track in. ABSENT = the CURRENT catalog mode's group,
   *  resolved by the route (the mode is I/O, so it is not decided here). Never 'legacy'. */
  test_group?: string;
  /** Kick off generate_lesson_titles for the track once the lessons commit. Default TRUE:
   *  an imported lesson is unusable until it has a title and a description, so the common
   *  case should not need a second deliberate action. */
  generate_titles?: boolean;
  /**
   * Run a whole PIPELINE after the import instead of the standalone titles job:
   * 'titles' | 'titles_content' | 'full'.
   *
   * ⚠ ABSENT MEANS TODAY'S BEHAVIOUR, EXACTLY (Mark, 2026-12-01). The live CMS sends no
   * `pipeline`, so it must keep getting the standalone titles job and the same response fields
   * it reads now. The pipeline is opt-in until the CMS asks for it in its own slice.
   */
  pipeline?: string;
  /** Required when the pipeline includes the content stage (prompts.id of the segment tone). */
  tone_id?: string;
  /** Passed to the content stage. */
  quizzes?: boolean;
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

/**
 * The groups an import may create into. **Never `legacy`** (Mark, 2026-12-01): legacy is the
 * shelf for old work that a mode switch never touches — `tracks_mode_archived_not_legacy`
 * (128) forbids a legacy track from ever being switcher-archived, so a freshly imported
 * curriculum put there could never be brought back by switching, and every questionnaire or
 * check-in hosted on it would be confined to legacy by the same-group rule.
 */
export const IMPORT_GROUPS = ["live", "mem", "mdm"] as const;
export type ImportGroup = (typeof IMPORT_GROUPS)[number];

export function isImportGroup(g: unknown): g is ImportGroup {
  return typeof g === "string" && (IMPORT_GROUPS as readonly string[]).includes(g);
}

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

  // A1: is_activity_track is a CREATE-time property and a boolean.
  const flag = (payload.track as { is_activity_track?: unknown } | undefined)?.is_activity_track;
  if (flag !== undefined) {
    if (typeof flag !== "boolean") {
      errors.push({
        row: null, field: "track.is_activity_track",
        message: "track.is_activity_track must be true or false",
      });
    } else if (hasId) {
      errors.push({
        row: null, field: "track.is_activity_track",
        message:
          "track.is_activity_track only applies to a track this import CREATES ({ name }). An " +
          "existing track's flag cannot change once it has lessons, so it is refused here rather " +
          "than silently ignored.",
      });
    }
  }

  if (typeof payload.topic_name !== "string" || payload.topic_name.trim() === "") {
    errors.push({ row: null, field: "topic_name", message: "topic_name is required (one topic for the whole sheet)" });
  }

  // The group, when named. Absent is fine — the route falls back to the current mode.
  if (payload.test_group !== undefined && !isImportGroup(payload.test_group)) {
    errors.push({
      row: null,
      field: "test_group",
      message:
        payload.test_group === "legacy"
          ? "test_group 'legacy' is not importable: a mode switch can never bring a legacy track " +
            "back (tracks_mode_archived_not_legacy), so an imported curriculum would be stranded there"
          : `test_group must be one of ${IMPORT_GROUPS.join(" | ")} (got ${JSON.stringify(payload.test_group)}); ` +
            `omit it to use the current catalog mode`,
    });
  }

  // The pipeline, when named. Absent is TODAY'S BEHAVIOUR and must stay unvalidated-but-fine,
  // which is what `pipelineRequired: false` says. The rules themselves (legal names, the tone
  // the content stage needs, the boolean `quizzes`) are SHARED with POST /tracks/:id/pipeline
  // so the two entry points cannot drift — src/lib/pipelineRequest.ts, and the messages there
  // are these messages verbatim.
  for (const p of pipelineRequestProblems(payload, { pipelineRequired: false })) {
    errors.push({ row: null, field: p.field, message: p.message });
  }

  if (payload.generate_titles !== undefined && typeof payload.generate_titles !== "boolean") {
    errors.push({
      row: null,
      field: "generate_titles",
      message: `generate_titles must be a boolean (got ${JSON.stringify(payload.generate_titles)})`,
    });
  }

  if (!Array.isArray(payload.lessons) || payload.lessons.length === 0) {
    errors.push({ row: null, field: "lessons", message: "lessons must be a non-empty array" });
    return errors;
  }

  const seen = new Map<string, number>();
  payload.lessons.forEach((l, i) => {
    const row = i + 1;

    // A row with no usable handle is REFUSED, never defaulted: `internal_name` is the import's
    // identity, and a row without one cannot be matched on a re-import (it would be created
    // again every time). Whitespace-only counts as absent.
    const name = typeof l?.internal_name === "string" ? canonicalInternalName(l.internal_name) : "";
    if (name === "") {
      errors.push({ row, field: "internal_name", message: "internal_name is required (the sheet's Short Title)" });
    } else {
      // Duplicates WITHIN the payload. The database would collapse them silently (the RPC's
      // DISTINCT ON), so N copies of a row would quietly become one — a lost lesson that
      // nobody notices. Refuse instead.
      //
      // Compared on `internalNameKey`, the SAME key the existence check and 141's unique index
      // use — so "Tummy Time", "tummy  time" and "Tummy Time " collide here exactly as they
      // would in the database. Comparing raw-lowercase (as this did before) let a spacing or
      // curly-apostrophe variant through to become a duplicate row.
      const key = internalNameKey(name);
      const first = seen.get(key);
      if (first !== undefined) {
        errors.push({
          row,
          field: "internal_name",
          message: `"${name}" is already row ${first} of this sheet — internal_name is the import's key and must be unique within it (compared ignoring case, spacing and quote style)`,
        });
      } else {
        seen.set(key, row);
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
 * ⚠ `existing` IS KEYED BY `internalNameKey`, NOT BY THE RAW TITLE — build it with
 * `indexExistingByKey`. Keying it raw is what let a re-import duplicate a track: a title
 * differing only in case, internal spacing or quote style missed the lookup and was created
 * again. The key here, the key in the payload's own duplicate check, and 141's unique index are
 * all the same function, so the three cannot disagree about what "already there" means.
 *
 * The STORED `internal_name` is the canonical form (quotes folded, whitespace tidied, case
 * preserved) — so what the database holds is what the next import will compare against.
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
  // Rows of THIS payload already planned for creation, so two spacing variants inside one sheet
  // cannot both be queued. validateImportPayload refuses that case outright, but planImport is
  // exported and tested on its own, and a planner that can emit a self-conflicting batch is a
  // trap for the next caller.
  const planned = new Set<string>();

  for (const l of lessons) {
    const internal_name = canonicalInternalName(l.internal_name);
    const key = internalNameKey(internal_name);
    const already = existing.get(key);
    if (already) {
      exists.push({ internal_name, lesson_id: already });
      continue;
    }
    if (planned.has(key)) continue;
    planned.add(key);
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

/** The lesson-count block every import response carries, dry run and real alike. */
export type ImportLessonCounts = {
  /** The target track's lessons BEFORE this import. A track being created is { live: 0, archived: 0 }. */
  lessons_before: { live: number; archived: number };
  /** What this import did, or would do. */
  created: number;
  /**
   * Rows matched to an existing lesson and therefore skipped.
   *
   * ⚠ NAMED `exists_matched`, NOT `exists`. The response has carried an `exists` field since the
   * import shipped and it is an ARRAY of `{ internal_name, lesson_id }` that the live CMS reads.
   * Adding a NUMBER called `exists` would have silently overwritten it (TypeScript caught it as
   * TS2783). Responses only grow and existing fields keep their meaning — so the array keeps the
   * name and the count takes a new one.
   */
  exists_matched: number;
  /** The target track's LIVE lessons after this import. On a dry run, the expected value. */
  lessons_after: { live: number };
};

/**
 * PURE. The counts block, from the before-state and the plan.
 *
 * `lessons_after.live` is `before.live + created` — archived rows are untouched by an import, and
 * a matched row is skipped rather than revived, so neither moves the live count. Stated as
 * arithmetic in one tested place because the dry run has to PREDICT it and the real run has to
 * REPORT it, and those two numbers disagreeing is exactly the bug a preview exists to prevent.
 */
export function importLessonCounts(args: {
  before: { live: number; archived: number };
  created: number;
  exists: number;
}): ImportLessonCounts {
  return {
    lessons_before: { live: args.before.live, archived: args.before.archived },
    created: args.created,
    exists_matched: args.exists,
    lessons_after: { live: args.before.live + args.created },
  };
}
