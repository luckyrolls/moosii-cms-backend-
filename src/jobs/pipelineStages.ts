// ---------------------------------------------------------------------------
// The track pipeline's STAGE MACHINE — pure.
//
// An import can run titles → content → images automatically. Each stage is an EXISTING job,
// run through the existing handler; this module owns only the decisions between them:
//   • which stages a pipeline name means
//   • given what a child job reported, does the pipeline continue, and what does this stage
//     count as
//   • on resume, which stage to start from
//
// Keeping that here, pure, is deliberate: the rules are asymmetric (titles must be perfect,
// content may be partial, images are best-effort) and asymmetric rules in the middle of an
// async handler are where "it silently skipped the images" bugs live.
//
// NOTHING HERE TOUCHES A DATABASE, A CLOCK OR A JOB ROW.
// ---------------------------------------------------------------------------

export type StageName = "titles" | "content" | "images";

export const PIPELINES = {
  titles: ["titles"],
  titles_content: ["titles", "content"],
  full: ["titles", "content", "images"],
} as const satisfies Record<string, readonly StageName[]>;

export type PipelineName = keyof typeof PIPELINES;

export function isPipelineName(v: unknown): v is PipelineName {
  return typeof v === "string" && v in PIPELINES;
}

export function stagesFor(pipeline: PipelineName): StageName[] {
  return [...PIPELINES[pipeline]];
}

/** The job type that runs each stage. The pipeline NEVER reimplements a stage; it runs these. */
export const JOB_TYPE_FOR_STAGE: Record<StageName, string> = {
  titles: "generate_lesson_titles",
  content: "generate_track_content",
  images: "generate_track_images",
};

export type StageState =
  | "waiting"    // not started
  | "running"
  | "done"       // succeeded (possibly with per-unit failures the rules allow)
  | "failed"     // the pipeline stops here
  | "stopped"    // a stop was requested
  | "skipped";   // not part of this pipeline, or not reached

export type StageRecord = {
  stage: StageName;
  state: StageState;
  job_id: string | null;
  started_at: string | null;
  finished_at: string | null;
  /** The few numbers worth keeping on the parent; the child row holds everything. */
  summary: Record<string, unknown> | null;
  /** Why this stage ended the pipeline, when it did. */
  reason: string | null;
};

export function initialStages(pipeline: PipelineName): StageRecord[] {
  return stagesFor(pipeline).map((stage) => ({
    stage,
    state: "waiting" as StageState,
    job_id: null,
    started_at: null,
    finished_at: null,
    summary: null,
    reason: null,
  }));
}

/** What a finished child job looked like. `status` is the `jobs.status` it ended on. */
export type ChildOutcome = {
  status: string;
  result: Record<string, unknown> | null;
  error: Record<string, unknown> | null;
};

export type StageVerdict = {
  state: StageState;
  /** Run the next stage? */
  advance: boolean;
  reason: string | null;
  summary: Record<string, unknown>;
};

const num = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) ? v : 0);

/**
 * PURE. What does this stage's outcome mean for the pipeline?
 *
 * THE THREE RULES, and why each is what it is:
 *
 *   titles — MUST FULLY SUCCEED. A lesson with no title and no description gives the content
 *            batch the words "Midline Breakthrough" and nothing else to generate from
 *            (contentContext.ts), so continuing past a partial titling produces confidently
 *            wrong content for exactly the lessons that failed. Nothing to title is NOT a
 *            failure — a re-run after a successful pass legitimately titles zero.
 *
 *   content — TOTAL failure stops; PARTIAL failure continues. One segment's model call failing
 *             is ordinary (the batch's whole design is per-unit isolation), and the lessons that
 *             did succeed deserve their images. But zero successes means something systemic —
 *             a bad tone id, a dead provider — and running an image batch over nothing is a
 *             waste that hides the real error.
 *
 *   images  — best effort, and last. Nothing follows it, and the batch already skips lessons
 *             with no cards, so a failure here costs no downstream work.
 *
 * A child that ended `stopped` stops the pipeline at that stage, whatever the stage's own rule.
 */
