# FINDINGS — automatic track pipeline after import

**Investigated 2026-12-01.** Read-only: every DB read inside `BEGIN TRANSACTION READ ONLY …
ROLLBACK`. No code, no migrations. (The lesson-titles id-keying fix is separate and has landed —
`0012`, applied, `d0b7f16`.)

**The proposed behaviour is sound and mostly assembles from parts that exist.** Four things are
not free, and three of them are worth knowing before the slice is scoped:

- **Live progress INSIDE a stage does not exist today.** A batch is a black box until it
  finishes: `runJob` writes `result` once, at the end. The only live source is
  `ai_generation_log`, which is **RLS-on with no policy** — backend-only, so the CMS cannot poll
  it. Live status therefore needs a small backend endpoint, not a CMS query.
- **Stop needs a migration.** `jobs_status_check` permits exactly
  `queued | running | succeeded | failed`. There is no stop mechanism of any kind today.
- **"Images only for lessons whose content succeeded" is already true**, structurally, and needs
  no new input.
- **The stale-job reaper is wrong in both directions**, and the pipeline is what makes it matter.

---

## 1. How jobs run today, and how to chain them

| | |
|---|---|
| create | `createJob` inserts a `queued` row and returns the id ([runner.ts:13-28](../src/jobs/runner.ts)) |
| start | `createAndStartJob` → `startJob` → **fire-and-forget** `runJob(id).catch(log)` (`:100-104`) |
| run | `runJob` sets `running` + `started_at`, loads the row, `await handler(job)`, then writes `succeeded` + `result` or `failed` + `error` + `finished_at` (`:106-139`) |
| queue | **none.** No external queue, no worker process — in-process only, by design (CLAUDE.md, "Architecture: async job pattern") |
| concurrency | a batch's own unit pool: `BATCH_CONCURRENCY`, default **2** ([generateTrackImages.ts:81](../src/jobs/handlers/generateTrackImages.ts)); `runBatch`'s worker pool is `runner.ts:85-98` |
| polling | the CMS reads the `jobs` table directly. RLS: one policy, `admin read jobs` SELECT `is_admin()` |
| stop | **does not exist.** No `cancel`, no `stop_requested`, no `stopped` status anywhere in `src/jobs/` |

**Recommendation: a parent pipeline job that `await`s `runJob` on CHILD jobs of the three
existing types.** Not a new worker, and no batch logic copied.

The hook is that **`runJob` is exported and awaitable** (`:106`). A parent handler can do, per
stage: `createJob(type, input)` → `await runJob(childId)` → read the child row back. That gives,
for free:

- the **exact** existing code path per stage — the handler the CMS's own buttons invoke, so there
  is one definition of "the content batch" and no drift;
- a real `jobs` row per stage, which the CMS can already poll and which makes **per-stage retry**
  just "run that stage's job again";
- the parent's own row as the pipeline record (§3).

Two consequences to design around, both from `runJob`'s contract:
- **`runJob` does not throw.** It catches and writes `failed`. So the parent must **read the
  child's status back** to decide whether to continue — it cannot rely on an exception.
- **`runJob` sets the child to `running` itself**, so the parent must not pre-set it.

The alternative — a new worker calling `planTrackContent`/`executeTrackContent` directly — skips
the child rows and therefore loses per-stage retry and the CMS's existing polling, and invites a
second definition of each batch. Rejected.

## 2. Does content tell images which lessons succeeded? It does not need to

