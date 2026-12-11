import { supabase } from "../supabase";
import {
  ACTIVE_DAYS_SCAN_MAX,
  type ActivityDeps,
  type ActivityEventRaw,
  type ActivityItem,
  type CompletionRaw,
} from "./activity";

// Real deps for GET /users/:user_id/activity (api-contract §14a): the service-role client reading
// user_activity_events directly. The table is RLS-on with NO policy and the client roles hold no
// table privilege (migration 146), so the backend's own credentials are the only way to read it —
// and no new grant is needed or wanted. EVERY query here is a SELECT.
//
// THIS AND src/users/activity.ts ARE THE ONLY READERS OF user_activity_events. Do not import
// either from the classifier, distress or symptom detection, or any MLP input.

function fail(what: string, error: { message: string }): never {
  throw new Error(`${what} failed: ${error.message}`);
}

export const activityDbDeps: ActivityDeps = {
  async userExists(userId) {
    // auth.users via the admin API, the same existence check seedFacts.ts uses — NOT public."user",
    // which does not cover an app parent with no profile row.
    //
    // A 4xx means the id names nobody; anything else (a 5xx, or a fetch failure, which carries
    // status 0) is a FAILED LOOKUP and is thrown, so an outage is a 500 and never a quiet 404
    // claiming the member does not exist.
    const { data, error } = await supabase.auth.admin.getUserById(userId);
    if (!error) return !!data?.user;
    const status = (error as { status?: number }).status;
    if (typeof status === "number" && status >= 400 && status < 500) return false;
    fail("auth.users lookup", error);
  },

  async countEvents(userId) {
    const { count, error } = await supabase
      .from("user_activity_events")
      .select("id", { count: "exact", head: true })
      .eq("user_id", userId);
    if (error) fail("user_activity_events count", error);
    return count ?? 0;
  },

  async listEvents(userId, limit) {
    // Newest first on the (user_id, occurred_at DESC) index from 146, id as the tie-break so a
    // page is stable. The item is embedded by FK constraint name — the table has one FK to each
    // target, but naming it leaves nothing for PostgREST to guess.
    const { data, error } = await supabase
      .from("user_activity_events")
      .select(
        "id, event_type, occurred_at, platform, app_version, lesson_id, questionnaire_id, " +
          "lesson:lessons!user_activity_events_lesson_id_fkey(lesson_name, kind), " +
          "questionnaire:questionnaire!user_activity_events_questionnaire_id_fkey(questionnaire_name, kind)"
      )
      .eq("user_id", userId)
      .order("occurred_at", { ascending: false })
      .order("id", { ascending: false })
      .limit(limit);
    if (error) fail("user_activity_events query", error);
    return (data ?? []) as unknown as ActivityEventRaw[];
  },

  async listWindowTimestamps(userId, sinceIso) {
    const { data, error } = await supabase
      .from("user_activity_events")
      .select("occurred_at")
      .eq("user_id", userId)
      .gte("occurred_at", sinceIso)
      .order("occurred_at", { ascending: false })
      .limit(ACTIVE_DAYS_SCAN_MAX);
    if (error) fail("user_activity_events window query", error);
    return (data ?? []).map((r) => r.occurred_at);
  },

  async listCompletions(userId: string, items: ActivityItem[]) {
    // Matched on (item_type, item_id) — the key questionnaireStatus.ts and rebuildMlp.ts use, not
    // the lesson_id / questionnaire_id columns (Mark, 2026-12-11). Restricted to the items on the
    // page: a user's whole completion history is never needed to annotate one page.
    const ids = [...new Set(items.map((i) => i.id))];
    const types = [...new Set(items.map((i) => i.type))];
    const { data, error } = await supabase
      .from("completed_items")
      .select("item_type, item_id, created_at")
      .eq("user_id", userId)
      .in("item_type", types)
      .in("item_id", ids);
    if (error) fail("completed_items query", error);
    return (data ?? []) as CompletionRaw[];
  },
};
