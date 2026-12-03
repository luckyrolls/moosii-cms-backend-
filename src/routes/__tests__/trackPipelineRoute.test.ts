// POST /tracks/:id/pipeline — the route's own behaviour: what it refuses before it touches the
// database, and that a VALID request does reach it.
//
// No database. `_stubEnv` points the Supabase client at a socket that answers 503 instantly, so
// every query fails cleanly and nothing real is contacted. That is enough to prove the thing
// worth proving here: a 400 arrives with NO read attempted, and a well-formed request gets past
// validation into the reads (where the stub turns it into a 500 db_error). The decisions those
// reads feed are pure and covered in src/lib/__tests__/pipelineRequest.test.ts, which is where
// 404 / track_excluded / track_has_no_lessons / pipeline_in_progress are asserted.
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import "./_stubEnv";
import express from "express";

type Json = { status: number; json: any };

const TRACK = "2076eb8c-4d5b-4b52-86c9-6b22ecc47192";

async function withServer(fn: (base: string) => Promise<void>): Promise<void> {
  const tracksRouter = (await import("../tracks")).default;
  const app = express();
  app.use(express.json());
  // The admin gate is jwtAuthMiddleware's job (covered in capabilityGates.test.ts); what is
  // under test here is the ROUTE.
  app.use((req, _res, next) => {
    (req as any).user = { id: "11111111-1111-4111-8111-111111111111", role: "admin" };
    next();
  });
  app.use("/tracks", tracksRouter);

  const server = http.createServer(app);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", () => r()));
  const { port } = server.address() as { port: number };
  try {
    await fn(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}

const post = async (base: string, path: string, body: unknown): Promise<Json> => {
  const res = await fetch(`${base}${path}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: res.status, json: await res.json().catch(() => null) };
};

// --- refused before any read --------------------------------------------------------------

test("no pipeline at all is 400 invalid_pipeline_request", async () => {
  await withServer(async (base) => {
    const r = await post(base, `/tracks/${TRACK}/pipeline`, {});
    assert.equal(r.status, 400);
    assert.equal(r.json.error.code, "invalid_pipeline_request");
    assert.match(r.json.error.message, /pipeline: pipeline is required/);
  });
});

test("an unknown pipeline name is 400 and lists the legal ones", async () => {
  await withServer(async (base) => {
    const r = await post(base, `/tracks/${TRACK}/pipeline`, { pipeline: "everything" });
    assert.equal(r.status, 400);
    assert.match(r.json.error.message, /titles \| titles_content \| full/);
  });
});

test("a content pipeline with no tone_id is 400, not a job that dies mid-run", async () => {
  await withServer(async (base) => {
    for (const pipeline of ["titles_content", "full"]) {
      const r = await post(base, `/tracks/${TRACK}/pipeline`, { pipeline });
      assert.equal(r.status, 400, pipeline);
      assert.match(r.json.error.message, /tone_id/, pipeline);
    }
  });
});

test("every bad field is reported AT ONCE, with a count", async () => {
  await withServer(async (base) => {
    const r = await post(base, `/tracks/${TRACK}/pipeline`, {
      pipeline: "full",
      quizzes: "yes",
      dry_run: "please",
      only_editorially_approved: 1,
    });
    assert.equal(r.status, 400);
    assert.match(r.json.error.message, /^4 problem\(s\)/, r.json.error.message);
    for (const f of ["tone_id", "quizzes", "dry_run", "only_editorially_approved"]) {
      assert.match(r.json.error.message, new RegExp(f), f);
    }
  });
});

test("a non-boolean quizzes is refused rather than read as true", async () => {
  await withServer(async (base) => {
    const r = await post(base, `/tracks/${TRACK}/pipeline`, {
      pipeline: "full",
      tone_id: "tone-1",
      quizzes: "no",
    });
    assert.equal(r.status, 400);
    assert.match(r.json.error.message, /quizzes must be a boolean/);
  });
});

test("an empty body is a 400, not a 500 — req.body may be absent entirely", async () => {
  await withServer(async (base) => {
    const res = await fetch(`http://127.0.0.1:${new URL(base).port}/tracks/${TRACK}/pipeline`, {
      method: "POST",
    });
    assert.equal(res.status, 400);
  });
});

// --- a valid request gets THROUGH validation ----------------------------------------------

test("a WELL-FORMED request passes validation and reaches the database", async () => {
  // The stub answers 503, so the track read fails and the route says so. The point is the
  // status: 500 db_error proves validation did not refuse it, which is the half of the route a
  // database-free test can prove. The pure decisions past this point are tested directly.
  await withServer(async (base) => {
    const r = await post(base, `/tracks/${TRACK}/pipeline`, { pipeline: "titles" });
    assert.equal(r.status, 500);
    assert.equal(r.json.error.code, "db_error");
    assert.match(r.json.error.message, /Failed to load track/);
  });
});

test("dry_run is also validated first, and a valid dry run reaches the database too", async () => {
  await withServer(async (base) => {
    const r = await post(base, `/tracks/${TRACK}/pipeline`, {
      pipeline: "full",
      tone_id: "tone-1",
      dry_run: true,
    });
    assert.equal(r.status, 500, "not a 400 — the request itself is fine");
    assert.equal(r.json.error.code, "db_error");
  });
});

test("the import route is untouched by the new one sharing its path prefix", async () => {
  // Express matches "/import" against "/:id/pipeline" only if the shapes collide; they do not,
  // but a future reorder could break it silently, so it is pinned.
  await withServer(async (base) => {
    const r = await post(base, "/tracks/import", {});
    assert.equal(r.status, 400);
    assert.equal(r.json.error.code, "invalid_import", "still the IMPORT's error code");
  });
});
