# FINDINGS — cancer (`onward`) backend

Investigate-first. Nothing in code, migrations or any database was changed to produce this. Every DB
read ran inside `BEGIN TRANSACTION READ ONLY … ROLLBACK`, against financial (PG 17.6, domain
`financial`) and Moosii (PG 15.8, domain `moosii`), with each project's identity confirmed first.

**Status of this doc:** NEW, 2026-12-02, written against migration high-water **136** on both projects.
There was no earlier `FINDINGS-cancer-backend.md` to update. `docs/cancer/` and the workbook
`Cancer-Tracks-and-Triggers.xlsx` do not exist in this repo or in any sibling repo under `D:\Projects`,
so nothing here comes from the workbook. Slice 1 does not need it.

Naming: `onward` is the identifier in config, DB values, service names and URLs. Doc names keep "cancer".

**Decisions taken (Mark, 2026-12-02), built in the slice-1 backend commit:**
- D1: on onward, Mark has `can_publish = false` and `can_approve_clinical = false` (`migrations/onward/001`).
- D2: published content is edit-BLOCKED on onward (137).
- D4: generation is off via no keys and no prompt rows.
- D5: the age axis applies to moosii only.
- D7: onward gets its own Starter service.
- D8: the workbook is at `docs/cancer/`.

Steps in order: `docs/onward-standup.md`. Still open: Q3 (`consts` values — 000 copies Moosii's) and
Q4 (whether financial + onward share one go; until decided, each project gets its own).

---

## Slice 1 stand-up

The slice 1 goal is an **authoring stack only**: a Supabase project `moosii-onward`, an onward backend
service, and an onward CMS. Out of scope: an app, a reader, generation, and MLP changes.

### TL;DR

- **Two hard blockers, both small.** `onward` is refused in two places today:
  - TS: `src/lib/domain.ts:11` `DOMAINS`. The process exits at import.
  - SQL: the 064 CHECK `app_settings_domain_valid` (`migrations/064_domain_setting_and_edit_guard.sql:73-75`).
    The domain row cannot be written.
  - Neither can be worked around by config.
- **Build the DB from a schema-only dump of Moosii**, the same path financial took (README "Applying a
  new migration"). Replaying 001–136 is not viable:
  - 006–047 were hand-applied, 047a is a do-not-run record, and 059 has no file.
  - 12 migrations from 109 to 136 RAISE on any domain other than moosii or financial.
- **The dump misses everything outside `public`.** That means the auth triggers, the storage triggers
  and bucket, cron, Vault, auth settings and extensions. 087 is the worked list of what financial had to
  add back. Onward needs its own copy, with its own project ref baked into `sync_image_assets_from_storage`.
- **The backend boots with zero rows.** For the CMS to work it needs:
  - Mark's `public."user"` row;
  - a `consts` row;
  - a `catalog_mode_switches` row;
  - the domain row;
  - the `lessons` bucket.
  - Prompt rows are only needed for generation, and we want generation **off**.
- **The fail-safe does NOT fully hold** (§6).
  - Lessons: zero clinical approvers blocks every backend path to publish. A CMS admin JWT can still
    write `sub_segments.review_state` directly through PostgREST (verified live).
  - Questionnaires: zero clinical approvers blocks nothing. They have no clinical gate at all.
  - In slice 1 this is harmless, because nothing reads published content. It must be closed before an
    onward reader or app exists.
- **Generation can be turned off today with no code**: no provider keys and no prompt rows. Every job
  then fails cleanly. There is no explicit switch.

---

### 1. Building the onward DB: is a schema-only dump of Moosii at 136 complete?

**For `public`, yes, with one caveat.** Both projects are at 136. Moosii carries every shared schema
object. The financial-only schema objects are 096/097 (anon reader policies) and 106 (demo outcome
tables). Onward does not want them, which is why **Moosii, not financial, is the right source.**
Moosii-only migrations (082, 083, 0009, 0011, 0012) are data, so the dump does not carry them.

The caveat: Moosii's `public` also carries cruft. That includes backup tables (`_segment_dedupe_backup`,
`user_mlp_bs_backup`, `user_mlp_v2`, `repair_130_snapshot`) and the legacy social tables (chat, groups,
etc.). They are harmless, and financial has the same set. Exclude the backup tables with
`--exclude-table` if you want a clean start.

The PG 15 → PG 17 hop has been done once already (financial) and worked.

Use plain `pg_dump --schema-only --schema=public` **with privileges** (not `--no-privileges`). That
carries:
- RLS enablement and policies;
- table and column GRANTs (057's `segments` column list, the 112 `user` whitelist);
- function REVOKEs (094/095).

Then verify by catalog diff against Moosii, comparing:
- function bodies by `md5(replace(prosrc, chr(13), ''))`;
- `pg_policies`;
- `information_schema.column_privileges`;
- `routine_privileges`.

**What the dump misses.** Verified by reading both projects' non-public catalogs read-only on 2026-12-02:

| Missing from a `public` dump | Moosii has | Financial has | Onward needs |
|---|---|---|---|
| `auth.users` triggers: `new_user_trigger` (creates the `user` row), `on_auth_user_verified`, `on_user_update` | yes | yes (087) | **yes.** Copy 087's trigger section. Without it, a sign-up creates no `user` row and the CMS refuses the account. |
| `storage.objects` triggers: `trg_sync_image_assets_from_storage_ins` / `_upd` and `trg_delete_image_assets_on_storage_delete` | yes | yes (087) | **yes.** Plus `CREATE OR REPLACE sync_image_assets_from_storage` with **onward's** project ref. The body hardcodes Moosii's public URL (087 header). Without it, every `image_assets.url` points at Moosii, and approve returns 409 `image_not_linkable`. The strict P0001 twin was dropped by 054, so do not bring it back. |
| Storage buckets | 6 (`lessons` + 5 app buckets) | `lessons` only (public, 50 MB) | **`lessons` only.** It is the only bucket the backend and CMS use (087). |
| Storage policies | 9, including two blanket `allow_all` | 0 | **none.** The backend uses the service role and the CMS reads public URLs. Never copy `allow_all`. |
| Extensions | pg_cron, pg_net, pgcrypto, uuid-ossp, pgjwt, pgsodium, vault, pg_stat_statements | pg_cron, pg_net, pgcrypto, uuid-ossp, vault, pg_stat_statements | Supabase enables pgcrypto, uuid-ossp, vault and pg_stat_statements by default on a new project. **Do not enable pg_cron or pg_net in slice 1.** The email digest (their only planned use) is not built. pgjwt and pgsodium are Moosii legacy, so leave them off. |
| pg_cron jobs | 1 (`purge-cron-history`) | 0 | **none.** Per README "Scheduled jobs are per project", a cron job is per-deployment config, never copied. |
| Vault secrets | 0 | 0 | none. `CRON_API_KEY` waits for the digest slice. |
| Auth settings: site URL, redirect allowlist, sign-up enabled, email confirm, SMTP, JWT expiry | dashboard | dashboard | **Mark, in the dashboard** (see the checklist). Recommended: **disable public sign-ups**, since this is an internal tool, and create Mark's user via "Add user" with auto-confirm. |
| `supabase_realtime` publication | 49 tables | none | none. The CMS subscribes to nothing. |
| Default privileges / platform roles | Supabase-managed | Supabase-managed | Nothing. A new project gets the same defaults, including anon/authenticated EXECUTE on new functions, which is why invariant-level rule 094 exists. |
| **Rows** | | | See §2. A dump carries no rows, including the 064 `domain` row and every prompt seed. |

### 2. Seed rows a fresh DB needs

| Row(s) | Needed for | If missing | Source / template |
|---|---|---|---|
| `app_settings` `('domain','onward')` | **Boot.** The boot cross-check only warns if absent (`src/lib/domainCheck.ts:68-78`). But `content_edit_policy_guard` (latest body 086:53-110) reads it, so seed it. | Boot warns and the DB applies non-financial (warn) edit policy. | **Blocked until the 064 CHECK admits `onward`** (§3). |
| `public."user"` for Mark: `role='super_admin'`, `can_review_editorial`, `can_approve_clinical`, `can_publish`, `daily_reminder_time` (NOT NULL, no default) | **CMS sign-in.** `verifyAdminJwt` needs a `user` row with role admin or super_admin (`src/middleware/jwtAuth.ts:94-104`). An `auth.users` row alone gives 403 "No CMS profile". super_admin is needed for catalog mode (`catalogMode.ts:116`) and test accounts (127). | No CMS access. | 085, after Mark's onward sign-up. **Recommendation for the fail-safe:** `can_approve_clinical = false` and `can_publish = false` until clinical sign-off (§6). |
| `consts` (1 row) | Sign-up trigger → `user_configurations`. Completions and the plan also need it. | Sign-up succeeds but writes no `user_configurations` row. That doesn't matter while there's no app user, but it breaks the moment a test account completes anything (088 header). | 088 copies Moosii's values. Moosii's fees and trial values are meaningless for onward, so this is a product question. |
| `catalog_mode_switches` (1 row, mode `live`, `actor_role='migration'`) | **CMS catalog-mode page** and **track import** | `/admin/catalog-mode` returns 503 `migration_pending` (`catalogMode.ts:59-71`). Track import returns 500 `catalog_mode_unavailable` unless `test_group` is sent (`tracks.ts:105-122`). | 128:376 pattern. **Do not let 128's ELSE branch run.** It is the Moosii backfill with hard-coded Moosii track UUIDs, mode `mem` (128:304-368). |
| `lessons` bucket | Image upload / approve in the CMS | Upload fails | 087:185 |
| `prompts` / `prompt_blocks` / `content_size_profiles` (segment tones, `card_positions_v1`, structure, length, grounding, lesson, quiz, review, coverage_audit, questionnaire, questionnaire_checkin, lesson_titles) | **Generation only.** The CMS admin pages list them, but an empty table returns `[]`, not an error (`/tones`, `/size-profiles`, `/structure-blocks`, `/card-positions`, voice-lint). `/questionnaire-prompt` GET returns 404 "no active questionnaire prompt row" (`questionnairePrompt.ts:21-23`). That's acceptable. | Each generation job fails cleanly (§7) | **Leave empty in slice 1.** That is the generation-off mechanism. Slice 2 authors onward's own rows. Do not copy Moosii's parenting tones or financial's Plain Money. `card_positions_v1` is domain-neutral (invariant 2) and is the one block that could be copied verbatim in slice 2. |
| `app_settings.grounding_max_chars` | Generation with `use_source_documents` only | Job fails "missing" (`grounding.ts:42-48`) | 110:79. Slice 2. |
| `app_settings.followup_*` (3 keys) | App-side activity follow-ups (113) | Functions read NULL | Not needed until an app exists. |
| `voice_lint_rules` | Advisory lint on generation | No lint | Slice 2 |
| `topics` | Image prompt overlay key (and CMS topic pickers) | Image gen uses `_generic` | Authoring choice. Seed when tracks are authored. |

Boot needs **no rows at all** (`src/index.ts:119-146`). The domain row is needed for correctness, not
boot.

### 3. Every place a domain value is enumerated or constrained

**Must change for onward to exist:**

| Where | Today | Needs |
|---|---|---|
| `src/lib/domain.ts:11` `DOMAINS` (and the `Domain` type) | `DOMAIN=onward` exits at import | Add `"onward"`, and add it to api-contract.md (the comment at :6). |
| `migrations/064…:73-75` CHECK `app_settings_domain_valid` | rejects `'onward'` | **New shared migration** that drops and re-adds the CHECK with `onward`. Apply it to all three projects. It must be applied on onward *before* seeding the domain row (the dump carries the old CHECK). |
| `moosii-cms` `src/domains/types.ts` `DomainKey` + `src/domains/index.ts` REGISTRY | The CMS refuses to render against an unknown `/version.domain` | **CMS seat:** add `onward.ts` config (`subject: 'self'`, audience nouns, labels). |
| `moosii-games` `src/core/constants.ts:21` `DOMAINS` → zod `domainSchema` (`schemaRules.ts:30`) | `domain: 'onward'` fails validation. The cancer fixtures (`fixtures/cancer-*.json`) are tagged `domain: "moosii"` today. | **Games seat**, when games reach onward (out of scope for slice 1). |

**Decide, because onward silently gets Moosii behaviour:**

| Where | Today for onward | Recommendation |
|---|---|---|
| `src/lib/ageAxis.ts:16` `domain !== "financial"` | Age axis ON. Coverage audits demand a child-age span in months. | `domain === "moosii"`. Survivorship has no child age. S, with the test at `lib/__tests__/ageAxis.test.ts:8-9`. |
| `content_edit_policy_guard()` latest body 086:68 `IS DISTINCT FROM 'financial'` | WARN mode: editing a published lesson is allowed | **Product decision** (open question). A clinically gated domain arguably wants financial's LOCK. If so: new CREATE OR REPLACE from 086's body, md5-guarded, with `NOT IN ('financial','onward')`. |
| `src/prompts/assemble.ts:16` `imagePromptRoot` | No `prompts/image/onward/` folder, so it **silently uses Moosii's parenting/baby image prompts** | Irrelevant while generation is off. Slice 2 must add `prompts/image/onward/{base.md, topics/_generic.md}`. Boot validation picks the folder up automatically (`assemble.ts:62-92`). |
| 103:39-43 anon EXECUTE on `reader_lesson_visible`; 096/097; 107:117 | Moosii branch (no anon reader) | Correct for slice 1 (no reader). Revisit with the reader. |

**Correct as-is (financial-only features answer 404 / `domain_not_supported` on onward):**
- facts: `src/facts/config.ts:16`, `router.ts:32,63`, `seed.ts:46`, `derive/derive.ts:63`;
- demo: `src/demo/{outcomes.ts:77, partner.ts:33, session.ts:40}`;
- `src/scripts/demo*.ts`;
- `checkFactsConfig`. `FACTS_API_KEY` is ignored off financial.

**Not domain-enumerated:**
- CORS is env-driven: `ALLOWED_ORIGINS`, legacy `CORS_ALLOWED_ORIGINS`, defaulting to `localhost:5173` (`src/middleware/cors.ts`).
- There are no redirect allowlists in this repo. Auth redirect URLs live in each Supabase project's dashboard.
- Every runtime SQL function except `content_edit_policy_guard` is domain-neutral. That covers 093, 103, 126 publish gating, 127, 128 runtime, 129 and 131.

**Future-migration trap.** These one-shot pre-checks RAISE on any domain other than moosii or financial:
109:37, 110:57-62, 117:37-42, 128:96, 129:89, 130:114, 131:92, 132:60, 133:58, 134:52, 135:55, 136:65.
From now on, every new shared migration's domain pre-check must list `onward`. Onward does not replay
the old ones, because it starts from the dump.

**Tests:**
- `ageAxis.test.ts` and `assemble.test.ts:19-32` need onward cases.
- `domainCheck.test.ts`, the facts tests and the demo tests can optionally add onward as a negative case.
- No test enumerates `DOMAINS` directly.

### 4. Deploy

**Onward backend env** (same repo, same build/start commands):

| Var | Value |
|---|---|
| `DOMAIN` | `onward` |
| `SUPABASE_URL` | bare origin of `moosii-onward`, with no `/rest/v1`. Boot exits otherwise (`classifyDomainReadError`). |
| `SUPABASE_SERVICE_ROLE_KEY` | onward's |
| `INTERNAL_API_KEY` | a NEW value, distinct per service |
| `ALLOWED_ORIGINS` | the onward CMS origin (+ `http://localhost:5173` if you want local CMS dev against it) |
| `OPENAI_API_KEY`, `GEMINI_API_KEY`, `PROMPT_WRITER`, `IMAGE_GENERATOR`, `QUESTIONNAIRE_WRITER`, `CLASSIFY_WRITER`, `REVIEW_WRITER` | **Leave unset in slice 1.** This is the generation-off fence (§7). Clients are created lazily, so boot does not need them. |
| `FACTS_API_KEY`, `MX_*`, `DEMO_ACCESS_CODE` | unset (financial only; ignored elsewhere) |
| CRON key / Resend | **Not needed.** No code reads either: the email digest is unbuilt and nothing in `src/` references Resend or a cron key. Supabase Auth email is a dashboard SMTP setting, not a backend env. |
| Storage URLs | none in env. The backend derives public URLs via supabase-js from `SUPABASE_URL`. The only hardcoded storage URL is inside the SQL function `sync_image_assets_from_storage` (§1). |

Local: add `ONWARD_DB_URL` (psql) and `ONWARD_INTERNAL_API_KEY` (ops) to `.env` and `.env.example`, by
analogy with the financial ones.

**One service per domain vs. cheaper options:**
- **Multi-tenant (one service serving two domains):** not possible without a rewrite. `DOMAIN` and the
  Supabase client are process-wide singletons, read at import. Invariant 4 and the boot cross-check are
  built on "one service = one project".
- **Render free instance:** free, but it sleeps after inactivity. That gives cold starts of tens of seconds
  on the first CMS call. It would also orphan in-process jobs, which is the reason the stack requires a
  paid instance (CLAUDE.md Stack). With generation off, there are few jobs to orphan.
- **Starter (paid), like the other two:** about one more small instance per month.

**Recommendation: a separate Render web service `moosii-onward-backend` on Starter**, plus a separate
static site for the onward CMS. Free would work for slice 1 only. It saves little, adds cold-start
friction for the one user, and has to be upgraded the day generation turns on.

Also check the **Supabase plan**. A new project in a paid org adds its own compute cost, and a free-tier
project pauses after a week idle. This is an open question.

### 5. Migration order with three DBs

**Recommend financial → onward → Moosii.** The rule's reason is "surface defects where they hurt no one"
(README "RULE: from migration 069"). In slice 1, onward is as harmless as financial, and less used. A
reasonable simplification is ONE go for financial + onward, then a second go for Moosii, so we don't
add a third gate (open question).

Two-DB assumptions that need editing in the same commit as the first onward apply:
- `migrations/README.md:1669-1681` ("Applying a new migration") names exactly two applies and two go's.
- `:1689-1705`: "There are two Supabase projects", and the entry format `APPLIED financial · APPLIED moosii`. This needs a third column/state.
- `:26-35`: the high-water line `financial 136 · Moosii 136` and the prompt-track line.
- `:1707-1714`: "financial inherited them from a schema dump". Onward will have the same story at 136 and needs its own paragraph.
- CLAUDE.md:
  - invariant 4 ("moosii AND financial");
  - "Which key reaches which service";
  - Stack ("Two projects");
  - Migrations ("FINANCIAL first … then MOOSII", "Project-scoped files say so");
  - the `DOMAIN` description.

  This is an architectural change, so updating CLAUDE.md is in scope when onward lands.
- The new-migration pre-check convention (§3 trap) needs `onward` in the allowed list.
- `.githooks`, `genTypes.ts` (Moosii-sourced, fine) and `.env.example` (`moosii | financial` comment).

**Onward's high-water starts at 136 by dump.** The CHECK-widening migration (137 or whatever is next) is
the first file applied to all three.

### 6. Fail-safe check: zero `can_approve_clinical` holders

**Lessons and activities (`kind='activity'`): blocked on every BACKEND path, but there is a direct-DB gap.**

The backend chain (latest bodies):
- `POST /lessons/:id/publish` → `set_lesson_published` (126:257-326). That checks `user_can_publish`
  (126:224-232, which is `can_publish`, not clinical), then `lesson_publish_blocker` (126:174-218).
- The blocker needs:
  - the lesson and its track unarchived;
  - at least one segment, with every segment `seg_status='complete'`;
  - every quiz question approved.
- `lessons_publish_guard` (126:330-390) runs the same blocker on any false→true flip for every caller,
  including service_role and psql. A direct `is_published` UPDATE is gated too.
- `complete` = `seg_status_derived` (131:139-160): at least one card, all `clinically_approved`, and no
  unapproved candidate image.
- 131's trigger refuses any `seg_status` that isn't derived, and 057 revoked the column. So `seg_status`
  cannot be forged.
- A card reaches `clinically_approved` only through `set_card_review_state` (056:84-105,
  service_role-only, **no capability check in SQL**). Its callers gate on `can_approve_clinical` in TS:
  - `lessons.ts:78` (bundle approve);
  - `segments.ts:204` (clinical approve);
  - `quiz.ts:40` (quiz approve).
- **There is no domain branch anywhere**, so financial does not skip clinical, and neither would onward.

**THE GAP (verified live on financial 2026-12-02, same on Moosii by shared migrations):**
- `authenticated` holds column UPDATE on `sub_segments.review_state` and `quiz_questions.answer_status`.
- The UPDATE policy is `is_admin() OR service_role`, with no capability check.
- So any CMS admin JWT can, through PostgREST:
  1. set every card to `clinically_approved`;
  2. trigger any recompute (e.g. an editorial approve, or a `content_images` insert via 129's trigger);
  3. get a `complete` segment.
- A `can_publish` holder can then publish.

This is the open item `FINDINGS-reset-audit.md` §6.2 ("closed by a column REVOKE in the reset-audit
slice", 131:13-16).

**Questionnaires and check-ins: NOT covered at all.**
- `POST /questionnaires/:id/publish` checks only `can_publish`.
- It then sets `is_published = true` and approves every question wholesale (`src/routes/questionnaires.ts:17-45`).
  The code comment says so: "The capability is the only gate today". Questionnaire review is deferred
  (126:15).
- There is no DB guard. `questionnaire` carries only `questionnaire_group_guard_trg` and
  `set_updated_at_trigger`.
- `authenticated` has UPDATE on `questionnaire.is_published`, and the `qn_upd` policy is `is_admin()`
  (verified live). So **any admin can publish a questionnaire directly**, even without `can_publish`.

**Verdict:** "Zero clinical approvers ⇒ nothing publishes" is **true for lessons through the backend,
false for lessons through PostgREST, and false for questionnaires through any path.**

**Slice 1 impact: none in practice.** There is no reader and no app, so "published" has no consumer.
Mark is the only account. Before any onward consumer exists, close it:
- (a) the reset-audit column REVOKE on `review_state` / `answer_status`;
- (b) a `questionnaire` publish guard (trigger + capability). At minimum, require a clinical approver
  in a clinically gated domain.

For slice 1, seed Mark with `can_publish = false` and `can_approve_clinical = false`. That closes both
backend routes.

### 7. Generation-off

**No per-domain or global switch exists.** A grep for GENERATION / DISABLE / _ENABLED / AUTHORING found
nothing. `POST /jobs` has no type allowlist (`src/routes/jobs.ts:9-31`). An unknown type is inserted and
then fails "Unknown job type".

**But "off" is already achievable cleanly, with two independent fences and no code:**
1. **No prompt rows.** Every generator throws a plain `Error` before any LLM call:
   - lesson `generateLessons.ts:56`;
   - quiz `generateQuiz.ts:59`;
   - coverage audit `coverageAudit.ts:71`;
   - lesson titles `generateLessonTitles.ts:123`;
   - questionnaire / check-in `generateQuestionnaire.ts:99`;
   - segment + regen `generateSegmentContent.ts:59`, blocks at `:91-97`;
   - review `reviewLesson.ts:108,121`.

   `runJob` catches the error and writes `status:'failed'` with the message (`runner.ts:191-205`). The
   track pipeline and batch jobs use the same runner. One exception: a missing size profile returns null
   and proceeds (`sizeProfile.ts:28-31`), but fence 2 still catches it.
2. **No provider keys.** Clients are created lazily (`src/llm/index.ts:7-12`), so the backend boots
   without them. `OPENAI_API_KEY is not set` (`openai.ts:41`) and the Gemini text/image equivalents
   throw inside handlers, so the job fails cleanly. This also stops image generation, which would
   otherwise use Moosii's image prompts (§3).

`/classify-update` is a route, not a job, and it is out of scope. Its prompt loader throws inside a
try/catch (`classifyUpdate.ts:602-605`), so it fails as an error response, not a crash. Caveat: Express
4, and the process exits on any unhandled rejection (`src/index.ts:188-195`). Every route was not
audited for unguarded throws.

The cost of the no-code approach is UX noise: the CMS still shows generate buttons, and each click makes
a failed job row. **Optional explicit switch (S):** a refusal in `checkJobPrecondition`
(`src/lib/jobPreconditions.ts`, which already refuses before the row exists) keyed on a per-domain set of
generation job types, returning 409 `generation_disabled`. Plus a CMS flag to hide the buttons (CMS seat).

---

### Ordered stand-up checklist

Sizes: S = under an hour, M = half a day, L = a day or more. "Seat" means this backend seat unless
another one is named.

| # | Step | Who | Size |
|---|---|---|---|
| 1 | Answer the open questions below (Q1–Q6) | Mark | S |
| 2 | Create Supabase project `moosii-onward` (PG 17, same region as the others). Record ref + keys. | Mark (dashboard) | S |
| 3 | Auth settings: disable public sign-ups; site URL / redirect URLs = onward CMS origin; leave default SMTP | Mark (dashboard) | S |
| 4 | Add `ONWARD_DB_URL` (+ `ONWARD_INTERNAL_API_KEY` later) to local `.env`; seat confirms identity (`postgres.<ref>`, `system_identifier`) | Mark → seat | S |
| 5 | Code + migration slice: add `onward` to `DOMAINS`; `domainHasAgeAxis` → `=== "moosii"`; tests; api-contract.md; `.env.example`; README/CLAUDE.md three-project wording (§5); DRAFT migration widening the 064 CHECK; `npm test`; commit | seat | M |
| 6 | Apply the CHECK migration to financial, then Moosii (normal two-go gate). Push the code (deploys both existing services, which is harmless: they don't use the new value). | seat, after Mark's go(s) | S |
| 7 | `pg_dump --schema-only --schema=public` from Moosii (read-only) → restore into onward; exclude backup tables | seat, after Mark's go (it is a write to a live DB) | M |
| 8 | Catalog diff onward vs Moosii: function md5s, policies, column + routine privileges, triggers. Report. | seat | S |
| 9 | Onward-only migration (ONWARD ONLY header + domain pre-check): 087-equivalent (auth triggers, storage triggers, `sync_image_assets_from_storage` with onward's ref, `lessons` bucket), `app_settings` domain row, `consts` row (Q3), `catalog_mode_switches` seed `live` | seat drafts → Mark's go → seat applies | M |
| 10 | Mark creates his onward user ("Add user", auto-confirm). The trigger creates the `user` row. | Mark (dashboard) | S |
| 11 | Onward-only data migration: Mark's role `super_admin` + flags per Q2 (085 pattern, uid only) | seat, after go | S |
| 12 | Render web service `moosii-onward-backend` from this repo, `master`, Starter; env per §4 with NO provider keys | Mark (Render) | S |
| 13 | Verify: `/version` → `domain: onward`; boot log has no `unseeded` warning; one generation job fails cleanly with "no prompt row"/"not set" | seat | S |
| 14 | CMS: add `onward` DomainKey + config (`subject: 'self'`); optionally hide generation | **CMS seat** | M |
| 15 | Render static site for the onward CMS (`VITE_SUPABASE_URL`/anon key/backend URL = onward); add its origin to the onward backend's `ALLOWED_ORIGINS` | Mark (Render) | S |
| 16 | Smoke test: Mark signs in, creates a track/lesson by hand, uploads an image, approve-editorial works, and publish is refused (403 `publish_not_permitted`) | Mark + seat | S |
| 17 | Record onward in README reconciliation (dump at 136 + onward-only files), high-water `onward 136+` | seat | S |
| — | Before any onward reader/app: close the §6 gaps (column REVOKE; questionnaire publish guard) | seat | M |
| — | Slice 2: onward prompt rows/blocks, `prompts/image/onward/`, provider keys, the edit-lock decision | seat + Mark | L |

### Open questions for Mark

1. **Capabilities in onward for your account.** Recommended: `super_admin`, `can_review_editorial = true`,
   `can_approve_clinical = false`, `can_publish = false` until a clinical owner exists. This makes the
   backend routes refuse every publish. The fail-safe premise in the brief implies clinical = false.
   Confirm publish = false as well.
2. **Published-content edits in onward:** WARN (Moosii) or LOCK (financial)? A clinically gated domain
   argues for LOCK. Either way, it doesn't matter until something is published.
3. **`consts` for onward:** copy Moosii's row (fees, trial, moosies) as financial did, or seed neutral
   values? It only matters once a test account completes anything.
4. **Apply gate with three projects:** one go for financial + onward together, then Moosii? Or three
   separate go's?
5. **Hosting cost:** Starter for the onward backend from day 1 (recommended), or free until slice 2?
   Also, which Supabase plan/org does `moosii-onward` live in?
6. **Explicit generation switch now** (409 `generation_disabled` for generation job types on onward), or
   rely on "no keys + no prompt rows" for slice 1?
7. **The workbook** `docs/cancer/Cancer-Tracks-and-Triggers.xlsx` is not in any repo here. Where does it
   live? It isn't needed for slice 1.

### Flags for other seats

- **moosii-cms:** `DomainKey` / REGISTRY needs `onward` (checklist #14). The CMS refuses an unknown
  `/version.domain` today.
- **moosii-games:** `DOMAINS` in `src/core/constants.ts:21` has no `onward`. The two `fixtures/cancer-*.json`
  files are tagged `domain: "moosii"`. Out of scope for slice 1.