export function judgeStage(stage: StageName, outcome: ChildOutcome): StageVerdict {
  const r = outcome.result ?? {};

  if (outcome.status === "stopped") {
    return {
      state: "stopped",
      advance: false,
      reason: "A stop was requested during this stage.",
      summary: stageSummary(stage, r),
    };
  }

  if (outcome.status === "failed") {
    const msg =
      (outcome.error && typeof outcome.error.message === "string" && outcome.error.message) ||
      "the stage's job failed";
    return {
      state: "failed",
      advance: false,
      reason: `${stage}: ${msg}`,
      summary: stageSummary(stage, r),
    };
  }

  if (outcome.status !== "succeeded") {
    // queued/running should be impossible here — the parent awaits the child — so treat an
    // unexpected status as a failure rather than advancing on an unknown.
    return {
      state: "failed",
      advance: false,
      reason: `${stage}: the stage's job ended in an unexpected status "${outcome.status}"`,
      summary: stageSummary(stage, r),
    };
  }

  if (stage === "titles") {
    const failed = num(r.lessons_failed);
    if (failed > 0) {
      return {
        state: "failed",
        advance: false,
        reason:
          `titles: ${failed} lesson(s) were not titled. The content batch generates from the ` +
          `lesson title and description, so it would produce confidently wrong content for those ` +
          `lessons. Fix and resume.`,
        summary: stageSummary(stage, r),
      };
    }
    return { state: "done", advance: true, reason: null, summary: stageSummary(stage, r) };
  }

  if (stage === "content") {
    const done = num(r.done);
    const failedUnits = num(r.failed);
    if (done === 0 && failedUnits > 0) {
      return {
        state: "failed",
        advance: false,
        reason:
          `content: every one of the ${failedUnits} unit(s) failed, so nothing was written. That ` +
          `is systemic rather than per-unit — check the tone and the provider before resuming. ` +
          `An image batch over no content would only hide it.`,
        summary: stageSummary(stage, r),
      };
    }
    return { state: "done", advance: true, reason: null, summary: stageSummary(stage, r) };
  }

  return { state: "done", advance: true, reason: null, summary: stageSummary(stage, r) };
}

/** PURE. The handful of numbers worth copying onto the parent row, per stage. */
export function stageSummary(stage: StageName, result: Record<string, unknown>): Record<string, unknown> {
  if (stage === "titles") {
    return {
      lessons_titled: num(result.lessons_titled),
      lessons_failed: num(result.lessons_failed),
    };
  }
  return {
    total: num(result.total),
    done: num(result.done),
    failed: num(result.failed),
    skipped_by_reason: (result.skipped_by_reason as Record<string, number> | undefined) ?? {},
  };
}

/**
 * PURE. Which stage should a resume start from?
 *
 * The FIRST stage that is not `done`. Every stage is already resume-shaped, so re-running one
 * that partly succeeded costs only the work that is actually missing:
 *   titles — scope is `description IS NULL` + `lesson_name = internal_name`, so titled lessons
 *            are skipped
 *   content — `fill_missing` is the resume mode, and approved content/images are refused
 *   images — approved images are skipped; one job per image
 *
 * Returns null when every stage is done (nothing to resume).
 */
export function resumeFrom(stages: readonly StageRecord[]): StageName | null {
  for (const s of stages) {
    if (s.state !== "done") return s.stage;
  }
  return null;
}

/** PURE. The stages a resume would run: from `resumeFrom` to the end of the pipeline. */
export function stagesToResume(stages: readonly StageRecord[]): StageName[] {
  const from = resumeFrom(stages);
  if (from === null) return [];
  const names = stages.map((s) => s.stage);
  return names.slice(names.indexOf(from));
}

/** PURE. The pipeline's own final status, from its stages. */
export function pipelineState(stages: readonly StageRecord[]): "succeeded" | "failed" | "stopped" | "running" {
  if (stages.some((s) => s.state === "stopped")) return "stopped";
  if (stages.some((s) => s.state === "failed")) return "failed";
  if (stages.some((s) => s.state === "running" || s.state === "waiting")) return "running";
  return "succeeded";
}

// ---------------------------------------------------------------------------
// THE ESTIMATE
// ---------------------------------------------------------------------------

/** Units the pipeline expects to run. `image` is the only one that cannot be counted. */
export type PipelineUnitCounts = {
  /** One titles call per track, whatever the lesson count — the whole set in one call. */
  titles_calls: number;
  content: number;
  quiz: number;
  /** ESTIMATED: lessons x cards-per-segment, because the card count is model-determined. */
  image: number;
  image_is_estimated: true;
};

