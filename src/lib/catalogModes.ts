// Pure helpers for the catalog-mode routes (migration 128). Everything here is decidable without
// a database, so it is unit-tested on its own; the routes only orchestrate.

export const CATALOG_MODES = ["live", "mem", "mdm"] as const;
export type CatalogMode = (typeof CATALOG_MODES)[number];

// 'legacy' is a GROUP but never a MODE: it is the group a mode switch must never touch.
export const TRACK_GROUPS = [...CATALOG_MODES, "legacy"] as const;
export type TrackGroup = (typeof TRACK_GROUPS)[number];

// 128's HINTs -> HTTP. Anything not listed is not a refusal we recognise and must surface as a
// 500, not be silently flattened into a 4xx.
export const CATALOG_REFUSALS: Record<string, { status: number; code: string }> = {
  cross_group_link: { status: 409, code: "cross_group_link" },
  catalog_mode_not_permitted: { status: 403, code: "catalog_mode_not_permitted" },
  bad_mode: { status: 400, code: "bad_mode" },
  bad_group: { status: 400, code: "bad_group" },
};

export function mapCatalogError(error: unknown): { status: number; code: string; message: string } | null {
  const hint = (error as { hint?: unknown } | null)?.hint;
  if (typeof hint !== "string") return null;
  const mapped = CATALOG_REFUSALS[hint];
  if (!mapped) return null;
  const message = (error as { message?: unknown }).message;
  return { ...mapped, message: typeof message === "string" ? message : mapped.code };
}

// The pre-apply window: 128 is pushed before it is applied (migration first, then code — but a
// deploy can land either side of an apply), so the routes must say "not yet" rather than 500.
const MIGRATION_PENDING_CODES = new Set(["PGRST202", "42883", "PGRST204", "42703", "42P01"]);

export function isMigrationPendingError(error: unknown): boolean {
  const e = error as { code?: unknown; message?: unknown } | null;
  if (typeof e?.code === "string" && MIGRATION_PENDING_CODES.has(e.code)) return true;
  const msg = typeof e?.message === "string" ? e.message.toLowerCase() : "";
  return (
    msg.includes("switch_catalog_mode") ||
    msg.includes("set_track_group") ||
    msg.includes("current_catalog_mode") ||
    msg.includes("catalog_mode_switches") ||
    msg.includes("test_group")
  );
}

export function isSuperAdmin(user: { role?: string | null } | undefined | null): boolean {
  return user?.role === "super_admin";
}

export function parseMode(value: unknown): CatalogMode | null {
  return typeof value === "string" && (CATALOG_MODES as readonly string[]).includes(value)
    ? (value as CatalogMode)
    : null;
}

export function parseGroup(value: unknown): TrackGroup | null {
  return typeof value === "string" && (TRACK_GROUPS as readonly string[]).includes(value)
    ? (value as TrackGroup)
    : null;
}

export type SwitchResult = {
  mode: CatalogMode;
  previous_mode: CatalogMode | null;
  changed: boolean;
  tracks_archived: number;
  tracks_unarchived: number;
};

// switch_catalog_mode's jsonb, validated. Anything malformed is treated as a failure rather than
// coerced, because the caller uses `changed` to decide whether to trigger a rebuild of every plan.
export function interpretSwitchResult(data: unknown): SwitchResult | null {
  const d = data as Record<string, unknown> | null;
  const mode = parseMode(d?.mode);
  if (!mode || typeof d?.changed !== "boolean") return null;
  const prev = d.previous_mode === null ? null : parseMode(d.previous_mode);
  if (d.previous_mode !== null && !prev) return null;
  const archived = d.tracks_archived;
  const unarchived = d.tracks_unarchived;
  if (typeof archived !== "number" || typeof unarchived !== "number") return null;
  return { mode, previous_mode: prev, changed: d.changed, tracks_archived: archived, tracks_unarchived: unarchived };
}

export type RetagResult = {
  found: boolean;
  track_id?: string;
  test_group?: TrackGroup;
  previous_group?: TrackGroup;
  changed?: boolean;
  archived?: boolean;
  mode_archived?: boolean;
};

