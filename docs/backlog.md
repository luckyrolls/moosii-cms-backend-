# Backlog

Prioritised, not-yet-scheduled work for this repo. P1 = next, P2 = soon, P3 = when convenient.
An item leaves this file when it ships (record it in `api-contract.md` / `migrations/README.md`).

## P1

### DONE 2026-12-03 — local env split per project
Was: one `.env` served three projects, so switching meant hand-editing it, and `DOMAIN=financial`
got left beside Moosii's `SUPABASE_URL` — a pairing the boot check refuses, so the local server
would not start for a reason nobody had looked at. Now `.env.<project>` + a `.env.active` pointer
+ `npm run env:*` (`src/lib/envFiles.ts`). ⚠ **`.env.financial` still needs its `SUPABASE_URL` and
`SUPABASE_SERVICE_ROLE_KEY` pasted in** — the old single `.env` held Moosii's pair, so there was
nothing to copy across. Left for Mark; the file carries the instruction in its header.


### Re-importing a populated track silently duplicates every lesson
**Why:** invariant 9's idempotency key is `(track_id, lesson_name)` (061's partial unique index,
062's `ON CONFLICT` target), but `lesson_name` is the **parent-facing title the LLM writes fresh on
every run**. Import the same sheet into the same track twice and the second pass proposes 16 new
titles, hits no conflict, and inserts 16 duplicate lessons — each one then generating a full segment
(98 cards + 16 quiz questions) at full LLM cost. This is not hypothetical: it happened to
`Fine Motor | Typical Dev` (9f15b0ff), imported 2026-07-25 and again 2026-12-02, and migration 140
deleted the older half. The sheet's Short Title *is* stable and *is* carried — into `internal_name`,
which is not the conflict target, and which pre-Dec-2026 rows do not even hold (062 falls back to
`lesson_name` when the caller supplies none, so July's `internal_name` is itself a generated title).
So no existing key could have caught it, and a third import would add 16 more.
**What:** decide the identity rule and enforce it structurally, not in a prompt. Options, cheapest
first: (a) have `POST /tracks/import` REFUSE, or require an explicit `allow_duplicates`, when the
target track already holds unarchived lessons — a single guard in the route, catches the real
mistake without touching the schema; (b) make the import always send the sheet Short Title as
`internal_name` **and** add a partial unique index on `(track_id, internal_name) WHERE archived_at
IS NULL`, giving a second conflict target that is stable across runs — needs a backfill decision for
the rows whose `internal_name` is a generated title; (c) both. (a) is the one that stops the bleeding.
Note the CMS picker also needs the `id`-keying fix (flagged to the moosii-cms seat) — a namesake
track and a duplicated track are the two halves of the same confusion.

### Storage orphans left by migration 140 (and by any SQL content delete)
**Why:** 140 deleted 101 `content_images` rows and their 98 cards in SQL, which leaves **101 image
files under `illustrations/…` in the `lessons` bucket and 3 `image_assets` rows** with nothing
referencing them. The ONLY path that cleans storage is the backend's `purgeImagesForSubSegments`
(`src/storage/purgeImages.ts`), which must remove the storage object BEFORE the DB rows; a migration
cannot call it, and an apply is the only sanctioned write to a live database, so 140 did the DB half
and accepted the leak. Pure bloat — no correctness impact, and the P0001 trigger that would once
have made this loud was dropped by 054.
**What:** a reconciliation sweep that lists `storage.objects` under the `lessons` bucket with no
matching `content_images.storage_path`, and `image_assets` rows no `sub_segments.image` points at,
then removes them through the backend (service role) rather than SQL. Worth doing as a small admin
route or one-off script so it covers the ~130 MB of other known image bloat at the same time (see
the `ai_generation_log` base64 item). Until then the orphans are harmless.

### Moosii storage: blanket `allow_all` policies
**Why:** Moosii has two storage policies with no condition, for role `public` and every command:
`allow_all` on `storage.buckets` and `allow_all` on `storage.objects`. Policies are OR-ed, so anyone
holding the anon key can read, upload, overwrite or delete any object in any bucket — including the
`lessons` images the app shows (the `sub_segments.image` → `image_assets` chain) — and create or alter
buckets. The narrower policies beside them (`transaction-images` own-folder, `moosi` bucket) are made
moot. Found 2026-09-16 while diffing Moosii and financial for migration 087; not copied to financial.
**What:** confirm what legitimately writes storage directly (the backend uses the service role and
bypasses RLS; the CMS only reads public URLs; the app — moosii-rn seat — may upload to `moosi` /
`transaction-images` / `onboarding`), then drop both `allow_all` policies in a Moosii migration, keeping
or adding bucket-scoped ones for the real app paths. Public buckets stay readable by URL without a
policy. Needs the moosii-rn seat to confirm its upload paths first.

### RLS disabled + anon full CRUD on 15 `public` tables (both projects)
**Why:** `content_approvals` (publish audit), `prompt_blocks`, `prompt_block_versions`, `ai_generation_log`,
`source_documents`, `lesson_source_documents`, `image_assets`, `content_edits`, `screen_help`, `topics`,
`notification_log`, `subscription_plans` and three leftovers have RLS off, and anon holds S/I/U/D/T on
all of them. Anyone with the anon key could rewrite prompts or delete the audit through PostgREST —
anon is revoked by 099 (tourniquet); authenticated still has full access, RLS still off.
`FINDINGS-anon-views.md` §6.
**What:** caller sweep per table (backend-only vs CMS-direct vs app), then RLS on: no policy for
backend-only; admin policy for CMS-direct; signed-in read for `topics`. Drop the `_MM_unused` and dedupe leftovers.

### `new_user_tracks` still names the EMPTY July tracks, not the ones holding content
**Why:** `new_user_tracks` is the "every member gets it" default arm of the plan — CROSS JOINed in
`user_active_tracks_for_user` (`037:59`, `045:50`, `074:167`, `119:177`) and filtered on archival
only. Migration 128's backfill swept Michelle's seven July-2026 "Typ Dev" tracks into `legacy` +
archived, and the default-arm list still points at those shells. Where a track was **revived** the
wiring is right — as of 2026-12-02, Fine Motor `9f15b0ff` (16 lessons after 140), Safety
`8a295f49` (16) and Sleep `e76d8561` (16, unarchived by 139 and since imported) are all in the
list, live and holding content. Where a **new** track was created instead, the content is orphaned
from the arm:
- **Gross Motor** — the arm names the EMPTY legacy `3e2203cc`; the built `b27a8728` (16 lessons,
  images complete) is absent.
- **Speech & Language** — absent entirely. 138 deleted the legacy row's arm entry along with the
  track, and `3caf78fa` (16 lessons) was deliberately not added in its place.

That is 32 lessons reaching nobody through the default arm. The remaining legacy entries are
archived and therefore inert, except two that are archived but hold lessons (`Baby Sleep - mm` 8,
`Parental Sleep Problems` 5) — also filtered out by archival, so harmless. Three live entries are
empty shells (Cognitive `c13d8112`, Social/Emotional/Sensory `351aaa24`, New Parents `dcb7be0d`).
Found 2026-12-02 while applying 139; re-measured after 138 and 140. Harmless today only because no
real users exist (invariant 3) — it is a silent wiring error, not a visible failure.
**What:** decide the rule first — either keep reviving originals (which keeps Michelle's
spreadsheet hyperlinks resolving, since they carry the old ids) or accept new rows and reconcile
the list. Then one Moosii migration to repoint/add the `new_user_tracks` rows for the tracks that
actually hold content, and drop the entries for shells that stay empty. The concrete minimum is two
rows: repoint Gross Motor at `b27a8728` and add Speech `3caf78fa`. There is no backend route and no CMS surface for this table today, so a
migration is the only path; worth asking whether it needs a CMS surface at all.

### Revoke anon on the two `renumber_track_*` functions (hygiene)
Left over from the `FINDINGS-rpc-grants.md` audit after 094/095 closed the real holes (095 applied both
projects 2026-09-26). Both are guarded by `is_admin()`, so anon EXECUTE is inert; revoke anon, keep
authenticated (the CMS calls them).

## P2

### Reaper should also fail jobs stuck in `queued`
**Why:** `reapStaleJobs` (`src/jobs/runner.ts`) fails only `running` jobs older than 10 min. A job
enqueued just before a deploy/restart never starts and stays `queued` forever; on 2026-10-01 six were
failed by hand (4 financial image jobs from 2026-09-28, 2 Moosii from June/July). Worse than cosmetic:
`enqueueRebuildAllIfIdle` / `enqueueRebuildUserIfIdle` JOIN an existing queued job, so an orphaned
queued `rebuild_mlp` would silently swallow every later rebuild.
**What:** at startup, also fail `status='queued'` rows whose `created_at` is older than a threshold
(e.g. 10 min — any queued row at boot predates this process), with error message "Job orphaned while
queued". No migration.

### Segment content + quiz ignore the row's model provider
**Why:** `callAndParseCards` (`src/jobs/handlers/generateSegmentContent.ts`) and `generateQuiz`
call `getLLMClient("openai")` whatever the prompt row's model. CLAUDE.md's rule is that DB-composed
callers derive the provider via `providerForModel` (the review already does). Latent while every
segment/quiz row is `gpt-*`; a `gemini-*` tone would hit the OpenAI client and fail.
`docs/FINDINGS-doc-grounded-generation.md` §8.2.
**What:** `providerForModel(promptRow.model, "openai")` in both, plus a test.

### Regen-prompt pre-fill shows the legacy length block, not the size profile
**Why:** `GET /segments/:id/regen-prompt` (`src/routes/segments.ts`) returns `editable.length` from
`length_block_id`, but generation renders the tone's size profile (`resolveLengthContent`). For any
tone with a profile, the editor shows text that isn't in the real prompt, and sending it back
unchanged as `overrides.length` silently replaces the profile. FINDINGS §8.10.
**What:** return `resolveLengthContent(promptRow)` and only send `overrides.length` when edited
(CMS seat for the second half).

## P3

### Fact recency is recorded but never read (`last_confirmed_at`)
**Why:** checked 2026-11-06 for D6. Nothing anywhere treats a fact as stale: the track arm (074) and
`user_facts_latest` (071) read the latest VALUE only, insights (`src/demo/partner.ts`) read value +
source, and `observed_at` is used just as the idempotency key, the latest-wins sort and the
"after the commitment" test in `resolve_activity_followups` (113). It is displayed raw by the CMS
inspector (`GET /facts/:user_id`) and as the x-axis of the fabricated demo outcome series. moosii-rn
and moosii-cms do not read facts at all; moosii-reader reads only that series. So a no-op push
(D6) losing its "we heard the same thing again" signal costs nothing today.
**What:** if a staleness rule, an estimated-value decay or an "as of" display ever lands, a no-op
push should still record that the value was re-confirmed — a `last_confirmed_at` on `user_facts`
bumped by `recordFacts` on the no-op path (no new row, no rebuild), surfaced through
`user_facts_latest`. Needs a migration; not worth one before a reader exists.

### `completed_items`: lesson rows must carry `lesson_id`
**Why:** F29's unique key (111) is `(user_id, lesson_id) WHERE item_type = 'lesson'`; a lesson row with a NULL
`lesson_id` escapes it and the trigger falls back to `item_id`. 0 such rows on both projects (2026-10-13), and RN
always sets both. **What:** `CHECK (item_type <> 'lesson' OR lesson_id IS NOT NULL)` (and `= item_id`), both projects.

### Drop the six no-caller views
`v_lesson_details`, `v_segment_details`, `lessons_with_track_name`, `lesson_segment_counts_with_track`,
`sub_segment_image_fallback`, `sub_segments_image_fallback` — no code callers in any repo
(`FINDINGS-anon-views.md` §1). After 098, and after confirming nothing outside the repos reads them.

### Audit card and quiz review resets
**Why:** a reset of `review_state` / `answer_status` leaves no trace, so "who or what cleared these
approvals, and when" cannot be answered from the data. Seen 2026-09-15: FINDINGS-unarchive-approvals.md.
**What:** write a `content_approvals` row (action `review_reset`; actor from the JWT on backend
paths, null from triggers) from `sub_segments_reset_review` and `quiz_reset_review` (migration 066)
and from `resetCardsAndReport` (`src/lib/cardReview.ts:54`). Needs a migration (the triggers, plus
the action value if `content_approvals.action` is constrained). Only log when a row actually moved.

### Approve routes log only when cards moved
**Why:** `POST /lessons/:id/editorial-approve` logs `editorial_approve` even when zero cards moved
(`src/routes/lessons.ts:164-165`, `fromState='draft'`), so a repeat click is indistinguishable from
a real re-approval in the audit log. Seen 2026-09-15: FINDINGS-unarchive-approvals.md.
**What:** call `logApproval` only when `cards_updated > 0` (and the equivalent check for the
clinical approve / `approve_segment_bundle` result). No migration.

### Repo has no migration for `content_findings.category`
**Why:** the review writes `category` for best_practices, and the column exists live on both
projects, but no file in `migrations/` creates it, so a rebuild from the files would break the
review. FINDINGS §8.12.
**What:** an idempotent `ADD COLUMN IF NOT EXISTS` migration matching the live definition, recorded
as already applied on both projects.

### `ai_generation_log.blocks` records defaults under overrides
**Why:** regen logs the tone's default block ids even when `structure_block_id` / `size_profile_id`
is overridden, and never logs a size profile. Only `notes` shows the deviation. FINDINGS §8.9.
**What:** log the resolved ids (and `size_profile`).

### Grounded-generation follow-ups (`use_source_documents`)
Shipped 2026-10-12 without these (FINDINGS-doc-grounded-generation.md, open questions):
per-card provenance (`sub_segments.grounding jsonb`, a migration) if the CMS should show the doc
versions per card; the option on `generate_track_content` (decide: fail vs skip lessons with no
docs); a CMS editor for the grounding block (the text is now DB block `grounding_v1`, migration 110,
editable only by SQL); a size cap at ingestion (`POST/PATCH /source-documents`, against
`app_settings.grounding_max_chars`); a voice-lint rule for citation leaks ("according to the
document…"); chaining the doc_grounded review (after review dedup).

### `rebuild_mlp scope:all` silently skips users with no `public."user"` row
**Why:** `rebuildAllUsers` enumerates `user_mlp_data` (`src/jobs/handlers/rebuildMlp.ts:703`), whose
definition is `FROM "user" u LEFT JOIN child_info` — so the row set IS `public."user"`. On Moosii
that is 11 users, while `user_mlp` holds plans for **18**. The 7 others are app parents with no
`public."user"` row (1–2 children each, complete birth data), and CLAUDE.md already records that
`public."user"` only partially covers the auth-uid space. Their plans are frozen at 2026-06/07 and
no `scope:all` rebuild will ever touch them. Found on 2026-11-30, when the post-130 rebuild cleared
26 of 33 stale rows and left 7 — still naming the 4 lessons migration 130 unpublished (27 rows name
an unpublished lesson in total). `user_mlp_not_completed` does not filter `is_published`, so such a
plan can offer a lesson the app can no longer open (`useLesson` throws with no `complete` segment).
**What:** a decision first — either widen the rebuild's user set to every uid that HOLDS a plan
(union `user_mlp.user_id`), or delete the orphan plans outright and keep the rebuild's definition of
eligible. Then one migration or one job change, plus a note in `api-contract.md` §3 about what
`scope:all` actually covers. Not urgent while invariant 3 holds (no real users), but it is a silent
gap in a job whose name promises "all".

### 128's harness `run.sh` can no longer apply 128
**Why:** `docs/drafts/128-catalog-modes/run.sh` restores a schema-only dump of live Moosii and then
applies `migrations/128_catalog_modes.sql`. Now that 128 IS live, the dump already carries
`tracks.test_group` and `tracks_mode_insert_default_trg`, so every fixture row is born with a
`test_group`, the backfill's `WHERE test_group IS NULL` matches nothing, and the run dies at
`128 VERIFY: 4 track(s) outside the active mode (mem) are still active`. The migration is fine —
the harness's assumption that the dump predates it is not. Found while building the 129 harness
(`docs/drafts/129-approval-safety/README.md`, trap 1), which sidesteps it by asserting 127/128
arrived with the dump instead of applying them.
**What:** one line — drop the 128 apply step and assert the dump already contains it, as the 129
harness does. Any later harness in this family inherits the same rule.

### `distress_detections.user_id` and `health_detections.user_id` have no FK
**P3.** Measured read-only on all three projects 2026-12-06: the only FK on either audit table is
`event_id -> user_update_events(id) ON DELETE CASCADE`. `user_id` is a bare `uuid NOT NULL`. So
deleting an auth user leaves its distress and health audit rows behind, and nothing stops a
typo'd uuid being written. `symptom_detections` (migration 144) closes this for the NEW table —
`user_id` is FK `auth.users(id) ON DELETE CASCADE`, the 076 / decision-D1 convention — which
leaves the two older siblings inconsistent with it.
**Why it is P3 and not done here:** backfilling the FK means first proving every existing
`user_id` is in `auth.users` (an orphan makes the `ALTER TABLE ... ADD CONSTRAINT` fail), and that
is a data question per project, not a schema change. Also note `user_update_events.user_id` itself
has no FK and is NULLABLE, so the whole subtree admits a uid auth.users does not know.
**Target `auth.users`, never `public."user"`** — it does not cover every auth uid.
