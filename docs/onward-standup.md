# Onward stand-up (slice 1: authoring only)

> ## ⚠ THIS ONWARD PROJECT IS A **DEMO** DATABASE (Mark, 2026-12-05)
>
> The project these steps built — ref **`kgidcpuvsktqwwrzyvne`**, system_identifier
> **7709921036448056681**, free Supabase org — is **demo-only**. Mark approves and publishes its
> content himself; nobody else sees it. **It is wiped, never promoted.**
>
> **The real pilot database is a different project**, created fresh later in the **PAID** org and
> rebuilt from **`000a` + `000` + `001` only**, with **D1 intact** (nobody can clinically approve
> or publish). Everything from **002 onward is a demo artefact** — the generation seed, the 29 demo
> tracks, the `activity_set` row, and above all **005**, which hands Mark `can_approve_clinical`
> and `can_publish`. 005's PRE-CHECK pins that exact `system_identifier`, so it physically cannot
> run on the pilot project, financial or Moosii.
>
> `migrations/onward/005_demo_mode.sql` records the fact in the database itself
> (`app_settings.demo_mode = 'true'`), so it survives any doc, dashboard or conversation. See
> "Demo mode" below for the two pieces of code that are PROPOSED, not built.

`onward` (life after cancer) is the third deployment: its own Supabase project `moosii-onward`, its
own Render backend, its own CMS. Slice 1 is authoring only: no app, no reader, no MLP, and
**generation off** (D4: no provider keys and no prompt rows). Background and evidence:
`docs/FINDINGS-cancer-backend.md`. Decisions D1–D8 (Mark, 2026-12-02) are cited inline.

**Who:** **Mark** = a dashboard step (Supabase, Render). **Seat** = the backend Claude seat (psql,
repo). Every write to a database is a seat step that needs Mark's go first, and runs a committed
file as-is (CLAUDE.md "Migrations").

