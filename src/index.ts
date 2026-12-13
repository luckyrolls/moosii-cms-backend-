import "./lib/loadEnv";
// DOMAIN is validated at import and exits the process if unset/unknown — keep this the
// first import after dotenv so a mislabelled deploy fails before anything else boots.
import { DOMAIN, assertDomainMatchesDatabase } from "./lib/domain";
import { assertDemoModeConsistent, isDemoMode } from "./lib/demoMode";
import express from "express";
import { jobsAuthMiddleware } from "./auth";
import { corsMiddleware } from "./middleware/cors";
import { jwtAuthMiddleware } from "./middleware/jwtAuth";
import jobsRouter from "./routes/jobs";
import pipelineRouter from "./routes/pipeline";
import contentImagesRouter from "./routes/images";
import segmentsRouter from "./routes/segments";
import subSegmentsRouter from "./routes/subSegments";
import lessonsRouter from "./routes/lessons";
import tracksRouter from "./routes/tracks";
import voiceLintRulesRouter from "./routes/voiceLintRules";
import tonesRouter from "./routes/tones";
import sizeProfilesRouter from "./routes/sizeProfiles";
import structureBlocksRouter from "./routes/structureBlocks";
import cardPositionsRouter from "./routes/cardPositions";
import questionnairesRouter from "./routes/questionnaires";
import questionnairePromptRouter from "./routes/questionnairePrompt";
import classifyUpdateRouter from "./routes/classifyUpdate";
import quizRouter from "./routes/quiz";
import mlpRouter from "./routes/mlp";
import sourceDocumentsRouter from "./routes/sourceDocuments";
import usersRouter from "./routes/users";
import catalogModeRouter, { trackGroupRouter } from "./routes/catalogMode";
import trackIntrosRouter from "./routes/trackIntros";
import { trackBuildoutRouter } from "./routes/trackBuildout";
import factsRouter from "./routes/facts";
import demoRouter from "./routes/demo";
import { activitiesRouter, activityFollowupsRouter } from "./routes/activities";
import { planRouter } from "./routes/plan";
import { checkFactsConfig } from "./facts/config";
import { startOrphanSweep, markInterruptedOnShutdown, INSTANCE_ID } from "./jobs/runner";
import { validateImagePrompts } from "./prompts/assemble";
import { getVersionInfo } from "./lib/version";

const app = express();
const port = process.env.PORT ?? 3000;

// CORS — must come before auth so unauthenticated OPTIONS preflights are
// answered with 2xx + CORS headers (preflights carry no Authorization header).
app.use(corsMiddleware);

app.use(express.json());

// Unauthenticated
app.get("/health", (_req, res) => {
  res.status(200).json({ status: "ok" });
});

// Unauthenticated — reports the commit this instance is running so "what's deployed?"
// is a one-line curl, not a dashboard hunt. Low sensitivity (a git SHA), like /health.
// Also carries `domain` (src/lib/domain.ts): the CMS reads it at bootstrap and refuses to
// render against a backend whose domain differs from its own build-time one.
// `demo_mode` (onward/005) comes from the ONE boot read in lib/demoMode.ts — never a query here:
// this is the CMS's bootstrap call and the "what's deployed?" curl, and it must stay database-free.
app.get("/version", (_req, res) => {
  res.status(200).json({ ...getVersionInfo(), domain: DOMAIN, demo_mode: isDemoMode() });
});

