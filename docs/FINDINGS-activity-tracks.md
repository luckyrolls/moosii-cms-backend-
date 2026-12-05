# FINDINGS — activity tracks (a track-level flag, kind stamped at insert)

2026-12-04 · Investigate-first · **no code, no migrations written.** All three projects read in
`BEGIN TRANSACTION READ ONLY` blocks; `moosii-cms` read-only, nothing edited there.

**Decision being costed (Mark, 2026-12-04):** activities get their OWN tracks and the MLP merges
them into the path. A track can be flagged an "activity track"; everything generated on it is saved
as `kind='activity'`. No mixing inside a track. **No `kind` field added to the lesson /
coverage_audit output schemas.**

This supersedes nothing in [FINDINGS-activities.md](../FINDINGS-activities.md) (2026-09-30) — that
report chose `lessons.kind` and proved the MLP is untouched; migration 107 delivered it. What
changes is only *where the kind comes from*: a track flag instead of per-lesson authoring.

> **STATUS 2026-12-05 — BUILT, with one decision REVERSED.** Migration 142 applied the flag and
> its guard on all three projects; `migrations/onward/004` seeded onward's `activity_set` prompt
> row. **A2 is reversed:** this report recommended, and the first build shipped, a coverage audit
> that REFUSED an activity track (`400 activity_track_not_auditable`) on the grounds in §3 — that
> an activity set is not a coverage problem. That was wrong on one practical point the report did
> not weigh: **the coverage audit is the CMS's only generate door**, so refusing it left an
> activity track with no generation path at all. The audit now RUNS on an activity track and reads
> `activity_set` (the same row `generate_lessons` uses), with the two gap-fill headers rewritten so
> the runtime message does not fight the prompt's inverted anti-redundancy rule; proposals are
> accepted through the unchanged `POST /lessons/coverage-accept`, which already stamps
> `kind='activity'`. `activity_track_not_auditable` NO LONGER EXISTS. The only refusal left is
> `400 activity_set_prompt_missing`, for a deployment that flagged a track but never seeded the
> prompt. **§3's analysis still stands and is the reason `activity_set` exists** — it is why the
> audit cannot simply reuse the `coverage_audit` prompt on a flagged track. Canonical behaviour:
> `docs/api-contract.md` §2m.

## TL;DR

- **Schema: one boolean.** `tracks.is_activity_track boolean NOT NULL DEFAULT false`. Purely
  ADDITIVE — no function replacement, no view change, no grant, no RLS change. It is the smallest
  thing that works.
- **The insert path needs NO database change at all.** `create_lessons_with_segments` has accepted
  `kind` since **migration 107** (`coalesce(l.kind,'lesson')` in its explicit insert list, confirmed
  by reading the live function on onward). Nobody passes it today. Three call sites each add one
  field.
- **The prompts WILL resist, and a track description is not enough.** 59 occurrences of "lesson"
  across onward's two curriculum `system_message`s, an output array literally named `classes` with
  `lesson_name`, a coverage-by-topic method, and — onward-specific — a safety rule that bans
  "exercise instruction beyond 'gentle' and 'at your own pace'", which is most of what an activity
  on Movement or Energy would say. An activity variant needs its own `prompts` row under a NEW
  `prompt_type`; a second active `lesson` row would break the loader's `.single()`.
- **Downstream is mostly already built.** `activity_finish` already gates on `kind='activity'`;
  segment content already picks `activity_v1` from the lesson's kind; onward has that block (002).
  The gap is quizzes: nothing anywhere is kind-aware, so an activity track would get quizzes if the
  caller asks for them.
- **Nothing here touches the frozen MLP** (invariants 1 and 8) — see §4.1, which also flags the one
  real consequence: plan density becomes a function of track priority.
- **There is no track create/update route in this backend.** The CMS writes `tracks` directly. §5.

---

## 1. The smallest schema change

```sql
ALTER TABLE public.tracks
  ADD COLUMN IF NOT EXISTS is_activity_track boolean NOT NULL DEFAULT false;
```

**Name.** `is_activity_track` reads correctly at both call sites (`track.is_activity_track` →
`kind: 'activity'`) and cannot be confused with `lessons.kind`. The alternative — `tracks.kind text
NOT NULL DEFAULT 'lesson' CHECK (kind IN ('lesson','activity'))`, mirroring `lessons.kind` and
`questionnaire.kind` — is one column too, costs a CHECK, and buys room for a third kind later. The
boolean is smaller and the decision is binary today. **Open question 1.**

