import { createHash } from "crypto";
import { supabase } from "../supabase";
import {
  CLASSIFIER_ELIGIBLE_COLUMN,
  loadCatalogTracks,
  type TrackFetchResult,
} from "./classifierEligibility";

const db = supabase;

// The classifier reads the track catalog ONLY through assembleCatalog(), so a later
// swap from "whole catalog" to a filtered candidate set is a one-function change.
// Track DESCRIPTIONS are load-bearing (§2j). Routing lives in questionnaire_response,
// read via the questionnaire_response_with_track_tag view (§7) — NOT the legacy
// lessons.*_questionnaire_score_range columns.

export type CatalogRoute = {
  questionnaire_id: string;
  questionnaire_name: string | null;
  questions: string[];
  score_range: { min: number | null; max: number | null };
};

export type CatalogTrack = {
  id: string;
  name: string | null;
  description: string | null;
  routes_via: CatalogRoute[];
};

export type Catalog = {
  catalog_version: string;   // content hash — provenance
  track_count: number;
  tracks: CatalogTrack[];
};

export async function assembleCatalog(): Promise<Catalog> {
  // 1. every ACTIVE, CLASSIFIER-ELIGIBLE track. TWO exclusions, both of them final — applyGate
  //    drops any track_id absent from this catalog, so THIS QUERY IS THE SINGLE DOOR:
  //      - archived (invariant 6): parent-invisible, so never an activation candidate;
  //      - classifier_eligible = false (migration 143): visible everywhere, but never
  //        auto-addable — onward's "When Mood Is Low" and "Facing a Recurrence" (onward/008).
  //    The eligible filter degrades: `loadCatalogTracks` warns and retries unfiltered if 143 is
  //    not applied on this project yet (push deploys before an apply).
  //    Both columns are in database.types.ts now (143 applied on all three, types regenerated),
  //    so the old `(db as any)` bridge for `archived_at` is gone.
  const tracks = await loadCatalogTracks(({ eligibleOnly }) => {
    let q = db.from("tracks").select("id, track_name, description").is("archived_at", null);
    if (eligibleOnly) q = q.eq(CLASSIFIER_ELIGIBLE_COLUMN, true);
    // The builder is THENABLE, not a Promise, so awaiting it needs the two-step cast. The columns
    // themselves are fully typed — this says nothing about the shape of the row.
    return q.order("track_name") as unknown as Promise<TrackFetchResult>;
  });

  // 2. add-track routing rules (the §7 view)
  const { data: routes, error: rErr } = await db
    .from("questionnaire_response_with_track_tag")
    .select("track_id, questionnaire_id, score_min_range, score_max_range")
    .eq("add", true)
    .eq("item_type", "track");
  if (rErr) throw new Error(`Failed to load routing rules: ${rErr.message}`);

  const qIds = [...new Set(
    (routes ?? []).map((r) => r.questionnaire_id).filter((x): x is string => !!x)
  )];

  // 3. questionnaire names + 4. their questions (only the referenced ones)
  const nameById = new Map<string, string | null>();
  const questionsById = new Map<string, string[]>();
  if (qIds.length > 0) {
    const [{ data: qs }, { data: questions }] = await Promise.all([
      db.from("questionnaire").select("id, questionnaire_name").in("id", qIds),
      db.from("questionnaire_questions").select("questionnaire_id, question_text").in("questionnaire_id", qIds),
    ]);
    for (const q of qs ?? []) if (q.id) nameById.set(q.id, q.questionnaire_name);
    for (const q of questions ?? []) {
      const qid = q.questionnaire_id;
      if (!qid) continue;
      const arr = questionsById.get(qid) ?? [];
      if (q.question_text) arr.push(q.question_text);
      questionsById.set(qid, arr);
    }
  }

  const routesByTrack = new Map<string, CatalogRoute[]>();
  for (const r of routes ?? []) {
    const tid = r.track_id, qid = r.questionnaire_id;
    if (!tid || !qid) continue;
    const arr = routesByTrack.get(tid) ?? [];
    arr.push({
      questionnaire_id:   qid,
      questionnaire_name: nameById.get(qid) ?? null,
      questions:          questionsById.get(qid) ?? [],
      score_range:        { min: r.score_min_range ?? null, max: r.score_max_range ?? null },
    });
    routesByTrack.set(tid, arr);
  }

  const catalogTracks: CatalogTrack[] = ((tracks ?? []) as Array<{
    id: string; track_name: string | null; description: string | null;
  }>).map((t) => ({
    id:          t.id,
    name:        t.track_name,
    description: t.description,
    routes_via:  routesByTrack.get(t.id) ?? [],
  }));

  // content hash over the load-bearing fields (deterministic → stable version)
  const canonical = JSON.stringify(
    catalogTracks.map((t) => ({ id: t.id, name: t.name, description: t.description, routes: t.routes_via }))
  );
  const catalog_version = createHash("sha256").update(canonical).digest("hex").slice(0, 12);

  return { catalog_version, track_count: catalogTracks.length, tracks: catalogTracks };
}

// Compact rendering fed to the model: it may only pick track_id values from here.
export function renderCatalogForPrompt(catalog: Catalog): string {
  const lines = catalog.tracks.map((t) => {
    let block = `[${t.id}] ${t.name ?? "(unnamed)"} — ${t.description ?? "(no description)"}`;
    if (t.routes_via.length > 0) {
      const qs = t.routes_via.flatMap((r) => r.questions).map((q) => `"${q}"`).join(" | ");
      if (qs) block += `\n  routes via: ${qs}`;
    }
    return block;
  });
  return `TRACKS — you may propose ONLY track_id values from this list:\n\n${lines.join("\n")}`;
}