| # | Who | Step |
|---|---|---|
| 1 | Mark | **Review and go for 137** (`migrations/137_onward_domain.sql`, REVIEW REQUIRED). |
| 2 | Seat | Apply 137 to **financial**, report; on a second go, to **Moosii**, report. Record both in `migrations/README.md`. Push the backend code (already committed). It is inert on moosii/financial. |
| 3 | Mark | **Create the Supabase project** `moosii-onward` in **us-east-1** (Moosii's region; financial is in ca-central-1), in a **separate FREE Supabase org**, not the Moosii org (Mark, 2026-12-02; saves ~$10/mo). See "Free-tier project" below for what that costs us. Note the **project ref** (the 20 letters in `https://<ref>.supabase.co`), the anon key, the service-role key and the DB connection string. |
| 4 | Mark | **Extensions:** leave the defaults a new project ships with (pgcrypto, uuid-ossp, pg_stat_statements, supabase_vault, pg_graphql). Moosii's `public` schema depends on none of the others (checked 2026-12-02: column defaults use only `gen_random_uuid`, `now`, `auth.uid`). **Do NOT enable** `pg_cron` or `pg_net` (nothing is scheduled on onward), or `pgjwt` / `pgsodium` (Moosii legacy). |
| 5 | Mark | **Auth settings** (none of this is in a dump):<br>• **Providers → Email:** enabled; **"Allow new users to sign up" OFF** (internal tool; the CMS also calls `signInWithOtp` with `shouldCreateUser: false`); **Email OTP length 6**.<br>• **Email template — SUPERSEDED 2026-12-04, see the SMTP bullet below.** The plan was to leave the default Magic Link template (decided 2026-12-02): Supabase does not allow template edits on its built-in email service, only with custom SMTP. So onward signs in **via the link**: enter your email on the CMS login screen, then click the link in the email instead of typing a code. The CMS uses a default supabase-js client (`moosii-cms` `src/lib/supabase.ts:15`), which picks up the session from the link when it opens the Site URL. **This did NOT work at step 17** — the emailed link did not sign Mark in, so the code path below is what onward actually uses.<br>• **URL Configuration:** Site URL = the onward CMS origin, which the link-sign-in depends on; add it to Redirect URLs (and `http://localhost:5173` if you run the CMS locally against onward).<br>• **SMTP — CUSTOM SMTP IS REQUIRED (2026-12-04), not a fallback.** The built-in sender cannot be used, because Supabase refuses template edits on it and the CMS needs the **code** in the email. Done 2026-12-04: custom SMTP (Resend, with a separate API key: host `smtp.resend.com`, port `465`, user `resend`, password = the key, sender on a Resend-verified domain), which unlocks the template editor. Then edit **Magic Link** to show the code, as the CMS was designed for (`verifyOtp`, `src/auth/LoginScreen.tsx`): body with `{{ .Token }}` (e.g. *"Your Onward CMS sign-in code is **{{ .Token }}**. It expires in one hour."*) and no link. **This is now the onward sign-in path, and the Resend API key is a secret held in Supabase's SMTP settings only — the backend reads no Resend key.** |
| 6 | Mark | **DONE.** Put the onward connection string in the per-project env files as **`ONWARD_DB_URL`** (never committed — see "Local env files" below; it belongs in ALL of them, not just `.env.onward`). Use the **Session pooler** string from the dashboard's **Connect** button (port 5432, user `postgres.<ref>`), not the direct `db.<ref>.supabase.co` one (IPv6-only on free). Copy the host from that dialog; don't assume it. Moosii and financial are on `aws-0-…`, but onward was given `aws-2-us-east-1.pooler.supabase.com`, and a wrong `aws-N` gives `tenant/user … not found` even with the right ref. To test the password without it landing in shell history, leave it out of the URL and let psql prompt: `psql "postgresql://postgres.<ref>@<host>:5432/postgres" -c "select current_user, version();"`. Tell the seat. |
| 7 | Seat | **DONE 2026-12-04.** Confirmed read-only: user `postgres.kgidcpuvsktqwwrzyvne`, system_identifier **7709921036448056681**, PG 17.12, `app_settings` present and EMPTY (0 rows) — a different project from Moosii (`7481590244898220655`, PG 15.8) and financial (`7678069749886157684`, PG 17.6). |
| 8 | Mark | **DONE 2026-12-02** (Mark's own `pg_dump`; see the restore entry in `migrations/README.md`). **Re-dump Moosii AFTER 137** (read-only on Moosii): `pg_dump --schema-only --schema=public` **with privileges** (not `--no-privileges`: RLS policies, column grants and function REVOKEs ride on it), optionally `--exclude-table` the backup tables (`_segment_dedupe_backup`, `user_mlp_bs_backup`, `user_mlp_v2`, `repair_130_snapshot`). A dump taken before 137 will be refused by step 10's PRE-CHECK. |
| 9 | Mark | **DONE 2026-12-02** (Mark's go, Mark's own restore — `psql --single-transaction`, exit 0). Structure equals Moosii exactly: 117 tables, 35 views, 9 sequences, 60 functions, 356 policies, 96 triggers; 137's guard `b5e30823…`; zero rows. Re-confirmed read-only 2026-12-04. **Privileges did NOT match** → 9a. Two benign differences from Moosii, both to KEEP: onward has Supabase's newer `rls_auto_enable()` + `ensure_rls` event trigger (auto-enables RLS on any new `public` table — it enforces the CLAUDE.md rule rather than fighting it), and lacks Moosii's `pgsodium_trg_mask_update` (pgsodium deliberately not enabled, step 4). |
| 9a | Seat | **APPLIED 2026-12-04** (Mark's go). onward's anon/authenticated grants now equal Moosii's exactly — anon table grants 896, authenticated 1016, anon EXECUTE on public functions 24, authenticated 26, both sides identical; before the apply they were 1064/1064/**61 of 61**/**61 of 61**. Full record in `migrations/README.md`. **`migrations/onward/000a_privileges_match_moosii.sql`**. The restore does not reproduce Moosii's grants (Supabase's default privileges re-grant everything to anon/authenticated; see the `migrations/README.md` checklist). 000a revokes and re-grants until onward's privilege fingerprint equals Moosii's. **Must run before anything holds the anon key.** |
| 10 | Seat | **APPLIED 2026-12-04** (Mark's go), after a one-line VERIFY fix: the original `IF to_regclass('cron.job') IS NOT NULL AND EXISTS (SELECT 1 FROM cron.job)` raised `relation "cron.job" does not exist` in the first rehearsal (nothing written) — PL/pgSQL plans the whole IF condition before evaluating it, and pg_cron is deliberately not enabled here (step 4). Both extension guards are now nested with a dynamic `EXECUTE`. Installed: 6 triggers, `sync_image_assets_from_storage` → `https://kgidcpuvsktqwwrzyvne.supabase.co`, the `lessons` bucket, and the `domain` / `consts` / `catalog_mode_switches` seeds; `prompts` and `prompt_blocks` still 0/0 (D4). ~~⚠ The file's rolled-back trigger check was NOT run (the seat's sandbox refuses `INSERT INTO auth.users` even inside a rollback).~~ **CLOSED 2026-12-04 by live evidence instead:** step 11's dashboard sign-up proved `create_new_user`, and step 17's image upload left an `image_assets` row carrying onward's project ref, which proves the storage sync. **`migrations/onward/000_bootstrap.sql`** with `-v onward_ref=kgidcpuvsktqwwrzyvne`. Adds the auth and storage triggers, rebuilds `sync_image_assets_from_storage` for onward's URL, creates the `lessons` bucket, and seeds `app_settings.domain = 'onward'`, `consts` and the `live` catalog mode. No prompt rows, no cron, no Vault. Then run its rolled-back trigger check (at the foot of the file). |
| 11 | Mark | **DONE 2026-12-04** (dashboard, auto-confirmed; uid sent to the seat). The trigger fired as designed: `public."user"` row created with role `user`, all capabilities false, plus a `user_configurations` row. **Create your onward account:** Authentication → Users → **Add user** (your email, "auto confirm"). The trigger creates your `user` row with no capabilities. Send the seat your onward **auth uid**. |
| 12 | Seat | **APPLIED 2026-12-04** (Mark's go). `onward 001 VERIFY ok: super_admin, editorial only; 0 clinical approvers, 0 publishers`. Post-apply read-only: 1 user, `super_admin`, `can_review_editorial = t`, `can_approve_clinical = f`, `can_publish = f`; project-wide 0 clinical approvers and 0 publishers. Recorded in `migrations/README.md` — **the onward migration track is complete (000a + 000 + 001).** |
| 13 | Mark | **DONE 2026-12-04** — live at **`moosii-cms-backend-1.onrender.com`** (the service name Render gave it; the planned name `moosii-onward-backend` was not used — the URL is what matters, and it is the one the CMS and `ALLOWED_ORIGINS` point at). **Render backend** (D7): new Web Service `moosii-onward-backend` from this repo, branch `master`, **Starter** instance, build `npm install && npm run build`, start `npm start`. Env vars below. |
| 14 | Seat | **DONE 2026-12-04** (part): `GET https://moosii-cms-backend-1.onrender.com/version` → `{"short":"2b65629","branch":"master","source":"render","domain":"onward"}`, `/health` 200 — so the boot check passed, i.e. `DOMAIN=onward` agrees with onward's `app_settings.domain` (invariant 4). ⚠ Not run: the boot-log read and the clean generation-job failure (no `ONWARD_INTERNAL_API_KEY` for this service from the seat, and no Render log access). **Verify the backend:** `GET /version` → `domain: "onward"`; boot log has no `[domain] … not set` warning; one generation job fails cleanly (`OPENAI_API_KEY is not set` / no prompt row) and the service stays up. |
| 15 | CMS seat | Add the `onward` domain config to moosii-cms (`DomainKey`, `subject: 'self'`). Until then the CMS refuses an onward backend. |
| 16 | Mark | **DONE 2026-12-04** — live at **`cms-onward.onrender.com`**. **Render static site** for the onward CMS with `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` = onward's (the **anon** key, never service-role) and the backend URL = the onward service. Put its origin into the backend's `ALLOWED_ORIGINS` (step 13) and Supabase's Site/Redirect URLs (step 5). |
| 17 | Mark + Seat | **PASSED 2026-12-04** (Mark, in the live CMS). Sign-in worked **only after custom SMTP** — see step 5: the default Magic Link template could not be edited to show `{{ .Token }}`, so Resend SMTP was set up and the template now carries the code. Then: track created, lesson created, image uploaded, **editorial approve works**; **clinical approve is not available and publish is refused** — D1 holds in the live stack, not just in 001's VERIFY.<br>Seat, read-only on onward after the test (`BEGIN TRANSACTION READ ONLY`): 1 track, 1 lesson, 1 segment, 1 sub_segment; **1 `image_assets` row, bucket `lessons`, `url` carrying onward's own project ref** and 1 `storage.objects` row — so **000's storage→`image_assets` sync trigger fires at runtime**, which closes step 10's ⚠; 1 `content_images` row; `sub_segments.review_state` = `editorial_reviewed` and 1 `content_approvals` row (the approve is audited); `segments.seg_status` still `pending`, and lessons `is_published` 0 / `published_by` 0 / `with_quiz` 0. **Smoke test:** sign in **via the emailed link** (step 5; if it does not sign you in, take step 5's SMTP + code fallback); open each admin screen; create a track and a lesson by hand; upload an image (an `image_assets` row with onward's URL appears); editorial-approve works; **publish is refused** (403 `publish_not_permitted`); editing a published lesson would be blocked (137, D2). |

## Slice 2 — content generation (APPLIED 2026-12-04)

Slice 1 left generation off on purpose (D4): no provider keys on Render, and no prompt rows in
the database. Slice 2 turns it on. The source for the voice is `docs/cancer/onward-prompts-draft.md`
(Mark's approved **v1**, 2026-12-04); tones are CMS-editable, so v1 locks nothing in.

**What was drafted and APPLIED (2026-12-04):**

| Artefact | What it is |
|---|---|
| `migrations/onward/002_generation_seed.sql` | The whole seed: 7 `prompts` rows, 5 `prompt_blocks`, 1 size profile, 26 `voice_lint_rules`, 8 topics. Provenance is marked per value — (a) verbatim from Moosii, (a') verbatim from financial, (b) rewritten for onward. Full detail in `migrations/README.md`. |
| `prompts/image/onward/base.md` + `topics/` | The image-prompt layer. onward now has its OWN folder, so it resolves base + overlays entirely from it and never falls back to Moosii's (`imagePromptRoot`). 10 new files: the base, `_generic.md`, and one overlay per starter topic. |

**Steps left, in order:**

| # | Who | Step |
|---|---|---|
| 18 | Mark | **DONE 2026-12-04** — ⚠1–⚠3 accepted as drafted (the adapted `card_positions` row, the word-boundary banned-word check, the literal lint phrases). **Review 002** — in particular the (b) rewrites and the three ⚠ decisions in `migrations/README.md`'s 002 entry (the `card_positions` row is NOT a byte-verbatim copy, the banned-word check is word-boundary based, and three of the draft's lint rules cannot be expressed by the engine). Then give the go. |
| 19 | Seat | **APPLIED 2026-12-04** (Mark's go). Identity confirmed read-only first (ref `kgidcpuvsktqwwrzyvne`, system_identifier 7709921036448056681, PG 17.12, `domain = onward`, all five tables empty); COMMIT→ROLLBACK rehearsal on onward clean and provably wrote nothing; then `onward 002 VERIFY ok: 7 prompts …, 5 blocks, 1 size profile, 26 lint rules, 8 topics; schema hashes match; no banned word in any seeded text` → COMMIT, psql exit 0. Post-apply: 7 / 5 / 1 / 26 / 8 rows, 0 carriage returns, the (c) list absent, and every verbatim md5 matching live Moosii (or financial, for the two null-age schemas). Full record in `migrations/README.md`. **Apply 002 to onward** — COMMIT→ROLLBACK rehearsal first (000 proved why), then the apply, then the reconciliation entry. ONWARD ONLY: the PRE-CHECK refuses any other project and any non-empty table. |
| 20 | Mark | **DONE 2026-12-04.** **Set FOUR vars** on the onward Render service: `OPENAI_API_KEY`, `GEMINI_API_KEY`, `IMAGE_GENERATOR=gemini` and `PROMPT_WRITER=openai`. The two keys are the other half of the D4 fence — until both exist, every generation job fails cleanly with "… is not set". **The two image vars are NOT optional**, despite what this row used to say: the code defaults are `imagen` / `gemini` and the first one does not exist any more, so image generation 404s without them. See "Image generation needs two env vars" below. `REVIEW_WRITER`, `QUESTIONNAIRE_WRITER`, `CLASSIFY_WRITER` and `BATCH_CONCURRENCY` genuinely do have working defaults. |
| 21 | Mark + Seat | **Generation smoke test:** generate a lesson set on a track (needs topics — 002 seeds them, and `generate_lessons` throws on an empty `topics` table); generate segment content with the Steady Companion tone; run the three reviewers; generate one image and check it came from `prompts/image/onward/`. Confirm the lint hits land in `jobs.result.lint` and that nothing generated names a baby, child or parent. |

**Still OFF after slice 2, on purpose:**
- `classify_update`, distress and child-health prompts — invariant 11, and the onward CMS turns
  the classifier and distress off (`moosii-cms src/domains/onward.ts`). Mood content stays gated
  until a clinician signs off. ⚠ **Superseded in DIRECTION 2026-12-06** (Mark: the demo shows
  everything, including free-text updates) but still true TODAY — no prompt row and no
  distress/health seed exists on onward yet. See "Free-text updates" below.
- `questionnaire` / `questionnaire_checkin` — out of scope for this slice; the CMS surfaces
  questionnaires, so this is the obvious next gap.
- `lesson_titles` — the titles stage belongs to the spreadsheet import, which onward turns off
  (`trackImport: false`); financial has no row either. The job throws a clear "No active
  lesson_titles prompt row found" if it is ever called.
- Publishing — ⚠ **no longer true since `onward/005` (2026-12-06)**: Mark's super_admin row now
  holds `can_publish` and `can_approve_clinical`, because this project is an explicit DEMO database
  and he approves and publishes the demo content himself. See "Demo mode" below. It WAS true as
  written for slice 2 (D1: generation produces *candidate* content only).

## Demo mode (2026-12-05) — applied, and both pieces of code now BUILT (2026-12-06)

`migrations/onward/005_demo_mode.sql` (**APPLIED onward 2026-12-06**, Mark's go; CLASS: REVIEW
REQUIRED) does two things: it writes `app_settings.demo_mode = 'true'`, and it gives Mark's one
super_admin row `can_approve_clinical = true` and `can_publish = true` — the exact two flags
onward/001 set to FALSE under D1. Full rationale, PRE-CHECK, VERIFY and the apply record: the 005
entry in `migrations/README.md`.

**Live state after the apply** (read-only, 2026-12-06): `app_settings` = `demo_mode true` +
`domain onward` + `grounding_max_chars 30000` (from `migrations/onward/006`) + `followup_max_asks
2` + `followup_grace_days 14` + `followup_verified_bonus 5` (from `onward/007`); one user
row, super_admin, editorial + clinical + publish all true; and content untouched — 23 lessons,
**0 published**, 1 content_approvals row.

⚠ **`followup_max_asks`, `followup_grace_days` and `followup_verified_bonus`** (migration 113's
row-seeds, which a schema dump could not carry) are seeded by **`migrations/onward/007`** — **APPLIED
2026-12-06** (Mark's go; rehearsed the same day). They were deliberately not bundled into 006. Without them the
breakage is SILENT twice over: `activity_followup_limits()` returns `(NULL, NULL)` so
`user_activity_followups_due` is permanently EMPTY (no follow-up is ever asked), and
`resolve_activity_followups()` reads the bonus as NULL, which `activity_award`'s
`greatest(coalesce(p_amount, 0), 0)` turns into 0 (verified, paid nothing). 007 seeds Moosii's
values — 2 / 14 / 5 — and VERIFY checks the READER, not just the rows.

On this project only: clinical approve is now available, and a fully approved
lesson can be published (126's other preconditions still apply — every card approved, no pending
quiz question, not archived, an approved image where 129 requires one). A published lesson is still
**edit-blocked** (137, D2): demo mode does not touch that.

### (a) BUILT 2026-12-06 — a boot check that refuses to start when D1 has silently lapsed

The hazard is the pilot database, not this one. 001's VERIFY asserts "0 clinical approvers and 0
publishers" **at apply time**, and nothing re-checks it afterwards. If someone grants `can_publish`
on the pilot project by hand — SQL editor, a stray copy of 005, a dump restored from here — D1
fails silently and the first anyone knows is a published lesson.

Shape (mirrors `assertDomainMatchesDatabase`, `src/lib/domainCheck.ts`, and would sit beside it in
`start()` in `src/index.ts`, i.e. BEFORE `app.listen`):

- Runs only when `DOMAIN === 'onward'`. On moosii and financial, approvers are legitimate and
  `demo_mode` is absent, so the check must never fire there.
- Reads `app_settings.demo_mode` and counts `public."user"` rows with `can_approve_clinical` or
  `can_publish`.
- **FATAL exit** when `demo_mode` is anything other than exactly `'true'` AND that count > 0, with
  a message naming the count and both exits: seed demo mode deliberately, or revoke the
  capability. Anything other than the exact word `'true'` counts as absent, which fails safe — a
  typo'd value refuses the boot rather than quietly licensing a publisher.
- Starts normally when `demo_mode = 'true'` (this project) or when the count is 0 (D1 holding).
- **Tolerates the old schema**, like every other boot check (CLAUDE.md "Migration first, then
  code"): a database with no `demo_mode` row and no approvers is the D1 case and boots.

Cost: one extra read at boot on one deployment. It is the only thing that makes 001's assertion
continuous rather than a one-off.

**As built:** the decision is pure in `src/lib/demoModeCheck.ts` (`decideDemoMode`, 14 unit tests)
and the boot half is `src/lib/demoMode.ts` (`assertDemoModeConsistent`), called from `start()`
AFTER `assertDomainMatchesDatabase` — which proves it is the right database — and BEFORE
`app.listen`. The two capability counts are only read when `DOMAIN === 'onward'`, so the other two
deployments pay one small `app_settings` read and nothing else. A failure to read `public."user"`
is also fatal on onward: a service that cannot read that table cannot verify D1, and cannot
authorise a single request either (`jwtAuth` reads the same table).

### (b) BUILT 2026-12-06 (the backend half) — `demo_mode` on `GET /version`, for a CMS DEMO banner

**The CMS cannot read the row directly.** `app_settings` has RLS ON with **zero policies** on
onward (checked read-only, 2026-12-06), so the anon/authenticated client gets nothing — correct,
and not worth changing for a banner. The flag has to arrive through the backend.

Cheapest door: **`GET /version`**, which is unauthenticated, already carries `domain`, and which
the CMS already reads at bootstrap to refuse a backend whose domain differs from its build
(`src/index.ts:54-57`). Adding `demo_mode: boolean` there is additive (API conventions: app-facing
shapes only grow), needs no new route, no auth and no RLS change. `/version` currently touches no
database at all, so the value would be read once at boot and cached beside `DOMAIN` rather than
read per request.

**As built:** `GET /version` now returns `demo_mode: boolean`, from the SAME boot read as the gate
above — `/version` still touches no database. Additive, so nothing that reads it today breaks.
Documented in `docs/api-contract.md`.

The CMS side is a moosii-cms seat task, not this one: a persistent banner — "DEMO DATABASE — this
content is not clinical, and this project will be wiped" — on every screen, not a dismissible
toast, since its whole purpose is to be visible at the moment someone clicks Publish. It reads
`demo_mode` from the `/version` response it already fetches at bootstrap.

## Free-text updates on the demo (decided 2026-12-06) — the GUARD is built first

**Decision (Mark, 2026-12-06):** the demo shows everything, including free-text updates, and the
distress check still runs first on every update. Investigation and slice plan:
`docs/FINDINGS-onward-freetext.md`. Four further decisions the same day: the guard is
`tracks.classifier_eligible`; **"Living with Fear of Recurrence" stays eligible**; child health
stays OFF; a CMS console dry run is the first demo target; the provisional safety copy comes
separately.

Built and pushed 2026-12-06, code first and the two data migrations held at the review gate:

| Piece | State |
|---|---|
| **143** (shared) `tracks.classifier_eligible boolean NOT NULL DEFAULT true` | **APPLIED ON ALL THREE 2026-12-06** (financial → onward → Moosii, three separate goes). Types regenerated after the Moosii apply — a 3-line diff. |
| `assembleCatalog()` filters on it — the SINGLE DOOR | **BUILT.** `src/lib/classifierEligibility.ts` (pure) + the one `tracks` query in `src/lib/classifyCatalog.ts`. Tolerates the old schema: on `42703`/`PGRST204` it loads the catalogue UNFILTERED and warns loudly, per "code tolerates the old schema". |
| **onward/008** sets `classifier_eligible = false` on *When Mood Is Low* and *Facing a Recurrence* | **APPLIED onward 2026-12-06** after Mark reviewed the SQL. `UPDATE 2`; onward's classifier catalogue is now **29 of 31** tracks. Neither track is archived. |
| `child_id` optional on `POST /classify-update` | **BUILT.** `src/lib/childModel.ts` (pure, the `domainHasAgeAxis` shape): required on moosii — same 400, same message — and **not accepted** on financial/onward. No child ⇒ no milestone fact is resolved, so `p_milestones` is `[]` and `apply_classification`'s NOT NULL `child_milestones.child_id` is never touched. |
| **onward/007** seeds the three `followup_*` settings | **APPLIED onward 2026-12-06**; additive. |
| **144** (shared) `symptom_responses` + `symptom_detections` | **APPLIED ON ALL THREE (2026-12-06** — financial Go A, onward Go B, Moosii Go D). Two new tables, RLS on with no policy (backend-only), both created empty. |
| The symptom layer in code — gate, precedence, audit, fail-closed, domain-aware label | **BUILT.** `src/classify/physicalSymptom.ts` + `responseReadiness.ts` (both pure), `responsePrecedence.ts`, `resolve.ts`, `updateLabelFor`. 32 tests. The gate closes on an UNREADABLE assessment too (`symptom_unreadable`) — no message, but no track through either. The symptom tables are read ONLY when the prompt's schema asks for them, so this is inert on moosii/financial before 144. |
| **145** (shared) `reset_test_account` also clears `symptom_detections` | **APPROVED by the planning chat 2026-12-06; APPLIED ON ALL THREE the same day**, 144 first in each go. CLASS: REVIEW REQUIRED — it replaces an existing function; the md5 guard matched 127's body on all three, and every project now reports the table in the reset's `deleted` map. |
| **onward/009** seeds the 3 distress rows + the 1 symptom row, all `is_provisional` | **APPLIED onward (2026-12-06, Go B).** Mark's copy verbatim; VERIFY compared every stored value to the file's own literals. 3 distress rows + 1 symptom row live. |
| **onward/010** seeds the `classify_update` prompt + output_schema | **APPLIED onward (2026-12-06, Go C). CLASS: REVIEW REQUIRED.** Its PRE-CHECK — the whole-fence check — passed: copy rows present, `classifier_eligible` present, exactly 2 tracks excluded. `system_message` 10,393 chars, md5 `b8cd3886bba2208f45e49871a1f4bdcd`. |

**The guard is LIVE as of 2026-12-06.** `assembleCatalog()` on onward returns **29 of 31** tracks:
*When Mood Is Low* and *Facing a Recurrence* are out, *Living with Fear of Recurrence* is in. So
the hazard the guard was built for — the two held tracks entering the catalogue the moment a prompt
row appears — is closed BEFORE any prompt row exists.

**The prompt is now live (onward/010 applied 2026-12-06, Go C), so free-text updates work on
onward.** Until it was applied the route answered **`503 classify_prompt_missing`** (its own code
since 2026-12-06 — it used to be a 500) and could not run there at all. 010 was deliberately last:
its PRE-CHECK refused unless the copy rows existed, the `classifier_eligible` column existed, and
**exactly 2** tracks were excluded — all three held. Child health stays OFF, enforced by
`child_health` being absent from the output_schema, and the VERIFY checked that too.
**onward is the ONLY project where the layer is live:** financial still has no active
`classify_update` row, and Moosii's does not require `physical_symptom`.

**The first demo target is a CONSOLE DRY RUN** (`persist=false, apply=false`): no writes at all, so
it is the safe way to read the first real outputs.

**What the flag is NOT.** It is not archival: a flagged track stays visible in the CMS and the app,
content can still be written for it, and **a human can still add it by hand**. If "nobody may ever
reach it" is needed, this is not the mechanism (open question Q1 in the findings).

## Render cold start: these services DO spin down (measured 2026-12-06)

A `GET /version` that took 22 s from cold was reproduced and measured. It is **Render**, not
Supabase:

| Request | First hit | Immediately after |
|---|---|---|
| onward `/version` | **22.23 s** TTFB | 0.088 s |
| financial `/version` | **22.22 s** TTFB | 0.12 s |
| Moosii `/version` | 0.17 s (in daily use, never idle) | — |

- `/version` reads **no database** — `getVersionInfo()` is env vars plus a module-level cache, and
  `DOMAIN` is a constant (`src/lib/version.ts`, `src/index.ts:57`). So nothing in the request path
  can wait on Supabase.
- TLS completed in 0.067 s on the slow request, so the 22 s is the Render origin waiting for the
  app process, not DNS, TLS or the network.
- **financial settles it**: its Supabase project is in the PAID org and does not pause, yet it
  showed the same 22.2 s. Two different Supabase projects, one shared signature.
- A paused Supabase project could not produce this at all: the boot check would fail to read
  `app_settings` and the process would **exit** (`src/lib/domainCheck.ts`), so the answer would be
  a 502 or a timeout, not a 200 carrying `domain: "onward"`. onward's Supabase REST answered in
  0.08–0.21 s during the test — awake.
- **So the onward and financial services are on Render's free, spin-down tier. DECIDED (Mark,
  2026-12-06): that is a known trade-off and they STAY on Free for now** — so step 13's "Starter"
  is superseded, and CLAUDE.md's Stack section now records the tier and the rule rather than ruling
  the tier out.

**THE RULE that follows from it:** a free instance sleeps after **~15 minutes with no INBOUND
request**, and **inbound requests reset that timer**. Nothing a job does internally counts — an
in-process image or content job can run for minutes without a single request arriving, and when the
instance sleeps its jobs are orphaned (the heartbeat sweep, migration 135, then marks them failed).
Two consequences worth holding on to:

- **The CMS polling the `jobs` table does NOT keep the backend awake.** It polls **Supabase
  directly** (API conventions: "the frontend polls the `jobs` table directly via Supabase, not via
  a backend polling endpoint"), so none of that traffic reaches Render. Watching a job in the CMS
  is exactly the situation where the instance can fall asleep underneath it.
- **So long pipeline runs need either traffic for their whole duration or smaller batches.** A
  track pipeline fanning out dozens of image slots is the risky shape; several smaller runs, each
  started by a request, are the safe one. A trivial `GET /health` every few minutes during a long
  run is enough to hold the instance, if you want to run one big batch anyway.

Paying for Starter on either service removes the whole problem; that is a cost decision, not a code
one, and Mark's call to revisit.

## Free-tier project (decided 2026-12-02)

`moosii-onward` lives in its own **free** Supabase org, not the paid Moosii org. That's acceptable
for slice 1 (one author, draft content, no consumers), with two known costs:
- **It pauses after about a week with no activity.** A paused project refuses connections: the
  onward backend cannot read `app_settings` and **exits at boot** (`src/lib/domainCheck.ts`), and
  the CMS cannot sign in. Restore it from the Supabase dashboard; the data survives a pause.
- **No backups.** Anything authored on onward exists only in that project. If losing it would
  matter, take a manual `pg_dump` (schema + data) of onward before stepping away for long.

~~**Move the project to the paid org before a clinician approves real content on onward, or before
any reader or app points at it.**~~ **SUPERSEDED 2026-12-05: this project is not moved, it is
wiped.** The pilot database is a NEW project in the paid org (see the banner at the top), rebuilt
from `000a` + `000` + `001`. Nothing authored here is migrated — it is demo content, and Mark
publishes it himself under demo mode.

## Live stack (2026-12-04)

| Piece | Where |
|---|---|
| Backend | `https://moosii-cms-backend-1.onrender.com` — `/version` reports `domain: "onward"`. The `-1` is Render's own suffix; the name `moosii-onward-backend` in step 13 was never used. |
| CMS | `https://cms-onward.onrender.com` — must also be onward's Supabase **Site URL** and a Redirect URL, and must be in the backend's `ALLOWED_ORIGINS`. |
| Supabase | project ref `kgidcpuvsktqwwrzyvne`, us-east-1, **free** org (see "Free-tier project" — it pauses after ~a week idle, and a paused project makes the backend exit at boot). |

## Sign-in needs CUSTOM SMTP (2026-12-04)

**Onward cannot run on Supabase's built-in email sender.** The CMS signs in with a **code**
(`verifyOtp`, moosii-cms `src/auth/LoginScreen.tsx`), so the Magic Link template has to render
`{{ .Token }}` — and Supabase only allows template edits when custom SMTP is configured. The
2026-12-02 plan was to avoid SMTP by clicking the emailed link instead; at step 17 that did not
sign Mark in, so **Resend SMTP is now part of onward's configuration, not a fallback** (step 5 has
the host/port/user and the template body).

Two consequences worth knowing before anything is rotated or rebuilt:
- The Resend API key is a secret that lives **in onward's Supabase SMTP settings only**. The
  backend reads no Resend key, and none belongs in any `.env` file or Render env var.
- The sender address must stay on a Resend-verified domain, and the template must keep
  `{{ .Token }}`. Reverting either breaks sign-in — the CMS has no link-based path.

## Image generation needs two env vars (2026-12-04)

Onward's first image job failed: Google returned **404 for `models/imagen-4.0-generate-001`**
("not found for API version v1beta, method predict"). Mark fixed it on Render by copying Moosii's
`IMAGE_GENERATOR` and `PROMPT_WRITER` values. Nothing was wrong with onward — **the code defaults
are wrong**, and onward is simply the first service ever brought up without copying Moosii's env.

- `IMAGE_GENERATOR` defaults to `imagen` (`src/jobs/handlers/generateSubSegmentImage.ts:213`), which
  selects `imagen-4.0-generate-001` (`src/imagegen/providers/imagen.ts:5`). That model is **gone**:
  a `v1beta/models` list on the live key returns 67 models and **not one `imagen-*`** among them.
  This is not a stale version string — the whole family is absent from the Generative Language
  endpoint the `@google/genai` SDK talks to. 404 is classified non-transient
  (`src/lib/retry.ts:6`), so the job failed on the first attempt rather than retrying six times.
- `PROMPT_WRITER` defaults to `gemini` (same file, line 185). That one works, but it is not what the
  other two deployments run.
- **What Moosii and financial actually use, from their own provenance columns (read-only):** every
  one of Moosii's 929 `content_images` rows and all 98 of financial's carry
  `image_generator_name = gemini-3.1-flash-image`; `ai_generation_log` agrees (1112 / 127 rows at
  `operation = image_generate`, same model, nothing else). The prompt writer is `openai`
  (`gpt-4o-2024-08-06`) on Moosii's last 908 images and on all of financial's — only 21 Moosii
  images, all from 2026-07-06 or earlier, were written by gemini. So **`imagen` has never produced
  a single image in either project**; the default has been dead since the providers landed
  (`9e16fef`, 2026-06-03) and neither file has been touched since.

Both vars are listed as REQUIRED in the Render table above. A code fix is proposed but not written:
make `gemini` the default, validate the value instead of casting it, and delete the dead `imagen`
provider. Boot-gating these vars was considered and rejected — it would break the generation-off
fence a new deployment needs in its slice 1.

## Local env files (this repo, from 2026-12-03)

There is **no single `.env` any more** — one file per project, picked by a pointer
(CLAUDE.md "How work is run"; `src/lib/envFiles.ts` holds the rule, `loadEnv.ts` the side effect):

| File | What it is |
|---|---|
| `.env.onward` | onward's local config. `DOMAIN=onward`; `SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY` are onward's. **No provider/AI keys** — that is half the generation-off fence (D4), same as Render. |
| `.env.active` | one word naming the live file; written by `npm run env:onward` (or `env:moosii` / `env:financial`), reported by `npm run env:which`. |

Resolution order is `ENV_FILE=<path>` → `.env.active` → legacy `.env`. All of `.env*` except
`.env.example` is gitignored AND refused by `.githooks/pre-commit`.

The backend's boot check now has what it needs: `app_settings.domain = 'onward'` was seeded by
step 10, so a service with `DOMAIN=onward` will start.

⚠ **`MOOSII_DB_URL`, `FINANCIAL_DB_URL` and `ONWARD_DB_URL` live in EVERY one of those files, not
just their own.** `loadEnv` loads exactly ONE file, and an apply runs FINANCIAL → ONWARD → MOOSII,
so a migration session must be able to reach all three projects whichever env is active. If you
rotate one, change all three files; this prints `1` when they agree:

```powershell
(Select-String '^ONWARD_DB_URL=' .env.moosii,.env.financial,.env.onward | % { $_.Line } | Sort-Object -Unique).Count
```

Note that `.env.onward` is for psql and a local dev server only; `SUPABASE_URL` and
`SUPABASE_SERVICE_ROLE_KEY` in it are still blank and are Mark's to fill in from the dashboard.

## Onward backend env (Render, step 13)

| Var | Value |
|---|---|
| `DOMAIN` | `onward` |
| `SUPABASE_URL` | `https://<onward ref>.supabase.co`, the **bare origin**. With `/rest/v1` appended, boot exits. |
| `SUPABASE_SERVICE_ROLE_KEY` | onward's service-role key (Render only, never in the repo or the CMS) |
| `INTERNAL_API_KEY` | a NEW random value for this service (`openssl rand -hex 32`); keep a copy as `ONWARD_INTERNAL_API_KEY` in `.env.onward` if you want to call its `/jobs` from a laptop |
| `ALLOWED_ORIGINS` | the onward CMS origin (comma-separated; add `http://localhost:5173` for local CMS dev) |
| `IMAGE_GENERATOR` | **`gemini`** — REQUIRED once generation is on. The code default (`imagen`) is dead; see below. |
| `PROMPT_WRITER` | **`openai`** — REQUIRED once generation is on, to match what Moosii and financial actually run. The code default is `gemini`, which works but is a different model from the other two deployments. |
| `OPENAI_API_KEY`, `GEMINI_API_KEY` | set once generation is on (step 20). Both are needed: OpenAI writes the image prompt and all the content, Gemini generates the image bytes and runs the reviewers. |

**Leave unset (on purpose):**
- `OPENAI_API_KEY`, `GEMINI_API_KEY`, `PROMPT_WRITER`, `IMAGE_GENERATOR`, `QUESTIONNAIRE_WRITER`,
  `CLASSIFY_WRITER`, `REVIEW_WRITER`. This was half of the generation-off fence (D4) **in slice 1
  only**. The backend boots without them, and every generation job fails cleanly with "… is not
  set"; the other half is that onward had no prompt rows. **Superseded by slice 2** — 002 seeded
  the prompt rows, so the fence is down and the four vars in the table above are now required.
- `FACTS_API_KEY`, `MX_*`, `DEMO_ACCESS_CODE`: financial only. Facts and demo routes 404 on onward.
- No CRON key and no Resend key: nothing in the backend reads either (the email digest is not built).
  Onward DOES use Resend, but only as Supabase's SMTP provider — that key is held in the Supabase
  dashboard, not here. See "Sign-in needs CUSTOM SMTP" above.

## What onward behaves like (code, after this slice)

- **No age axis** (D5): `domainHasAgeAxis` is true only for `moosii` (`src/lib/ageAxis.ts`).
- **Published content is edit-BLOCKED**, like financial (D2, migration 137).
- **Nothing is publishable through the backend** (D1). The known direct-PostgREST gaps (any admin
  can write `sub_segments.review_state` and `questionnaire.is_published`) are recorded in
  `docs/FINDINGS-cancer-backend.md` §6. They are harmless while nothing reads onward content, and
  must be closed before an onward reader or app exists.
- **Image prompts:** onward has no `prompts/image/onward/` folder, so it would fall back to Moosii's.
  That's moot while generation is off, and is slice 2's job.
- **Future shared migrations** must accept `onward` in their domain pre-check and are applied
  financial → onward → Moosii (`migrations/README.md`).
