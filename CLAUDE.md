# CLAUDE.md — Moosii CMS Content-Generation Backend

## What this is
The content-generation backend for Moosii's CMS (phase 2). Moosii is a parenting-
education mobile app; this backend powers the internal admin tool that creates and
approves the content the app delivers, plus a few app-facing routes (MLP recompute,
update classification) and, on the financial deployment, a partner facts intake.
One codebase serves THREE deployments — `moosii`, `financial` and `onward` (life after cancer,
from 2026-12-02; a DEMO database — generation and free-text classification are both LIVE there,
and `demo_mode` is what permits approve/publish at all) — each with its own Render service and its
own Supabase project (see invariant 4). Onward's stand-up: `docs/onward-standup.md`.

It is an INTERNAL ADMIN TOOL: ~3 trusted users, desktop, not a public product.
Priorities, in order: fast to build, easy to maintain, easy to debug. Scale,
concurrency, and hardening against untrusted users are explicitly NOT priorities.
Solo developer who leans on AI assistance and values control, visibility, and
debuggability over managed convenience.

## Invariants and traps
Read this first. **Hard cap ~12 entries:** an invariant earns a slot ONLY if violating it
breaks something across a surface boundary (CMS↔app, backend↔DB, provider↔caller, partner↔DB) or
corrupts data. Anything narrower belongs in `api-contract.md`, `docs/architecture-notes.md` or a
code comment. If this section is full, one must be argued out before another goes in. Format is
fixed: one line of rule, one line of file/line evidence.

1. **The MLP algorithm is FROZEN** — flag any slice that touches it before writing code. The ONE sanctioned deviation is CHANGE 4 (2026-09, defect fix only): no usable age → no age tilt, plus a finiteness guard that throws `MlpInvalidWeights` where the round-robin used to loop forever; ranking for every valid input is byte-identical, proven by `npm test` against a frozen pre-fix copy + snapshot.
   → `src/mlp/generateFullMLP.ts:1-20` (faithful BuildShip port: "logic kept IDENTICAL except deliberate changes"); proof `src/mlp/__tests__/generateFullMLP.hang.test.ts`.
2. **`card_positions` = role-by-position** (first/body/takeaway derived from `sequence`), ONE block SHARED by every segment-gen prompt and the reviewer; card edits keep `sequence` contiguous 1..N; never pin a role per card.
   → `prompts.card_positions_block_id`: `src/jobs/handlers/generateSegmentContent.ts:314`, `regenSegmentContent.ts:127`, reviewer `{{card_positions}}` `reviewLesson.ts:107-121`; renumber `src/routes/subSegments.ts:153` (DELETE).
