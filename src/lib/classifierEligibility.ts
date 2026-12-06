// tracks.classifier_eligible (migration 143) — THE SINGLE DOOR the classifier reads through.
//
// WHY: `POST /classify-update` may only propose tracks that `assembleCatalog()` returns, because
// `applyGate` drops any proposal whose track_id is not in that catalogue
// (src/routes/classifyUpdate.ts:161-163). So excluding a track HERE excludes it from classification
// completely — there is no second path. onward's demo catalogue contains two tracks that must never
// be auto-added, "When Mood Is Low" and "Facing a Recurrence" (docs/FINDINGS-onward-freetext.md §4,
// Mark 2026-12-06); migration onward/008 sets their flag false.
//
// NOT ARCHIVAL. An archived track is hidden from the CMS and the app (invariant 6); an ineligible
// track stays fully visible and a human can still add it by hand. Two different properties.
//
// THIS FILE IS PURE — no supabase, no DOMAIN import, nothing with a side effect — so the
// fall-back decision below is unit-tested rather than inferred. The query itself lives in
// classifyCatalog.ts, which passes it in as `fetch`.

export const CLASSIFIER_ELIGIBLE_COLUMN = "classifier_eligible";

export type CatalogTrackRow = { id: string; track_name: string | null; description: string | null };
export type TrackQueryError = { code?: string | null; message?: string | null } | null | undefined;
export type TrackFetchResult = { data: CatalogTrackRow[] | null; error: TrackQueryError };

/** One attempt at the track query. `eligibleOnly` adds the classifier_eligible filter. */
export type TrackFetch = (opts: { eligibleOnly: boolean }) => Promise<TrackFetchResult>;

// Codes that mean "that column isn't there": 42703 is Postgres undefined_column, which is what
// PostgREST surfaces for an unknown column in a filter; PGRST204 is newer PostgREST's own
// "column not found". Same shape as TABLE_MISSING_CODES in domainCheck.ts, and the same reason.
export const MISSING_COLUMN_CODES = ["42703", "PGRST204"] as const;

/**
 * Is this error "migration 143 has not been applied on this project yet"?
 *
 * Deliberately narrow: a recognised code, OR a codeless error whose message names THIS column as
 * not existing. Anything else must propagate — a connection failure or a permission error must not
 * be mistaken for a missing column and silently drop the filter.
 */
export function isMissingClassifierEligibleColumn(error: TrackQueryError): boolean {
  if (!error) return false;
  const code = typeof error.code === "string" ? error.code.trim() : "";
  const msg = typeof error.message === "string" ? error.message : "";
  if ((MISSING_COLUMN_CODES as readonly string[]).includes(code)) return true;
  if (code) return false; // a DIFFERENT code is a different problem
  const m = msg.toLowerCase();
  return m.includes(CLASSIFIER_ELIGIBLE_COLUMN) && m.includes("does not exist");
}

/**
 * Load the classifier's track rows, filtered to eligible ones.
 *
 * TOLERATES THE OLD SCHEMA (CLAUDE.md "Migration first, then code"): a push deploys immediately
 * while 143 is applied by hand afterwards, project by project. If the column is not there yet this
 * warns LOUDLY and retries unfiltered, so classification keeps working exactly as it did before
 * 143 instead of 500ing on every call. The warning is the signal that the guard is not yet in
 * force on that project.
 */
export async function loadCatalogTracks(
  fetch: TrackFetch,
  warn: (message: string) => void = console.warn
): Promise<CatalogTrackRow[]> {
  const filtered = await fetch({ eligibleOnly: true });
  if (!filtered.error) return filtered.data ?? [];

  if (!isMissingClassifierEligibleColumn(filtered.error)) {
    throw new Error(`Failed to load tracks: ${filtered.error.message ?? "unknown error"}`);
  }

  warn(
    `[classify_catalog] tracks.${CLASSIFIER_ELIGIBLE_COLUMN} does not exist on this project yet ` +
      `(migration 143 not applied) — loading the catalogue UNFILTERED for this call. Until 143 is ` +
      `applied here, EVERY unarchived track is proposable, including any meant to be excluded.`
  );

  const unfiltered = await fetch({ eligibleOnly: false });
  if (unfiltered.error) {
    throw new Error(`Failed to load tracks: ${unfiltered.error.message ?? "unknown error"}`);
  }
  return unfiltered.data ?? [];
}
