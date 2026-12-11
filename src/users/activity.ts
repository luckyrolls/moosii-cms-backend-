// GET /users/:user_id/activity — the PURE half (api-contract §14a). The CMS User Inspector's
// Activity panel: one user's app-activity timeline out of `user_activity_events` (migration 146),
// newest first, with the completion of each opened item resolved alongside it.
//
// READ-ONLY, AND DELIBERATELY ISOLATED. This module and src/users/activityDb.ts are the ONLY
// readers of user_activity_events in the backend. It MUST NOT be imported by, or feed, the
// classifier (src/classify/*), distress or symptom detection, or any MLP input
// (src/mlp/*, src/jobs/handlers/rebuildMlp.ts) — the table records that a screen was opened and
// nothing a person wrote, and migration 146's table comment says the same. It is an inspector
// surface only: no writes, no job, no derived state.

import { isUuid } from "../facts/validate";

export const ACTIVITY_LIMIT_DEFAULT = 100;
export const ACTIVITY_LIMIT_MAX = 500;

// active_days_30 counts distinct UTC calendar days inside this window.
export const ACTIVE_DAYS_WINDOW_DAYS = 30;
const DAY_MS = 86_400_000;

// A hard ceiling on the rows fetched to count active days. The answer saturates at 30, and the
// 30-minute app_open rule caps app opens at ~1,440 in a 30-day window, so this is far above any
// real member; it exists so one pathological user cannot pull an unbounded page into memory. If a
// user ever hit it the count could only UNDER-report (the oldest rows in the window are the ones
// dropped) — stated in the contract rather than hidden.
export const ACTIVE_DAYS_SCAN_MAX = 5000;

// The three types migration 146's CHECK allows. Passed through verbatim from the row: the CHECK is
// the authority, and a type added there later must reach the CMS unchanged rather than be dropped.
export type ActivityEventType = "app_open" | "lesson_open" | "questionnaire_open";

// One row of user_activity_events with its item embedded. `lesson` / `questionnaire` can only be
// null when the matching id is null (both FKs are ON DELETE CASCADE, so the item cannot be missing
// while the event survives) — handled anyway so a shape surprise degrades to a null name.
export type ActivityEventRaw = {
  id: string;
  event_type: string;
  occurred_at: string;
  platform: string | null;
  app_version: string | null;
  lesson_id: string | null;
  questionnaire_id: string | null;
  lesson: { lesson_name: string | null; kind: string | null } | null;
  questionnaire: { questionnaire_name: string | null; kind: string | null } | null;
};

// completed_items, matched on (item_type, item_id) — the key questionnaireStatus.ts and
// rebuildMlp.ts already use, NOT the lesson_id / questionnaire_id columns (Mark, 2026-12-11). They
// agree on every live row today; one key for every reader is what keeps them agreeing.
export type CompletionRaw = { item_type: string | null; item_id: string | null; created_at: string };

export type ActivityItem = {
  type: "lesson" | "questionnaire";
  id: string;
  name: string | null;
  kind: string | null;
};

export type ActivityEvent = {
  id: string;
  event_type: string;
  occurred_at: string;
  platform: string | null;
  app_version: string | null;
  item: ActivityItem | null;
  completed_at: string | null;
  completed_before: boolean;
};

export type ActivityResponse = {
  user_id: string;
  last_active_at: string | null;
  active_days_30: number;
  total_events: number;
  truncated: boolean;
  events: ActivityEvent[];
};

// ---------------------------------------------------------------- the pure helpers

// ?limit= — absent is the default, anything else must be an integer in 1..ACTIVITY_LIMIT_MAX. No
// coercion: "100abc", "1e2", "12.0" and an empty string are all refused, so a typo in the CMS
// becomes a named 400 instead of a silently different page size.
export function parseActivityLimit(
  raw: unknown
): { ok: true; limit: number } | { ok: false; message: string } {
  if (raw === undefined) return { ok: true, limit: ACTIVITY_LIMIT_DEFAULT };
  const bad = {
    ok: false as const,
    message: `limit must be an integer between 1 and ${ACTIVITY_LIMIT_MAX}`,
  };
  if (typeof raw !== "string" || !/^[0-9]+$/.test(raw)) return bad;
  const n = Number(raw);
  if (!Number.isSafeInteger(n) || n < 1 || n > ACTIVITY_LIMIT_MAX) return bad;
  return { ok: true, limit: n };
}

// The UTC calendar day of a timestamp. Via Date, NOT a slice of the string: PostgREST returns
// timestamptz with an offset, and slicing would read the date in whatever offset that string
// carries. The contract says UTC, so this is UTC.
export function utcDay(iso: string): string {
  return new Date(iso).toISOString().slice(0, 10);
}

export function activeDaysSince(now: Date): string {
  return new Date(now.getTime() - ACTIVE_DAYS_WINDOW_DAYS * DAY_MS).toISOString();
}

// Distinct UTC calendar days among the given timestamps. Filters the window again (the query
// already does) so the rule is one testable function; an unparseable timestamp is ignored rather
// than counted as a day.
export function activeDays(timestamps: string[], now: Date): number {
  const since = Date.parse(activeDaysSince(now));
  const days = new Set<string>();
  for (const t of timestamps) {
    const ms = Date.parse(t);
    if (!Number.isFinite(ms) || ms < since) continue;
    days.add(utcDay(t));
  }
  return days.size;
}

export function completionKey(itemType: string, itemId: string): string {
  return `${itemType}:${itemId}`;
}

