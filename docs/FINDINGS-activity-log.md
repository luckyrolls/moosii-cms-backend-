# FINDINGS — what exists today for an app-activity log and later-asked questions

**Brief:** INVESTIGATE ONLY (Mark, 2026-12-11). Groundwork for designing (a) a log of app-user
activity and (b) onboarding-style questions asked later, triggered by activity. **No code,
migration or write of any kind.** Every DB read ran inside `BEGIN TRANSACTION READ ONLY; … ROLLBACK;`
on all three projects. Row counts are a snapshot of **2026-12-11**.

Identities confirmed before each run:

| project | user | system_identifier | PG | `app_settings.domain` |
|---|---|---|---|---|
| financial | `postgres` | `7678069749886157684` | 17.6 | `financial` |
| onward | `postgres` | `7709921036448056681` | 17.12 | `onward` |
| Moosii | `postgres` | `7481590244898220655` | 15.8 | `moosii` |

---

## 1. Is app opening / sessions / last-active / per-screen events recorded anywhere?

### No. Nothing records an app open, a session, a screen view, or a last-active time.

Searched every column in `public` on Moosii (the superset schema) for the whole family of names:

```sql
SELECT table_name, column_name, data_type FROM information_schema.columns
 WHERE table_schema='public'
   AND (column_name ~* 'last_|_seen|login|session|opened|open_|active_at|visit|device|platform|heartbeat|streak')
 ORDER BY 1,2;
```

The only hits are unrelated: chat read-markers (`chat.a_last_seen_message_id`,
`group_chat_user_last_seen.last_seen_message_id`), `jobs.heartbeat_at` (the job reaper),
`recurring_invoices.last_executed_at`, assorted `last_updated` content columns, and the three
`user.has_seen_*_intro` booleans — which are one-way "has this ever been shown" flags, not events.
**There is no `device`, `platform`, `session` or `app_open` column anywhere in `public`.**

The only last-active signal that exists at all is **`auth.users.last_sign_in_at`**, which Supabase
maintains — not a table we own, and it moves on token/session refresh rather than on an app open,
so it cannot distinguish "opened the app" from "a background refresh renewed the JWT".

### Every table that holds per-user behaviour

Enumerated structurally (`pg_attribute` for `user_id` / `child_id` / `owner_id` / `auth_user_id`),
then counted on each project with `query_to_xml` inside the read-only transaction. Row counts:

| table | one row means | fin | onw | moo |
|---|---|---|---|---|
| `completed_items` | the parent completed one lesson/questionnaire item. Award trigger fires on INSERT; client DELETE revoked by 113 (F37) | 1 | 1 | 8 |
| `user_lesson_progress` | per-lesson progress for a user (position/state within a lesson) | 1 | 2 | 14 |
| `user_segement_track` | legacy per-user segment/track pairing; `Enable read access for all users` still on it | 0 | 0 | **1878** |
| `user_mlp` | ONE ROW PER PLAN ITEM — the user's current ordered plan. Fully rewritten on every recompute | 29 | 3 | 41 |
| `user_mlp_mods` | a manual admin modification to a user's plan | 0 | 0 | 2 |
| `user_mlp_v2` | **vestigial** since the 017 cutover (`006`: "admin/service-role-only comparison table") | 0 | 0 | 36 |
| `user_mlp_bs_backup` | frozen BuildShip-era plan snapshot | 0 | 0 | 46 |
| `user_track_activations` | a track was activated for this user, with `source`, `source_ref`, `confidence` — the closest thing to a provenance log | 0 | 0 | 2 |
| `user_activity_followups` | **one row per (user, activity) for every end-card choice** — `committed`/`done`/`skipped`, with `due_at`, `asks`, `committed_at`, `resolved_at`, `verified_at`, `verified_fact_id`, `verify_mode` | 0 | 2 | 4 |
| `moosie_awards` | one ledger row per award (`reason`, `source_id`, `amount`); `UNIQUE (reason, source_id)` so each pays once | 0 | 3 | 12 |
| `questionnaire_user_answers` | one answer a user gave to a questionnaire question | 0 | 0 | 1 |
| `user_questionnaire_progress` | a user's position/state in a questionnaire | 0 | 0 | 1 |
| `user_demographic_responses` | **one answer per (user, question)** — UNIQUE, so re-answering is an UPDATE, not a second row. `answered_at` only | 0 | 0 | 14 |
| `user_facts` | append-only banded fact token, latest-wins (invariant 12), six provenances | 7 | 0 | 0 |
| `user_update_events` | one free-text update the user submitted to `/classify-update`. `user_id` NULLABLE and NO FK | 0 | 3 | 7 |
| `user_update_signals` | the signals extracted from one update (keyed only by `event_id`, no user key) | 0 | 3 | 6 |
| `distress_detections` | one distress assessment for an update (+ `downgraded_from`) | 0 | 2 | 1 |
| `health_detections` | one child-health assessment for an update | 0 | 0 | 0 |
| `symptom_detections` | one self-reported-symptom assessment (+ `suppressed_reason`, `suppressed_track_ids`), migration 144 | 0 | **2** | 0 |
| `child_milestones` | a milestone observed for a child (child-keyed, no FK to `children`) | 0 | 0 | 4 |
| `children` | a child profile (age drives the MLP age gate) | 0 | 0 | 358 |
| `user_configurations` / `user_settings` | onboarding configuration / settings for a user | 3 / 0 | 1 / 0 | 11 / 0 |
| `user_tracks` / `user_track_weights` | explicit per-user track assignment / weighting | 0 / 0 | 0 / 0 | 0 / 0 |
| `user_template_history` | which message template variant a user last got (`last_variant_id`) — rotation state | 0 | 0 | 5 |
| `user_tag` | a tag applied to a user | 0 | 0 | 0 |
| `notifications` / `notification_log` | a notification for a user / a send record | 0 / 0 | 0 / 0 | 0 / 0 |
| `starred_items` | a user starred a lesson/questionnaire | 0 | 0 | 0 |
| `group_chat_user_last_seen` | social chat read-marker (`last_seen_message_id`) — NOT app activity | 0 | 0 | 103 |
| `test_account_events` | an admin flagged/unflagged/reset a test account (`action`, `actor_id`, `actor_role`, `detail`) — **the only audit of this family** | 1 | 2 | 3 |

Also per-user but NOT behaviour, listed for completeness: `accounts`, `account_types`,
`transactions`, `payment_history`, `recurring_invoices` (billing); `group_member`,
`questionnaire_response`, `quiz_response` (social/legacy).

One derived view exists: **`completed_items_streak`** (`max_unique_weekday_streak`, `streak_dates`)
— a streak computed from `completed_items` on read. Nothing stores a streak.

**Where the projects differ.** Only Moosii has real history (358 children, 1878
`user_segement_track`, 14 demographic answers). onward has a small live footprint that is growing —
3 update events, 2 distress and **2 symptom detections**, so the free-text classifier has fired
there since onward/010 went in on 2026-12-06. financial has 7 `user_facts` and almost nothing else,
because its only user-side input is the partner intake.

---

## 2. What does `POST /mlp/recompute` persist?

**It writes the plan and nothing else. No `jobs` row, no `ai_generation_log` line, no audit row.**

