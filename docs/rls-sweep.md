# RLS sweep list

The backend uses the Supabase **service-role** key and intentionally **bypasses RLS**
(see CLAUDE.md → Secrets discipline). RLS therefore does nothing for *this* service —
it exists to stop the **app's anon/authenticated clients** (which use the anon key)
from reading rows they shouldn't.

This file tracks tables that hold content the app should **not** read directly, so RLS
should be **ENABLED with no anon/public read policy**. A table with RLS *disabled* (or
enabled-but-with-a-permissive-policy) is readable by anyone with the anon key — a leak
for internal/authoring/licensed data.

> Started with migration 036 (source_documents). This is a running list; enabling RLS
> on these is a separate hardening pass (not code in this repo — it's SQL-editor policy
> work), tracked here so nothing content-bearing is forgotten.

## Should be RLS-enabled, NO anon read (internal-only)

| Table | Why | Since |
|---|---|---|
| `source_documents` | Authority/guideline text, possibly licensed (e.g. AAP). Internal review input only — never app-facing. | 036 |
| `lesson_source_documents` | Lesson↔doc linkage; internal review config. | 036 |
| `content_findings` | AI review findings for internal human judgment — not app-facing. | 035 |
| `content_approvals` | Append-only approval/attribution audit (who approved/published what). Written backend-only (service role via `logApproval`); never app-facing. A future CMS read-UI should go through a backend route (or needs an admin read policy — like `screen_help`, not a blanket deny). | 043 |
| `app_settings` | One row (`domain`) the DATABASE itself reads to pick the published-content edit policy (064). Backend-mediated; the guard function is SECURITY DEFINER so it reads the table regardless of RLS. **Exception, financial only (096):** anon reads `key, value` of the `domain` row (moosii-reader) — see below. | 064 |
| `screen_help` | Per-screen CMS help content (panels + concept markers). Internal authoring UI only — the app has no reason to read it. Readable content, admin-writable via the CMS. **CMS-direct — needs an admin POLICY, not blanket-deny (see Notes).** | 039 |

## Notes
- Authoring tables already covered by the app's existing RLS posture (lessons, segments,
  sub_segments, quiz_*, questionnaire_*) are out of scope for this list unless a gap is
  found — this list is for tables introduced by the content-generation backend that the
  app has no reason to read.
- Verifying/enabling RLS is a manual SQL-editor step; add a table here when its migration
  lands, then do the enable pass.
- **Two access patterns on this list — don't lock them the same way:**
  - **Backend-mediated** (`source_documents`, `lesson_source_documents`,
    `content_findings`): only the service-role backend touches them (via routes), and
    service-role bypasses RLS. Safe to `enable row level security` with **NO policy**
    (default-deny) — the backend still works, all clients are shut out.
  - **CMS-direct** (`screen_help`): the CMS reads/writes it with the admin's
    **authenticated** JWT (Supabase-direct), NOT via the backend. A no-policy enable
    would **default-deny the CMS itself and break the feature.** It needs a policy that
    allows internal admins and denies anon/app users, e.g.:
    ```sql
    alter table public.screen_help enable row level security;
    create policy screen_help_admin_all on public.screen_help
      for all to authenticated
      using (is_admin()) with check (is_admin());
    ```
    (Corrected 2026-11-13: this block previously gated on `users_internal`, which is **empty on both
    projects and read by nothing** — the policy would have denied everyone. `is_admin()` is the real
    check, and it is what every other policy here uses. `docs/FINDINGS-roles.md` §1.)

## Anon reader — published content, FINANCIAL ONLY (migration 096, 2026-09-26)

moosii-reader (public web lesson reader) reads with the anon key. On financial only, anon's table
SELECT is replaced by column SELECT plus a `TO anon` policy; `authenticated` is untouched. Moosii
(parenting) has none of this — anon reads nothing there.

| Table | anon columns | anon rows |
|---|---|---|
| `lessons` | id, lesson_name, description, with_quiz, quiz_onboarding_text, quiz_onboarding_image, points | `reader_lesson_visible(id)`: published, lesson and track unarchived |
| `segments` | id, lesson_id, segment_order, seg_status | `seg_status='complete'` of a visible lesson |
| `sub_segments` | id, seg_id, title, content, image, sequence | cards of such a segment |
| `app_settings` | key, value | `key='domain'` |
| `lessons` (097) | + is_published, archived_at | unchanged — 096's policy |
| `lessons` (107) | + kind | unchanged — 096's policy |
| `quiz_questions` (097) | question_id, segment_id, question_text, question_explanation, type, answer_status | `answer_status='approved'` on a `complete` segment of a visible lesson |
| `quiz_answers` (097) | id, question_id, answer_text, is_correct, response | answers of such a question |

