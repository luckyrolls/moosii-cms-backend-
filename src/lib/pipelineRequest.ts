import { isPipelineName, stagesFor, PIPELINES, type PipelineName } from "../jobs/pipelineStages";
import { trackExcludedFromBatch } from "./approvalSafety";
import { pipelineInProgressError, type ActivePipelineJob } from "./activePipeline";

// ---------------------------------------------------------------------------
// THE PIPELINE REQUEST RULES, in one place, because there are now TWO ways to start a
// `track_pipeline`:
//
//   POST /tracks/import       { …, pipeline?, tone_id?, quizzes? }   — a new sheet
//   POST /tracks/:id/pipeline { pipeline,    tone_id?, quizzes? }    — a track that exists
//
// They differ in exactly ONE rule, which is why `pipelineRequired` is a parameter rather than
// two copies of the checks: on IMPORT an absent `pipeline` means "today's behaviour, the
// standalone titles job" and must stay valid; on the new route an absent `pipeline` means
// nothing at all, so it is refused.
//
// Everything else — which names are legal, that the content stage cannot run without a tone,
// that `quizzes` must be a boolean, and what `quizzes` DEFAULTS to — is identical by
// construction. A second copy would drift inside a slice: that is how the two rebuild triggers
// diverged (CLAUDE.md, 2026-11-11).
//
// PURE. No database, no request object. Unit-tested in src/lib/__tests__/pipelineRequest.test.ts.
// ---------------------------------------------------------------------------

export type PipelineRequestFields = {
  pipeline?: unknown;
  tone_id?: unknown;
  quizzes?: unknown;
};

export type PipelineRequestProblem = { field: string; message: string };

/**
 * Everything wrong with the pipeline part of a request, at once.
 *
 * The MESSAGES ARE THE IMPORT'S, VERBATIM, where the import already had them — the import's
 * 400 body is a contract the CMS shows to a human, and this refactor must not reword it.
 */
export function pipelineRequestProblems(
  body: PipelineRequestFields,
  opts: { pipelineRequired: boolean }
): PipelineRequestProblem[] {
  const problems: PipelineRequestProblem[] = [];
  const names = Object.keys(PIPELINES).join(" | ");

  if (body.pipeline === undefined || body.pipeline === null || body.pipeline === "") {
    if (opts.pipelineRequired) {
      problems.push({
        field: "pipeline",
        message: `pipeline is required and must be one of ${names}`,
      });
      // Nothing below can be judged without knowing the stages: a missing tone_id is only a
      // problem if the content stage runs. Report the one real problem, not three.
      return problems;
    }
  } else if (!isPipelineName(body.pipeline)) {
    problems.push({
      field: "pipeline",
      message: opts.pipelineRequired
        ? `pipeline must be one of ${names} (got ${JSON.stringify(body.pipeline)})`
        : `pipeline must be one of ${names} (got ${JSON.stringify(body.pipeline)}); ` +
          `omit it to run the titles job alone, as before`,
    });
  }

  // The content stage cannot run without a tone, and finding that out three minutes into the
  // titles stage would waste a stage. Refuse here instead.
  if (
    isPipelineName(body.pipeline) &&
    stagesFor(body.pipeline).includes("content") &&
    (typeof body.tone_id !== "string" || body.tone_id.trim() === "")
  ) {
    problems.push({
      field: "tone_id",
      message: `pipeline '${body.pipeline}' includes the content stage, which needs tone_id (prompts.id of the segment tone)`,
    });
  }

  if (body.quizzes !== undefined && typeof body.quizzes !== "boolean") {
    problems.push({
      field: "quizzes",
      message: `quizzes must be a boolean (got ${JSON.stringify(body.quizzes)})`,
    });
  }

  return problems;
}