/**
 * PURE. How many units a pipeline will run, given the lessons being imported and the measured
 * cards-per-segment average.
 *
 * ⚠ THE IMAGE COUNT IS AN ESTIMATE AND IS LABELLED AS ONE. Image slots are cards, and the cards
 * do not exist until the content stage has run — how many a segment gets is decided by the
 * model. So this multiplies lessons by the live measured average (`cards_per_segment.avg`) and
 * says so. Reporting it as a count would be a lie that the CMS would render as a progress
 * denominator.
 */
export function pipelineUnitCounts(opts: {
  stages: readonly StageName[];
  lessons: number;
  quizzes: boolean;
  cardsPerSegmentAvg: number | null;
}): PipelineUnitCounts {
  const has = (s: StageName) => opts.stages.includes(s);
  // One segment per imported lesson: create_lessons_with_segments makes exactly one.
  const segments = opts.lessons;
  const avg = opts.cardsPerSegmentAvg;

  return {
    titles_calls: has("titles") ? 1 : 0,
    content: has("content") ? segments : 0,
    quiz: has("content") && opts.quizzes ? segments : 0,
    image: has("images") && avg !== null ? Math.round(segments * avg) : 0,
    image_is_estimated: true,
  };
}

/**
 * Units a pipeline will run on a track whose lessons ALREADY EXIST, given what the real
 * planners found. The sibling of `pipelineUnitCounts` above, and the difference is the point:
 *
 *   pipelineUnitCounts            — IMPORT. The lessons do not exist yet, so content and quiz
 *                                   are "one per lesson being created" and images are
 *                                   lessons x the measured average.
 *   pipelineUnitCountsFromPlan    — AN EXISTING TRACK. `planTrackContent` / `planTrackImages`
 *                                   can be asked, so content, quiz and the KNOWN image slots
 *                                   are counts, not multiplications.
 *
 * On a half-built track the two disagree enormously, and the planner is the one that is right:
 * a `full` run over 47 lessons where 40 already have content is 7 content units, not 47.
 *
 * IMAGES ARE STILL PART-ESTIMATE, and the split says which part:
 *   image_known     — slots the image planner can see today (their cards exist)
 *   image_projected — content units x the cards-per-segment average, for cards THIS run will
 *                     write and which therefore cannot be counted yet
 * `image` is their sum, and `image_is_estimated` stays true because half of it is.
 *
 * PURE.
 */
export function pipelineUnitCountsFromPlan(opts: {
  stages: readonly StageName[];
  /** Content units the content planner would run (0 when the content stage is not in play). */
  contentUnits: number;
  /** Quiz units the content planner would run. */
  quizUnits: number;
  /** Image slots the image planner can already see. */
  imageKnown: number;
  /** Lessons still in the titles stage's scope — 0 means the titles call is skipped. */
  untitledLessons: number;
  cardsPerSegmentAvg: number | null;
}): PipelineUnitCounts & { image_known: number; image_projected: number } {
  const has = (s: StageName) => opts.stages.includes(s);
  const content = has("content") ? opts.contentUnits : 0;
  const quiz = has("content") ? opts.quizUnits : 0;
  const avg = opts.cardsPerSegmentAvg;

  // The titles stage makes ONE call for the whole track, and makes none at all when nothing is
  // in its scope — `loadScope` returning empty is reported as "No untitled lessons on this
  // track", not as a call. So the honest figure is 1 or 0, never 1-per-lesson.
  const titles_calls = has("titles") && opts.untitledLessons > 0 ? 1 : 0;

  const image_known = has("images") ? opts.imageKnown : 0;
  // Only segments this run will FILL get projected slots. A segment that already has cards is
  // in image_known already, so multiplying every lesson would double-count it.
  const image_projected = has("images") && avg !== null ? Math.round(content * avg) : 0;

  return {
    titles_calls,
    content,
    quiz,
    image: image_known + image_projected,
    image_known,
    image_projected,
    image_is_estimated: true,
  };
}

// ---------------------------------------------------------------------------
// STOP, the pure half. The read lives in stopFlag.ts (it needs the client); the DECISION lives
// here, with the other pure decisions, so a pure test never has to import a database client.
// ---------------------------------------------------------------------------

/** PURE. Has a stop been requested, given what the row says? Kept separate from the read so a
 *  read ERROR can never be mistaken for "stop" — see stopFlag.isStopRequested. */
export function stopRequested(row: { stop_requested_at?: string | null } | null | undefined): boolean {
  return !!row?.stop_requested_at;
}