**Class: ADDITIVE.** Specifically:

| | |
|---|---|
| New table | no → no RLS enable needed (every new table must; a column inherits) |
| Function replaced | **no** — the RPC already takes `kind` (107). No md5 guard, no DROP+CREATE |
| View changed | no — `mlp_item_pool` has an explicit column list and does not select from `tracks` |
| Grant needed | **no** — verified: `tracks` carries TABLE-level SELECT for `anon` and `authenticated` on financial and onward, so a new column is readable automatically. Contrast 107, which needed `GRANT SELECT (kind) ON lessons TO anon` because `lessons` is COLUMN-granted there (anon holds 10 of 34 columns, no table grant) |
| RLS | unchanged — policies are row-level, so the existing admin-write / signed-in-read policies cover the new column |
| Types | `npm run gen:types` after, and read the diff |
| Projects | all three (invariant 4: one codebase, one schema). Moosii and financial get a column they do not use yet; `DEFAULT false` means zero behaviour change there |

**VERIFY that existing rows are untouched.** `ADD COLUMN … NOT NULL DEFAULT false` is a catalog-only
rewrite in PG 11+, so the proof is cheap and should be explicit:

```sql
-- PRE-CHECK: capture the shape before
CREATE TEMP TABLE before_NNN AS
  SELECT count(*) AS n, count(*) FILTER (WHERE archived_at IS NULL) AS live,
         md5(string_agg(id::text || coalesce(track_name,'') || coalesce(track_type,'') ||
                        coalesce(priority::text,''), '|' ORDER BY id)) AS fingerprint
    FROM public.tracks;
-- VERIFY: same count, same fingerprint, and nobody is flagged yet
--   count(*) FILTER (WHERE is_activity_track) = 0
--   the fingerprint and both counts equal before_NNN
```

That is stronger than "the column exists": it proves no row's identity, name, type or priority
moved, which is the only way an additive column can go wrong (a trigger firing on the implicit
update — `tracks` has none that touch these columns, checked).

**Idempotency**, following 107's own pattern: `ADD COLUMN IF NOT EXISTS`, and if the `kind`-text
variant is chosen instead, add the CHECK only when `pg_constraint` lacks it.

---

## 2. Every place a generated lesson row is inserted

**Only three, and they funnel into two calls of one RPC.** No other code path inserts into
`lessons`, and there is **no CMS-direct lesson insert** (checked `moosii-cms` read-only: zero
`from('lessons').insert`). So stamping `kind` at these three places is complete.

| # | Path | Where | Has the track already? | Change |
|---|---|---|---|---|
| 1 | `generate_lessons` job | [generateLessons.ts:243-254](../src/jobs/handlers/generateLessons.ts:243) builds the rows, RPC at `:263` | **yes** — loads `track_name, description` at [:122](../src/jobs/handlers/generateLessons.ts:122) | add `is_activity_track` to that select; add `kind:` to each row |
| 2 | `POST /lessons/coverage-accept` (coverage-audit accept) | [lessons.ts:294+](../src/routes/lessons.ts:294), via `createLessonStubs` | **no** — it reads `topics` only, never `tracks` | needs a new one-row `tracks` lookup by the `track_id` it already receives |
| 3 | `POST /tracks/import` | [tracks.ts:486-498](../src/routes/tracks.ts:486), via `createLessonStubs` | **yes** — `track` row (and it may create the track) | add the column to the two selects; for a track it creates, the flag comes from the request or stays false |

Shared tail: [`createLessonStubs`](../src/lib/lessonStubs.ts:113) → `db.rpc("create_lessons_with_segments", { p_lessons: rows })`.

**What makes this cheap:** the RPC populates rows with
`jsonb_populate_recordset(null::lessons, p_lessons)`, which coerces by column name against the
`lessons` rowtype, and its explicit insert list already ends with
`coalesce(l.kind, 'lesson')   -- ADDED (107)`. So a caller that adds `kind` to the object gets it
persisted, and a caller that does not behaves exactly as today. Verified against the live function
on onward, not just the migration file.