/**
 * Does this run generate quizzes?
 *
 * DEFAULTS TRUE when the pipeline includes the content stage (Mark, 2026-12-01) — a freshly
 * generated lesson is normally wanted with its quiz, and asking for it afterwards means a
 * second batch over the same segments. The content BATCH's own default stays false: this is
 * the pipeline's choice, passed explicitly, not a change to the batch.
 *
 * With no content stage there is nothing to attach a quiz to, so `true` has to be asked for
 * explicitly and is otherwise false — which keeps `quizzes: true, pipeline: 'titles'` honest
 * rather than silently dropped.
 */
export function pipelineQuizzes(pipeline: unknown, quizzes: unknown): boolean {
  if (isPipelineName(pipeline) && stagesFor(pipeline).includes("content")) {
    return quizzes !== false;
  }
  return quizzes === true;
}

/** The stage list for a validated request. Narrow helper so callers stop re-deriving it. */
export function pipelineStageList(pipeline: PipelineName) {
  return stagesFor(pipeline);
}

// ---------------------------------------------------------------------------
// THE TRACK-SIDE REFUSALS for POST /tracks/:id/pipeline, as ONE PURE DECISION.
//
// The route reads three facts (the track row, its live-lesson count, any active pipeline) and
// then has nothing left to decide — which is deliberate: every refusal below is testable
// without a database, and the route file keeps only the reads and the response.
//
// ORDER IS THE POINT. "No such track" outranks "no lessons" (a missing track trivially has
// none), and both outrank "a pipeline is already running" (which would otherwise be reported
// about a track the caller cannot act on).
// ---------------------------------------------------------------------------

export type PipelineTrackRow = {
  id: string;
  track_name: string | null;
  archived_at: string | null;
  mode_archived: boolean | null;
  test_group: string | null;
};

/** A refusal, ready to send. `body` is set when the whole response object is prescribed
 *  (the shared `pipeline_in_progress` envelope); otherwise the route uses apiError. */
export type PipelineTrackRefusal = {
  status: number;
  code: string;
  message: string;
  body?: Record<string, unknown>;
};

export function pipelineTrackRefusal(args: {
  trackId: string;
  track: PipelineTrackRow | null;
  liveLessons: number;
  active: ActivePipelineJob | null;
}): PipelineTrackRefusal | null {
  const { trackId, track, liveLessons, active } = args;

  if (!track) {
    return { status: 404, code: "track_not_found", message: `No track ${trackId}.` };
  }
  const label = track.track_name ?? trackId;

  // A HUMAN archival (or the legacy group) takes every lesson out of every batch — archival is
  // DERIVED down from the track, invariant 6 — so the pipeline would plan nothing and SUCCEED,
  // which reads as "it worked". Refuse and say why. A MODE-HIDDEN track is simply another
  // catalog's and stays buildable: `trackExcludedFromBatch` owns that distinction and is the
  // same function the two planners apply, so this cannot disagree with them.
  if (
    trackExcludedFromBatch({
      archived_at: track.archived_at,
      mode_archived: track.mode_archived,
      test_group: track.test_group,
    })
  ) {
    return {
      status: 409,
      code: "track_excluded",
      message:
        `Track "${label}" is archived or in the legacy group, so every lesson under it is excluded ` +
        `from the content and image batches — a pipeline would plan nothing. Unarchive it first.`,
    };
  }

  // The pipeline builds OUT a track; it does not populate an empty one (that is the import's
  // job). With no live lessons all three stages would skip everything and the job would
  // succeed having done nothing.
  if (liveLessons === 0) {
    return {
      status: 409,
      code: "track_has_no_lessons",
      message:
        `Track "${label}" has no live lessons, so there is nothing for a pipeline to run on. ` +
        `Import the sheet first.`,
    };
  }

  // One pipeline per track (migration 141). Checked here so the common case is a sentence
  // naming the blocking job; the index still catches the genuine race at insert time.
  if (active) {
    const body = pipelineInProgressError(trackId, active);
    return { status: 409, code: body.error.code, message: body.error.message, body };
  }

  return null;
}