// The item an event points at, or null for app_open (and for any event whose id is missing, which
// migration 146's item_matches_type CHECK makes impossible).
export function itemOf(row: ActivityEventRaw): ActivityItem | null {
  if (row.event_type === "lesson_open" && row.lesson_id) {
    return {
      type: "lesson",
      id: row.lesson_id,
      name: row.lesson?.lesson_name ?? null,
      kind: row.lesson?.kind ?? null,
    };
  }
  if (row.event_type === "questionnaire_open" && row.questionnaire_id) {
    return {
      type: "questionnaire",
      id: row.questionnaire_id,
      name: row.questionnaire?.questionnaire_name ?? null,
      kind: row.questionnaire?.kind ?? null,
    };
  }
  return null;
}

// (item_type:item_id) -> that item's completion moments, ascending. Rows missing either key are
// dropped: they cannot be matched to an item, and guessing would attach someone's completion to
// the wrong row.
export function indexCompletions(rows: CompletionRaw[]): Map<string, Array<{ ms: number; iso: string }>> {
  const index = new Map<string, Array<{ ms: number; iso: string }>>();
  for (const r of rows) {
    if (!r.item_type || !r.item_id) continue;
    const ms = Date.parse(r.created_at);
    if (!Number.isFinite(ms)) continue;
    const key = completionKey(r.item_type, r.item_id);
    const list = index.get(key);
    if (list) list.push({ ms, iso: r.created_at });
    else index.set(key, [{ ms, iso: r.created_at }]);
  }
  for (const list of index.values()) list.sort((a, b) => a.ms - b.ms);
  return index;
}

// completed_at — the EARLIEST completion at or after this open (so a re-read shows the completion
// that followed it, not the one that preceded it).
// completed_before — a completion strictly BEFORE this open exists, i.e. this open is a re-read or
// a repeat of a recurring check-in.
// A completion at the same instant as the open counts as AT OR AFTER, never before.
export function resolveCompletion(
  item: ActivityItem | null,
  occurredAt: string,
  index: Map<string, Array<{ ms: number; iso: string }>>
): { completed_at: string | null; completed_before: boolean } {
  if (!item) return { completed_at: null, completed_before: false };
  const list = index.get(completionKey(item.type, item.id));
  if (!list?.length) return { completed_at: null, completed_before: false };
  const openedMs = Date.parse(occurredAt);
  if (!Number.isFinite(openedMs)) return { completed_at: null, completed_before: false };
  const at = list.find((c) => c.ms >= openedMs);
  return {
    completed_at: at?.iso ?? null,
    completed_before: list.some((c) => c.ms < openedMs),
  };
}

// Newest first, id descending as the tie-break so a page is stable when two events share a
// timestamp. Sorted here as well as in the query, so the order is one testable rule.
export function toActivityEvents(rows: ActivityEventRaw[], completions: CompletionRaw[]): ActivityEvent[] {
  const index = indexCompletions(completions);
  return [...rows]
    .sort((a, b) => Date.parse(b.occurred_at) - Date.parse(a.occurred_at) || (a.id < b.id ? 1 : -1))
    .map((r) => {
      const item = itemOf(r);
      return {
        id: r.id,
        event_type: r.event_type,
        occurred_at: r.occurred_at,
        platform: r.platform ?? null,
        app_version: r.app_version ?? null,
        item,
        ...resolveCompletion(item, r.occurred_at, index),
      };
    });
}

// ---------------------------------------------------------------- the data the route needs

export type ActivityDeps = {
  // auth.users, not public."user" — the table's FK target, and the only check that does not 404 a
  // signed-in parent who has no profile row (CLAUDE.md's data-model note; 146's user_id comment).
  userExists(userId: string): Promise<boolean>;
  countEvents(userId: string): Promise<number>;
  // Newest first, at most `limit`, with the lesson / questionnaire embedded.
  listEvents(userId: string, limit: number): Promise<ActivityEventRaw[]>;
  // occurred_at only, for events at or after `sinceIso`, capped at ACTIVE_DAYS_SCAN_MAX.
  listWindowTimestamps(userId: string, sinceIso: string): Promise<string[]>;
  // completed_items for this user, restricted to the items on the page.
  listCompletions(userId: string, items: ActivityItem[]): Promise<CompletionRaw[]>;
};

// null means "no such user" -> 404. A user who exists with no events is a 200 with an empty list
// and last_active_at null, never a 404.
export async function assembleActivity(
  userId: string,
  limit: number,
  deps: ActivityDeps,
  now: () => Date = () => new Date()
): Promise<ActivityResponse | null> {
  // A malformed id cannot name a user, so it is the 404 and not a 400: decided here, before any
  // query, so a stray string never reaches Postgres as a 22P02 and surfaces as a 500.
  if (!isUuid(userId)) return null;
  if (!(await deps.userExists(userId))) return null;

  // ONE instant for the whole response: the window the query asks for and the window the count
  // re-filters by have to be the same one, or an event on the boundary could fall between them.
  const at = now();

  const [total, rows] = await Promise.all([deps.countEvents(userId), deps.listEvents(userId, limit)]);

  const items = rows.map(itemOf).filter((i): i is ActivityItem => i !== null);
  const [timestamps, completions] = await Promise.all([
    deps.listWindowTimestamps(userId, activeDaysSince(at)),
    items.length ? deps.listCompletions(userId, items) : Promise.resolve([] as CompletionRaw[]),
  ]);

  const events = toActivityEvents(rows, completions);

  return {
    user_id: userId,
    // max(occurred_at) over ALL the user's events: the page is newest-first, so its first row IS
    // that maximum whatever the limit — no second query, and no disagreement between the two.
    last_active_at: events[0]?.occurred_at ?? null,
    active_days_30: activeDays(timestamps, at),
    total_events: total,
    truncated: total > events.length,
    events,
  };
}
