// ---------------------------------------------------------------------------
// Describing a database error so the message is worth reading. PURE.
//
// WHY THIS EXISTS. Across the handlers the pattern was:
//
//     if (insertErr || !row) throw new Error(`Failed to insert …: ${insertErr?.message}`);
//
// which printed the literal word **undefined** in two DIFFERENT situations it could not tell
// apart, and threw away everything useful in between:
//
//   1. `insertErr` exists but carries no `message`. That is what a FETCH-LEVEL failure looks
//      like — a dropped socket, an aborted request, DNS — and it also discards `code`,
//      `details` and `hint`, which supabase-js does populate for anything the server answered.
//   2. `insertErr` is null and the query simply returned NO ROW. A genuinely different fault,
//      reported identically.
//
// On 2026-12-01 a live image batch lost two slots to
// `Failed to insert content_images row: undefined`, and nobody could say which of those two
// had happened, let alone why. A message that names neither the constraint nor the network is
// not an error report; it is a shrug.
// ---------------------------------------------------------------------------

/** The shape supabase-js / PostgREST errors arrive in. Every field optional on purpose: the
 *  whole point is that real failures turn up with some of them missing. */
export type DbErrorLike =
  | {
      message?: string | null;
      code?: string | null;
      details?: string | null;
      hint?: string | null;
    }
  | null
  | undefined;

/**
 * PURE. One sentence describing what went wrong, with every fact the error actually carried.
 *
 * Call it in place of `err?.message` wherever a query's error is reported:
 *
 *     if (insertErr || !row) throw new Error(`Failed to insert X: ${describeDbError(insertErr)}`);
 *
 * It never returns an empty string and never returns "undefined", so the caller's message is
 * always a complete sentence.
 */
export function describeDbError(err: DbErrorLike): string {
  if (err === null || err === undefined) {
    // The `|| !row` half of the guard fired on its own: the query SUCCEEDED and returned
    // nothing. Naming that is the whole difference between "the row is missing" and "the write
    // failed", which are fixed in different places.
    return "the query reported no error but returned no row (nothing matched, or the insert was silently filtered)";
  }

  const parts: string[] = [];
  const code = str(err.code);
  const details = str(err.details);
  const hint = str(err.hint);
  if (code) parts.push(`code=${code}`);
  if (details) parts.push(`details=${details}`);
  if (hint) parts.push(`hint=${hint}`);

  const message = str(err.message);
  if (message) {
    return parts.length > 0 ? `${message} (${parts.join("; ")})` : message;
  }

  if (parts.length > 0) {
    // A server-side failure whose message did not survive. The code is usually enough to
    // identify it (23505 unique, 23503 FK, 23514 check, 42501 RLS).
    return `an error with no message (${parts.join("; ")})`;
  }

  // Nothing at all: no message, no code, no details, no hint. This is what a transport failure
  // looks like, and saying so points the reader at the network rather than at their SQL.
  return (
    "an error object carrying no message, code, details or hint — typically a transport-level " +
    "failure (dropped socket, aborted request, DNS), not a rejected statement"
  );
}

function str(v: unknown): string {
  if (typeof v !== "string") return "";
  const s = v.trim();
  return s;
}