**The content batch's `per_lesson` is already explicit:** `{ lesson_id, lesson_name, planned,
done, failed, skipped: {reason: count}, errors[], tokens }` ([batchReport.ts:23-39](../src/lib/batchReport.ts)),
so "which lessons produced content" is directly readable.

**But the image batch does not need telling, and does not accept a subset.** Its input is only
`{ track_id, only_editorially_approved? }` ([generateTrackImages.ts:Input](../src/jobs/handlers/generateTrackImages.ts)),
and its units come from **`sub_segments`** — `planTrackImages` walks
`tracks → lessons → segments → sub_segments` (`:120`, `:179`), one slot per card. A lesson whose
content failed **has no cards**, so it contributes **zero slots** and is already absent from the
plan. The dependency is enforced by the data, not by a parameter.

Two edges worth stating:
- A **partially** successful lesson gets images for the cards that exist. Correct.
- A lesson with cards from a PREVIOUS run whose content failed THIS run would still get images.
  Impossible on a fresh import (no prior cards), and arguably right on a re-run.

So: **no new input, no lesson-subset plumbing.** If an explicit gate is ever wanted, it should be
`only_lessons: string[]` on the image batch — but nothing today needs it.

## 3. Where pipeline state lives — the `jobs` row, plus one endpoint

**A `jobs` row with `result.stages` and the child ids. No new table, no migration for state.**
`jobs.result` is `jsonb` and the CMS can already read the table. A new table would need an
additive migration plus its own RLS policy, and would duplicate what a job row already is.

**⚠ CORRECTION (2026-12-01, found while building).** The paragraph below said a batch is "a
black box until it finishes". That is **wrong for the two batches**. `runJob` does write `result`
only at the end (`:127-131`), but `generateTrackContent` and `generateTrackImages` write their
OWN progress as units complete — `writeProgress()` at generateTrackContent.ts:413 and
generateTrackImages.ts:266, called after every unit. So `done` / `failed` / `total` /
`current_unit` ARE live for those two, and the status endpoint reads them straight from the child
row. Only `generate_lesson_titles` has no live progress (it is one model call, ~12 s), which is
why the status payload also derives counts from the track itself. The rest of this section's
reasoning stands: `ai_generation_log` is still backend-only, so live CALLS and TOKENS still need
the endpoint.

The original text follows, struck through:

> ~~**The catch, and it is the main one in this brief:** `runJob` writes `result` **once, at the
> end** (`:127-131`). So a job in flight shows `running` and nothing else — today a batch is a
> black box until it finishes.~~ Two different problems follow:

- **Between stages** is easy: the parent handler can `UPDATE` its own `result` as each stage
  starts and ends. That is an ordinary write, no migration, and the CMS sees stage transitions by
  polling the parent row it can already read.
- **Within a stage** is not. The child's own result does not exist yet, and the only live record
  of per-unit progress is `ai_generation_log` — **RLS-on with NO policy** (measured), i.e.
  backend-only. The CMS cannot poll it, and should not be given a policy to (the table holds full
  prompts and responses).

**So live within-stage progress requires a backend read endpoint.** It is cheap, because the
correlation convention already does the hard part: **every unit logs with `correlation_id` = the
batch job's id** (CLAUDE.md, "AI generation logging"). Verified on real runs:

| job | type | logged calls |
|---|---|---|
| `b6048680-33ba-4a7c-92f9-4786b589d2ce` | generate_track_images | **94** |
| `f5a994b0-093a-4a0c-a25d-839615fb710c` | generate_track_content | **14** |
| `41e40031-5c8a-4b2a-919e-cbd45c4a2ee8` | generate_track_images | **96** |

A single `GET` can therefore report, live: the parent's stage states, each child's status, and
each child's call count and token sum from the log. Suggested:
**`GET /tracks/:track_id/pipeline`** (or `/pipeline/:job_id`) — admin JWT, read-only, one query
per child.

## 4. Tokens yes, cost needs a decision

`ai_generation_log` columns: `id, created_at, correlation_id, operation, prompt, response, model,
latency_ms, related_entity_type, related_entity_id, notes, blocks`. **There is no cost column**,
and no price table anywhere in the schema.

**Tokens are live and already summable** — inside `response`, in two shapes the existing code
already normalises: OpenAI `usage.{prompt,completion,total}_tokens`, Gemini
`usageMetadata.{promptTokenCount,candidatesTokenCount,totalTokenCount}` ([aiUsage.ts](../src/lib/aiUsage.ts),
used by `batchUsage.ts`). Summing by `correlation_id` gives a running total mid-run, which is
exactly what the status endpoint needs.

**Cost in money does not exist and should not be invented in the backend.** A2's plan preview
deliberately reports "call counts + token estimates … no dollars", because the price depends on
the model each `prompts` row names and changes without notice. **Recommendation:** the backend
reports tokens and calls per stage; the CMS multiplies by rates it holds in its own config if a
money figure is wanted. That keeps one source of truth for prices and one for usage. This is a
**correction to the brief's "tokens, cost"** — flagging rather than silently dropping it.

## 5. Stop and retry

**Stop does not exist today, in any form.** And `jobs_status_check` is
`CHECK (status = ANY (ARRAY['queued','running','succeeded','failed']))`, so a `stopped` status is
**a CHECK change on a shared table — an additive migration, BOTH projects.**

Two layers, with different costs:

- **Between stages: free.** The parent reads a stop flag before starting the next stage. The flag
  can live in the parent's own `input` or `result` (an `UPDATE` from a `POST …/stop` route), so no
  migration is needed for this half.
- **Within a stage ("finishes the current item and halts"): needs the two batch handlers to
  check.** Their unit loops do not consult anything today. It is a small additive change — read a
  flag between units in the same place `runtimeSkips` is recorded — but it is a change to
  `generateTrackContent` and `generateTrackImages`, not to the pipeline.

**On the status itself:** reporting a deliberate stop as `failed` corrupts the one signal the CMS
reads, so **recommend the migration** to add `'stopped'` to the CHECK (additive; nothing today
writes it, so no existing row or query changes). The alternative — `succeeded` with
`result.stopped = true` — avoids a migration but makes "did it finish?" unanswerable from
`status` alone, which is the question the CMS asks most.

**Retry of one stage** = run that stage's job type again on the track. This is safe because every
stage is **already idempotent in the right direction**:

| stage | re-run behaviour |
|---|---|
| titles | scope is `description IS NULL` + `lesson_name = internal_name`, so an already-titled lesson is skipped; a partial pass is resumed, never redone (§2a-tit) |
| content | `mode: 'fill_missing'` is the resume mode; approved content and approved images are **refused** (`approved_content` / `approved_images` skips, invariant from A1) |
| images | one job per image, `approved` images are skipped; a re-run fills gaps |

So a retry is a resume, not a redo — which is also why a stage that half-failed needs no special
machinery.

## 6. Failure modes — and the reaper is wrong in both directions

**Nothing in-process survives a restart.** A Render redeploy, a crash or an OOM kills the parent
and every child mid-flight, and their rows stay `running` forever unless something reaps them.

`reapStaleJobs` ([runner.ts:141-162](../src/jobs/runner.ts)) marks `running` jobs older than
**10 minutes** as `failed` — and it runs **once, at startup** ([index.ts:136](../src/index.ts)),
inside the `app.listen` callback. There is **no periodic reaper**. Measured job durations make
both halves of that a problem:

| type | runs | avg s | max s |
|---|---|---|---|
| `generate_sub_segment_image` | 320 ok / 48 failed | 23 | **1245** (20.8 min) |
| `generate_track_images` | 5 | **249** | 362 |
| `generate_track_content` | 12 | 22 | 65 |
| `generate_lesson_titles` | 2 ok / 3 failed | 12 | 32 |

- **Too short for a periodic reaper.** A single image job has run for **20.8 minutes**. A reaper
  on a timer with a 10-minute cutoff would mark live work as orphaned and the CMS would show a
  failure that is still running. So "just make it periodic" is a bug, not a fix.
- **Unnecessarily long at startup.** At boot, *every* `running` row is dead by definition — an
  in-process job cannot have survived the process. The cutoff only delays the truth: a pipeline
  killed at minute 4 is left `running`, is **not** reaped (4 < 10), and stays `running` **for
  ever**, because the reaper never runs again.

**This bites the pipeline hard**, because a pipeline is long. A 16-lesson full run is roughly
16 content units + ~200 image calls (the 7-lesson Adoption run logged 94 → ~13 calls/lesson), so
the parent would sit `running` for **10–20 minutes** — a window in which any redeploy leaves a
permanently `running` pipeline that the CMS shows as in-progress and no human can clear.

**⚠ SUPERSEDED — the recommendation below was WRONG, and migration 135 is what shipped
instead.** It read: *"at startup, reap `running` jobs with no cutoff (nothing running can have
survived)"*. That premise is false. Render deploys OVERLAP — *"your original instance continues
to receive all incoming traffic while the new instance is spinning up"*, with SIGTERM reaching
the old instance only *"After 60 seconds"* (render.com/docs/deploys, checked 2026-12-01) — so at
the moment a new instance boots, the old one is still running jobs, and an unconditional boot
sweep would kill them.

What shipped (migration 135 + `src/jobs/orphans.ts`): a **heartbeat**. `jobs.heartbeat_at` is
refreshed every 30 s by the owning process and `jobs.instance_id` records which process that is,
so liveness is read rather than inferred from age. The sweep then runs every 60 s with a 3-minute
threshold and is safe under the overlap, because the old instance's jobs are still beating. On
SIGTERM, a process marks exactly its OWN in-flight jobs `interrupted`. The original text is kept
below, struck through, because the reasoning error is the useful part:

> ~~at startup, reap `running` jobs with no cutoff (nothing running can have survived), and leave
> the reaper startup-only. A *periodic* reaper would additionally need a cutoff above the longest
> real job (≥ 30 min) and is not needed if the startup sweep is unconditional.~~

Orphan detail for the pipeline: if the parent dies between stages, the child that already
succeeded keeps its `succeeded` row — so a retry resumes correctly (§5). The parent's
`result.stages` is the record of how far it got, as long as it is written **as each stage
completes** rather than at the end.

## 7. Contract, tests, and the frozen parts

**Nothing here touches the frozen MLP or `card_positions`.** The pipeline orchestrates three
existing jobs, everything it writes is a DRAFT, and it never approves or publishes — so nothing
enters `mlp_item_pool`, which only exposes published items. `card_positions` is a segment-content
concern inside a stage that is unchanged (invariant 2).

**Contract:** `§2a-imp` gains `pipeline` and the tone option, and its dry run gains the
whole-pipeline estimate; a new section for the pipeline job and the status endpoint; `§2f`/`§2g`
gain a line each noting they can be driven as a pipeline stage and that their results are read by
the parent. The `generate_titles` boolean becomes `pipeline: 'titles'` — **a breaking change to a
field shipped today**, so either keep accepting the boolean as an alias or note that the CMS must
change in the same release.

**Tests:** the stage machine is the thing worth testing purely — given child statuses and
per-lesson reports, what does the pipeline do next? That is a pure reducer and should be one
(`src/lib/pipelineStages.ts`), unit-tested for: titles failing stops everything; content
partially failing continues; content totally failing stops; stop between stages; a retry of a
middle stage. The DB-touching parts reuse the existing stub-server route tests.

---

## Recommended design

```
POST /tracks/import { …, pipeline: 'titles' | 'titles_content' | 'full', tone_id? }
   │  (synchronous, as today: track + lessons, all-or-nothing)
   └─► createAndStartJob('run_track_pipeline', { track_id, pipeline, tone_id, quizzes? })
          │
          ├─ stage 1  titles   → child generate_lesson_titles   must fully succeed, else STOP
          ├─ stage 2  content  → child generate_track_content    partial OK; total failure STOPs
          └─ stage 3  images   → child generate_track_images     naturally limited to cards that exist