`quiz_answers.is_correct` is readable by anon on purpose: the reader grades client-side.

The plain-view bypass that was open here (owner-run views returning every row to anon) is closed by 098
— see the next section.

## Views — security_invoker, no anon (migration 098, both projects)

Every `public` view that anon could SELECT and that ran as its owner is now `security_invoker = true`
with anon SELECT revoked: `v_lesson_details`, `v_segment_details`, `lessons_with_track_name`,
`lesson_segment_counts_with_track`, `sub_segment_image_fallback`, `sub_segments_image_fallback`,
`mlp_item_pool`, `user_mlp_not_completed`, `questionnaire_user_score`, `questionnaire_with_track_name`.
Base-table RLS now binds the caller. `authenticated` keeps SELECT (the RN app reads
`user_mlp_not_completed` for its own rows; the CMS classify console reads it for other users).
`user_mlp_sel` became own OR `is_admin()` OR service_role (was super_admin) so plain admins keep that
read. `mlp_item_pool` is read by the backend as service_role (BYPASSRLS) — unchanged.
**Rule for new views:** create them `WITH (security_invoker = true)` and revoke anon unless the reader
needs them. `lesson_questions` was already invoker. Detail: `FINDINGS-anon-views.md`.

## The 15 formerly RLS-off tables — closed (099 anon; 102 RLS on; both projects, 2026-09-28)

**Closed by 102.** History: these 15 tables had RLS disabled; 099 revoked ALL from anon (it held
S/I/U/D/T). `authenticated` and `service_role` still hold their default grants and see every row:
`_segment_dedupe_backup`, `ai_generation_log`, `content_approvals`, `content_edits`, `image_assets`,
`lesson_source_documents`, `notification_log`, `prompt_block_versions`, `prompt_blocks`, `screen_help`,
`source_documents`, `subscription_plans`, `topics`, `user_tag_actions_MM_unused`,
`user_track_actions_MM_unsed`. Until 102, any signed-in user could read and write them.

Since 102: RLS on for all 15. Backend-only (no policy): `_segment_dedupe_backup`, `ai_generation_log`,
`content_approvals`, `content_edits`, `image_assets`, `lesson_source_documents`, `notification_log`,
`prompt_block_versions`, `prompt_blocks`, `source_documents`, `subscription_plans`, the two `_MM_` tables.
`screen_help`: admin ALL (CMS-direct). `topics`: signed-in read. Also `fact_keys` / `fact_values` signed-in
read, and `set_lesson_published` EXECUTE service_role only. **0 public tables have RLS off** on either
project. ⚠ Default privileges are unchanged: a NEW table still gets anon/authenticated grants, so enable
RLS in the migration that creates it.

## Content reads — published-only for signed-in non-admins (migration 103, both projects)

`lessons` / `segments` / `sub_segments` / `quiz_questions` / `quiz_answers`: `is_admin()` reads everything
(the CMS); any other signed-in user reads only what the anon reader (096/097) reads: visible lessons
(`reader_lesson_visible`: published, lesson and track unarchived), their `complete` segment, its cards,
approved questions, their answers. `segments_insert_auth` (any signed-in INSERT) is gone. Write policies
are otherwise unchanged (admin or service role).

**Still open (flagged):** `user_configurations` is readable by every signed-in user
(`auth.uid() IS NOT NULL`). It's per-user; an own-or-admin policy is a one-policy follow-up.

## Backend-only functions — EXECUTE service_role only (094, 095; both projects)

PostgREST exposes every `public` function at `/rest/v1/rpc/*`, and Supabase grants anon/authenticated
EXECUTE on new functions by default, so a SECURITY DEFINER function there bypasses RLS for anyone with
the anon key. These are revoked from PUBLIC, anon and authenticated (proacl `{postgres=X,service_role=X}`):

| Function | Migration |
|---|---|
| `approve_content_image` (both overloads), `approve_segment_bundle`, `recompute_seg_status` | 094 |
| `set_card_review_state`, `apply_classification`, `rebuild_user_mlp`, `unapprove_segment_bundle` | 095 |

Deliberately still callable: `is_admin` / `is_super_admin` (policies call them as the querying role),
`reader_lesson_visible` (096, anon reader, financial only), `renumber_track_*` (the CMS calls them;
anon revoke is open low-priority hygiene — `docs/backlog.md`). Audit: `FINDINGS-rpc-grants.md`.