Code change, in full: one optional field on `LessonStubRow`
(`kind?: "lesson" | "activity"`, [lessonStubs.ts:73](../src/lib/lessonStubs.ts:72)) and three call
sites resolving it as `track.is_activity_track ? "activity" : "lesson"`. Nothing in the RPC,
nothing in the schema beyond §1.

### 2.1 Two traps in "stamp at insert"

- **A flag flipped AFTER the lessons exist does nothing.** `kind` is stamped once, at insert. Flip a
  track to activity later and its existing lessons stay `kind='lesson'` — silently, with no error
  and nothing in the CMS to show the mismatch. Either the flag is set at track creation only, or
  the flip needs a backfill (`UPDATE lessons SET kind=… WHERE track_id=…`), or the CMS refuses the
  flip on a non-empty track. **Open question 2.** The same asymmetry already exists for
  `questionnaire.kind` and has never bitten, because a questionnaire's kind is chosen at creation.
- **Un-flagging can be refused by the database.** `lessons` carries
  `CHECK (kind = 'activity' OR (followup_after_days IS NULL AND verify_fact_key IS NULL))`. So a
  lesson that has a follow-up configured **cannot** go back to `kind='lesson'` — the UPDATE fails
  with **23514**. Any backfill that un-flags must clear those two columns in the same statement.
  **Open question 3.**

---

## 3. Would the lesson / coverage_audit prompts resist? Yes. Is the track description enough? No.

Tested read-only against onward's live rows (`prompt_type IN ('lesson','coverage_audit')`,
`is_active`). Moosii's differ by md5 but are the same documents structurally; as established
2026-12-04, **neither project's curriculum prompts mention activities at all** — zero matches for
`activit` in any of the six `system_message`/`output_schema` values across moosii, financial and
onward.

**Four independent sources of resistance**, in increasing severity:

1. **Vocabulary.** 59 occurrences of "lesson" across the two onward system messages. The output is
   an array named `classes` whose items are `lesson_name`, `description`, `topic`, `priority`,
   `band_rationale`, `safety_sensitive`, `coverage_rationale`, `internal_name` — with
   `additionalProperties: false` and no `kind`, which the decision keeps that way. So **nothing in
   the model's output can mark an item as an activity**; the only observable difference would be the
   phrasing of the titles, which is exactly the thing you cannot inspect or enforce.
2. **Role.** "You are the curriculum designer. Generate a coherent SET of lesson stubs for ONE
   learning track — titles, objectives, and metadata, NOT lesson body content." The audit's is
   "AUDIT the existing coverage … and PROPOSE only the lesson stubs needed to fill genuine gaps."
3. **Method.** Both are coverage engines: "ENUMERATE the DISTINCT topics a reader genuinely needs
   covered to master this track", one lesson per topic, an existence rationale per topic, gap-fill
   against what is already there. A set of activities is not a coverage problem — "10 minutes of
   gentle movement" and "a short walk after lunch" are not distinct *topics*, so the prompt's own
   anti-redundancy rule ("a redundant, filler, or padded topic is a FAILURE") would actively
   suppress the second one.
4. **⚠ Clinical, onward only — the hard blocker.** The lesson prompt opens: "Never give or imply a
   diagnosis, a treatment, a medication, a dose, a supplement, or **exercise instruction beyond
   'gentle' and 'at your own pace'**", and the `safety_sensitive` trigger list includes "exercise,
   movement, physical limits or rehabilitation". An activity is by definition a concrete instruction
   to do a specific thing — which is what that sentence forbids on the physical tracks where
   activities are most obvious (T04 Rebuilding Energy, T05 Moving Again, T06 Building Strength).
   Every such activity would also come back `safety_sensitive = true`, so it cannot publish without
   a clinician anyway (invariant 11; `docs/provisional-clinical-decisions.md`). **This is not a
   wording problem that a better prompt solves — it is a clinical boundary.**

**Is the track description alone enough?** It reaches the model — step 1 is literally "From the
track's name and description, ENUMERATE the DISTINCT topics…", and the audit is given the same two
fields. So a description like "Every item on this track is one small thing to do this week" *will*
shift the titles toward actions. But it cannot change the role line, the coverage method, the field
names, the absence of a kind field, or point 4. You would be relying on tone to defeat four explicit
instructions, with no way to verify the result except reading all 29 proposals.