The route ([src/routes/mlp.ts:82](../src/routes/mlp.ts#L82)) verifies the end-user's JWT, takes
`user_id` **from the token**, then calls `recordCheckinMilestones(userId)` and
`rebuildOneUser(userId)` **synchronously, in-process**. It deliberately does not go through `/jobs`:
the comment says the app "doesn't need to poll the jobs table (which it can't read under its RLS
context anyway)". `rebuildOneUser` ([rebuildMlp.ts:673](../src/jobs/handlers/rebuildMlp.ts#L673))
computes, then calls one RPC:

```sql
-- prosrc of rebuild_user_mlp, read live
DELETE FROM user_mlp WHERE user_id = p_user_id;
INSERT INTO user_mlp (..., created_at) SELECT ..., now() FROM jsonb_array_elements(p_items) e;
```

So one call = delete-all-then-insert-all of that user's `user_mlp` rows, each stamped `now()`.
`recordCheckinMilestones` may additionally write a `user_facts` row, but only for a completed
check-in on a single-child user, and it is failure-isolated.

### Could it serve as a record of "this user opened the app"?

**Partly, and only by accident — it would be a bad primary signal.** Two reasons it half-works:
`max(created_at)` per `user_id` in `user_mlp` is effectively "when this user last recomputed",
because every row is re-stamped `now()`; and the app does call it after onboarding and after a
completed questionnaire.

But as an app-open log it fails on every count that matters:

- **No row survives per call.** The previous recompute's rows are deleted, so you get the LAST
  recompute only — never a history, and never a count of opens.
- **It is not called on open.** It is called after onboarding and after a questionnaire, so it
  measures those events, not app opens.
- **It writes nothing when the user has no plan.** A user with no `user_mlp_data` row (no child with
  valid birth data) computes zero items, so `created_at` never appears — the quietest users are the
  invisible ones.
- **It cannot distinguish caller from subject.** An admin `rebuild_mlp scope:all` job re-stamps
  **every** user's rows, so a batch rebuild looks exactly like every user opening the app at once.
  That last point alone disqualifies it: `scope:all` runs on every publish.

A side note for the design: a recompute currently leaves **no trace of why it ran**. The async
`rebuild_mlp` job accepts `{ reason, correlation_id }` for provenance, but the app-facing
`/mlp/recompute` path takes neither.

---

## 3. Demographic questions: serving, track grants, recompute, asking later, approval

**Tables (migration 008):** `demographic_questions` (`question_key`, `prompt_text`, `help_text`,
`sort_order`, `is_active`) → `demographic_answers` (`answer_key`, `display_text`, `sort_order`,
`is_active`) → `demographic_track_rules` (`answer_id`, `track_id`, UNIQUE on the pair) and
`user_demographic_responses` (`user_id`, `question_id`, `answer_id`, `answered_at`, UNIQUE on
`(user_id, question_id)`).

**How they are served: not by this backend at all.** There is no `/demographics` mount in
[src/index.ts](../src/index.ts), and no `src/` file reads `user_demographic_responses` except a test.
The app reads and writes these tables **directly through Supabase under RLS**, which the policies
are built for:

```
demographic_questions   SELECT demographic_questions_select_authenticated   true
                        ALL    demographic_questions_write_admin            is_admin()
demographic_answers     SELECT demographic_answers_select_authenticated     true
demographic_track_rules SELECT demographic_track_rules_select_authenticated true
user_demographic_responses INSERT user_demographic_responses_insert_own     (user_id = auth.uid())
                           UPDATE user_demographic_responses_update_own     (user_id = auth.uid())
                           SELECT ..._select_own_or_admin                   own row OR is_admin()
                           ALL    ..._write_admin                           is_super_admin()
```

Note the config tables are **signed-in readable with `USING (true)`** — the question catalogue, the
answer catalogue *and the answer→track mapping* are all readable by any signed-in client.

**How answers grant tracks:** through `user_active_tracks_for_user`, one of the two objects
invariant 8 names. [migrations/037_user_active_tracks_fn.sql:51-54](../migrations/037_user_active_tracks_fn.sql#L51)
joins `user_demographic_responses` → `demographic_questions` (`is_active`) → `demographic_answers`
(`is_active`) → `demographic_track_rules` to produce the demographic base set; questionnaire
add/remove actions are layered on top as a latest-wins decision (`:65-96`), and manual
`user_mlp_mods` last. **Deactivating a question or an answer silently withdraws the tracks it
granted**, because the joins filter on `is_active` at read time rather than at answer time.

**What triggers a recompute after an answer: nothing in the database.** There is no trigger on
`user_demographic_responses` (checked `pg_trigger`, non-internal, for that table and for
`questionnaire_user_answers` and `user_questionnaire_progress` — only `set_updated_at_trigger` on the
progress table, and `completed_items_insert_trigger` on completions). The app must call
`POST /mlp/recompute` itself; if it doesn't, the answer sits there with no effect on the plan.

**Is there an existing notion of asking one after onboarding? Yes — twice, but never for a
demographic question.**

1. **`user_activity_followups` (113, extended by 115/118/119/120)** is exactly an activity-triggered
   later ask. An activity's end card offers *Did it / I'll do it / Not for me*; "I'll do it" sets
   `due_at = now() + lessons.followup_after_days`, the ask repeats at most
   `app_settings.followup_max_asks` times, and it lapses after `followup_grace_days`. The due set is
   a view, `user_activity_followups_due`, and **lapsed is derived, never stored — nothing runs on a
   schedule.** Some follow-ups are *verified by data* instead of answered: `verify_fact_key` /
   `verify_fact_value` on the lesson, resolved by `resolve_activity_followups` after a facts write,
   recording `verified_fact_id`. This is the closest existing precedent to what you're designing.
2. **Questionnaire recurrence and deferral.** `questionnaire` carries `defer_topic`, `defer_days`,
   `age`, `age_max`, `kind`, and the recurrence bands drive `matchRecurringBand` / `isQuestionnaireDue`
   / `decideQuestionnaire` / `loadDeferConfig` ([src/mlp/questionnaireStatus.ts](../src/mlp/questionnaireStatus.ts)),
   with statuses `never_answered | answered_one_shot | answered_awaiting | due_now | suppressed`.

**Approval or publish step?** **Demographic questions have NONE** — `is_active` is the only gate;
no review state, no `is_published`, no `content_approvals` row, and `is_admin()` (not
`is_super_admin()`, not a capability) can write all three config tables. **Questionnaires DO** have
`is_published`. So the two surfaces are governed differently, and the demographic surface is the
looser of the two.

---

## 4. Test-account reset: exactly what each depth clears

`reset_test_account(p_user, p_depth, p_actor)`, migration 127 §(e), amended by **145** (applied on
all three 2026-12-06). It refuses unless the account is deliberately flagged `is_test_account`, and
deletes **by name, leaf-first**, so every count is reported and nothing depends on a cascade
(invariant 5's lesson).

**`activity` depth — "what the parent DID".** Step 1, the classify subtree explicitly:
`user_update_signals` (by `event_id`), then `distress_detections` and `health_detections` (a literal
`ARRAY`, `WHERE user_id = $1 OR child_id = ANY($2)`), then **`symptom_detections`** (its own block
added by 145 — user-keyed only, because it has no `child_id` and would raise 42703 inside that
loop), then `user_update_events`, then `child_milestones` (child-keyed).
Step 2, the user-keyed tables ([127:248-266](../migrations/127_test_accounts.sql#L248)):

`moosie_awards`, `completed_items`, `user_lesson_progress`, `user_segement_track`, `starred_items`,
`user_activity_followups`, `user_questionnaire_progress`, `questionnaire_user_answers`, `user_mlp`,
`user_mlp_v2`, `user_mlp_bs_backup`, `user_mlp_mods`, `user_track_activations`,
`user_template_history`, `notifications`, `notification_log`, `user_tag` — and
`quiz_user_progress`, which is listed with a NULL column and **skipped, reported as
`skipped_no_user_column`**, because it genuinely has no user key.

Step 3: `user_facts` where `source IN ('derived','manual')` only. Step 4: `"user".moosies` set to 0
(the award trigger fires on INSERT only and nothing reverses it on DELETE).

**`full` depth — everything above, plus onboarding** ([127:269-275](../migrations/127_test_accounts.sql#L269)):
`user_demographic_responses`, `user_configurations`, `user_settings`, `user_tracks`,
`user_track_weights`; then `user_facts` where `source IN ('platform_api','estimated')`; then
`children` (last of the deletes, so its child-keyed rows are already gone); then the `"user"` row's
onboarding columns only — `onboarding_complete = false` and the three `has_seen_*` flags false.

**Never touched at either depth:** `user_facts` where `source = 'seed'` (the demo outcome story),
and the denylist `id, email, role, can_review_editorial, can_approve_clinical, can_publish,
is_verified, auth_provider, is_test_account` — which is what keeps the CMS logins intact.
Every reset writes a `test_account_events` row with the full `deleted` map.

---

## 5. Is there an RLS pattern for "a signed-in user may INSERT their own rows but not read them"?

### No. That pattern does not exist anywhere in this schema.

```sql
SELECT p.tablename, p.policyname, p.cmd FROM pg_policies p
 WHERE p.schemaname='public' AND p.cmd='INSERT'
   AND NOT EXISTS (SELECT 1 FROM pg_policies s
                    WHERE s.schemaname='public' AND s.tablename=p.tablename AND s.cmd IN ('SELECT','ALL'));
-- 0 rows
```

Widened to every table with an own-row INSERT check (`with_check ~ 'uid\(\)'`) and its sibling
policies: **every one of them also has an own-row SELECT.** The pattern is uniformly
*"own row for everything"*, e.g. `completed_items`:

```
INSERT completed_items_ins  ((user_id = auth.uid()) OR is_super_admin() OR (auth.role() = 'service_role'))
SELECT completed_items_sel  ((user_id = (SELECT auth.uid())) OR (SELECT is_admin()) OR ...)
UPDATE completed_items_upd  ((user_id = auth.uid()) OR is_super_admin() OR (auth.role() = 'service_role'))
```

The two shapes that DO exist, and the nearest precedents for a write-only audit trail:

- **Backend-only: RLS on, NO policy at all** — verified for `distress_detections`,
  `health_detections`, `symptom_detections`, `prompt_blocks`, `content_size_profiles` and
  `voice_lint_rules`. The client can neither read nor write; the backend reaches them with the
  service role. **This is the house pattern for an audit table.** (`catalog_mode_switches` is a
  variant: one `SELECT … USING (true)` policy for `authenticated` and no write policy, because the
  CMS displays the current mode.)
- **The exact INVERSE of what you asked** — `user_activity_followups` (113): own-row **SELECT**,
  and **no client INSERT/UPDATE/DELETE at all** (table privileges revoked), written only by
  `activity_finish` / `activity_followup_answer` / `resolve_activity_followups`, which are
  `EXECUTE service_role` only. The user sees their follow-ups; only the backend creates them:

```
SELECT uaf_sel  ((user_id = (SELECT auth.uid())) OR (SELECT is_admin()))
-- and no INSERT, UPDATE or DELETE policy
```

So if an activity log is to be written by the client, it would be the first table of its kind here,
and nothing in the schema shows that shape working under these policies. The established route is a
`SECURITY DEFINER` function the client may EXECUTE, which is how every other user-generated audit
row is written today.

---

## Surprising things found along the way

1. **There is no activity log of any kind, and no clock on the user.** Not an app open, not a
   session, not a last-active timestamp. The only per-user timestamps are consequences
   (`completed_items.created_at`, `answered_at`, `user_mlp.created_at`), so today the product cannot
   answer "when was this parent last here" or "did they open the app and do nothing".
2. **`user_mlp.created_at` is re-stamped for every user by any `scope:all` rebuild**, which runs on
   every publish. Anything that treats it as per-user activity will read a publish as activity by every user at once.
3. **A demographic question can be retired out from under a user.** The track grant is a read-time
   join on `is_active`, so flipping a question or answer inactive silently removes tracks from
   existing plans at the next recompute — with no audit anywhere, since resets and grants are not
   audited (`user_track_activations` is only written by the classify-apply path).
4. **Demographic config has no approval or publish step** while questionnaires have `is_published` —
   and `is_admin()`, not a capability or `is_super_admin()`, can rewrite the questions, the answers
   AND the answer→track rules. The answer→track mapping is also **readable by any signed-in client**.
5. **`user_mlp_v2` is vestigial** (017 cutover) yet `src/jobs/handlers/rebuildMlp.ts` still describes
   its own writes as going "into `user_mlp_v2`" at lines 529, 671 and 676 — the RPC it calls writes
   `user_mlp`. Stale comments on the plan-writing path; Moosii still carries 36 rows in `v2` and 46
   in `user_mlp_bs_backup`.
6. **`starred_items` has a column literally named `"user id"`, with a space** — 127 handles it
   correctly, and any new code touching that table must quote it.
7. **`user_update_events.user_id` is NULLABLE and has no FK**, so the free-text subtree already
   admits a user id `auth.users` does not know. (`symptom_detections.user_id` got the FK in 144;
   its two older siblings still have none — backlog P3.)
8. **`quiz_user_progress` cannot be reset per user** — it has no user column at all, so a test
   account's quiz progress survives even a `full` reset. The reset reports this rather than hiding it.
9. **The facts layer is live only on financial** (6 keys / 13 values / 7 track rules); Moosii and
   onward have an empty fact vocabulary, so `fact_track_rules` grants nothing there today.
10. **onward is already generating real classify data** — 3 update events, 2 distress and 2 symptom
    detections since 2026-12-06 — so it is the only project where a new activity log would see
    traffic immediately.
11. **`user_segement_track` has 1878 rows on Moosii** (misspelling original) and still carries a
    blanket `Enable read access for all users` SELECT policy, per `docs/rls-sweep.md`.