export function interpretRetagResult(data: unknown): RetagResult | null {
  const d = data as Record<string, unknown> | null;
  if (typeof d?.found !== "boolean") return null;
  if (!d.found) return { found: false };
  const group = parseGroup(d.test_group);
  if (!group || typeof d.archived !== "boolean" || typeof d.mode_archived !== "boolean") return null;
  return {
    found: true,
    track_id: typeof d.track_id === "string" ? d.track_id : undefined,
    test_group: group,
    previous_group: parseGroup(d.previous_group) ?? undefined,
    changed: typeof d.changed === "boolean" ? d.changed : undefined,
    archived: d.archived,
    mode_archived: d.mode_archived,
  };
}

// A mode switch rewrites which tracks are visible, so EVERY plan is stale until the rebuild runs.
// A no-op switch changes nothing and must not trigger one — an unnecessary scope:all rebuild
// would also coalesce a real one that happened to be queued behind it.
export function shouldRebuildAfterSwitch(result: SwitchResult): boolean {
  return result.changed;
}

// A retag only matters to plans if it changed the group — and therefore possibly the archival.
export function shouldRebuildAfterRetag(result: RetagResult): boolean {
  return result.found === true && result.changed === true;
}

// ---------------------------------------------------------------------------
// THE SAME-GROUP RULE (TM4, migration 128), checked in TypeScript so a caller can be refused
// BEFORE it spends an LLM call.
//
// A questionnaire may only point at tracks in its OWN group. The database enforces it with
// statement-level AFTER triggers calling assert_no_cross_group_links() — correct, but it fires
// on the questionnaire_response INSERT, which in generate_questionnaire is the LAST write of
// four and happens AFTER the model has been called and paid for. Mark's run on 2026-11-30 died
// exactly there: "questionnaire 'Adoption Readiness' (mem) -> track 'Adoption' (live)".
//
// This is the same rule, read ahead of time. The database remains the authority.
// ---------------------------------------------------------------------------

export type TrackGroupRef = {
  id: string;
  track_name?: string | null;
  test_group?: string | null;
  /** Archival, for callers that gate on it as well as the group (the check-in precondition).
   *  Both optional: the scored branch loads only the group and must keep compiling. */
  archived_at?: string | null;
  mode_archived?: boolean | null;
};

/**
 * PURE. Returns null when the two tracks may be linked, or a description of the violation.
 * A missing/unknown `test_group` is NOT treated as a match: 128 made the column NOT NULL, so
 * a null here means the row was not loaded, and guessing would hide the very error this
 * exists to surface early.
 */
export function crossGroupLink(
  host: TrackGroupRef,
  target: TrackGroupRef
): { host_group: string; target_group: string } | null {
  const h = host.test_group ?? null;
  const t = target.test_group ?? null;
  if (h !== null && t !== null && h === t) return null;
  return { host_group: h ?? "(unknown)", target_group: t ?? "(unknown)" };
}

/**
 * PURE. The same rule for a check-in, which has MANY targets instead of one: every supplied
 * track, and every track a supplied tag expands to, must sit in the host's group. Returns the
 * offenders (empty = clean), each named so the refusal can say which one is wrong — with N
 * targets, "one of them is cross-group" is not an actionable message.
 *
 * A tag that maps to NO track cannot violate anything (the DB guard expands tags through
 * track_tag_map, so an unmapped tag contributes no link) — callers pass its expansion, which
 * is then simply empty.
 */
export function crossGroupTargets(
  host: TrackGroupRef,
  targets: readonly (TrackGroupRef & { via_tag?: string | null })[]
): Array<{ target_id: string; target_name: string; target_group: string; via_tag: string | null }> {
  const h = host.test_group ?? null;
  const bad: Array<{ target_id: string; target_name: string; target_group: string; via_tag: string | null }> = [];
  for (const t of targets) {
    const g = t.test_group ?? null;
    if (h !== null && g !== null && h === g) continue;
    bad.push({
      target_id: t.id,
      target_name: t.track_name ?? t.id,
      target_group: g ?? "(unknown)",
      via_tag: t.via_tag ?? null,
    });
  }
  return bad;
}