**Recommended shape (not built):** a separate `prompts` row per path for activity tracks. It must be
a **NEW `prompt_type`** — e.g. `activity_stubs` and `activity_coverage_audit` — because the loader
is `.eq("prompt_type", …).eq("is_active", true).single()`
([generateLessons.ts:49-56](../src/jobs/handlers/generateLessons.ts:49)), so a second *active*
`lesson` row makes every run fail with PGRST116 rather than picking one. The handler then selects
the prompt_type from the track flag — the same one-line resolution as §2. The output schema can stay
byte-identical to the lesson one (same nine fields), which keeps the "no kind field in the schema"
decision intact: kind comes from the track, never from the model. **Open question 5.**

---

## 4. Anything downstream that treats `kind='activity'` differently

### 4.1 The MLP — nothing to flag, with one design consequence

`mlp_item_pool` (read live on onward) selects an explicit list —
`item_id, item_type, track_id, priority, item_name, item_description, min_child_age, max_child_age,
is_published, with_quiz` — from `lessons` UNION ALL `questionnaire`. **No `kind`, no join to
`tracks`.** So an activity rides the pool as `item_type='lesson'`, is ordered by track
priority/weight and item priority like anything else, and leaves the plan when a `completed_items`
row exists. `generateFullMLP` / `computeUserMlp`, `user_mlp`, `user_active_tracks_for_user`: all
untouched.

**→ Invariants 1 and 8 are NOT touched by this change**, on the same condition FINDINGS-activities
set: `kind` stays out of the pool, out of `user_mlp` and out of the algorithm. A track-level flag is
if anything safer than per-lesson authoring, because the flag never goes near the pool either.

⚠ **The consequence Mark should see:** with activities on their own tracks, **the plan's activity
density is controlled entirely by that track's `priority` and `weight`** — there is no "one activity
every N lessons" knob, and adding one would be an MLP change. On onward, 003 just set
`priority = slot * 50`, so an activity track placed at slot 3 puts its whole contents near the top
of every member's path. The lever that exists today is `tracks.weight` (default 30; the MLP reads
it). **Open question 7.**

### 4.2 Already kind-aware, and already correct

- **Follow-ups.** `activity_finish` gates hard:
  `IF l.kind IS DISTINCT FROM 'activity' THEN RAISE 'activity:not_activity: lesson % is not an
  activity'`, surfaced as 400 `not_activity` by [routes/activities](../src/activities/router.ts:33).
  `activity_followup_answer` and `resolve_activity_followups` sit behind the same row. So the flag
  is precisely what unlocks the Did it / I'll do it / Not for me surface — nothing else to wire.
- **Content shape.** `planStructure` returns `source: "activity"` when `kind === 'activity'` and the
  caller opted in ([structureChoice.ts:30](../src/lib/structureChoice.ts:31)); the opt-in callers are
  `generate_segment_content`, `regen_segment_content` and the track batch — i.e. all of them. It
  then resolves `prompt_blocks structure/activity_v1` **by name**, failing loudly if missing. onward
  has that block (002, 264 chars, its own text). So once `kind` is set, activity content shape
  follows with no further change.
- **Images, review, approval, publishing, archival:** unchanged. An activity is still a `lessons`
  row, which was the whole point of the flag.

### 4.3 `followup_after_days` — no default, and that is fine

`followup_after_days` and `verify_fact_key` are nullable with **no column default**, permitted only
when `kind='activity'` (the CHECK in §2.1). So a track of activities gets follow-ups only where
someone authors them; the flag alone creates none. If every activity on a track should have the same
window, that is a new `tracks` column (e.g. `default_followup_after_days`) or a CMS default —
neither is needed for the first slice. **Open question 6.**

### 4.4 ⚠ Quizzes — the one real gap: nothing is kind-aware

Checked all three layers:

- `generateQuiz.ts` — **zero** references to `kind` or activities.
- `with_quiz` (063, invariant 10) derives from "an approved question exists on the segment the app
  reads", with no kind condition. The column's DB default is `true`, but the BEFORE trigger
  overwrites it, so in practice an activity shows a quiz only if someone approves a question.