## Completion / progress writes — own row only (migration 105, both projects, 2026-09-30)

`completed_items` and `user_lesson_progress` lost their open policies (`"Enable insert for authenticated users
only"` `WITH CHECK (true)` on both; `"Enable read access for all users"` `USING (true)` on progress). A signed-in
user (RN parent, demo reader session) can now insert and read **only their own** rows; super_admin and the service
role keep full access; `is_admin()` still reads every `completed_items` row (CMS views over it). A plain admin reads
only their own `user_lesson_progress` rows (no CMS caller reads it).

### Still open: blanket policies 105 did not reach (audited 2026-11-13, both projects)

105 cleaned `completed_items` and `user_lesson_progress`; 112 fixed `user`'s INSERT check. **17 other
tables still carry `"Enable insert for authenticated users only"` `INSERT … TO authenticated
WITH CHECK (true)`**: `children`, ~~`prompts`~~ (closed by **125**, see below),
`user_questionnaire_progress`, `user_segement_track`,
`invitees`, `posts`, `comments`, `chat`, `friends`, `group_chat`, `group_chat_user_last_seen`,
`group_message`, `groups_data`, `message`, `replies`, `starred_items`, `questionnaire_response`,
`quiz_response`. **Policies OR together**, so these defeat the `is_super_admin()` INSERT gates on the
same tables: any signed-in user can insert arbitrary rows. `user_questionnaire_progress`,
`user_segement_track` and `user_track_weights` also still carry `"Enable read access for all users"`
`USING (true)`. Not scheduled; `docs/FINDINGS-roles.md` §3.

### `prompts` — no client writes, one active row per type (migration 125)

| Object | Posture | Note |
|---|---|---|
| `prompts` | RLS on. **No INSERT policy** (125 dropped `"Enable insert for authenticated users only"`, which was `WITH CHECK (true)` TO authenticated); no UPDATE and no DELETE policy either, so **no client can write this table at all**. SELECT stays open: `prompts_sel` `USING (true)` TO **public** and `"Enable read access for all users"` TO authenticated | written only by the backend with the SERVICE ROLE — `/tones` (`src/routes/tones.ts`) and `/questionnaire-prompt` (`src/routes/questionnairePrompt.ts`). **Not** a sanctioned CMS-direct write path |
| `prompts_one_active_per_type` | UNIQUE `(prompt_type) WHERE is_active AND prompt_type <> 'segment'` | six generation paths select by `prompt_type` + `is_active` + `.single()`, which ERRORS on >1 row; the index makes that invariant structural. Segment rows are exempt — segment content selects by explicit `prompts.id`, so the tone library is many-active by design |
| `prompt_blocks`, `content_size_profiles`, `voice_lint_rules` | RLS on, **no policy** — backend-only (default-deny) | unchanged by 125; already closed |

**Why**: any signed-in user could insert a prompt row, and one such row of an existing
`prompt_type` made `.single()` fail — taking down `/classify-update` for every app user, or lesson /
quiz / questionnaire generation, the reviewer, or the coverage audit. It could not substitute a
prompt silently (PostgREST errors rather than picking), but it was a one-request denial of service
from the anon key plus a sign-up. `docs/FINDINGS-roles.md` §6.

**Still open here**: `prompts_sel` is `USING (true)` TO `public`, and `anon` holds SELECT — so the
whole prompt library, every `system_message`, is readable with the anon key. 125 deliberately did not
touch it; that is a separate decision. Likewise `GET /tones` still lists segment rows with no
`is_active` filter (`src/routes/tones.ts:64-67`).

## Moosies ledger — read own, write none (migration 111, both projects)

| Table | Posture | Note |
|---|---|---|
| `moosie_awards` | RLS on; `moosie_awards_sel`: own `user_id` or `is_admin()` (authenticated); **no write policy, no write grant** to anon / authenticated; anon nothing | written only by `trigger_add_moosies()` (SECURITY DEFINER, EXECUTE revoked from PUBLIC / anon / authenticated) and the service role |

## Activity follow-ups + no client deletes of completions (migration 113, both projects)

| Object | Posture | Note |
|---|---|---|
| `completed_items` | no DELETE / TRUNCATE for anon or authenticated; policies `completed_items_del` and the catch-all `user_or_super_admin_access` dropped | `_sel` / `_ins` / `_upd` unchanged; deletes are service role + FK cascades |
| `user_activity_followups` | RLS on; `uaf_sel`: own `user_id` or `is_admin()` (authenticated); no client INSERT / UPDATE / DELETE; anon nothing | written only by the backend's SQL functions |
| `user_activity_followups_due` (view) | `security_invoker`; authenticated + service_role SELECT; anon nothing | reads `activity_followup_limits()` (SECURITY DEFINER, returns only max asks + grace days, because `app_settings` has RLS and no policy) |

