// ---------------------------------------------------------------------------
// STOP — read between units, never mid-unit.
//
// A pipeline runs for 10-20 minutes, so Stop has to work while a stage is in flight. The rule
// is deliberately coarse: a stop FINISHES THE UNIT IN FLIGHT and then ends. Killing a unit
// mid-way would leave exactly the half-written state the batches are built to avoid — a
// segment with some cards, an image generated but not recorded — and a unit is seconds, so
// waiting for it costs nothing worth having.
//
// The flag lives on `jobs.stop_requested_at` (migration 136), set by POST /jobs/:id/stop on the
// parent and on its running child, so a batch reads its OWN row and needs to know nothing about
// pipelines.
// ---------------------------------------------------------------------------

import { supabase } from "../supabase";
import { stopRequested } from "./pipelineStages";

// TEMPORARY BRIDGE — drop with `npm run gen:types` once migration 136 is applied on MOOSII (the
// generator reads Moosii). `database.types.ts` predates jobs.stop_requested_at, so a typed
// read or write of it is a compile error. Scoped to this module, which is the only place that
// touches the column.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db136 = supabase as any;

// The pure predicate lives with the other pure decisions (pipelineStages.ts), so a pure test
// does not have to import a database client to use it. Re-exported here for callers that
// already import this module.
export { stopRequested };



/**
 * Read the flag for one job. NEVER THROWS: a transient read failure must not stop a batch that
 * nobody asked to stop, so an error is logged and treated as "no stop requested". The cost of
 * being wrong this way is one extra unit; the other way it is a run that halts for no reason.
 */
export async function isStopRequested(jobId: string): Promise<boolean> {
  try {
    const { data, error } = await db136
      .from("jobs")
      .select("stop_requested_at")
      .eq("id", jobId)
      .maybeSingle();
    if (error) {
      console.warn(`[stop] could not read the stop flag for job ${jobId}: ${error.message}`);
      return false;
    }
    return stopRequested(data);
  } catch (e) {
    console.warn(`[stop] could not read the stop flag for job ${jobId}: ${e instanceof Error ? e.message : String(e)}`);
    return false;
  }
}

/** Request a stop on a job. Idempotent: the FIRST request wins, so a second press does not
 *  move the timestamp and "when was this asked for" stays true. */
export async function requestStop(jobId: string): Promise<{ ok: boolean; already: boolean; at: string | null }> {
  const { data: before, error: readErr } = await db136
    .from("jobs")
    .select("stop_requested_at, status")
    .eq("id", jobId)
    .maybeSingle();
  if (readErr) return { ok: false, already: false, at: null };
  if (!before) return { ok: false, already: false, at: null };
  if (before.stop_requested_at) {
    return { ok: true, already: true, at: before.stop_requested_at as string };
  }

  const at = new Date().toISOString();
  const { error } = await db136
    .from("jobs")
    .update({ stop_requested_at: at })
    .eq("id", jobId)
    .is("stop_requested_at", null);   // first request wins
  if (error) return { ok: false, already: false, at: null };
  return { ok: true, already: false, at };
}