- `pairUnits` ([generateTrackContent.ts:88](../src/jobs/handlers/generateTrackContent.ts:88)) pairs a
  quiz with any content unit the plan contains; the pipeline's `quizzes` flag is a per-run boolean
  over the whole track ([pipelineStages.ts:275](../src/jobs/pipelineStages.ts:275)).

So **an activity track would generate quizzes if the caller ticked the box** — and a quiz about a
thing you were asked to go and do is nonsense. My recommendation: **activities skip quizzes**,
enforced in the planner (drop quiz units for lessons whose `kind='activity'`, or refuse `quizzes:
true` on an activity track) rather than in the schema — `with_quiz` must not be written (invariant
10) and no DB change is needed. One filter, two call sites. **Open question 4.**

---

## 5. The API contract change the CMS needs — there isn't a route to change

**`src/routes/tracks.ts` exposes exactly two endpoints:** `POST /tracks/import` and
`POST /tracks/:id/pipeline`. There is **no track create or update route in this backend.** The CMS
creates and updates tracks **directly through Supabase**, with its own column whitelist —
`trackColumns` at `moosii-cms src/data/tracks.ts:28`, insert at `:83`, update at `:101` — one of the
sanctioned CMS-direct write paths (`docs/rls-sweep.md`).

So the contract work splits:

- **Backend (this seat), once the column exists:** regenerate `database.types.ts`; stamp `kind` at
  the three insert paths (§2); and record in `docs/api-contract.md` that `generate_lessons`,
  `POST /lessons/coverage-accept` and `POST /tracks/import` now derive `lessons.kind` from the
  track, naming the migration. The import route may want an explicit `is_activity_track` in its
  request body for tracks it creates — that IS a contract change, and the only one.
- **CMS seat (flagged, not touched):** add the field to `TrackFormValues` and to `trackColumns` so
  create and update carry it, plus the form control and a list badge. RLS already permits an admin
  to update `tracks`, and the column is table-granted, so nothing else is needed. If the flip should
  be refused on a non-empty track (§2.1), that guard belongs here or in a new backend route.
- **If Mark would rather the flag NOT be directly CMS-writable** (because of the flip trap), that
  means the first real track-write route in this backend — materially bigger than the boolean.

---

## Open questions for Mark

1. **Column name and type:** `tracks.is_activity_track boolean` (recommended — smallest, binary
   today) or `tracks.kind text CHECK (kind IN ('lesson','activity'))`, mirroring `lessons.kind` and
   `questionnaire.kind` and leaving room for a third kind?
2. **Flipping the flag on a track that already has lessons:** backfill those lessons' `kind`, refuse
   the flip in the CMS, or leave them as they are? Stamping happens at insert, so today the answer
   is "leave them, silently" — which is the worst of the three.
3. **Un-flagging:** a lesson with `followup_after_days` or `verify_fact_key` set cannot return to
   `kind='lesson'` (CHECK, 23514). Clear those columns as part of the backfill, or refuse?
4. **Quizzes on activity tracks:** skip automatically (recommended), or leave it to whoever starts
   the run?
5. **Prompts:** do activity tracks get their own `prompts` rows under new prompt_types
   (`activity_stubs`, `activity_coverage_audit`)? And given §3.4 — the ban on exercise instruction
   beyond "gentle" and "at your own pace" is a clinical rule, not a style choice — **who writes
   onward's activity voice, and does it need the clinical owner before the first generated activity,
   not just before publishing?**
6. **A default follow-up window per activity track**, or authored per activity?
7. **Plan density:** activities enter the path purely by track `priority`/`weight`. Should an
   activity track carry a lower `weight` so a 10-activity track does not dominate the plan? Any
   "one activity every N items" rule would be an MLP change — frozen, invariant 1.
8. **Scope:** does the column go to all three projects now (invariant 4, one schema — recommended,
   `DEFAULT false` is inert on Moosii and financial), or onward only for the demo?

## Follow-ups for other seats (not done here)

- **moosii-cms:** the track form field, `trackColumns`, a list badge, and — if Mark wants it — the
  guard on flipping a non-empty track (§5).
- **moosii-rn / the reader:** render an activity differently from a lesson. They already have the
  `item_id` and can read `lessons.kind`; FINDINGS-activities notes `useUpcomingMlp.ts:49` already
  selects `lessons (id, description)` by id, so `kind` is one field added there.