3. **No real users exist** — prefer structural safety (constraints/FKs/NOT NULL) over behavioral rules; wipe-and-rebuild usually beats careful migration. App free text stays gated: no real parents until clinical sign-off (invariant 11).
   → `migrations/045_archive_exclude_tracks_active_set.sql` ("no live users exist yet"); `ON DELETE RESTRICT` in 038/040 (raises **23503** — verified on PG 17, 2026-09-12; 038's header still says 23001 and is wrong).
4. **Shared infra breaks the OTHER consumer — and the OTHER project.** Within a project the CMS and app share one Supabase; across deployments one codebase + one schema serve moosii, financial AND onward. `DOMAIN` env must equal that database's `app_settings.domain` row or the backend exits at boot. Name the second consumer and the other projects before calling an auth/RLS/schema/LLM-provider change done.
   → `src/lib/domain.ts:44` + `src/lib/domainCheck.ts:42` (FATAL mismatch); migrations 064 + 137 (domain CHECK); `src/llm/index.ts:24` `providerForModel`; `migrations/037_user_active_tracks_fn.sql` (fn + view "must stay in sync").
5. **Image purge traps** — remove the storage object BEFORE deleting `image_assets` (else the storage-delete trigger raises P0001); and cascade fires on DELETE, not UPDATE, so an in-place card UPDATE must explicitly clear that card's `content_images` and `content_findings`.
   → `src/storage/purgeImages.ts:11-20`; `src/jobs/handlers/regenSegmentContent.ts:251-260`.
6. **Archival is DERIVED, never stamped** — a lesson is archived if `lessons.archived_at IS NOT NULL` OR its track's is; archiving a track does not bulk-update lessons. Archive/unarchive touches no review state.
   → `migrations/045_archive_exclude_tracks_active_set.sql` (header); `migrations/046_archive_exclude_lessons_item_pool.sql`; `FINDINGS-unarchive-approvals.md`.
7. **Actor from the verified JWT, never the request body; a publish and its audit row are ONE transaction.** Approvals, publish and recompute take the user id from the token; `set_lesson_published` raises (no publish) if the audit insert fails or the actor is null — the inverse of `logApproval`'s forgiving contract, for publish only.
   → `migrations/043_content_approvals.sql` (header); `src/routes/mlp.ts:96`; `migrations/068_set_lesson_published_atomic.sql`, called at `src/routes/lessons.ts:211`.
8. **MLP selection converges on two objects** — `user_active_tracks_for_user` + `mlp_item_pool`; age gate, suppression, fact routing and archival all flow through them, so touching either touches every user's plan.
   → `src/jobs/handlers/rebuildMlp.ts:459,506`; migrations 041/045/046/074.
9. **Lesson creation is IDEMPOTENT per (track_id, lesson_name)** — the RPC is insert-or-select, returning the EXISTING row (`created:false`) instead of a duplicate; it never overwrites, and archived rows are exempt so a name can be reused. Before this, the ONLY duplicate protection anywhere was a sentence in an LLM prompt.
   → `migrations/061_lessons_track_name_unique.sql` (partial unique index = the conflict target); `migrations/062_create_lessons_insert_or_select.sql`; readers use `src/lib/lessonCreateResult.ts`.
10. **`lessons.with_quiz` is DERIVED and READ-ONLY — never set it** (a BEFORE trigger overwrites any value you supply). It means "an approved question exists on the segment the APP reads" — first `seg_status='complete'` segment by `segment_order` NULLS LAST, then `quiz_questions` by `segment_id` only (never `lesson_id`), mirroring moosii-rn `useLesson.ts`/`useQuiz.ts`. To give a lesson a quiz, APPROVE A QUESTION.
    → `migrations/063_with_quiz_derived.sql` (`lesson_with_quiz_derive(uuid)` is the single definition; triggers on `quiz_questions`, `segments` AND `lessons`).
11. **Safety distress is NEVER downgraded, and outranks everything.** Response order: safety > health emergency > self-reported SYMPTOM > same_day > overwhelm/strain > routine > ack; any distress tier, a same_day/emergency band or a reported symptom replaces the ack. Child-symptom narrowing happens at TWO layers — the prompt (rule 6: parent state, not child symptoms) and code — and may only lower strain/overwhelm. The model extracts findings; CODE picks the band from the child's age and the rules. A reported symptom ALSO drops every proposed enrichment for that update — and the GATE closes on an unreadable assessment too (`symptom_unreadable`) while the MESSAGE does not: message and gate fail in opposite directions, deliberately. Every clinical threshold and copy row is `is_provisional` pending the clinical owner.
    → `src/classify/distressNarrowing.ts:6`; `src/classify/responsePrecedence.ts:5,29` (RANK); `src/classify/physicalSymptom.ts:108` (`applySymptomGate` takes the whole result, never a boolean); `migrations/083_classify_prompt_child_health.sql` (rule 6); migrations 080–082, 144; `docs/provisional-clinical-decisions.md` (D1–D13, H-D1..H-D9).
12. **Facts are banded tokens, never amounts, and history is append-only.** A `user_facts` value must be authored vocabulary (FK to `fact_values`, RESTRICT on update AND delete so history cannot be rewritten) and pass the no-numeric CHECK; current value is DERIVED latest-wins. Retire a value by adding a new one.
    → `migrations/070_user_facts.sql:65-72`; `migrations/071_user_facts_latest.sql` (latest-wins view); `docs/api-contract.md` §8.

## The founding rule: no BuildShip, ever
The previous CMS used BuildShip (a visual workflow platform) for AI orchestration.
It was abandoned because it was an opaque, hard-to-debug black box. NEVER suggest,
add, or reintroduce BuildShip or any equivalent visual-workflow platform. Everything
is code the developer owns and can read, version, and debug. This is non-negotiable.

## How work is run (Mark ↔ this seat)
- **One Claude seat per repo.** Other repos (moosii-cms, moosii-rn) are read-only, and only when a
  brief asks; follow-ups for them are flagged in the report for that seat, never edited here.
- **Brief types.** *Investigate / propose* → report with file:line, change nothing. *GO / BUILD-NOW*
  → build to the stated DoD. Decisions Mark states in a brief are settled — don't re-litigate them.
- **Commit AND PUSH when a slice is done — there is no separate push go** (Mark, 2026-12-11). A
  push to `master` deploys Render. ⚠ **This rule will be revisited before go-live**, when a deploy
  starts reaching real users. Report per project (financial / onward / Moosii) whenever a change
  touches more than one.
- **Run `npm test` before every commit that touches `src/` or `prompts/`; a red suite blocks the commit.**
- **ONE LOCAL ENV FILE PER PROJECT, selected by a pointer.** `.env.moosii` / `.env.financial` /
  `.env.onward` (all gitignored by `.env*`); `.env.active` holds one word naming the live one and
  is written by `npm run env:moosii|financial|onward`; `npm run env:which` reports it. Resolution
  is `ENV_FILE=<path>` (one command, any path) → `.env.active` → legacy `.env`
  (`src/lib/envFiles.ts`; the loading side effect is `loadEnv.ts`, imported first by every entry
  point). It exists because one shared `.env` left `DOMAIN=financial` beside Moosii's
  `SUPABASE_URL` and the boot check refused to start (2026-12-03). **The boot check is still the
  guard** — this only picks a file.
- **Which key reaches which service** (the active local env file): `INTERNAL_API_KEY` is the LOCAL dev server's
  `/jobs` key (neither Render service accepts it — checked 2026-09-28); `FINANCIAL_INTERNAL_API_KEY` →
  financial service `/jobs` (moosii-financial-backend.onrender.com); there is no local key for the Moosii
  service's `/jobs`; `MOOSII_DB_URL` / `FINANCIAL_DB_URL` / `ONWARD_DB_URL`
  → each project's Postgres.
- **Verify against live Moosii without writing data**: dry runs (`persist=false, apply=false` on
  `/classify-update`), and SQL wrapped in `BEGIN TRANSACTION READ ONLY; … ROLLBACK;`. Do not
  create test rows in Moosii to exercise a path; if the needed data doesn't exist, say so and use
  another method (e.g. re-run the pure function with the missing input).
- **`PGOPTIONS='-c default_transaction_read_only=on'` does NOT work** — the Supabase pooler
  silently drops it and the session comes back writable (`transaction_read_only = off`, proven
  2026-11-17). The connection is `postgres`, which has BYPASSRLS, so nothing else stops a stray
  write. Read-only means the explicit `BEGIN TRANSACTION READ ONLY` above, which is
  transaction-scoped and cannot leak onto a pooled connection.
- Unscheduled work goes in `docs/backlog.md` (P1–P3); investigation reports in `docs/FINDINGS-*.md`.

## Stack
- Express + TypeScript, deployed on Render. ⚠ **The onward and financial services are on the FREE
  spin-down tier — a known, accepted trade-off (Mark, 2026-12-06), not a mistake to fix.** Measured
  the same day: first request after idle **~22 s** TTFB on both, then ~0.1 s; `/version` touches no
  database, and financial's Supabase is a PAID project, so this is Render waking the instance, not
  Supabase. A free instance sleeps after ~15 minutes with **no INBOUND request**, and in-process
  jobs are orphaned on sleep (the heartbeat sweep then marks them failed).
  **THE RULE: inbound requests reset the 15-minute idle timer, and nothing a job does internally
  counts.** So a long pipeline run needs either traffic for its whole duration (the CMS polling the
  `jobs` table via Supabase does NOT reach the backend — it must be a request to the service) or
  **smaller batches**. Moosii's service is in daily use and has never been observed cold; its tier
  is not established here.
- Supabase: Postgres (data) + Storage (image files). Three projects: **Moosii** (live catalog,
  PG 15), **financial** (PG 17, built from a Moosii schema dump) and **onward** (PG 17, BUILT
  2026-12-02 from a post-137 Moosii schema dump, then bootstrapped by its OWN migration track
  `migrations/onward/`). Financial's content, prompt rows and admin/demo users come only from
  FINANCIAL ONLY migrations (084–089 onward); a schema dump never carries them, and it has no
  source documents yet. **A schema dump carries objects, not rows, so EVERY row a project needs
  comes from a project-scoped migration** — that is why onward has its own track at all, and why
  onward DOES now hold prompt rows (`migrations/README.md` is the only reliable list of what each
  project has). The backend uses the SERVICE-ROLE key and intentionally bypasses RLS.
- Build: `npm install && npm run build`; start: `npm start`; tests: `npm test` (new test files
  must be added to the `test` script in `package.json`). Render injects PORT.
- Auto-deploys on push to `master` (the repo's only/default branch).
- Boot fails fast on: unset/unknown `DOMAIN`; `DOMAIN` ≠ `app_settings.domain`; ANY failure to read
  `app_settings` other than "table does not exist" (42P01/PGRST205 — pre-064 only), which catches a
  wrong `SUPABASE_URL` (it must be the bare origin, no `/rest/v1`) or a key from another project
  (`src/lib/domainCheck.ts` `classifyDomainReadError`); a malformed image prompt file;
  missing/invalid `FACTS_API_KEY` on financial (`src/index.ts:83-101`); and on **onward only**, a
database not marked `demo_mode='true'` while ANY user holds `can_approve_clinical` or `can_publish`
— decision D1 has lapsed (`src/lib/demoModeCheck.ts` decides, `demoMode.ts` reads and exits).

## Architecture: async job pattern
Long AI work (image gen 15–30s, LLM 5–60s, chains 1–3 min) does NOT fit Supabase
Edge Functions, so it lives in this service. The pattern:
- POST /jobs inserts a `queued` row and returns a job_id IMMEDIATELY (202). It does
  NOT hold the connection open while work runs.
- Work runs fire-and-forget in-process (direct kickoff). A stale-job reaper marks
  any job `running` > 10 min as `failed` on startup. No external queue, no worker
  process — not needed at this scale.
- Status is tracked on the `jobs` row. Frontend polls (or reads Supabase directly).
- Jobs are WHOLE-UNIT: a job succeeds or fails atomically. On failure, retry the
  whole job. NO partial-resume / step-checkpoint machinery.
- MLP rebuilds are COALESCED: `enqueueRebuildAllIfIdle` / `enqueueRebuildUserIfIdle`
  (`src/jobs/runner.ts`) join an existing QUEUED job rather than stacking duplicates — and NEVER a
  RUNNING one, which may already have passed the users a just-committed change affects. ONE shared
  rule for both triggers (`src/jobs/rebuildTrigger.ts`, 2026-11-11); they had drifted, and the
  scope:all copy folded into `running`, so a publish mid-rebuild reported "coalesced" and reached
  nobody. Publish/unpublish report the outcome as `rebuild: queued | coalesced | failed`.

## Job granularity
ONE JOB PER IMAGE. "Generate all images for a lesson" is a FRONTEND concern that fans
out into N independent jobs. The backend has no concept of a lesson batch. (Content
jobs differ — a content job is itself a chained multi-step bundle.)

## Prompt model: base + overlay (images)
The prompt that an LLM uses to WRITE an image prompt is two layers, concatenated every call:
- BASE (`prompts/image/base.md`): universal rules — brand aesthetic, color palette
  (#441C44 purple, #FC570D orange, #BEB400 yellow on white/cream), safety rules
  (bare crib, baby on back), no text, no iconography, "depict a scene/moment not a
  symbol", output format, the metadata template.
- OVERLAY (`prompts/image/topics/{topic_name}.md`): short, topic-specific guidance — WHO
  is in the image, emotional register, topic traps. Keyed by `topics.name`. Not a fallback.
The SEGMENT CONTENT drives the scene; base+overlay only shape HOW it's depicted. Tuning
history: `docs/architecture-notes.md`.
**Domain-scoped (2026-09-18):** a domain with its own folder — `prompts/image/<domain>/` holding
`base.md`, `topics/<name>.md` and `topics/_generic.md` — resolves entirely from it and never falls
back to another domain's files (`imagePromptRoot`, `src/prompts/assemble.ts`). Financial has one
(flat vector, muted palette, hard NO text/numbers/charts/logos). Moosii has none and resolves from the
root, byte-identically (proven against a 45-case pre-change capture). Boot validation covers every
domain folder.

## Model abstraction (general, multi-provider, addressed by name)
LLM access is a GENERAL primitive: `getLLMClient(provider)` where provider is
'gemini' | 'openai' | 'anthropic' — NOT a single getConfiguredLLM(), because a
cross-model pipeline needs MULTIPLE providers simultaneously.
- DB-composed callers are MEANT to derive the provider FROM the row's model (`providerForModel`),
  never choosing them independently — but **only `reviewLesson` actually does.** The exceptions are
  the rule in practice, so check before repointing ANY row: **four handlers hardcode
  `getLLMClient("openai")` while still passing the row's `model`** — segment content
  (`callAndParseCards`), quiz, lesson generation and coverage audit — and **classify picks its
  provider from the `CLASSIFY_WRITER` env var (default `openai`), not from the row at all**, so a
  NULL `model` there means the OpenAI client's own default (`gpt-4o`), not a DB-declared model.
  All of it is latent while those rows are `gpt-*` or NULL; **don't point any of those rows at
  another provider until it's fixed** (backlog P2) — a `gemini-*` string would reach the OpenAI
  client, which is the exact bug `providerForModel` was written to end.
- Interface shape: generate(instructions, input) -> { text, raw, model, version }.
- `ImageGenerator` stays a SEPARATE interface (prompt -> image bytes).
Gemini (text) and OpenAI are implemented; **Anthropic throws "not yet implemented"**
(`src/llm/index.ts:13-14`). Swapping = new implementation + factory entry + env var
(PROMPT_WRITER, IMAGE_GENERATOR).
Every generated artifact (image OR content) records which provider/model/version and
which instruction version produced it — full provenance, so regressions are diffable.

## Data model
- `jobs`: id, type, status (queued/running/succeeded/failed), input/result/error (jsonb),
  created_at/started_at/finished_at. Generic across job types.
- `content_images`: polymorphic — exactly one of lesson_id / segment_id / sub_segment_id
  (check constraint). storage_path, status (candidate/approved/superseded/rejected),
  prompts, provider/model provenance, topic_name (text, not FK), scene, job_id. A partial
  unique index allows at most one `approved` image per owner.
- Content hierarchy: lesson → segment → sub_segment (1:1 lesson:segment today), plus
  `topics` and the quiz tables. `sub_segments.image` stays the app's live-image pointer;
  the backend writes it on approval in addition to `content_images`.
- Review state is DERIVED upward: card `review_state` (draft → editorial_reviewed →
  clinically_approved) → `segments.seg_status` via `recompute_seg_status` only (056/129, writing
  `seg_status_derived()`; **131 refuses any other value in either direction**, HINT
  `seg_status_not_derived` — so a repair is a recompute, never an UPDATE) →
  `lessons_review_status` view (065). Content edits reset review via backend routes AND the
  066 triggers (CMS-direct paths). Resets are NOT audited today (backlog P3).
- Users: `public."user"` only partially covers the auth-uid space (an app parent may have no
  row); `user.email` is UNIQUE, NULLs allowed (079). Per-user FKs that must cover every
  signed-in user target `auth.users(id)`.
- Facts (069–076): `fact_keys`/`fact_values` vocabulary, append-only `user_facts`
  (FK auth.users ON DELETE CASCADE, 076), `user_facts_latest` view, `fact_track_rules`.
- Classify: `user_update_events` (+ `health_band`), `distress_detections` (+ `downgraded_from`),
  `health_detections`, `symptom_detections` (+ `suppressed_reason`, `suppressed_track_ids`, 144) —
  audits, backend-only; reference tables `health_red_flags`, `health_urgency_rules`,
  `health_responses` (080–082) and `symptom_responses` (144). Classify writes nothing when
  `persist=false` — in a dry run there is no event row, so no audit row of ANY kind, not a row
  marked "preview". A reference/audit pair is read and written ONLY when the active prompt's
  `output_schema` requires its field, which is what keeps a layer inert on a project that has the
  tables but has not turned the layer on.
- Per-column rationale (image_path, tone_id, scene, repeat_after_days, image storage
  trigger): `docs/architecture-notes.md`.

## Content prompt composition & tone management (DELIVERED)
Segment content composes its prompt from the DB, not files. A "tone" = one segment
`prompts` row + a 1:1 voice block (`prompt_blocks`), selected by stable `prompts.id`
(NOT the editable display name). Layers: VOICE (per-tone block, `/tones`); STRUCTURE
(reusable library, `/structure-blocks`); SIZE (`content_size_profiles`, `/size-profiles`);
CARD POSITIONS (shared singleton, `/card-positions`); TECHNICAL (system_message, scope,
output_schema — not user-editable). ONE composer renders all of it for every content path
(`src/lib/segmentPrompt.ts`, golden-tested): scope → Tone → Structure → Card Positions → Length →
Avoid → Author Feedback → Context → Reference Documents → Regeneration Target. `regen_segment_content` supports per-run overrides of any
editable layer without changing the tone, plus an optional `generate_quiz` (always REPLACES).
REFERENCE DOCUMENTS (optional, `use_source_documents` on generate/regen): the lesson's linked
`source_documents` go in after the DB block `prompt_blocks` grounding/`grounding_v1` (110; a shared singleton
resolved by name, like card_positions; no doc ids, no authority note). The cap is `app_settings.grounding_max_chars`,
and it applies to GENERATION only, never the review. A missing or inactive block, a missing cap, zero docs or
over the cap all fail before the LLM call; there is never a fallback text or number in code. Provenance is
`jobs.result.grounding`, not stamped on cards. The `doc_grounded` review remains the separate after-the-fact check.
A deterministic voice LINT (`voice_lint_rules` + `src/lib/voiceLint.ts`) flags AI-tells into
`jobs.result.lint` (advisory; never blocks). The CMS manages these admin tables through the
API, not direct Supabase writes. Sanctioned CMS-direct write paths are listed in
`docs/rls-sweep.md`.

## Scope
- DELIVERED: image management (v1); lesson generation (`generate_lessons`, nine-field stub
  contract, DB-composed); segment content + quiz (v2); lesson review; MLP recompute
  (`rebuild_mlp`, app-facing `POST /mlp/recompute`); questionnaires/check-ins;
  `/classify-update` (updates, distress, child health, self-reported physical symptom — all
  PROVISIONAL); facts intake (`POST /facts`, financial only). Canonical detail:
  `docs/api-contract.md`.
- NOT built: lesson/segment-level images; the generate→critique→revise pipeline and a
  `content_drafts` bundle table; the Anthropic client; the email digest
  (`POST /cron/email-digest`). Digest decisions (2026-09-12, `FINDINGS-financial.md` §F.3): email
  only; send only when there is news; an IANA timezone column waits for the cadence slice; the
  legacy daily-reminder function is retired (reference copy in `docs/legacy/daily-reminder/`).
  Roadmap and rationale: `docs/architecture-notes.md`.
- Frontends live in other repos: the CMS (Vite + React SPA, moosii-cms) and the app (moosii-rn).

## Auth
- **CMS admin routes**: Supabase **JWT** (`Authorization: Bearer <jwt>`) verified via
  `supabase.auth.getUser()`, role and capabilities from `public."user"` — `role`,
  `can_review_editorial`, `can_approve_clinical` AND `can_publish` (126), read best-effort and
  **FAIL CLOSED**; `users_internal` is NOT read (`src/middleware/jwtAuth.ts:13-32,108-126`).
  **The admin role gets you IN; a CAPABILITY gates every approve, reject, publish and unpublish**
  — 14 checks across five route files, so "admin role and nothing else" holds for NONE of them.
  **ONE EXCEPTION: track-intro approval** (`POST /tracks/:id/intro/approve`, `trackIntros.ts:89`) is
  ANY ADMIN until clinical gating lands; it becomes `can_approve_clinical` before real users. The 14:
  clinical for lesson approve (`lessons.ts:79`), segment clinical approve (`segments.ts:204`) and
  **quiz approve** (`quiz.ts:40`); editorial for segment approve (`segments.ts:190`), the lesson
  editorial step (`lessons.ts:167`) and **image approve** (`images.ts:17`); EITHER for lesson
  reject (`lessons.ts:187`), quiz unapprove (`quiz.ts:48`) and image reject (`images.ts:81`),
  while segment reject takes the capability named by the body's `stage` (`segments.ts:232`).
  **Publish needs `can_publish`** (`lessons.ts:226`, questionnaires `:22`) and **unpublish needs
  `can_publish` OR clinical** (`lessons.ts:229`, questionnaires `:59`) — so a clinical reviewer can
  always pull something back without being able to ship it. **On publish the DATABASE is the
  authority:** `set_lesson_published` re-checks `can_publish` against `p_actor_id` and refuses
  there too, so the route check only buys a clean 403 instead of a mapped database refusal. The
  route set lives in `src/index.ts`; per-route detail in `docs/api-contract.md`.
- **App-facing** (`/classify-update`, `/mlp`): verify the END-USER's Supabase JWT themselves and
  scope to that user; admin callers get the wider mode. Mounted without the admin gate.
- **`/jobs`**: `INTERNAL_API_KEY` shared secret (server-to-server) OR a CMS admin JWT. A job that
  writes on a person's behalf (the track-intro drafts) needs the JWT: the route stamps
  `input.requested_by` from it and refuses the shared secret, which names nobody (invariant 7).
- **Partner intake** (`POST /facts` and `POST /facts/batch`, financial only — 404 elsewhere, checked
  BEFORE auth): `FACTS_API_KEY`, its OWN key scoped to those two routes — `INTERNAL_API_KEY` is rejected; compared
  constant-time. Required at boot when `DOMAIN=financial` (≥32 chars, no surrounding whitespace,
  distinct from `INTERNAL_API_KEY`). `GET /facts/:user_id` is admin JWT. See `api-contract.md` §8.
- **Demo sign-in** (`POST /demo/session`, financial only — 404 elsewhere): `DEMO_ACCESS_CODE` + a user whose
  auth `app_metadata.demo_persona` matches; returns a real Supabase session minted on a throwaway client.
  See `api-contract.md` §9.
- `/health` and `/version` are unauthenticated.

## RLS posture (after migrations 078 and 102–103)
The backend bypasses RLS (service role); RLS governs the app's and CMS's direct clients.
- **Every `public` table has RLS on** (102). Backend-only tables carry no policy. Content tables: admins
  read everything; any other signed-in user reads published, unarchived content only (103, the same rule
  as the anon reader). A new table must enable RLS in the migration that creates it.
- Per-user tables: **admins READ, super_admins WRITE.** `user`, `children`, `completed_items`,
  `user_mlp`, `user_mlp_mods`, `user_facts` are own row / `is_admin()` / service for SELECT, but
  INSERT/UPDATE/DELETE are `is_super_admin()`; `user_lesson_progress` and `user_tracks` are
  `is_super_admin()` even for SELECT. `is_admin()` is `role IN ('admin','super_admin')`, so the sets
  nest. Anon none. Blanket `USING (true)` SELECTs are gone from the tables 078 covered but NOT
  everywhere — `user_questionnaire_progress`, `user_segement_track` and `user_track_weights` still
  carry `Enable read access for all users`. (Both catalogs, 2026-11-13: 136 `is_admin` policies /
  55 tables, 88 `is_super_admin` / 23 tables; identical on financial and Moosii.)
- Views over them are `security_invoker`, so the base-table policies bind. `is_admin()` /
  `is_super_admin()` are SECURITY DEFINER (required, or policies recurse).
- Audit tables (`distress_detections`, `health_detections`) are RLS-on with NO policy —
  backend-only. Reference config (health rules, fact vocabulary) is signed-in read, admin write.
- **Traps:** policies **OR** together, so a strict policy does not remove a permissive sibling — 17
  legacy `INSERT … TO authenticated WITH CHECK (true)` policies (`children`,
  `user_questionnaire_progress`, `user_segement_track`, …) still defeat the `is_super_admin()` INSERT
  gates on the same tables. **`prompts` is NOT among them — 125 dropped its open INSERT policy**, and
  it now has no INSERT, UPDATE or DELETE policy at all, so no client can write it. A plain (non-invoker) view runs as its owner and bypasses RLS — including when nested
  inside an invoker view. A policy that calls a function reading another RLS table recurses unless
  that function is SECURITY DEFINER. The `postgres` role has BYPASSRLS, so a policy is only tested
  under `SET LOCAL ROLE authenticated` + `request.jwt.claims`.
- Table-by-table list and known app gaps: `docs/rls-sweep.md`.

## API conventions
- **Errors:** `{ error: { code: string, message: string } }` with appropriate HTTP status.
  Helper: `apiError(res, status, code, message)` in `src/lib/errors.ts`.
- **Async jobs:** return `202 { job_id }` immediately; frontend polls the `jobs` table directly
  via Supabase (not via a backend polling endpoint).
- **Additive responses:** app-facing response shapes only GROW — new fields are added, existing
  fields keep their meaning (e.g. `/classify-update` gained `child_health` and `responses[]`).

## Secrets discipline (strict)
- **The real secrets live in the PER-PROJECT env files** — `.env.moosii` / `.env.financial` /
  `.env.onward`, one per deployment, selected by the `.env.active` pointer (see "How work is run"),
  each holding that project's keys and its `MOOSII_DB_URL` / `FINANCIAL_DB_URL` / `ONWARD_DB_URL`
  for psql. A legacy single `.env` is still honoured last in the resolution order if one exists.
  **`.env.example` (committed) is the empty template and the ONLY env file that is ever committed.**
- The Supabase SERVICE-ROLE key bypasses all RLS — it lives ONLY in those env files and Render env
  vars. NEVER in code, NEVER committed, NEVER sent to any frontend. Each project's key is its own:
  one project's key in another's env file is what the boot check exists to catch (invariant 4).
- Always verify staged files before committing — confirm every `.env*` except `.env.example` is
  excluded. Never print tokens, user emails or connection strings in output (redact
  `postgres(ql)://…`).
- **Enforced by `.githooks/pre-commit` (fails closed):** any staged `.env` / `.env.*` at any depth,
  except `.env.example`, refuses the commit; so does any failure to read the staged list.
  `core.hooksPath=.githooks` is set by `npm install` (`prepare`). `.gitignore` covers `.env*` too.
  Never bypass it with `--no-verify` for a `.env` file.
- **The ONE sanctioned secret in the database: a job-scoped key in Supabase Vault.** `pg_net`
  must authenticate the `pg_cron` tick, so each project's Vault holds a key (`CRON_API_KEY`,
  same value as that project's backend env) that gates ONE enqueue-only route
  (`POST /cron/email-digest`, planned). NEVER `INTERNAL_API_KEY`, never the service-role key,
  and no other secret goes in the database. Decided 2026-09-12 (`FINDINGS-financial.md` §F.3).

## AI generation logging
Every AI API call is logged to `ai_generation_log` (migration 005) via `logAiCall()` in
`src/lib/aiLog.ts`. Rules:
- Log in the **handler**, not the provider — handlers have entity context.
- One log row per AI call. Multi-step handlers produce multiple rows tied by a shared
  `correlation_id` (UUID generated once at the top of the handler).
- `related_entity_id` is null for intermediate calls; set it once the entity ID is known.
- Logging failure must NEVER throw or break generation — `logAiCall` catches internally.
- Operation naming: `<artifact>_<action>` — e.g. `image_prompt_generate`, `image_generate`,
  `lesson_generate`.

## Migrations
- **Apply gate.** A migration file is committed as **DRAFT (pending apply)**. Claude applies it
  with `psql` (`FINANCIAL_DB_URL` / `ONWARD_DB_URL` / `MOOSII_DB_URL`) **only after Mark's go for
  that batch**, in the order **FINANCIAL → ONWARD → MOOSII**: confirm the
  project identity, then pre-check, migration, verification per file, stop on any failure — then a
  report; each later project only after its own go, same steps, same report. Each project's apply is recorded in its reconciliation entry + high-water, in its own
  commit. If Mark applies by hand in the SQL editor, the entry flips only on his confirmation.
  Never apply without a go; never assume an apply from a file existing.
- **An apply is the ONLY sanctioned write to a live database** (Mark, 2026-11-18). What runs is the
  migration file exactly as committed — no ad-hoc DDL/DML, no fix-ups, no "while I'm in there".
  Commit the file first, so what was applied is what is in git. Everything else, diagnostics
  included, is read-only.
- **Confirm the project before trusting a connection.** psql is
  `C:/Program Files/PostgreSQL/17/bin/psql.exe`; check the `postgres.<ref>` user,
  `pg_control_system().system_identifier` and `app_settings.domain`. Non-apply sessions are
  read-only. (A local PG 17 service also listens on 5432 — it is not Supabase.)
- **Project-scoped files say so.** A migration that belongs to one project only (data seeds,
  prompt rows) carries `*** MOOSII ONLY ***` / FINANCIAL ONLY / `*** ONWARD ONLY ***` in its header
  and a pre-check on `app_settings.domain`. A schema dump carries objects, not rows: seeds never
  reach the other projects by themselves. **A shared migration's domain pre-check must accept
  `onward`** (every one from 109 to 136 RAISEs on it), and a per-domain branch must say what onward
  gets rather than letting it fall into an ELSE.
- **Test before the first apply** on a throwaway local PG 17 cluster restored from a schema-only
  dump of Moosii (stub `anon`/`authenticated`/`service_role`/`authenticator` roles; `auth.uid()` /
  `auth.role()` copied from live). Harnesses: `docs/drafts/rls-078/`, `docs/drafts/facts-v1/local-test/`.
  Trap: `pg_ctl start` hangs unless its stdout/stderr are redirected.
  Trap: set `PGCLIENTENCODING=UTF8` for the local psql, or on Windows it reads migration files as a
  code page, stores `—` as mojibake, and every prompt-md5 guard disagrees with live.
- **Prompt-rewrite migrations are hash-guarded.** They RAISE unless the live `system_message` md5
  is exactly the expected prior text, and they preserve the row's line endings (live rows may be
  CRLF — compare and write after normalizing). Worked example: 083.
- **A migration that REPLACES a function body guards on an EXACT md5 of the live body, never a
  substring**, and names which known version it matched. 118 rebuilt `activity_finish` from 113's
  body behind a `prosrc LIKE '%…%'` check that 115's body ALSO satisfied: it silently reverted 115 on
  both projects for three days (lost `FOR UPDATE`, F42, F44). 120 repaired it with a three-way md5
  guard — compare after stripping CR: `md5(replace(prosrc, chr(13), ''))`.
- **Migration first, then code; code tolerates the old schema.** Push = deploy, so a feature must
  degrade cleanly if its migration isn't live yet (e.g. classify's child health is `null` unless
  the health tables load AND the prompt's `output_schema` requires `child_health`,
  `src/routes/classifyUpdate.ts:102,142`).
- **Per-project high-water.** From 069 the projects can differ (financial-only or Moosii-only
  files exist). `migrations/README.md` is the only reliable number — never cite one elsewhere.
- **No `CONCURRENTLY`** in migration files — it cannot run in a transaction and a partial run
  leaves an INVALID index. Use the plain form inside `BEGIN`/`COMMIT`.
- **A function return-type change needs DROP + CREATE in ONE transaction** —
  `CREATE OR REPLACE` fails with 42P13; re-grant any explicit privileges the DROP discards.
- **Backend-only functions are EXECUTE service_role only.** Supabase's default privileges grant
  anon/authenticated EXECUTE on every NEW function, and PostgREST exposes all of `public` at
  `/rest/v1/rpc/*` — a SECURITY DEFINER function there bypasses RLS for anyone with the anon key. A
  migration that creates or DROP+CREATEs one must `REVOKE … FROM PUBLIC, anon, authenticated` and
  `GRANT … TO service_role` (094; audit `FINDINGS-rpc-grants.md`). Keep `is_admin`/`is_super_admin`
  open — RLS policies call them as the querying role.
- **FK errors are 23503** for both RESTRICT and NO ACTION; unique violations are 23505.
- Full rules and worked examples: `migrations/README.md` ("Applying a new migration").

## Conventions
- Build each piece as a standalone, independently-testable module; compose at the end. Test in
  isolation before wiring together. Pure logic goes in pure functions with unit tests (e.g.
  `src/classify/*`, `src/facts/validate.ts`); route files orchestrate.
- Prompt instructions: IMAGE prompts are versioned files (`prompts/image/`). CONTENT and
  classification prompts are DB-composed (`prompts` + `prompt_blocks` + `content_size_profiles`),
  managed via admin CRUD or migrations, not files.
- Prefer minimal formatting and minimal dependencies. Keep it debuggable.
- **Database types** (`src/types/database.types.ts`): **`npm run gen:types`**, then read the diff.
  Run it after any schema migration and drop any temporary `(supabase as any)` bridge that existed
  only for a MISSING COLUMN in the same pass. The script (`src/scripts/genTypes.ts`) generates from
  MOOSII read-only, formats with **oxfmt**, writes CRLF, and replaces the file only via a temp dir
  after sanity checks — never redirect onto the real file yourself (`>` truncates it first).
  **Both tools are pinned EXACTLY** (supabase 3.1.0, oxfmt 0.78.0) and run as Node entry points,
  not `npx`: the CLI no longer formats its own output, a formatter bump would reformat all 7.8k
  lines, and Node 24 on Windows cannot spawn a `.cmd` without a shell. **A CLI bump is its own
  commit** — 3.1.0→3.2.0-era changes alone added `ComputedFields` to every table and dropped
  `| null` from 85 view columns. The ~27 remaining `(supabase as any)` bridges are mostly for VIEWS
  and RPCs the generator does not type — those stay.
- **Ad-hoc scripts:** run scripts that import repo code from the repo root (`npx tsx`), so imports
  and `.env` resolve; delete them afterwards. supabase-js on Node 20 needs `ws` for realtime — for a
  one-off query use psql or `fetch` against PostgREST instead.

## Status pointers
- **Delivered work** — routes, jobs, payloads, semantics: `docs/api-contract.md` is canonical.
- **Migration high-water** — `migrations/README.md`, per project from 069.
- This file is **architecture + invariants, not a slice ledger** — do NOT add per-slice `[x]`
  entries here.

## Docs map
- `docs/api-contract.md` — delivered routes/jobs/payloads/semantics (canonical).
- `migrations/README.md` — reconciliation list, per-project high-water, apply rules.
- `docs/rls-sweep.md` — RLS posture per table; sanctioned CMS-direct vs backend-only write paths.
- `docs/provisional-clinical-decisions.md` — distress + child-health decisions pending credentialed review.
- `docs/architecture-notes.md` — column rationale, content-phase roadmap, parked work (multi-age MLP).
- `docs/questionnaire-evolution-roadmap.md` — forward plan for questionnaire mechanics.
- `docs/backlog.md` — prioritised unscheduled work (P1–P3).
- `FINDINGS-*.md` — investigation reports. **A NEW one goes in `docs/`**; the existing ones stay at
  the repo root and are not moved (`FINDINGS-financial.md` holds the financial-deployment decisions).
  `docs/drafts/` — proposals and local test harnesses; `docs/legacy/` — retired code kept for
  reference.

## Doc maintenance (part of DoD)
Docs are updated **unprompted, in the same commit** as the change that necessitates them.
- **`api-contract.md`** — every contract-touching change (route, payload, job type, semantics),
  plus the migration number that carried it.
- **`migrations/README.md`** — every applied migration gets a reconciliation entry AND the
  high-water bump, per project (see Migrations above).
- **`CLAUDE.md`** — ONLY when an architectural invariant, trap, or convention changes. Never
  per-slice. If unsure whether something is architectural, say so in the report — do not write it in.
- **`database.types.ts`** — regenerate after any schema migration; remove the temporary bridge
  in the same pass.
- **Clinical decisions** — any new or changed clinical threshold, tier or copy is recorded in
  `docs/provisional-clinical-decisions.md` and seeded `is_provisional = true`.
- Do not invent or update docs outside this repo.