// SPA routes — JWT auth (Supabase access token)
app.use("/sub-segments", jwtAuthMiddleware, subSegmentsRouter);
app.use("/segments", jwtAuthMiddleware, segmentsRouter);
app.use("/content-images", jwtAuthMiddleware, contentImagesRouter);
app.use("/lessons", jwtAuthMiddleware, lessonsRouter);
// POST /tracks/import       — the spreadsheet import (admin JWT, same gate as /lessons).
// POST /tracks/:id/pipeline — start a track_pipeline on a track that already exists.
app.use("/tracks", jwtAuthMiddleware, tracksRouter);
app.use("/voice-lint-rules", jwtAuthMiddleware, voiceLintRulesRouter);
app.use("/tones", jwtAuthMiddleware, tonesRouter);
app.use("/size-profiles", jwtAuthMiddleware, sizeProfilesRouter);
app.use("/structure-blocks", jwtAuthMiddleware, structureBlocksRouter);
app.use("/card-positions", jwtAuthMiddleware, cardPositionsRouter);
app.use("/questionnaires", jwtAuthMiddleware, questionnairesRouter);
app.use("/questionnaire-prompt", jwtAuthMiddleware, questionnairePromptRouter);
app.use("/quiz", jwtAuthMiddleware, quizRouter);
app.use("/source-documents", jwtAuthMiddleware, sourceDocumentsRouter);
// Test accounts (api-contract.md §12, migration 127): admin JWT to reach the router, and every
// route then requires the super_admin ROLE in TS. The database checks it again against p_actor.
app.use("/users", jwtAuthMiddleware, usersRouter);
// Catalog modes (api-contract.md §13, migration 128). GET is any admin; POST and the retag are
// super_admin in TS and again in the database against p_actor. Both mount behind the admin gate.
app.use("/admin", jwtAuthMiddleware, catalogModeRouter);
app.use("/tracks", jwtAuthMiddleware, trackGroupRouter);
// GET /tracks/:id/plan-preview — slice A2 dry run of both batches (read-only, no job row).
app.use("/tracks", jwtAuthMiddleware, trackBuildoutRouter);
// Track intros (api-contract.md §16, migrations 148 + 149): GET/PUT /tracks/:id/intro, POST …/approve.
app.use("/tracks", jwtAuthMiddleware, trackIntrosRouter);

// App-facing (mobile) AND admin console: /classify-update and /mlp verify the
// end-user's Supabase JWT themselves (NOT the admin-only gate). classify-update has
// two caller modes — admin console (arbitrary user_id) vs app parent (self-scoped);
// see resolveCallerScope. Mounted WITHOUT jwtAuthMiddleware.
app.use("/classify-update", classifyUpdateRouter);
app.use("/mlp", mlpRouter);

// Activity follow-ups (api-contract.md §10): app-facing, end-user JWT verified per route, own rows only.
// A separate surface from the plan — never part of user_mlp.
app.use("/activities", activitiesRouter);
app.use("/activity-followups", activityFollowupsRouter);

// The member's plan with reasons (api-contract.md §11): app-facing, end-user JWT verified in the route, the token's
// own user only. READ-ONLY — it reads user_mlp as the rebuild left it and never recomputes (invariant 1).
app.use("/plan", planRouter);

// Facts (api-contract.md §8). Each route carries its own auth: POST is the partner intake
// (FACTS_API_KEY, 404 unless DOMAIN=financial); GET /:user_id is the admin inspector.
app.use("/facts", factsRouter);

// Demo persona sign-in for the financial reader (api-contract.md §9): DEMO_ACCESS_CODE-gated,
// 404 unless DOMAIN=financial. Mounted bare — the access code is the gate, not a JWT.
app.use("/demo", demoRouter);

// Job creation — accepts the internal shared secret (server-to-server) OR a
// CMS admin's Supabase JWT (browser).
// The pipeline's control surface (status / stop / resume) sits under /jobs, mounted BEFORE
// jobsRouter so its specific paths are matched before jobsRouter's GET /:id, whatever either
// router grows later.
app.use("/jobs", jobsAuthMiddleware, pipelineRouter);
app.use("/jobs", jobsAuthMiddleware, jobsRouter);

