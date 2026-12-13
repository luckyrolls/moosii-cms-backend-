// Pure helpers for the track-intro routes (migration 148; api-contract.md §16).

// The same limits as the CHECKs on track_intros. Counted in code points, as char_length() does:
// "👶".length is 2 in JavaScript and 1 in Postgres.
export const TITLE_MAX = 80;
export const BODY_MAX = 1500;

export type IntroInput = { title: string; body: string };

// Both fields are trimmed, so blank text is refused rather than stored as a one-space title.
export function parseIntroBody(
  raw: unknown
): { ok: true; value: IntroInput } | { ok: false; message: string } {
  const b = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const problems: string[] = [];
  const read = (field: "title" | "body", max: number): string => {
    const v = b[field];
    if (typeof v !== "string") { problems.push(`${field} is required and must be a string`); return ""; }
    const t = v.trim();
    const n = [...t].length;
    if (n < 1 || n > max) problems.push(`${field} must be 1-${max} characters (got ${n})`);
    return t;
  };
  const title = read("title", TITLE_MAX);
  const body = read("body", BODY_MAX);
  return problems.length ? { ok: false, message: problems.join("; ") } : { ok: true, value: { title, body } };
}

export type DbError = { code?: string | null; hint?: string | null; message?: string | null };

// The functions' refusals carry a stable HINT, which is also the error code the CMS switches on
// (the 126/127 convention).
const REFUSALS: Record<string, { status: number; message: string }> = {
  track_not_found:              { status: 404, message: "No such track." },
  track_intro_missing:          { status: 409, message: "This track has no intro to approve. Save one first." },
  track_intro_already_approved: { status: 409, message: "This track's intro is already approved." },
  track_intro_actor_required:   { status: 403, message: "An authenticated actor is required." },
};

// PUSH = DEPLOY, and the migrations are applied later, project by project. A 503 that says so beats
// a 500 that looks like a fault. Two windows:
//   * before 148: the table (42P01 / PGRST205) or a function (42883 / PGRST202) is absent;
//   * between 148 and 149: approving fails on the audit table's entity_type CHECK, which rolls the
//     approval back with it.
function isMigrationPending(e: DbError): boolean {
  if (["42P01", "PGRST205", "42883", "PGRST202"].includes(e.code ?? "")) return true;
  return e.code === "23514" && /content_approvals_entity_type_check/.test(e.message ?? "");
}

// Anything unrecognised returns null: the caller keeps its 500.
export function mapTrackIntroError(
  e: DbError | null | undefined
): { status: number; code: string; message: string } | null {
  if (!e) return null;
  const hit = e.hint ? REFUSALS[e.hint] : undefined;
  if (hit) return { status: hit.status, code: e.hint!, message: hit.message };
  if (isMigrationPending(e)) {
    return {
      status: 503,
      code: "track_intros_not_available",
      message: "Track intros are not fully set up on this project yet (migrations 148 and 149). Nothing was changed.",
    };
  }
  return null;
}