## Demographic config + responses — the onboarding questions (audited 2026-12-12, measured on financial)

**These four tables had NO entry in this document until 2026-12-12**, which is how the gap was found:
the CMS writes the three config tables DIRECTLY under `is_admin()`, so they belong in the sanctioned
CMS-direct list. Policies below are as measured; identical shape on all three projects.

| Table | Posture | Note |
|---|---|---|
| `demographic_questions` | RLS on; `demographic_questions_select_authenticated` SELECT `USING (true)` TO authenticated; `demographic_questions_write_admin` ALL `is_admin()` both ways. Anon nothing | **sanctioned CMS-direct write path.** The app reads it to render onboarding. Read by four objects, all joining `dq.id` with `dq.is_active = true` and selecting named columns only (never `SELECT *`): the views `user_active_tracks` / `user_active_tracks_with_reason` and the functions `user_active_tracks_for_user` (037/074) / `user_track_reasons_for_user` (119). **Deactivating a question silently withdraws the tracks its answers granted**, because the grant is a read-time join on `is_active` — not audited (see `docs/FINDINGS-activity-log.md`) |
| `demographic_answers` | RLS on; `..._select_authenticated` SELECT `USING (true)`; `..._write_admin` ALL `is_admin()`. Anon nothing | **sanctioned CMS-direct write path.** `due_onboarding_questions()` (147) requires at least one ACTIVE answer before a question can be shown |
| `demographic_track_rules` | RLS on; `..._select_authenticated` SELECT `USING (true)`; `..._write_admin` ALL `is_admin()`. Anon nothing | **sanctioned CMS-direct write path.** The bare `answer_id` → `track_id` map; `track_id` is `ON DELETE RESTRICT` (038/040) |
| `user_demographic_responses` | RLS on; SELECT own or `is_admin()`; **INSERT own** (`WITH CHECK (user_id = auth.uid())`); UPDATE own; `..._write_admin` ALL `is_super_admin()` | **sanctioned APP-direct write path** — this is how an answer is recorded, at signup and for a delayed ask alike (147 adds no new write path for answers). Note the own-row INSERT and UPDATE policies sit alongside the `is_super_admin()` ALL policy; policies OR together, so the narrow ones are what a parent actually uses |

## Delayed onboarding ask counter (migration 147 — APPLIED ON ALL THREE, 2026-12-13)

| Object | Posture | Note |
|---|---|---|
| `user_onboarding_asks` (7 cols) | RLS on, **NO policy**; `REVOKE ALL` from PUBLIC / anon / authenticated; `service_role` only | written ONLY by `mark_onboarding_questions_shown()` (SECURITY DEFINER, EXECUTE authenticated). The same function-only posture as `user_activity_events` (146) and the classify audit tables. The app never reads it — it reads `due_onboarding_questions()`, which has already applied the limit |
| `due_onboarding_questions()` / `mark_onboarding_questions_shown(uuid[])` | SECURITY DEFINER, `search_path` pinned; EXECUTE granted to **authenticated**, revoked from **PUBLIC and anon**. `service_role` also holds it from Supabase's default privileges on new functions (not from a grant in 147, and the same is true of 146's `log_activity_event`) — harmless, since that credential bypasses RLS anyway | app-facing, called directly on Supabase — the 146 precedent, not 094's service-role default |
| `onboarding_ask_limits()` | SECURITY DEFINER, `search_path` pinned; EXECUTE **service_role only** | reads `onboarding_max_asks` AND `onboarding_reask_min_hours` in one call (`app_settings` is RLS-on with no policy) — `activity_followup_limits()`'s exact shape, NARROWER on purpose: no client needs the numbers, so `authenticated` is not granted as it is on 113's |

## Track intros (migrations 148 + 149 — APPLIED ON ALL THREE, 2026-12-13)

