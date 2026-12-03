// ---------------------------------------------------------------------------
// The import's lesson-identity rules. PURE — no database, no I/O.
//
// WHY THIS EXISTS. `internal_name` is the import's stable key: the sheet's Short Title, never
// rewritten by the titles job (unlike `lesson_name`). Migration 134 made it unique per track
// among live lessons. But the route compared the RAW strings, so a title differing only in case,
// in internal spacing, or in which kind of apostrophe Excel autocorrected it to was a DIFFERENT
// key — it missed the existence check AND missed 134's index, and the import silently created a
// second copy of a lesson that was already there.
//
// So there are two forms of a title, and the difference matters:
//
//   * canonicalInternalName() — what gets STORED. Cleaned up (quotes unified, whitespace tidied)
//     but CASE PRESERVED, because the curator's capitalisation is theirs and shows in the CMS.
//   * internalNameKey()       — what gets COMPARED, by the route and by the unique index.
//     canonical + lowercased.
//
// ⚠ THE SQL INDEX MUST AGREE WITH `internalNameKey`, CHARACTER FOR CHARACTER.
// Migration 141 creates:
//
//   CREATE UNIQUE INDEX lessons_track_internal_name_norm_uq
//     ON public.lessons (track_id, (
//       lower(regexp_replace(btrim(translate(internal_name, <FROM>, <TO>)), '[[:space:]]+', ' ', 'g'))
//     ))
//    WHERE internal_name IS NOT NULL AND archived_at IS NULL;
//
// with <FROM>/<TO> exactly the pairs in QUOTE_FOLD below, in that order. If you change the
// folding here you MUST reindex, or the database and the code will disagree about which titles
// collide — and they disagree SILENTLY.
//
// THE SAFE DIRECTION OF DISAGREEMENT, since perfect agreement cannot be compiler-checked:
// this code must be at least as aggressive as the index, never less. If the code folds two
// titles together that the index keeps apart, the row is reported as `exists` and skipped — a
// missed insert, visible in the response. If the INDEX folds two the code keeps apart, the code
// inserts and the database raises 23505, failing the whole import. So every character the SQL
// folds is folded here too, explicitly, rather than leaning on JS `\s` being a superset of
// POSIX `[[:space:]]` (it is — but NBSP is folded by name below so the two never drift).
// ---------------------------------------------------------------------------

/**
 * Characters Excel, Word and Google Sheets substitute into a typed title, folded to their ASCII
 * equivalent. Each entry is [from, to] and MUST appear in the migration's `translate()` in this
 * order. NBSP is here rather than left to the whitespace pass so SQL and JS agree exactly.
 */
export const QUOTE_FOLD: ReadonlyArray<readonly [string, string]> = [
  ["’", "'"], // ’ right single quote — Excel's autocorrect for an apostrophe
  ["‘", "'"], // ‘ left single quote
  ["‛", "'"], // ‛ single high-reversed-9
  ["′", "'"], // ′ prime (pasted from a units column)
  ["`", "'"], // ` backtick
  ["“", '"'], // “ left double quote
  ["”", '"'], // ” right double quote
  ["„", '"'], // „ double low-9
  ["″", '"'], // ″ double prime
  [" ", " "], // NBSP — pasted from a web page, invisible, and not POSIX [[:space:]]
];

/** The `from` and `to` arguments for the migration's `translate()`, derived from ONE list so the
 *  SQL in 141 and the folding here cannot drift apart. Printed by the migration's own comment. */
export const QUOTE_FOLD_FROM = QUOTE_FOLD.map(([f]) => f).join("");
export const QUOTE_FOLD_TO = QUOTE_FOLD.map(([, t]) => t).join("");

/**
 * PURE. The form of a title that gets WRITTEN: quote variants folded, whitespace runs collapsed
 * to one space, ends trimmed. Case is preserved on purpose — it is the curator's.
 *
 * Order is `translate` → `trim` → collapse, matching the SQL exactly. (Folding NBSP first is
 * what lets the collapse see it as whitespace at all.)
 */
export function canonicalInternalName(raw: string): string {
  let s = raw;
  for (const [from, to] of QUOTE_FOLD) {
    s = s.split(from).join(to);
  }
  // Collapse every whitespace run to a single space, then trim. `\s` here is a superset of the
  // SQL's `[[:space:]]`, and the one character that differs in practice (NBSP) is already folded
  // to a plain space above — so the two agree.
  return s.replace(/\s+/g, " ").trim();
}

/**
 * PURE. The form of a title that gets COMPARED — by the route's existence check and by 141's
 * unique index. `canonicalInternalName` lowercased.
 *
 * Returns "" for a title that is empty or whitespace-only. A caller must refuse such a row
 * BEFORE keying on it (validateImportPayload does), because "" is not an identity.
 */
export function internalNameKey(raw: string): string {
  return canonicalInternalName(raw).toLowerCase();
}

/**
 * PURE. Build the comparison map the import's planner needs, from whatever rows the database
 * returned. Keyed by `internalNameKey`, so a case or spacing variant finds its existing row.
 *
 * COLLISIONS AMONG EXISTING ROWS: 141's index makes them impossible going forward, but rows
 * written before it existed may still collide (nothing is deleted to install it). First wins and
 * the loser is reported, so the caller can say so rather than silently picking one.
 */
export function indexExistingByKey(
  rows: ReadonlyArray<{ id: string; internal_name: string | null }>
): { byKey: Map<string, string>; collisions: Array<{ key: string; kept: string; also: string }> } {
  const byKey = new Map<string, string>();
  const collisions: Array<{ key: string; kept: string; also: string }> = [];

  for (const r of rows) {
    if (typeof r.internal_name !== "string") continue;
    const key = internalNameKey(r.internal_name);
    if (key === "") continue; // blank handle: holds no identity, cannot be matched against
    const kept = byKey.get(key);
    if (kept !== undefined) {
      collisions.push({ key, kept, also: r.id });
      continue;
    }
    byKey.set(key, r.id);
  }

  return { byKey, collisions };
}