```

- The parent is a normal job: one row, `result.stages`, updated **as each stage starts and ends**.
- Each stage is a real child job of the existing type, run through `await runJob(childId)` — the
  same code path the CMS's own buttons use.
- `GET /tracks/:track_id/pipeline` serves live status: the parent's stages, each child's status,
  and each child's live call count + token sum by `correlation_id`.
- Stop: `POST /tracks/:track_id/pipeline/stop` sets a flag the parent checks between stages (and,
  with the small batch-loop change, between units).

## Status payload, 16-lesson track, mid-content

```json
{
  "pipeline_job_id": "8f1c…",
  "track_id": "a3d1…",
  "track_name": "Gross Motor | Typical Dev",
  "pipeline": "full",
  "state": "running",
  "started_at": "2026-12-01T15:02:11Z",
  "elapsed_seconds": 214,
  "stop_requested": false,
  "stages": [
    { "stage": "titles", "state": "done", "job_id": "11aa…",
      "started_at": "2026-12-01T15:02:11Z", "finished_at": "2026-12-01T15:02:23Z",
      "elapsed_seconds": 12,
      "items": { "planned": 16, "done": 16, "failed": 0, "skipped": 0 },
      "calls": 1, "tokens": 2380 },

    { "stage": "content", "state": "running", "job_id": "22bb…",
      "started_at": "2026-12-01T15:02:23Z", "finished_at": null,
      "elapsed_seconds": 202,
      "items": { "planned": 16, "done": 7, "failed": 1, "skipped": 0 },
      "calls": 8, "tokens": 9480,
      "failures": [
        { "lesson_id": "c4e2…", "lesson_name": "Reaching across the middle",
          "error": "LLM stopped with finish_reason=\"length\" — not parseable" }
      ] },

    { "stage": "images", "state": "waiting", "job_id": null,
      "items": { "planned": null, "done": 0, "failed": 0, "skipped": 0 },
      "calls": 0, "tokens": 0 }
  ],
  "totals":   { "calls": 9,  "tokens": 11860 },
  "estimate": { "calls": 232, "tokens": 243000,
                "basis": "measured averages, ai_generation_log, last 60 days" }
}
```

`estimate` is the dry run's number, carried onto the pipeline row at creation so "so far vs
estimate" is one subtraction. `planned` for images is `null` until that stage plans, because the
slot count is not known until the cards exist — which is the honest answer, not 0.

## Slice plan

**Backend A — the pipeline (no migration):** `src/lib/pipelineStages.ts` (pure reducer + tests);
`run_track_pipeline` handler awaiting `runJob` per stage; `pipeline` on `POST /tracks/import`
(keeping `generate_titles` as an alias); `GET /tracks/:id/pipeline`; contract.

**Backend B — stop (one additive migration):** extend `jobs_status_check` with `'stopped'`;
`POST …/pipeline/stop`; the between-units flag check in the two batch handlers.

**Backend C — the reaper fix (two lines, do it first):** unconditional startup sweep of `running`
jobs. It is independent, strictly more correct than today, and without it a redeploy mid-pipeline
leaves a row nobody can clear.

**CMS:** the pipeline choice and tone on the import screen; the estimate in the preview; a live
stage view polling the status endpoint; Stop and per-stage Retry.

**Decide before building:** whether `pipeline` replaces or aliases `generate_titles` (a field
shipped today), and whether money cost is wanted at all given §4.
