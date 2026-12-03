// ---------------------------------------------------------------------------
// "Is a pipeline already running on this track?" — the one place that asks.
//
// Migration 141's `jobs_one_active_pipeline_per_track_uq` makes a second queued/running
// `track_pipeline` on one track impossible. This module answers the follow-up question every
// caller then needs: WHICH job holds it, so the refusal can name it instead of saying "busy".
//
// Used by three callers with three different right answers, which is why the lookup is shared
// but the response is not:
//   * POST /tracks/import — the lessons are ALREADY COMMITTED by the time the pipeline is
//     enqueued, so a 409 would wrongly imply nothing happened. It reports
//     `titles_job_skipped: "pipeline_in_progress"` and keeps its 200.
//   * POST /jobs (type track_pipeline) and the pipeline Resume — nothing has happened yet, so
//     a 409 `pipeline_in_progress` is the whole answer.
// ---------------------------------------------------------------------------

/** The db surface this needs. Deliberately loose: spelling out supabase-js's fluent builder as a
 *  nested type buys nothing and breaks on every chained call added. A test passes a stub. */
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type ActivePipelineDeps = { from: (table: string) => any };

export type ActivePipelineJob = { id: string; status: string; created_at: string | null };

/** The statuses that hold the slot. Must match 141's index predicate exactly. */
export const ACTIVE_PIPELINE_STATUSES = ["queued", "running"] as const;

/**
 * The queued/running `track_pipeline` job for this track, or null.
 *
 * Reads `input->>'track_id'` through PostgREST's JSON arrow syntax (`input->>track_id`), the
 * same expression 141 indexes — so this lookup uses the index rather than scanning.
 *
 * ⚠ THE `type` FILTER IS NOT OPTIONAL. `generate_lesson_titles` and the content/image batch jobs
 * also carry `track_id` in their input, so without it this would report an unrelated running job
 * as the blocking pipeline and tell the user to stop the wrong thing.
 *
 * NEVER THROWS. A failure to answer must not turn into a failed import: the callers treat null
 * as "no blocker found" and fall back to their generic message, which is the safe direction. A
 * wrongly-permissive answer here cannot create a duplicate, because the INDEX is what actually
 * prevents it — this is only for the wording.
 */
export async function findActivePipelineJob(
  db: ActivePipelineDeps,
  trackId: string
): Promise<ActivePipelineJob | null> {
  try {
    const { data, error } = await db
      .from("jobs")
      .select("id, status, created_at")
      .eq("type", "track_pipeline")
      .eq("input->>track_id", trackId)
      .in("status", ACTIVE_PIPELINE_STATUSES)
      .order("created_at", { ascending: false })
      .limit(1);
    if (error) return null;
    const rows = (data ?? []) as ActivePipelineJob[];
    return rows.length > 0 ? rows[0] : null;
  } catch {
    return null;
  }
}

/**
 * PURE. The 409 body for a blocked pipeline enqueue. One shape, so /jobs, Resume and
 * POST /tracks/:id/pipeline answer identically and the CMS needs one handler.
 *
 * ⚠ THE JOB ID IS CARRIED UNDER **TWO** NAMES, both the same value, on purpose:
 *   * `pipeline_job_id` — matches the 200 field `pipeline_job_id` that import and this route
 *     return when a pipeline DOES start, so success and refusal read the same.
 *   * `blocking_pipeline_job_id` — matches `blocking_pipeline_job_id` in the IMPORT's 200,
 *     which is where a blocked pipeline is reported without a 409 (the lessons committed).
 * Two names beats making the CMS learn which path it is on. Both are absent when the lookup
 * could not name a job, which is why they are optional rather than nullable.
 */
export function pipelineInProgressError(
  trackId: string,
  active: ActivePipelineJob | null
): {
  error: {
    code: string;
    message: string;
    track_id: string;
    pipeline_job_id?: string;
    blocking_pipeline_job_id?: string;
    pipeline_job_status?: string;
  };
} {
  return {
    error: {
      code: "pipeline_in_progress",
      message: active
        ? `Track ${trackId} already has a '${active.status}' pipeline (job ${active.id}). ` +
          `Wait for it, or stop it first — then this will start.`
        : `Track ${trackId} already has a queued or running pipeline. Wait for it, or stop it first.`,
      track_id: trackId,
      ...(active && {
        pipeline_job_id: active.id,
        blocking_pipeline_job_id: active.id,
        pipeline_job_status: active.status,
      }),
    },
  };
}