| Object | Posture | Note |
|---|---|---|
| `questionnaire_risk_bands`, `questionnaire_answer_risk_floors` (151, applied on all three 2026-12-14) | RLS on, **no policy**, client grants revoked — backend-only; anon, parents and CMS admins are refused | written by `create_questionnaire_atom()` as service_role. Separate tables because every signed-in user can read `questionnaire_answers` |
| `track_intros` | RLS on; one policy, SELECT `is_admin()` TO authenticated. Anon nothing; `authenticated` holds SELECT only | written ONLY by `save_track_intro()` / `approve_track_intro()` through the backend. A separate table because every signed-in user can read every column of `tracks`, so a draft there would be public |
| `user_track_intro_seen` | RLS on, **NO policy**; no client privilege | written ONLY by `mark_track_intro_seen()` |
| `my_active_track_ids()` / `my_track_intros(uuid[])` / `mark_track_intro_seen(uuid)` | SECURITY DEFINER, `search_path` pinned; EXECUTE **authenticated**, revoked from PUBLIC and anon | caller is `auth.uid()`, never a parameter |
| `save_track_intro(…)` / `approve_track_intro(…)` | SECURITY DEFINER, `search_path` pinned; EXECUTE **service_role only** | the actor is a parameter, so no client may call them |

## `"user"` — column-level write grants (migration 112, both projects)

RLS (`user_self_update` / `user_self_insert`, own row) was the only limit on what a signed-in user could write to their
own row — every column, `role` and `can_approve_clinical` included. 112 adds the column layer: `authenticated` lost
table-level INSERT/UPDATE and holds UPDATE on exactly the 10 columns the clients write and INSERT on the 4 onboarding
columns (list: `docs/api-contract.md` §5); anon lost INSERT/UPDATE. `user.moosies` is server-written only. The INSERT
policy `"Enable insert for authenticated users only"` had `WITH CHECK (true)` — any signed-in user could create the
`"user"` row of ANOTHER auth id that had none; 112 changed its check to `id = auth.uid()`.

## Per-user rows — own + admin read, anon none (migration 078, 2026-09-14)

The active-tracks views (`user_active_tracks`, `user_active_tracks_with_reason`, `user_mlp_data`,
`questionnaire_responses_tracks`, `user_facts_latest`) are `security_invoker`, so these tables' RLS
now actually binds every client read of them. `is_admin()` / `is_super_admin()` are SECURITY DEFINER
(required: dropping `user`'s blanket read would otherwise make every policy calling them recurse).

| Table | SELECT policy | Note |
|---|---|---|
| `user` | `user_self_select`: own `id`, or `is_admin()`, or service | blanket `USING (true)` read dropped |
| `children` | `children_sel`: own `parent_id`, or admin, or service | blanket read dropped |
| `completed_items` | `completed_items_sel`: own, or admin, or service | blanket read dropped |
| `user_demographic_responses` | own or admin | was super_admin |
| `user_mlp_mods` | own, or admin, or service | was super_admin |
| `questionnaire_user_answers` | own or admin | was own only |
| `user_facts` | `user_facts_select_own_or_admin` (authenticated) | decision R1 |
| `new_user_tracks` | + any authenticated (config) | was admin/service only |
| `fact_track_rules` | + any authenticated (config) | was no policy |

Admin widening (a plain `admin`, not only `super_admin`, reads all of the above) accepted 2026-09-14.
Write policies are unchanged — which means, spelled out (audited 2026-11-13, identical on both
projects, `docs/FINDINGS-roles.md` §2): **admins READ, super_admins WRITE.** INSERT/UPDATE/DELETE on
`user`, `children`, `completed_items`, `user_mlp` and `user_mlp_mods` are `is_super_admin()`, and
`user_lesson_progress` + `user_tracks` are `is_super_admin()` even for SELECT. Totals: 136 `is_admin`
policies over 55 tables, 88 `is_super_admin` over 23. The catch-all `user_or_super_admin_access`
(cmd `ALL`, `is_super_admin`) still exists on `user_mlp`, `user_mlp_mods`, `user_lesson_progress`,
`user_questionnaire_progress` and `notifications` — 113 dropped it on `completed_items` only. Known app gap: moosii-rn `app/(onboarding)/verify.tsx:78-82` looks up
another user's row by email; after 078 that lookup returns nothing (see migration 079).

## Child health (migrations 080–081, 2026-09-15)

| Table | Posture | Note |
|---|---|---|
| `health_red_flags` | RLS on; signed-in SELECT; `is_admin()` write | reference content rendered into the classify prompt; provisional |
| `health_urgency_rules` | RLS on; signed-in SELECT; `is_admin()` write | clinical thresholds; provisional |
| `health_responses` | RLS on; signed-in SELECT; `is_admin()` write | fixed copy per band; provisional |
| `health_detections` | RLS on, **no policy** — backend-only | sensitive audit, like `distress_detections` |

`distress_detections` (backend-only) gained `downgraded_from`; `user_update_events` gained `health_band`.