async function start() {
  // FACTS_API_KEY is required (and must be distinct from INTERNAL_API_KEY) on the financial
  // deployment, where POST /facts exists; ignored elsewhere. Checked before anything listens.
  const factsConfig = checkFactsConfig(DOMAIN, process.env.FACTS_API_KEY, process.env.INTERNAL_API_KEY);
  if (factsConfig.kind === "fatal") {
    console.error(factsConfig.message);
    process.exit(1);
  }
  if (factsConfig.kind === "ignored") console.warn(factsConfig.message);

  // Fail fast at boot if any image prompt file is malformed, so a bad prompt
  // breaks the deploy (Render keeps the old version) rather than a user's job.
  await validateImagePrompts();

  // Same fail-fast posture for the domain: the DB enforces the published-content edit policy
  // from its own app_settings.domain row, so a disagreement with DOMAIN means half the
  // deployment is applying the wrong domain's rules. Exits on mismatch; tolerates the row
  // being absent (migration 064 not applied yet).
  await assertDomainMatchesDatabase();

  // Reads app_settings.demo_mode ONCE (the value GET /version reports) and, on onward, refuses to
  // boot when this database is not marked demo but somebody holds can_approve_clinical or
  // can_publish — i.e. decision D1 has lapsed since onward/001 asserted it. AFTER the domain check
  // (which proves this is the right database) and BEFORE listen (so /version never serves an
  // unset flag).
  await assertDemoModeConsistent();

  const server = app.listen(port, () => {
    console.log(`Server running on port ${port} (instance ${INSTANCE_ID})`);
    // The PERIODIC orphan sweep, replacing the startup-only 10-minute reaper. It decides from
    // the heartbeat (migration 135), not from age: a 21-minute job refreshing its beat is
    // healthy, and — crucially — the jobs still running on the OLD instance during a
    // zero-downtime deploy are heartbeating too, so this never kills them. See jobs/orphans.ts.
    startOrphanSweep();
  });

  // Render sends SIGTERM ~60s after cutover and SIGKILLs 30s later by default, which is time
  // for one small write and nothing more. Say so immediately rather than leaving this
  // instance's jobs to sit `running` until the next sweep notices.
  let shuttingDown = false;
  const goDown = (signal: string, code: "interrupted" | "crashed", exitCode: number) => {
    if (shuttingDown) return;
    shuttingDown = true;
    void markInterruptedOnShutdown(signal, code)
      .catch((err) => console.error("[shutdown] markInterruptedOnShutdown failed:", err))
      .finally(() => {
        server.close(() => process.exit(exitCode));
        // Do not wait on open connections for ever; SIGKILL is coming anyway.
        setTimeout(() => process.exit(exitCode), 5_000).unref?.();
      });
  };

  for (const signal of ["SIGTERM", "SIGINT"] as const) {
    process.on(signal, () => {
      console.log(`[shutdown] ${signal} received; marking this instance's in-flight jobs interrupted`);
      goDown(signal, "interrupted", 0);
    });
  }

  // ---------------------------------------------------------------------------
  // THE CRASH NET, added 2026-12-01 after a live pipeline died at 16 of 104 image slots.
  //
  // Node TERMINATES THE PROCESS on an unhandled rejection or an uncaught exception, by default
  // and silently as far as this service was concerned: there was no handler, so the process
  // simply vanished. No SIGTERM, so no job was marked interrupted; the jobs sat `running` until
  // the sweep called them `orphaned` three minutes later, which reads exactly like a redeploy.
  // The cause (an unguarded heartbeat promise) took a database forensic to find.
  //
  // So: SAY SO. Log the actual error with its stack, mark this instance's in-flight jobs
  // `crashed` — a distinct code, because a crash reported as a deploy is a crash nobody
  // investigates — and exit NON-ZERO so Render restarts rather than parking a wedged process.
  //
  // We do NOT try to carry on. After an uncaught throw the process state is undefined, and a
  // service that keeps serving from an unknown state is worse than one that restarts in two
  // seconds behind a zero-downtime deploy.
  // ---------------------------------------------------------------------------
  process.on("unhandledRejection", (reason) => {
    const e = reason instanceof Error ? reason : new Error(String(reason));
    console.error(
      `[FATAL] unhandled promise rejection — this process is going down (instance ${INSTANCE_ID}):
${e.stack ?? e.message}`
    );
    goDown("unhandledRejection", "crashed", 1);
  });

  process.on("uncaughtException", (err) => {
    console.error(
      `[FATAL] uncaught exception — this process is going down (instance ${INSTANCE_ID}):
${err.stack ?? err.message}`
    );
    goDown("uncaughtException", "crashed", 1);
  });
}

start().catch((err) => {
  console.error("FATAL: startup failed:", err);
  process.exit(1);
});
