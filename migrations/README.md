# Migrations & the "reconciliation list"

## TL;DR
These SQL files are the repo record of schema changes, but **not all of them are
tracked by a migration runner**. Some were applied by hand through the Supabase SQL
editor and are therefore **absent from Postgres's `supabase_migrations.schema_migrations`
table**. So neither `ls migrations/` nor `schema_migrations` alone tells you what is
actually live — you have to *reconcile* the files against the real schema. The
"reconciliation list" is the set of hand-applied migrations you'd have to walk to do
that.

## The two tracks
- **001–005** — applied through the normal runner; **present** in
  `schema_migrations`. Trustworthy high-water mark for this range.
- **006–047 + the `0001`–`0008` prompt track** — applied **by hand via the Supabase
  SQL editor**; **NOT** in `schema_migrations`. This is the reconciliation list.
  (Note: `032` is reserved for the `user_track_matches`/column-drop migration, tracked
  separately — the list may temporarily have that hole. `008` is a BACKFILLED RECORD of
  the pre-existing demographic config tables — reconstructed from live DDL, a no-op on
  the live DB; `009` remains an open gap.)

Each hand-applied file's header carries a line like
`APPLY VIA THE SUPABASE SQL EDITOR — on the 008..0NN reconciliation list`, and the
high-water number is bumped as migrations are added.
**148 and 149 are APPLIED ON ALL THREE** (2026-12-13, track intros; financial on its own go, then onward →
Moosii together on Mark's second go), so the three projects are level again at **149**.
**150 is a DRAFT (pending apply) on all three**, and **onward/012** (which requires it) on onward.
**151 and 152 are APPLIED ON ALL THREE** (2026-12-14, screening questionnaires; financial on Mark's go, then
onward and Moosii on his second). 152 wrote the 20 drafts on Moosii only, and nothing on financial or onward.
150 is still a draft, so the high-water skips it: 151 and 152 do not depend on it.
(Current APPLIED high-water, per project from 069: **financial 153 · onward 153 · Moosii 153** (main), **150
not applied** on any, the only gap below the high-water;
otherwise no gaps — Moosii has 138, 139 and 140 applied, though out of order (139, 140, then
138). All three are independent one-off data fixes on different tracks — 138 deleted the legacy
Speech track, 139 unarchived the legacy Sleep track, 140 de-duplicated Fine Motor — so the order
did not matter. **138, 139 and 140 are all Moosii-only** and never run on financial or onward,
which is why financial goes 137 → 141 with nothing missing. **141 is SHARED and is now APPLIED on
BOTH** (financial 2026-12-02, Moosii 2026-12-03), so the two projects are level again.
**142 is APPLIED ON ALL THREE** (2026-12-04, one go for all three: financial → onward →
Moosii), so financial, onward and Moosii are level at 142.
**143 is APPLIED ON ALL THREE** (2026-12-06, three separate goes in the order financial → onward →
Moosii), so the three projects are level again at **143**.
**144 and 145 are APPLIED ON ALL THREE** (2026-12-06 — Go A financial, Go B onward, Go D Moosii;
144 first, then 145, in each go), so the three projects are level again at **145**.
**145 was REVIEWED AND APPROVED by the planning chat (2026-12-06)** and travelled WITH 144 — it
replaces `reset_test_account`, so it is still a function replacement and its md5 guard (one known
prior body, identical on all three) is what made that safe.
**146 is APPLIED ON ALL THREE** (2026-12-11, three separate goes in the order financial → onward →
Moosii), so the three projects are level again at **146**. It was REVIEWED AND APPROVED (design
partner, 2026-12-11, with three changes) before the first apply — it grants `EXECUTE` to
`authenticated` on a new SECURITY DEFINER function AND replaces `reset_test_account` again, so it
is still a function replacement and its md5 guard (one known prior body, identical on all three)
is what made that safe. Types were regenerated after the Moosii apply (`gen:types` reads Moosii).
**147 was REVIEWED AND APPROVED (design partner, 2026-12-13) WITH FOUR CHANGES** — a minimum
re-ask gap in HOURS, which the draft report had flagged as the one thing worth changing. It is
REVIEW REQUIRED (two `EXECUTE authenticated` grants on new SECURITY DEFINER functions, and it
replaces `reset_test_account` for the third time). Re-dry-run clean on financial with 31 behaviour
probes before the first apply. **147 is APPLIED ON ALL THREE** (2026-12-13, in the order financial →
onward → Moosii; financial on its own go, then onward and Moosii together on Mark's second go), so
the three projects are level again at **147**. Types were regenerated after the Moosii apply
(`gen:types` reads Moosii).
Prompt track: **financial 0010 · Moosii 0012** — ⚠ the prompt track DIVERGES: **0009, 0011 and
0012 are Moosii-only** and **0010 is financial-only** (two check-in prompts, one per project; plus
the Moosii-only lesson-titles prompt and its re-keying — see their entries). Both projects are
APPLIED to their own prompt-track high-water. Both projects share 008..074, 076..081, 086, 092..095, 098..099, 101..105, 107..113, 115, 117, 118, 119, 120, 125, 126, 127 and 128; **075 is financial-only** (decision D6);
**082–083 are Moosii-only** (child-health seeds + classify prompt); **084–085, 087–091, 096–097, 100, 106, 114 and 116 are financial-only**
(all APPLIED).
Every migration 008..068 is applied and verified on MOOSII, with one caveat: 059 is applied
but has no file in the repo (see its entry). The **financial** project was built from a schema
dump of Moosii (confirmed 2026-09-12), so it carries the same schema through 068, and its
`app_settings.domain` is set to `'financial'`. ⚠ **From 069 the high-water is tracked PER PROJECT**
— financial and Moosii — per the apply-order rule under "Applying a new migration".
**THIRD PROJECT — onward (life after cancer), from 2026-12-02:** CREATED. Project ref
`kgidcpuvsktqwwrzyvne`, system_identifier **7709921036448056681**, PG 17.12, us-east-1, free org.
Built from a schema-only dump of Moosii taken AFTER **137** was applied there (restore DONE
2026-12-02), then bootstrapped by the ONWARD-ONLY files in `migrations/onward/` (000a, 000, 001,
002, 003 — their own track, see "Onward track" below).
Its high-water starts at Moosii's at the moment of the dump and is tracked per project from then
on: **onward 146** (141 inherited through the post-137 dump — 138/139/140 are Moosii-only — and
142, 143, 144, 145 and 146 applied directly), plus the
onward track: **000a + 000 + 001 + 002 + 003 ALL APPLIED (2026-12-04) + 004 APPLIED
(2026-12-05) + 005 APPLIED (2026-12-06) + 006 APPLIED (2026-12-06) + 007 APPLIED (2026-12-06) + 008 APPLIED (2026-12-06) + 009 APPLIED (2026-12-06, Go B) + 010 APPLIED (2026-12-06, Go C) + 011 APPLIED (2026-12-09)** — 004 is the `activity_set` prompt row, so onward can
generate on an activity track; **005 marks this project as a DEMO database** (Mark, 2026-12-05) and
is the one file that loosens D1, so it is CLASS: REVIEW REQUIRED. ⚠ **This onward project is
demo-only and will be WIPED, never promoted.** The real pilot database is created fresh later in
the PAID org and rebuilt from **000a + 000 + 001 only** — 002–011 are demo artefacts, and 005 in
particular must never run on it (its PRE-CHECK pins `system_identifier = 7709921036448056681` for
exactly that reason). The project is
bootstrapped, Mark has his CMS profile, slice 1 is DONE including the smoke test
(`docs/onward-standup.md` step 17), 002 has seeded the generation catalogue, the Render keys are
set (stand-up step 20 DONE 2026-12-04 — `OPENAI_API_KEY`, `GEMINI_API_KEY`,
`IMAGE_GENERATOR=gemini`, `PROMPT_WRITER=openai`) so generation runs, and 003 has seeded the 29
demo tracks with T01 Getting Started as the default track.

## Reconciliation entries — enumerated (044+ / 0005+)
The 006–043 + 0001–0004 range above predates per-entry logging. From **044** (main) and
**0005** (prompt track) on, each hand-applied migration is listed here (per the standing
doc-maintenance rule in `CLAUDE.md`). Sourced from each file's own header:

Main track:
- **044** — persist `curator_note` in `create_lessons_with_segments` (adds the column to
  the RPC's insert + select list).
- **045** — exclude ARCHIVED tracks from the active-track set: `user_active_tracks_for_user()`
  and its `user_active_tracks` view twin gain `AND t.archived_at IS NULL`.
- **046** — exclude ARCHIVED lessons from the MLP item pool: `mlp_item_pool`'s lesson arm
  gains `WHERE l.archived_at IS NULL`.
- **047** — internal_name: **column + backfill + RPC** (the complete, idempotent record). Adds
  `lessons.internal_name` (`ADD COLUMN IF NOT EXISTS`), backfills from `lesson_name`
  (`WHERE internal_name IS NULL`), and teaches `create_lessons_with_segments` to persist it
  (coalesce absent/empty → `lesson_name`; same `(p_lessons jsonb)` signature, no overload/DROP).
  The DDL is already live ad-hoc on this DB, so the file's only effect here is the RPC.
- **047a** — APPLIED (live; **NOT RUNNABLE** — rebuild record only): `checkins_foundation`
  — wipe questionnaires; drop `is_score_based`; add `questionnaire.kind` (NOT NULL default
  `'diagnostic'`); rebuild `questionnaire_user_answers` against the atom tables; create
  `questionnaire_answer_actions` (+ `qaa_payload_matches_type`); add
  `questionnaire_questions.milestone_id`; recreate `questionnaire_with_track_name` /
  `questionnaire_user_score`. Applied manually via the SQL editor and never filed until
  now. **Logical position: after 047, before 048** (048 reads the tables it creates), hence
  the `047a` sort key. It is a COMPLETE record — the §7 view bodies
  (`questionnaire_with_track_name` / `questionnaire_user_score`) and all three earlier
  FLAG-FOR-MARK items are resolved from live and transcribed; only DDL statement form and a
  couple column defaults remain reconstructed (schema shape fully confirmed). Carries an
  ALREADY-APPLIED/DO-NOT-RUN banner — do not execute it against the live DB.
- **048** — APPLIED: add a CHECK-IN routing arm to the `questionnaire_responses_tracks`
  view (`UNION ALL` a per-answer `questionnaire_user_answers ⨝ questionnaire_answer_actions`
  arm onto the diagnostic arm). 10-col contract preserved byte-for-byte, so the frozen
  `user_active_tracks` + `user_active_tracks_for_user` pair are untouched.
- **049** — APPLIED: scope the check-in routing arm to `kind='checkin'`
  (`CREATE OR REPLACE VIEW questionnaire_responses_tracks`, adds `JOIN questionnaire q` +
  `AND q.kind='checkin'`). Closes the Claim-1 hazard; 10-col contract unchanged so the
  frozen `user_active_tracks` pair needs no change.
- **050** — APPLIED: `completed_items.score DROP NOT NULL` — a check-in has
  no score; permits the app to write NULL instead of a matchable 0 sentinel (app change is
  a separate app-repo slice).
- **051** — APPLIED: partial unique index `qaa_one_milestone_per_answer` on
  `questionnaire_answer_actions (answer_id) WHERE action_type='record_milestone'` — ≤1
  milestone assertion per answer, without capping add_track/add_tag fan-out.
- **Apply order for 049–051:** all three are mutually INDEPENDENT and were applied in any
  order; each was trivial at zero rows. (They post-date 048 and its `checkins_foundation`
  predecessor — now filed as 047a.)
- **052** — APPLIED: questionnaire age CEILING — `questionnaire.age_max` column + CHECK
  `questionnaire_age_max_valid (age_max IS NULL OR age IS NULL OR age_max > age)`. NULL =
  no ceiling (byte-identical to today). Column + CHECK only; wiring `q.age_max` into the
  mlp_item_pool view's `max_child_age` is a separate slice. Filed idempotent
  (already live).
- **054** — APPLIED (Mark-authored; **rebuild record — DO NOT RUN**): drop the P0001 storage
  trigger, keep the permissive twin. `storage.objects` carried two AFTER-DELETE triggers that
  were NOT duplicates — `delete_image_asset_when_storage_deleted` (illustrations/% only,
  RAISED P0001 on a missing `image_assets` row) ran first and won, aborting any such delete;
  `delete_image_assets_on_storage_delete` (whole `lessons` bucket, deletes quietly) is kept.
  DROPs the strict trigger + its function. Resolves the flagged duplicate-trigger finding.
- **055** — APPLIED: card edit attribution + edit log + dead-column drops (corrected).
  Adds `sub_segments.updated_at/updated_by/created_by` (actor cols NO FK; `created_by` NULL =
  AI-generated); creates append-only `content_edits` (`entity_type` CHECK `('sub_segment')`,
  no FKs, `fields text[]`, no before/after values); DROPs three dead columns
  (`segments.edited`, `lessons.status`, `lessons.segment_status`) — but FIRST DROP+CREATEs the
  three views that referenced them (`lessons_with_track_name`, `v_lesson_details`,
  `lesson_segment_counts_with_track`) without those columns, since a bare DROP COLUMN would
  fail on the view dependency (the original draft missed this; DB view defs aren't in either
  repo's source). Backs `PATCH /sub-segments/:id`. Apply after 054.
- **056** — APPLIED: card-level review state + capabilities + DERIVED seg_status.
  Adds `sub_segments.review_state` (draft|editorial_reviewed|clinically_approved, backfill all
  → draft); `user.can_review_editorial/can_approve_clinical`; `content_approvals` CHECK +
  sub_segment / editorial_approve / clinical_approve / reject + `reason`. `recompute_seg_status`
  (locks segment; derives `seg_status` = complete iff ≥1 card & all clinically_approved) and
  `set_card_review_state`, both **SECURITY DEFINER**, EXECUTE `service_role`-only; the 029
  approve/unapprove bundles are rewritten to transition cards (no direct `seg_status` write).
  Apply after 055.
- **057** — APPLIED: structural guard — `seg_status` writable ONLY by the
  recompute RPC. `REVOKE UPDATE ON segments` from service_role/authenticated/anon, then
  `GRANT UPDATE` on every column EXCEPT `seg_status` (22 cols, verified live 2026-08-11).
  Makes a stray direct `seg_status` write a permission error (fail-closed; no trigger). **NO
  backend code change** — the recompute/transition RPCs are already SECURITY DEFINER.
  **Precondition MET:** CMS slice 3 deployed (regateSegment → recompute-status). Header carries
  the column-list maintenance warning + "a blanket GRANT ALL silently undoes this". Apply after 056.
- **053** — APPLIED: check-in cadence moves ACTION → ANSWER —
  `questionnaire_answers.repeat_after_days` + CHECK `qa_repeat_positive (repeat_after_days
  IS NULL OR repeat_after_days > 0)`; DROP `questionnaire_answer_actions.repeat_after_days`.
  Lets a consequence-free "Not yet" answer carry a cadence. No reader consumed the action
  column; no data migration. Filed idempotent (already live).
- **058** — APPLIED (2026-09-09; verified live in Supabase 2026-09-10): `tracks.weight` positive — backfill `NULL → 1`
  (the value the reader already folds NULL to), `SET NOT NULL`, and CHECK
  `tracks_weight_positive (weight > 0)`. Closes the reproduced generateFullMLP hang on a
  zero-weight track (FINDINGS-financial.md §A.7). Apply after 057. Types regen pending
  (`tracks.weight` Row type tightens to `number`; no code bridge involved).
- **060–063 — catalog integrity set** (FINDINGS-catalog-integrity.md). Apply strictly in this
  order; each file carries its own PRE-CHECK and VERIFICATION block.
  - **060** — **APPLIED (2026-09-10)**: archive the duplicate lesson losers (`68a7b180`,
    `2421cb61`, `4d7af074`). Archive, not delete, so the 3 approved quiz questions on
    `68a7b180` survive. **Had to run FIRST**: 061 cannot be created while those rows are live.
    Verified live — the three losers are archived, the two keepers are not.
  - **061** — **APPLIED (2026-09-10)**: partial unique index `lessons_track_name_active_uq` on
    `(track_id, lesson_name) WHERE archived_at IS NULL`. Scoped to the track because the same
    title legitimately exists in two tracks today. Applied **without `CONCURRENTLY`, wrapped in
    `BEGIN/COMMIT`** (see the standing rule below); the file has been rewritten to match what
    actually ran. Verified live — zero collisions, and a duplicate INSERT is refused with
    `23505` naming the constraint.
  - **062** — **APPLIED (2026-09-11); shipped with a defect, FIXED by 067 the same day**: `create_lessons_with_segments` becomes INSERT-OR-SELECT (`ON CONFLICT … DO
    NOTHING` + return the existing row, `created` flag added to the RETURNS TABLE). Requires
    061 as its conflict target. Backend code tolerates the flag's absence, so it may deploy
    before this is applied.
  - **063** — **APPLIED (2026-09-11; found by probe, not named in the confirmation — worth confirming)**: `lessons.with_quiz` becomes DERIVED: `lesson_with_quiz_derive(uuid)` + triggers
    on `quiz_questions`, `segments` and `lessons`, plus a one-time backfill. Measured impact:
    141 of 153 lessons flip true→false, including 5 published ones whose single quiz question
    is unapproved.
  ⚠ These four took the numbers the unapplied `docs/drafts/facts-v1/` set had claimed
  (060–067). Facts v1 has since been renumbered to 069–076 (and the optional partner-id mapping to 077 when D1's FK took 076).
- **064–066 — APPLIED (2026-09-11): published-content edit policy**
  (FINDINGS-published-edit.md). Design slice; nothing is built on top of them yet.
  - **064** — `app_settings` (one row: `domain`) + `content_edit_policy_guard()` on
    `sub_segments` / `quiz_questions` / `quiz_answers` / `segments` content columns, plus `lessons.description` + `lessons.safety_sensitive` (both decided CONTENT 2026-09-10). Inert
    unless `domain='financial'`, where a content write touching a PUBLISHED lesson raises with
    `HINT='published_content_locked'`. The warn domain gets **no trigger** on purpose — the
    state it would set is derived. The financial project got this via the schema dump, and its
    `app_settings.domain` is set to `'financial'` (confirmed 2026-09-12) — without that, the
    financial backend's boot assert sees a mismatch against its `DOMAIN=financial` env and
    refuses to start.
  - **066** — approval-reset triggers for the three CMS-direct content paths (card reorder,
    add card, quiz edit). A structural card change (insert/delete/reorder) resets the WHOLE
    segment because card roles are role-by-position (invariant 2); a text/image edit resets
    only that card. A quiz question's text, or any of its answers, sends that question back to
    `answer_status='pending'` — closing the hole where an edit to an APPROVED question reached
    parents unreviewed. No recursion: every trigger is `UPDATE OF <content columns>` and the
    resets write only `review_state` / `answer_status`.
  - **065** — `lessons_review_status` view: derived `content_state`
    (`draft` | `published_reviewed` | `published_unreviewed`) plus stage-1/stage-2 queue
    counters. Read-only, stores nothing, self-clears on re-approval. Needs PG15+
    (`security_invoker`).
- **067** — **APPLIED (2026-09-11)**: fix `42702 column reference "lesson_name" is
  ambiguous` introduced by 062. The `ON CONFLICT (track_id, lesson_name)` inference takes
  UNQUALIFIED column names, and `lesson_name` collides with the `RETURNS TABLE` OUT parameter,
  so every call to the RPC fails — both lesson-creation paths are down until this is applied.
  Fix is one line, `#variable_conflict use_column`, resolving ambiguous names to the column.
  Renaming the OUT parameters was rejected: they are the JSON keys PostgREST returns.
  `CREATE OR REPLACE` is correct here (unlike 062) because the return type is unchanged.
- **059** — APPLIED + verified (2026-09-11): the `user_mlp_data` LEFT JOIN rewrite (Mark's
  SQL). Zero-child users now get a `user_mlp_data` row, so default tracks and `scope:'all'`
  rebuilds reach them. Its precondition — the `generateFullMLP` hang fix being live — was met
  on 2026-09-10. Verified live 2026-09-12: 2 of 5 `user_mlp_data` rows have zero children.
  ⚠ **NO FILE FOR 059 EXISTS IN THIS REPO.** It was applied from SQL held outside the repo and
  never filed, so it is the one applied migration with no record here. A fresh-database
  rebuild walk has nothing to run at 059 and would silently skip the LEFT JOIN rewrite —
  reintroducing "zero-child users get no default tracks" on the financial project, which is
  exactly the population it was written for. **File Mark's SQL as
  `migrations/059_user_mlp_data_left_join.sql`** (with an ALREADY-APPLIED banner, like 047a) so
  the walk is complete. The body is `user_mlp_data`'s view definition, which is not otherwise
  recorded anywhere in the repo either.
- **068** — **APPLIED (2026-09-11)**: `set_lesson_published(uuid, boolean, uuid, text)` —
  flips `lessons.is_published` AND writes the `content_approvals` row in ONE transaction, so
  a lesson cannot be published or unpublished without its audit row. Replaces two PostgREST
  calls (two transactions) where `logApproval` swallowed its own failures, so a missing audit
  row still returned 200. Refuses a null actor rather than skipping the row. ⚠ Deliberately
  inverts `logApproval`'s "never block the action" rule **for this action only**. Verified live:
  the null-actor guard fires, and the CMS has written real `lesson` publish/unpublish rows through
  it. The route's pre-068 fallback is now dead code and can be removed in a later cleanup.
- **069–073 — facts v1 schema** (`docs/drafts/facts-v1/README.md`; contract draft
  `docs/drafts/facts-v1/contract-facts-intake.draft.md`). **APPLIED financial (2026-09-14) ·
  APPLIED moosii (2026-09-14).** First batch under the Claude-applies process. Applied with psql in
  order, on each project; per file PRE-CHECK → migration → VERIFICATION (rolled back), all clean
  on both (financial PG 17.6, Moosii PG 15.8); post-state 0 rows in every new table on both.
  074 (the resolution arm) followed the same day; see the 076 / 074 / 075 entry below.
  - **069** — `fact_keys` + `fact_values`: closed vocabulary; the "no amounts" CHECKs. Verified:
    RLS on; `1200`, `$40`, `0.82`, `Low` rejected.
  - **070** — `user_facts`: append-only observation log; FK to the vocabulary `ON UPDATE RESTRICT ON
    DELETE RESTRICT`. Applied as **D1 option (a): no FK on `user_id`** (pre-check re-confirmed
    `children.parent_id` still has none); adding the `auth.users` FK later is one ALTER while the
    table is empty. Verified: unknown pair / amount / source rejected; clearing keeps history;
    renaming an in-use value refused.
  - **071** — `user_facts_latest`: latest-wins, a PLAIN view (not `security_invoker`, see its
    header); REVOKE from anon/authenticated. Verified: no SELECT for anon/authenticated, SELECT for
    service_role; a late-arriving older observation does not win.
  - **072** — `fact_track_rules`: (fact_key, value) → track, `ON DELETE RESTRICT` on the track.
  - **073** — `fact_entry_map`: (fact_key, value) → exactly one lesson or segment; nothing reads it
    in v1.
- **076 → 074 → 075 — facts v1 second batch, APPLIED 2026-09-14.** Applied in that order (076
  depends only on 070; 074 is independent of it). Same process: identity guard, then per file
  PRE-CHECK → migration → VERIFICATION (rolled back), all clean.
  - **076** — `user_facts.user_id` → `auth.users(id) ON DELETE CASCADE` (**decision D1, option
    (b)**). **APPLIED financial · APPLIED moosii.** Pre-check: 0 orphan rows on both. Verified: FK
    present with cascade; a fact for a user with no auth account is refused. (The cascade itself is
    proven in the local harness, not live.) Took the number 076 — the optional partner-id mapping
    draft moved to **077**, and the proposed RLS fix to **078**.
  - **074** — the fact arm on `user_active_tracks_for_user` + its view twin, the SECURITY DEFINER
    helper `user_fact_track_ids(uuid)` (track ids only; EXECUTE anon/authenticated/service_role,
    mirroring the function), and `user_active_tracks_with_reason` replaced with its live text plus a
    `fact_match` reason. **APPLIED financial · APPLIED moosii.** Pre-check on both: function, view
    and with_reason md5 matched the texts 074 was built from. Verified on both: function reads the
    helper, view has the arm, with_reason has `fact_match`, helper SECURITY DEFINER with pinned
    search_path, `user_facts_latest` still closed to clients, twins agree (Moosii 5 users, 0
    mismatches). **No-op proof:** Moosii `user_active_tracks` 50 rows and `with_reason` 50 rows,
    byte-identical before/after (financial: 0/0). **Arm proof on Moosii** (a real user + track,
    rolled back): the fact grants the track in function and view, with_reason says `fact_match`, an
    `authenticated` CALL sees it through the helper, and clearing removes it. Financial: arm proof
    skipped — no users or tracks exist there yet. Post-state on Moosii: every facts table 0 rows.
    ⚠ Second surface: open the CMS inspector (`with_reason`) once to confirm it still renders.
  - **075** — demo vocabulary seeds. **APPLIED financial only (decision D6); never for Moosii**
    (the driver refuses it there). Verified: 6 keys, 13 values, 0 rules, 0 entry-map rows — the 074
    arm stays a no-op until rules are authored.
  Types regenerated from Moosii after the batch (adds `user_fact_track_ids`).
- **078** — **APPLIED financial (2026-09-14) · APPLIED moosii (2026-09-14)** — R1 and the admin widening accepted: the active-tracks views read with the
  CALLER's rights under per-user RLS. Closes the hole where `user_active_tracks`,
  `user_active_tracks_with_reason`, `user_mlp_data` and `questionnaire_responses_tracks` are plain
  postgres-owned views (postgres has BYPASSRLS), so the anon key reads any user's tracks and every
  user's `user_mlp_data` (profile + child ages). In one transaction: `is_admin()`/`is_super_admin()`
  become SECURITY DEFINER (required — 213 policies on 64 tables call them, and dropping `user`'s blanket
  read policy would otherwise recurse); drop the blanket `USING (true)` read policies on `children`,
  `completed_items`, `user`; widen the own-row SELECT policies to `is_admin()`; authenticated read on
  `new_user_tracks` + `fact_track_rules`; own-or-admin on `user_facts`; `security_invoker` on all five
  views; the function reads facts directly again and 074's helper is dropped. R1 (accepted): signed-in users can
  then read their OWN raw facts (reverses 071's posture). Tested locally against a schema-only dump of
  Moosii (`docs/drafts/rls-078/`). Surfaces to confirm: the app (moosii-rn) reads tracks with the
  user's session; the CMS inspector after applying.
  **Apply results.** Pre-check on both: post-074 function/view/with_reason md5, policy fingerprint
  (68), admin checks not yet definer, no FORCE RLS, only the function read the helper. Verify on both:
  admin checks SECURITY DEFINER, 5 views security_invoker, 3 blanket read policies gone, helper dropped,
  twins agree (Moosii 5 users). Roles on Moosii (rolled back): anon 0 rows from the four views, the facts
  view and `user`, no error; an admin sees all 50 rows; an ordinary user sees only their own 10 rows,
  identical to the service view, and 1 `user` row. Service view `user_active_tracks` 50 rows and
  `with_reason` 50 rows identical before/after. Financial: catalog + anon only (no users). Types
  regenerated after (drops `user_fact_track_ids`).
- **079** — **APPLIED financial (2026-09-14) · APPLIED moosii (2026-09-14)**: `UNIQUE NULLS DISTINCT (email)` on `public."user"`
  (`user_email_key`). Moves the duplicate-account guard into the database: after 078 the app's
  client-side lookup of another user's row by email (moosii-rn `verify.tsx:78-82`) sees nothing.
  Case-sensitive; NULL emails stay allowed. The body refuses to add the constraint while non-NULL
  duplicates exist. Pre-check 2026-09-14: 0 duplicate groups on both projects (financial 0 users,
  Moosii 5), 0 case-insensitive duplicates. ⚠ App effect: the duplicate-auth-account path now fails its
  insert with 23505 — flag for the moosii-rn seat.
  **Apply results.** Pre-check re-run inside the apply: 0 duplicate groups (as specified), 0 non-NULL,
  0 case-insensitive, on both (financial 0 users, Moosii 5). Verify on both: `UNIQUE (email)` with NULLs
  distinct; a duplicate non-NULL email refused with 23505 (rolled back).
- **080–083 — child health in classify** (docs/drafts/child-health/PROPOSAL.md; decided by Mark
  2026-09-15). **080–081 APPLIED financial (2026-09-15); 080–083 APPLIED moosii (2026-09-15).**
  Apply order = number order; proposal labels in brackets. Moosii: every pre-check, apply and
  verification clean (080/081 as on financial; 082 verify 20 flags / 24 rules / 3 responses, all
  provisional, poisoning emergency; 083 pre-check md5 4a3e23cf → verify fc44fb5c, CRLF kept, rule 6
  with the safety exemption + CHILD HEALTH block present, child_health required).
  Tested locally on a schema-only dump of Moosii (post-079): all four apply cleanly twice, and the
  constraint, RLS and prompt assertions hold.
  - **080 [H1] — both projects** — financial: pre-check, apply and verify clean (RLS on + 4
    policies; unknown flag, bad band, inverted age range refused): `health_red_flags` (vocabulary rendered into the prompt) +
    `health_urgency_rules` (flag + age [min,max) months + optional min °C / min hours → band;
    `rule_key` unique). Signed-in read, `is_admin()` write.
  - **081 [H3] — both projects** — financial: pre-check (025 check definition confirmed), apply and
    verify clean (silent-none distress row refused, strain downgrade accepted, safety downgrade
    refused, silent health row refused, `health_detections` RLS on with no policy): `health_responses` (one fixed row per band),
    `health_detections` (backend-only audit; a row is a band OR a parse failure),
    `user_update_events.health_band`, `distress_detections.downgraded_from` (strain|overwhelm, never
    safety), and 025's unnamed row check `distress_detections_check` replaced by
    `distress_detections_row_is_notable` (still refuses a silent-none row). Before 082 because 082
    seeds `health_responses`.
  - **082 [H2] — MOOSII ONLY**: provisional seed from AAP when-to-call guidance: 20 flags, 24 rules,
    3 responses, every row `is_provisional` with `source_ref`. Poisoning = emergency, source
    "AAP poison guidance — verify page", Poison Control 1-800-222-1222 in the emergency copy.
  - **083 [H4] — MOOSII ONLY**: `classify_update` prompt: 024's text + distress rule 6 (parent state,
    not child symptoms; never applies to safety) + a CHILD HEALTH extraction block; `output_schema`
    gains required `child_health`. Guarded on the live md5 (`4a3e23cf…` → `fc44fb5c…`). ⚠ The live row
    stores the prompt with **CRLF** line endings (applied via the SQL editor); 083 preserves CRLF.
- **084–085 — financial content seed** — **084 APPLIED financial (2026-09-16) · 085 APPLIED financial (2026-09-18) · FINANCIAL ONLY** (decisions
  D-C1..D-C4, 2026-09-16). Data only. Each file raises unless `app_settings.domain = 'financial'`.
  - **084** — what `generate_lessons` / `generate_segment_content` need on financial, which had no
    such rows: the Plain Money tone (voice block + segment row, §2g) with copied `standard_arc`,
    `standard_400`, size profile `standard`, and a financial `card_positions_v1` (Moosii's carries
    parenting wording); the active `lesson` prompt with the domain swapped (ages nullable, D-C1;
    D-C2 trigger list; not-advice paragraph); 8 topics; 6 tracks; 7 `fact_track_rules`; Getting
    Oriented as the default track. Filled from `docs/drafts/financial-seed/financial-content-seed.md`
    (§1–§6); the voice block is §2 verbatim plus §1's anti-patterns, and the final card is "one
    concrete action today" in card positions and the financial `standard_arc`. Q-Onboard (§8: an
    answer cannot write a fact), `fact_entry_map` (§7) and `screen_help` (§9) are deliberately not
    here. Tested locally on a financial schema restore (after 075 + 086): bad value / bad weight /
    empty value / wrong domain refused with nothing written; applies twice; all verification checks
    hold; a null-age lesson inserts; a fact grants its track. **Apply after 086.**
    **Financial apply (2026-09-16, PG 17.6):** pre-check: 086 live, 0 rows in every seeded table, 075
    vocabulary 6/13. Applied. Verify: 1 active lesson + 1 active segment prompt; 4 blocks; 1 size
    profile; 8 topics; 6 tracks; **7 fact_track_rules, matching brief §6**; default = Getting Oriented;
    lesson ages nullable; Plain Money fully wired; no parenting wording; rolled-back null-age lesson
    created on Credit Health. (The first verification run stopped on a bug in the check itself — a
    PL/pgSQL variable shadowed a table alias — after the migration had committed; the corrected
    check was re-run on the applied data and passed.)
  - **085** — D-C3: creates/updates Mark's `public."user"` row as `super_admin` with both review
    flags. Needs his financial auth uid (a slot), so it runs after he signs up. Financial has no
    `auth.users` triggers, so sign-up alone creates no `user` row.
    **Financial apply (2026-09-18):** Mark signed up after 087/088, so his `user` row (role `user`,
    no flags) and config row already existed. Pre-check: financial; his auth user present and the only
    one. Applied (the ON CONFLICT update). Verify: `super_admin`, `can_review_editorial` and
    `can_approve_clinical` true; config row intact; the only admin on financial.
- **086 — `content_edit_policy_guard()` per-table branches** — **APPLIED financial (2026-09-16) ·
  APPLIED moosii (2026-09-16).** Both projects, financial first. Fixes a 064 defect that only the financial domain reaches: the single
  `CASE` naming `NEW.seg_id` / `NEW.lesson_id` / … fails with `record "new" has no field …` on every
  guarded write, so on financial no lesson, segment, card or quiz row can be written at all (it blocks
  `generate_lessons`). Same policy, messages, ERRCODE and HINT; same signature. Guarded on 064's md5
  `fb4c390c…` → `ba31ffd7…`. Tested locally on a financial schema restore: before, every write fails;
  after, unpublished writes succeed, six content writes on a published lesson are refused with
  `published_content_locked`, metadata stays writable, a moosii-domain DB stays inert, and it re-runs.
  **Apply before 084's content is generated.**
  Financial apply (2026-09-16, PG 17.6): pre-check md5 `fb4c390c` + 5 triggers; verify md5 `ba31ffd7`,
  5 triggers, SECURITY DEFINER kept; rolled-back proof: a lesson + segment created through the RPC, a
  card / quiz question / answer written unpublished, then 6/6 content writes refused after publish,
  metadata still writable. (084 was applied after 086; 085 on 2026-09-18.)
  Moosii apply (2026-09-16, PG 15.8): same pre-check (md5 `fb4c390c`, 5 triggers); verify md5 `ba31ffd7`
  (identical on PG 15), 5 triggers, SECURITY DEFINER kept; rolled-back proof: a content UPDATE on a
  published card succeeds — the guard is still inert on the moosii domain.
- **087 — financial: auth.users + storage.objects triggers, `lessons` bucket** — **APPLIED financial
  (2026-09-16) · FINANCIAL ONLY.** The schema-only dump of `public` did not carry objects in other schemas.
  A read-only diff of both projects' non-public objects (2026-09-16) found these app-created gaps:
  Moosii's 3 `auth.users` triggers (sign-up → `user` row; verification; provider) and 3
  `storage.objects` triggers (`image_assets` sync / delete), and the `lessons` bucket. The trigger
  functions already exist on financial (the three auth ones only differ by CRLF). The image-sync
  function hardcodes Moosii's storage URL, so 087 replaces financial's copy with financial's ref.
  Body guarded on all five function md5s (LF-normalised). Deliberately NOT copied: Moosii's 9 storage
  policies (two are blanket `allow_all` — see `docs/backlog.md` P1), the five app-side buckets, the
  realtime publication's tables, the cron purge job, Supabase-managed drift. Tested locally (financial
  schema restore + stubbed auth/storage): wrong domain and a tampered function refused; applies twice;
  sign-up creates the `user` row and the default track appears; verification flips `is_verified`; an
  object in `lessons` creates `image_assets` with financial's URL; delete (with Supabase's
  `storage.allow_delete_query`) removes it. **Apply before 085.**
  **Financial apply (2026-09-16, PG 17.6):** pre-check: none of the six triggers, 0 buckets, privileges
  granted, 0 auth users. Applied. Verify: six triggers with Moosii's definitions; sync function = 087's
  (financial URL); `lessons` public, 50 MB; rolled-back proof: sign-up → `user` row (unverified,
  provider email, role user) + Getting Oriented; verification → `is_verified`; upload → `image_assets`
  with financial's URL; delete → row removed.
- **088 — financial: seed `consts` from Moosii** — **APPLIED financial (2026-09-16) · FINANCIAL ONLY.**
  Data only. Since 087 the sign-up trigger copies `consts` into `user_configurations`; financial's
  `consts` was empty, so a sign-up got no config row, and without it completing any item FAILS
  (`trigger_add_moosies` → `moosies + NULL` → NOT NULL violation), `user_mlp_not_completed` (app home
  plan, CMS classify snapshot) returns nothing, and `unique_items_today_by_user` drops the user.
  Seeds Moosii's single row (1 | 1.5 | 20 | 50 | 10 | 9.99 | 99.9 | 7 — Moosii's product values).
  Tested locally: before, no config row / empty plan / completion fails; after, config 20/50/10, plan
  shows, completion adds 10 moosies; wrong domain refused; applies twice. Financial apply: pre-check
  consts empty, 0 users without config, sign-up trigger present; verify row = Moosii's; rolled-back
  sign-up → config row, plan item visible, completion succeeds (+10 moosies).
- **089 — financial: the remaining prompt rows** — **APPLIED financial (2026-09-18) · FINANCIAL ONLY.** Data only.
  `coverage_audit`, `quiz`, `review_best_practices` / `review_doc_grounded` / `review_factual_smell`,
  `questionnaire` — every prompt type the financial CMS can reach that financial lacked (classify is
  off there). Adapted from Moosii's live rows with parenting wording removed, in 084's voice
  (`financial-content-seed.md` §1–§3). Real rewrites: coverage_audit (no age axis; ages nullable),
  questionnaire (never asks for amounts), review_factual_smell (examples). Vocabulary swaps: quiz,
  review_best_practices (+ takeaway = one concrete action), review_doc_grounded. Schemas, scopes and
  models copied from Moosii (review_* are gemini-2.5-flash → GEMINI_API_KEY on the financial
  backend). Refuses to run if any row of these types exists (the handlers read `.single()`).
  Ships with the coverage-audit code change (`src/lib/ageAxis.ts`): financial audits run with no age
  span. Tested locally (financial restore after 075/086/084): wrong domain and a pre-existing row
  refused; applies twice; one active row per type; coverage ages nullable; review card positions →
  financial's block; no parenting words in any financial prompt. **Apply after 084, and deploy the
  code first** (without it a financial audit still demands a span).
  **Financial apply (2026-09-18):** code pushed first (88484da). Pre-check: financial held only
  `lesson` + `segment`; card_positions_v1 present. Verify: one active row per type; coverage ages
  nullable; review `{{card_positions}}` → financial's block; 0 parenting hits across all 8 financial
  prompts.
- **090 — financial: Getting Oriented is about the reader's money, not the app** — **APPLIED financial
  (2026-09-21) · FINANCIAL ONLY.** Data only (Mark, 2026-09-21). Getting Oriented's description → Mark's
  text (guarded on 084's seed md5 `429e58bf`); one sentence — never describe, promise, or give
  instructions for the partner app's features — added to BOTH the `lesson` prompt (asked for) and the
  `coverage_audit` prompt (the one the CMS's generate-lessons button actually runs), directly after
  their shared general-education paragraph; md5-guarded (`ac42bce2` → `c49d8ef4`, `41b080af` →
  `aa42b50a`). Tested locally (wrong domain / edited description refused; applies; re-run no-op).
  Not changed: the 3 Getting Oriented lessons generated 2026-09-19 under the old description.
- **091 — financial: no-app-features rule in the segment prompt** — **APPLIED financial (2026-09-21) ·
  FINANCIAL ONLY.** Data only (Mark, 2026-09-21). 090's sentence, word for word, added to the `segment`
  prompt (id …0301, writes the card text) directly after the same anchor; md5-guarded (`bf582c55` →
  `9b85fd1d`). Tested as a rolled-back dry run on financial (applies once; a second run is a no-op).
- **092 — approving an image no longer un-approves its card** — **APPLIED financial (2026-09-21) ·
  APPLIED Moosii (2026-09-21).** BOTH PROJECTS, schema only. `sub_segments_reset_review_trg` (066) drops `image`
  from its column list (now title, content, sequence + insert/delete); function body unchanged
  (`a6387d29`). Fixes POST /lessons/:id/approve answering `complete` while `approve_content_image`'s
  pointer write reset every card with a new image to `draft` (FINDINGS-cover-image.md §0). No reset
  is lost: no CMS/app path writes `image`; new images reset in code; pointer clears ride on a delete,
  a content write or an explicit draft. Proof (`docs/drafts/092-approve-proof.sql`, rolled back): an
  8-card financial segment and a 9-card Moosii segment — before: bundle says `complete`, all cards
  `draft`, segment `pending`; after: all `clinically_approved`, `complete`; a text edit still resets
  exactly one card; segment and image fingerprints identical before and after each run.
- **093 — a picture swap on a clinically approved card needs clinical review again** — **APPLIED
  financial (2026-09-21) · APPLIED Moosii (2026-09-21).** BOTH PROJECTS, schema only (Mark's decision 2026-09-21).
  New trigger `sub_segments_image_swap_review_trg` (AFTER UPDATE OF image, WHEN the image changed to a
  non-null value on a `clinically_approved` card) → `editorial_reviewed` + recompute; SECURITY DEFINER
  like 066. A trigger, not the approve function, because it sees OLD vs NEW and also catches the
  generate job's `auto_approve` direct write. `approve_segment_bundle` (pre md5 `9d331c9b` → `1243e207`,
  ACL kept) now approves images BEFORE promoting, and promotes only the cards that were
  `editorial_reviewed` at the start — otherwise every fresh image would be demoted right after its
  sign-off (the 092 bug again). Proof (`docs/drafts/093-swap-proof.sql`, each case rolled back, same
  segments as 092): fresh images + bundle → all approved/complete; swap by single approve AND by bundle →
  that card `editorial_reviewed`, segment `pending`; bundle with existing images + same URL re-written →
  nothing moves; swap on an editorial / draft card → stage unchanged; text edit → draft. Before 093 the
  swap cases stayed `clinically_approved`. Fingerprints identical before and after.
- **094 — approval RPCs and `recompute_seg_status`: service_role only** — **APPLIED financial
  (2026-09-21) · APPLIED Moosii (2026-09-21).** BOTH PROJECTS, privileges only (backlog P1). EXECUTE revoked from
  PUBLIC, anon, authenticated on both `approve_content_image` overloads, `approve_segment_bundle`,
  `recompute_seg_status`; granted to service_role. Callers checked first: backend only (the CMS and app
  call none of them; the in-DB callers of recompute are SECURITY DEFINER). Proof
  (`docs/drafts/094-anon-proof.sql` / `.sh`): before, every anon/authenticated call executed (anon key
  over HTTP on Moosii too); after, 42501 (HTTP 401); service_role approve and the admin CMS-direct edit →
  066 recompute still work. Audit of the rest + drafted 095: `FINDINGS-rpc-grants.md`.
- **095 — backend-only RPCs: service_role only** — **APPLIED financial (2026-09-26) · APPLIED Moosii
  (2026-09-26).** BOTH PROJECTS, privileges only. EXECUTE revoked from PUBLIC, anon, authenticated on
  `set_card_review_state` (anon could clinically approve any lesson — proven, rolled back),
  `apply_classification`, `rebuild_user_mlp`, `unapprove_segment_bundle`; granted to service_role. File
  unchanged from the draft. Callers re-checked 2026-09-26 in all three repos: backend only, service-role
  client (`cardReview.ts:33`, `classifyUpdate.ts:499`, `rebuildMlp.ts:677`, `lessons.ts:184`); moosii-cms
  and moosii-rn only carry generated types; the one in-DB caller (`approve_segment_bundle` →
  `set_card_review_state`) is invoker and service_role-only since 094. Each project: rolled-back dry run,
  then apply; after, proacl `{postgres=X, service_role=X}` on all four; as anon → `permission denied for
  function set_card_review_state`; as service_role (dry run) the call still executes.
- **096 — moosii-reader slice 1: anon read of published content** — **APPLIED financial (2026-09-26) ·
  FINANCIAL ONLY.** Privileges + policies, no schema or rows (Mark's brief; design
  moosii-reader/DESIGN-web-reader.md §3.2). New `reader_lesson_visible(uuid)` (SECURITY DEFINER; published,
  lesson and track unarchived; EXECUTE anon + authenticated — deliberately not service_role-only). anon's
  table SELECT on `lessons`/`segments`/`sub_segments`/`app_settings` replaced by per-column SELECT on the
  reader columns; four `TO anon` SELECT policies (visible lessons; `complete` segments of them; their cards;
  the `domain` row). `authenticated` untouched; quiz tables are slice 2. Tested as a rolled-back dry run on
  financial, then applied; as anon: 1 lesson (06eef3f3…), `curator_note` → permission denied, 1 `complete`
  segment, `app_settings` → domain/financial only. ⚠ Not fixed: anon-readable plain views bypass it
  (`docs/rls-sweep.md`).
- **097 — moosii-reader slice 2: anon read of approved quizzes** — **APPLIED financial (2026-09-26) ·
  FINANCIAL ONLY.** Privileges + policies, no schema or rows. anon gets column SELECT on
  `lessons.is_published`/`archived_at` (no row widened — 096's policy still gates rows); anon's table
  SELECT on `quiz_questions`/`quiz_answers` replaced by column SELECT on the reader columns; two `TO anon`
  policies: approved questions on a `complete` segment of a visible lesson, and those questions'
  answers (`is_correct` exposed on purpose — the reader grades client-side). Written and dry-run
  (rolled back) by another seat (0570fea); dry-run again, then applied. Live, as anon: lessons →
  1 row `t`/null; quiz_questions → 1 approved row; quiz_answers → 4; `lesson_id` → permission denied.
- **098 — views → security_invoker, anon revoked; `user_mlp_sel` → `is_admin()`** — **APPLIED financial
  (2026-09-26) · APPLIED Moosii (2026-09-26).** BOTH PROJECTS, options/privileges/policy only. Ten owner-run views that
  anon could read in full (`FINDINGS-anon-views.md`) → `security_invoker = true` + REVOKE SELECT FROM anon;
  `user_mlp_sel` widened from super_admin to `is_admin()` so a plain admin's CMS classify read survives
  invoker. Callers: backend `mlp_item_pool` (service_role, unchanged), moosii-rn and moosii-cms
  `user_mlp_not_completed`; the other eight have none. Proof per project: rolled-back persona simulation
  then dry run; live: anon → permission denied on all ten; own / admin / super_admin / service_role counts
  and the `mlp_item_pool` md5 identical to before; the 096/097 reader verifies unchanged (financial).
  Moosii: a signed-in user's unfiltered read dropped 26 → 6 (own only); a plain admin still reads another
  user's 6. No `database.types.ts` change (view columns unchanged).
- **099 — REVOKE ALL FROM anon on the 15 RLS-off tables** — **APPLIED financial (2026-09-26) · APPLIED
  Moosii (2026-09-26).** BOTH PROJECTS, privileges only (tourniquet; RLS stays off, authenticated/service_role
  untouched — the RLS pass is backlog P1). No sessionless client reads them (backend, moosii-cms,
  moosii-rn, moosii-reader grepped). Live: anon S/I/U/D/T = f on all 15; anon on content_approvals /
  prompt_blocks / topics → permission denied; admin (claims) counts unchanged.
- **100 — financial: no amounts, not even as examples (tone + quiz) + lesson typo** — **APPLIED financial
  (2026-09-28) · FINANCIAL ONLY.** Data only (Mark, 2026-09-28; FINDINGS-financial-images §5). Plain Money
  tone block (…0204): the amounts sentence → Mark's wording (no amount, price, balance or limit even as an
  example; "under 30% of your limit" allowed as a guideline); prior text saved to `prompt_block_versions`.
  Financial quiz prompt (…0402): the same sentence appended. Lesson f9b2c834… description "hat" → "What"
  (unpublished, so the financial edit lock allowed it). md5-guarded per change (`39092208`→`ff8985d0`,
  `46f131e1`→`52add72d`, `5eec1ce0`→`65a642ec`); dry-run twice in one rolled-back transaction (the second
  pass is a no-op), also from a CRLF copy; then applied and read back. **Not included:** the
  currency-regex lint rule. The engine has no regex type and injects error-severity bans verbatim into
  prompts (FINDINGS-financial-images §7).
- **101 — `user_facts.source` += `derived`, `estimated`** — **APPLIED financial (2026-09-28) · APPLIED
  Moosii (2026-09-28).** BOTH PROJECTS, schema (CHECK only). For the `derive_facts` job (api-contract §8d);
  `POST /facts` still accepts only `platform_api | cms | manual`. 0 `user_facts` rows on either project
  beforehand. Per project: rolled-back dry run, apply; verified by a rolled-back insert: `estimated` passes
  the CHECK (financial inserts; Moosii fails only on the fact_values FK, since it has no vocabulary),
  `guessed` → check violation.
- **102 — RLS on the 15 RLS-off tables + fact vocabulary read + `set_lesson_published` revoke** — **APPLIED
  financial (2026-09-28) · APPLIED Moosii (2026-09-28).** BOTH PROJECTS, schema (RLS + policies + grants).
  13 backend-only tables: RLS on, no policy. `screen_help`: admin ALL (CMS-direct). `topics`: signed-in read
  (the RN plan labels come through the invoker view `user_mlp_not_completed`). `fact_keys` / `fact_values`:
  signed-in read. `set_lesson_published`: EXECUTE service_role only. Callers + persona simulation:
  FINDINGS-rls-pass.md. After: 0 public tables with RLS off on either project.
- **103 — signed-in non-admins read only published, unarchived content** — **APPLIED financial (2026-09-28) ·
  APPLIED Moosii (2026-09-28).** BOTH PROJECTS, schema. `reader_lesson_visible` (096's body) now exists on Moosii
  too (anon EXECUTE only on financial). New SELECT policies `*_select_admin_or_visible` on lessons / segments /
  sub_segments / quiz_questions / quiz_answers: `is_admin()` sees everything; others get the 096/097 reader
  rule. Replaces the `USING (true)` / `auth.uid() IS NOT NULL` read policies; drops `segments_insert_auth`.
  Per project: rolled-back simulation, dry run, apply, then the persona simulation re-run against the live
  policies: all 122 (financial) / 162 (Moosii) measurements equal the rolled-back result. CMS admins and the
  RN parent's plan unchanged; non-admin writes on the 15 tables 0 rows.
- **104 — `user_facts.source` += `seed`** — **APPLIED financial (2026-09-28) · APPLIED Moosii (2026-09-28).**
  BOTH PROJECTS, schema (CHECK only). For the `seed_facts` job (api-contract §8e: demo personas, source_ref
  `demo-seed`); `POST /facts` still refuses it. Per project: dry run, apply; verified by a rolled-back insert:
  `seed` passes the CHECK (financial inserts; Moosii fails only on the fact_values FK), `guessed` → check
  violation.
- **105 — `completed_items` / `user_lesson_progress`: drop the open policies** — **APPLIED financial (2026-09-30) ·
  APPLIED Moosii (2026-09-30).** BOTH PROJECTS, policies only. Dropped `"Enable insert for authenticated users only"`
  (`WITH CHECK (true)`) on both tables and `"Enable read access for all users"` (`USING (true)`) on
  `user_lesson_progress`. They let any signed-in user insert completions/progress for ANY user and read everyone's
  progress (FINDINGS-activities §2). Own-row policies remain. Persona simulation (rolled back, then live, 0 mismatches):
  end user and plain admin cross-user inserts → 42501, own inserts/upserts unchanged; super_admin unchanged; admin
  `completed_items` reads unchanged; progress reads → own rows (plain admin 8 → 6 on Moosii; no caller reads others').
- **106 — demo outcomes (Beat 6)** — **APPLIED financial (2026-10-01).** *** FINANCIAL ONLY *** (domain guard RAISEs
  elsewhere; checked on Moosii, rolled back). `demo_outcome_series` (user_id → auth.users CASCADE; (fact_key, value) →
  fact_values RESTRICT, so vocabulary only, no amounts; observed_at may be future; label CHECK ~* 'seeded') and
  `demo_outcome_aggregate` (metric PK, value int, label CHECK ~* 'seeded'). RLS on, 0 policies, no anon/authenticated
  grants (service role only). Seeded: Sam credit_utilization_band moderate @2026-11-12 "six weeks later (projected,
  seeded)"; Sarah has_emergency_buffer false @2026-09-01, true @2026-10-22; aggregate started_credit_health 120,
  moved_down_band_30d_pct 41. Dry run (rolled back): rows as above, user_facts unchanged (6), Sam's claims and anon →
  permission denied, value '1200' → 23503, label 'projected' → 23514, re-run clean. Never written to user_facts.
- **107 — `lessons.kind` ('lesson' | 'activity')** — **APPLIED financial (2026-09-30) · APPLIED Moosii (2026-09-30).**
  BOTH PROJECTS, schema + RPC. Column NOT NULL DEFAULT 'lesson' + CHECK `lessons_kind_valid` (every existing row →
  'lesson'); `create_lessons_with_segments` gains `kind` in its explicit insert list as `coalesce(l.kind,'lesson')`
  (CREATE OR REPLACE, ACL kept, insert-or-select unchanged; hash-guarded 067 body `a251abfb` → `d7ae90fb`);
  financial: `GRANT SELECT (kind)` to anon. `mlp_item_pool` / `user_mlp` untouched (kind stays out). Per project: dry
  run with rolled-back RPC probes (kind activity → activity, absent → lesson, one segment each; bogus → 23514),
  apply, same checks live, 0 probe rows left. `database.types.ts` regenerated (lessons.kind; also picks up
  `reader_lesson_visible`, on Moosii since 103). First activity (financial data, not a migration): "Set a
  Statement-Date Reminder", Credit Health, priority 250, unpublished.
- **108 — voice lint bans internal terms** — **APPLIED financial (2026-10-01) · APPLIED Moosii (2026-10-01).**
  BOTH PROJECTS, data only. Four error-severity `ban` rows in `voice_lint_rules` (`ban_internal_segment`,
  `ban_internal_sub_segment`, `ban_internal_card_series`, `ban_internal_this_card_series`); `ON CONFLICT (rule_key) DO
  NOTHING`. Per project: identity check, dry run (4 rows, rolled back), apply, verify rows (financial 4 rules total;
  Moosii 21, 7 error bans). Lint + prompt injection checked with an ad-hoc script: all four in the injected "Never use"
  line; "the segment" / "this card series" / "sub-segment" flagged, "Segmented" not.
- **109 — prompt rows: "segment" wording → reader-neutral** — **APPLIED financial (2026-10-01) · APPLIED Moosii (2026-10-01).**
  BOTH PROJECTS, data only, word swaps only. Active quiz `system_message` + `scope` "the supplied segment content" →
  "the supplied lesson's cards"; quiz `output_schema` description "…from the segment content." → "…from the lesson's
  cards."; lesson + coverage_audit "(segment content is generated downstream)" → "(the lesson's cards are generated
  downstream)" (financial's lesson row has a line break inside the phrase, kept); block `standard_arc` "to the segment."
  → "to the lesson."; MOOSII also `sturdy_6_card_arc` "that match the segment" → "…the lesson" and `sturdy_leadership`
  "tailored to the segment." → "…the lesson.". md5-guarded per row and per project (before → swap → after asserted;
  already-after → no-op). Per project: identity check, dry run (rolled back), apply, verify no active
  quiz/lesson/coverage_audit text or block matches 'segment', re-run = all no-op (financial 6, Moosii 8).
  Not changed: JSON-schema names `SegmentQuiz` / `SegmentCards` and the segment prompts' "Ordered cards (sub_segments)"
  schema description. Data fix (not a migration): financial's 5 quiz texts "the segment" → "the lesson".
- **110 — grounding instructions block + generation cap** — **APPLIED financial (2026-10-12) · APPLIED Moosii (2026-10-12).**
  BOTH PROJECTS, schema (two CHECKs) + data (two rows). `prompt_blocks_block_type_check` gains `'grounding'`; one
  shared singleton block `('grounding','grounding_v1')`, resolved by name and NOT referenced from `prompts`. The text is
  chosen by `app_settings.domain` (any other value RAISEs) and differs only in the specifics rule's claim types, to match
  each project's review: Moosii "strong safety or medical claims", md5 `17d937caf1097e817e047e9980d12b8b` (541 chars);
  financial "strong legal, tax or credit-score claims", md5 `7de4bcbe6581b42dbbba378ae2098712` (550 chars). The blank
  line is built with `E'

'`, so the file's line endings can't change it. `app_settings` row `grounding_max_chars = '30000'` +
  CHECK `app_settings_grounding_max_chars_valid` (positive integer). `ON CONFLICT DO NOTHING` for both rows (a rerun
  never overwrites an edit). card_positions untouched. Code (`use_source_documents`) fails legibly without these rows.
  The header quotes each project's live review `SPECIFIC-BUT-UNSUPPORTED` rule with its row id and system_message md5
  (drift watch).
  Tested 2026-10-12 on a throwaway local PG 17 cluster restored from Moosii's `prompt_blocks` + `app_settings`:
  apply, rerun = no-op, card_positions md5 `b217089d…` unchanged, `'30k'` → 23514, block_type `'bogus'` → 23514; re-tested
  per domain (moosii / financial wording; `domain='bogus'` → RAISE, whole transaction rolled back).
  Financial 2026-10-12: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check 0 grounding rows,
  0 setting rows, CHECK without 'grounding'; dry run (rolled back) → 1 row md5 `7de4bcbe…`, then 0/0 again; apply OK;
  verify: both CHECKs present, grounding_v1 active (550 chars, md5 `7de4bcbe6581b42dbbba378ae2098712`, legal/tax/
  credit-score wording), card_positions md5 `62d21c5e…` unchanged, `grounding_max_chars = 30000`, `'30k'` → 23514.
  Moosii 2026-10-12: identity (sysid 7481590244898220655, domain moosii, PG 15.8); same pre-check (0 / 0, old CHECK);
  dry run → md5 `17d937ca…`, then 0/0; apply OK; verify: both CHECKs, grounding_v1 active (541 chars, md5
  `17d937caf1097e817e047e9980d12b8b`, safety/medical wording), card_positions md5 `b217089d…` unchanged, cap 30000,
  `'30k'` → 23514. End-to-end read-only: `loadGrounding` on b31254cd returns the block + 1 doc (1252 chars) and the
  rendered section carries no doc id.
- **111 — Moosies: one server-side award path (F28) + lesson-completion unique key (F29)** — **APPLIED financial (2026-10-13) · APPLIED Moosii (2026-10-13).**
  BOTH PROJECTS, schema + trigger + one-time data reset. New ledger `moosie_awards` (`UNIQUE (reason, source_id)`;
  `source_id text`, since `completed_items.id` is a bigint identity; CHECKs on amount >= 0, reason, source shape; RLS
  own/admin read, no client write). `trigger_add_moosies()` rewritten (same name; SECURITY DEFINER, search_path pinned,
  EXECUTE revoked from PUBLIC/anon/authenticated): pays lesson / questionnaire `points`, 0 for `kind='activity'`,
  `moosi_to_add` only when there are no points; ledger row ON CONFLICT DO NOTHING, balance moves only if it was
  inserted. Hash-guarded (legacy `2121c7c6…` → `10d3d5de…`). F29: `completed_items_user_lesson_unique` (partial,
  `item_type='lesson'`); refuses on duplicates. One-time reset (only on the run that creates the ledger): every
  `user.moosies` → 0. Duplicate check 2026-10-13: 0 groups / 0 rows on financial and on Moosii.
  Tested 2026-10-13 on a throwaway local PG 17 cluster restored from a schema-only dump of Moosii
  (`docs/drafts/111-moosies/`): apply (seed balance 40 → 0), re-run = no-op (a balance of 33 + its ledger row kept),
  `verify.sql` all PASS (lesson 5, activity 0, check-in 7 + 7, no-points → moosi_to_add 10, duplicate lesson → 23505,
  replayed award no-op, bad source_id → 23514, `authenticated` insert pays 6 and cannot write the ledger → 42501);
  guards refuse (3 duplicate rows → RAISE, nothing created; foreign trigger body → RAISE); `npm test` with
  `MOOSIE_TEST_DB_URL` 220/220.
  Financial 2026-10-13: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check no ledger, md5
  `2121c7c6…`, 0 duplicate groups, balances 10 over 3 users, 1 completion; dry run (rolled back) → ledger, md5
  `10d3d5de…`, search_path `public, pg_temp`, balances 0, then live state unchanged; apply OK; verify: SECURITY
  DEFINER + `search_path=public, pg_temp`, EXECUTE only service_role (no PUBLIC grant), trigger still bound, 6
  constraints, RLS on + `moosie_awards_sel`, anon no privilege / authenticated SELECT only, partial unique index, balances
  0, ledger 0; `verify.sql` live (rolled back, check-in fixture, real activity "Set a Statement-Date Reminder") all PASS;
  after: balances 0, ledger 0, completions 1. Sam's seeded orientation completion predates the ledger, so it has no
  award row and Sam's balance is 0.
  Moosii 2026-10-13: identity (sysid 7481590244898220655, domain moosii, PG 15.8); pre-check no ledger, md5 `2121c7c6…`,
  0 duplicate groups, balances 171 over 6 users, 6 completions; dry run (rolled back) → ledger, md5 `10d3d5de…`,
  search_path `public, pg_temp`, balances 0, then live state unchanged (171); apply OK; verify: same structure as
  financial (SECURITY DEFINER, `search_path=public, pg_temp`, EXECUTE only service_role, trigger bound, 6 constraints,
  RLS + policy, grants, partial unique index), balances 0, ledger 0; `verify.sql` live (rolled back, a lesson flipped to
  activity inside the transaction, real check-in) all PASS; after: balances 0, ledger 0, completions 6.
  `database.types.ts` regenerated (adds `moosie_awards`; no bridge to drop).
- **112 — lock `"user".moosies` (F32) + own-row `"user"` INSERT + diagnostics pay once (F33)** — **APPLIED financial (2026-10-17) · APPLIED Moosii (2026-10-17).**
  BOTH PROJECTS, grants + one policy + trigger. `trigger_add_moosies()` (same name/ACL; hash-guarded 111 `10d3d5de…` → `09d509d0…`):
  a `kind='diagnostic'` questionnaire pays only on the user's first completion (later rows amount 0, ledger row kept),
  serialized by a per-(user, questionnaire) `pg_advisory_xact_lock`; check-ins pay every row; lessons/activities
  unchanged. `"user"`: table-level INSERT/UPDATE revoked from anon + authenticated; authenticated re-granted UPDATE on
  the 10 client-written columns and INSERT on the 4 onboarding columns (inventory in the file header: moosii-rn
  b744b4f, moosii-cms b99c82a, moosii-reader 337f0d6; no client writes moosies). Also closes self-writes of `role` /
  `can_review_editorial` / `can_approve_clinical`. Policy `"Enable insert for authenticated users only"`: `WITH CHECK
  (true)` → `(id = (SELECT auth.uid()))` (folded in 2026-10-17; RN's insert, `verify.tsx:95`, writes the session's own
  id; guarded: refuses if the policy is missing). No new objects → `database.types.ts` unchanged.
  Tested 2026-10-13 on the local PG 17 cluster from 111 (schema-only Moosii restore + 111): apply, re-run = no-op,
  `docs/drafts/112-moosies-lock/verify.sql` all PASS (diagnostic 7 → 0 → 0 with ledger rows, check-in 7 + 7,
  authenticated UPDATE of moosies / role / can_* / is_verified / email → 42501, each of the 10 columns → 1 row, app
  completion still +5); guard refuses a foreign trigger body with grants untouched; `npm test` with
  `MOOSIE_TEST_DB_URL` 227/227 (incl. a two-connection race: one diagnostic pays once).
  Amended 2026-10-17 (own-row INSERT), re-tested on the same cluster: amended file applied over the original 112, re-run
  = no-op, policy check `(id = ( SELECT auth.uid() AS uid))`; `verify.sql` all PASS incl. INSERT of another user's row
  → 42501 (RLS) and own row → 1 row (moosies 0, role user); negative control with the old `WITH CHECK (true)` → verify
  FAILs on that case; guards refuse a missing policy and a foreign trigger body, grants and policy untouched;
  `npm test` with `MOOSIE_TEST_DB_URL` 228/228.
  Financial 2026-10-17: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check md5 `10d3d5de…`, anon
  + authenticated table-level INSERT/UPDATE on `"user"`, INSERT policy `WITH CHECK (true)`, state 0 Moosies / 0 ledger /
  1 completion; dry run (rolled back) → md5 `09d509d0…`, search_path pinned, table UPDATE off, `moosies` off,
  `display_name` on, policy `(id = auth.uid())`, then live state unchanged; apply OK; verify: SECURITY DEFINER +
  `search_path=public, pg_temp`, EXECUTE only service_role, trigger bound; table-level INSERT/UPDATE: anon f/f,
  authenticated f/f, service_role t/t; authenticated column UPDATE = exactly the 10, column INSERT = exactly the 4, anon
  0 writable columns; policy `(id = ( SELECT auth.uid() AS uid))`; state unchanged. `verify.sql` live (rolled back): first
  run reported a FALSE fail on the own-row INSERT case — its caller was the first user by id, financial's super_admin,
  whom `user_self_insert` lets insert any row by design; verify.sql fixed to use a throwaway plain caller; re-run all
  PASS (diagnostic 7 → 0 → 0, check-in 7 + 7, 7 forbidden writes → 42501, 10 columns → 1 row, app completion +5,
  another user's row → 42501, own row → 1 row); after: 0 / 0 / 1, auth users 3, user rows 3.
  Moosii 2026-10-17: identity (sysid 7481590244898220655, domain moosii, PG 15.8); pre-check as financial (md5
  `10d3d5de…`, table-level INSERT/UPDATE for anon + authenticated, policy `WITH CHECK (true)`); state 24 Moosies / 4
  ledger rows / 2 completions (app activity since 111; two awarded completions were later deleted, their awards kept —
  balances = ledger sums for every user); dry run (rolled back) identical to financial, live state unchanged; apply OK;
  verify: structure identical to financial (md5 `09d509d0…`, SECURITY DEFINER, search_path pinned, EXECUTE service_role
  only, trigger bound, table-level writes off for anon/authenticated, 10 UPDATE + 4 INSERT columns, anon 0, policy
  `(id = auth.uid())`), 0 users whose balance ≠ ledger sum; `verify.sql` live (rolled back) all PASS; after: 24 / 4 / 2,
  auth users 6, user rows 6. No new objects → `database.types.ts` unchanged.
- **113 — activity follow-ups, slice 1 + F37 (no client deletes of `completed_items`)** — **APPLIED financial (2026-10-17) · APPLIED Moosii (2026-10-17).**
  BOTH PROJECTS, schema + 3 settings rows. F37: REVOKE DELETE + TRUNCATE on `completed_items` from anon/authenticated;
  DROP `completed_items_del` and the catch-all `user_or_super_admin_access` (its S/I/U duplicated by `_sel/_ins/_upd`;
  `is_admin()` includes super_admin). Client delete inventory 2026-10-17 (moosii-rn b744b4f, moosii-cms ba18ba5,
  moosii-reader 337f0d6): none. `lessons` gains `followup_after_days`, `verify_fact_key`, `verify_fact_value`
  (activity-only CHECK, pair CHECK, composite FK `fact_values` RESTRICT; the vocabulary is a table).
  `user_activity_followups` (status committed/done/skipped, 7 CHECKs, UNIQUE (user, lesson), RLS own/admin SELECT, no
  client writes). `app_settings` followup_max_asks 2 / followup_grace_days 14 / followup_verified_bonus 5 + CHECKs.
  `activity_followup_limits()` (SECURITY DEFINER). View `user_activity_followups_due` (security_invoker). Functions
  `activity_award`, `activity_finish`, `activity_followup_answer`, `resolve_activity_followups` (EXECUTE service_role
  only). Guards: 107 + 111 live; `completed_items_sel/_ins/_upd` present.
  Tested 2026-10-17 on the local PG 17 cluster (schema-only Moosii restore): applied over 111+112, re-run = no-op; the
  missing-policy guard refuses; a FRESH restore with 111 → 112 → 113 applies clean; `docs/drafts/113-activity-followups/
  verify.sql` all PASS on both; `npm test` with `MOOSIE_TEST_DB_URL` 256/256 (18 follow-up DB tests: each choice,
  pre-existing completion, idempotent finish, not_yet ×2 → out of the view, grace lapse, unpublished/archived hidden,
  auto-resolve committed + self-done, pre-commitment evidence ignored, seeded fact resolves with its id, did_it + bonus
  once each, client DELETE on completed_items → 42501, client writes to follow-ups → 42501).
  Financial 2026-10-17: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check: no follow-up table /
  lesson columns / settings, completed_items policies del/ins/sel/upd/ALL, client DELETE on; state 1 completion / 0
  Moosies / 0 ledger / 1 activity; dry run (rolled back) → table present, client DELETE off, 3 policies, limits (2,14),
  then live state unchanged; apply OK; verify: completed_items policies = ins/sel/upd, DELETE + TRUNCATE off for anon +
  authenticated (service_role on), 4 lesson constraints, 14 follow-up constraints, RLS + uaf_sel, follow-ups anon nothing /
  authenticated SELECT only, view security_invoker (anon no SELECT), the 4 functions EXECUTE service_role only and
  activity_followup_limits SECURITY DEFINER for authenticated + service_role, settings 14 / 2 / 5; `verify.sql` live
  (rolled back) all PASS; after: 1 completion / 0 / 0 / 0 follow-ups, auth users 3, lessons 12, fact keys 6.
  Moosii 2026-10-17: identity (sysid 7481590244898220655, domain moosii, PG 15.8); pre-check as financial; state 3 completions / 29 Moosies / 5 ledger / 0 activities (app activity since 112); dry run (rolled back) identical to financial, live state unchanged; apply OK; verify: structure identical to financial; balances = ledger sums for every user; `verify.sql` live (rolled back) all PASS; after: 3 / 29 / 5 / 0 follow-ups, auth users 6, lessons 154, fact keys 0. `database.types.ts` regenerated.
- **114 — follow-up config for "Set a Statement-Date Reminder"** — *** FINANCIAL ONLY *** — **APPLIED financial (2026-10-19).**
  Data, one row: lesson `d9f6e3b4-…` → `followup_after_days = 7`, `verify_fact_key = 'credit_utilization_band'`,
  `verify_fact_value = 'low'`. Refuses unless `app_settings.domain = 'financial'`, the lesson is that activity, the
  vocabulary has (credit_utilization_band, low), and its current settings are NULL or already these (drift → refuse).
  Tested 2026-10-17 on a throwaway local copy: domain moosii → RAISE; financial → applied (7, credit_utilization_band,
  low); re-run = no-op; drifted value (3) → RAISE, row untouched. Not applied on Moosii (it has no such lesson).
  Financial 2026-10-19: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check: the activity, published,
  three NULLs, no other lesson configured; dry run (rolled back) → (7, credit_utilization_band, low), then NULLs again;
  apply OK; verify: (7, credit_utilization_band, low), content md5 `8a6bdace…` unchanged, still published, segment
  `complete`, 5 cards `clinically_approved`, no other lesson configured; re-run = no-op.
- **115 — `activity_finish`: progress parity (F42) + "Did it" on a committed row (F44)** — **APPLIED financial (2026-10-19) · APPLIED Moosii (2026-10-19).**
  BOTH PROJECTS, one function. CREATE OR REPLACE (same signature / jsonb return → 113's service_role-only EXECUTE kept);
  hash-guarded 113 `686e0937…` → `a4676266…` (identical on both projects, 2026-10-19). F42: the new-row path upserts
  `user_lesson_progress {is_completed: true}` (ON CONFLICT (user_id, lesson_id) … WHERE not already true) in the same
  transaction. F44: `did_it` on an existing `committed` row → done / self / resolved_at now + `activity_did_it` once;
  every other repeat returns the row unchanged; skipped is final.
  Tested 2026-10-19 on the local PG 17 cluster (fresh restore + 111–114): apply, re-run = no-op, EXECUTE still
  service_role only; a foreign body → RAISE, body untouched; `docs/drafts/115-activity-finish/verify.sql` all PASS;
  `npm test` with `MOOSIE_TEST_DB_URL` 271/271 (later → did_it resolves + pays once, repeat pays 0, skipped final,
  later/not_for_me no-ops, status always returned, progress written once / pre-existing kept).
  Financial 2026-10-19: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check md5 `686e0937…`, EXECUTE
  service_role only, state 0 follow-ups / 1 progress / 1 completion / 0 ledger; dry run (rolled back) → `a4676266…`, grants
  intact, then `686e0937…` again; apply OK; verify: md5 `a4676266…`, EXECUTE service_role only; `verify.sql` live (rolled
  back) all PASS; after: 0 / 1 / 1 / 0, auth users 3, lessons 12.
  Moosii 2026-10-19: identity (sysid 7481590244898220655, domain moosii, PG 15.8); pre-check as financial (md5 `686e0937…`,
  service_role only), state 0 follow-ups / 10 progress / 3 completions / 5 ledger; dry run (rolled back) identical; apply
  OK; verify: md5 `a4676266…`, EXECUTE service_role only; `verify.sql` live (rolled back) all PASS; after: 0 / 10 / 3 / 5,
  auth users 6, lessons 154. No new objects → `database.types.ts` unchanged.
- **116 — "Put Your Buffer on Autopilot" becomes Sarah's verifiable activity** — *** FINANCIAL ONLY *** — **APPLIED financial (2026-10-23).**
  Data, one existing lesson (`e7fc45b6`, Building a Buffer, priority 200, unpublished; title / track / priority / topic /
  publish state unchanged): kind `activity`, followup_after_days 14, verify (has_emergency_buffer, 'true') — the stored
  vocabulary token — and the new description. Guards: domain; lesson present, unpublished, unarchived, in Building a
  Buffer, titled as expected; kind lesson/activity; vocabulary; drift. Content + images come from jobs afterwards
  (unapproved). Reworked 2026-10-23 (was: create a new lesson).
  Tested 2026-10-23 on a throwaway local copy: domain moosii → RAISE; published → RAISE; wrong track → RAISE; financial →
  applied (activity, 14, has_emergency_buffer, true, new description; title / priority 200 / unpublished unchanged;
  anchor 6d4502d2 untouched); re-run = no-op (row not rewritten); drifted value → RAISE, row untouched.
  Financial 2026-10-23: identity (sysid 7678069749886157684, domain financial, PG 17.6); pre-check: lesson, 200, unpublished,
  unarchived, Building a Buffer, NULL follow-up settings; other 11 lessons fingerprinted (`b22f6b2a…`); dry run (rolled back)
  → the intended row, then unchanged; apply OK; verify: (activity, 14, has_emergency_buffer, true, new description), title /
  track / priority 200 / topic / unpublished unchanged, other lessons' fingerprint identical; segment `3d1b3de6-…`.
  Then (jobs, not the migration): regen_segment_content whole_segment, plain_money, structure override, no quiz → 5 draft
  cards; 5 generate_sub_segment_image → 5 candidate images; nothing approved, lesson unpublished.
- **117 — structure block `activity_v1` (activities generate activity-shaped cards)** — **APPLIED financial (2026-10-26) · APPLIED Moosii (2026-10-26).**
  BOTH PROJECTS, data, one `prompt_blocks` row (structure / `activity_v1` / "Activity (v1)", active), text chosen by
  `app_settings.domain`: financial ends "No dollar amounts." (md5 `93d7ecf7…`), moosii without it (md5 `83e45c89…`); any
  other domain → RAISE, rolled back. ON CONFLICT (block_type, name) DO NOTHING. No schema change. Not referenced from
  `prompts`. Code: `src/lib/structureChoice.ts` (generate + regen apply it for kind activity when no explicit structure
  override, and so does the track batch's content units; lessons byte-identical).
  Tested 2026-10-24 on throwaway local copies: financial → one row, the financial text, md5 `93d7ecf7…` (equal to the
  brief's text hashed independently); moosii → md5 `83e45c89…`; domain `bogus` → RAISE, 0 rows; re-run after an edit →
  no-op, the edit kept.
  Financial 2026-10-26: identity (sysid 7678069749886157684, domain financial, PG 17.6, client UTF8); pre-check: no
  activity_v1, structure blocks = standard_arc only, other 5 blocks fingerprinted (`22a62667…`), no prompts row refers
  to it; dry run (rolled back) → the row, md5 `93d7ecf7…`, then 0 rows; apply OK; verify: one row structure / activity_v1 /
  "Activity (v1)", active, md5 `93d7ecf747db8c3ea0838f55067b6c72`, the financial text; other blocks' fingerprint
  identical; no prompts row refers to it.
  Moosii 2026-10-26: identity (sysid 7481590244898220655, domain moosii, PG 15.8, client UTF8); pre-check: no activity_v1,
  structure blocks = standard_arc + sturdy_6_card_arc, other 13 blocks fingerprinted (`39c41766…`), no prompts row refers
  to it; dry run (rolled back) → the row, md5 `83e45c89…`, then 0 rows; apply OK; verify: one row structure / activity_v1 /
  "Activity (v1)", active, md5 `83e45c890e58c2d1ca3dacdcd6affca0`, the Moosii text (no dollar sentence); other blocks'
  fingerprint identical; no prompts row refers to it.
- **118 — follow-up `verify_mode` (a commitment already at target is a self-report)** — **APPLIED financial (2026-11-07) · APPLIED Moosii (2026-11-07).**
  BOTH PROJECTS, schema + function + view. `user_activity_followups.verify_mode` text NOT NULL DEFAULT `'data'`,
  CHECK (`data`|`self`); backfill flips to `self` every row whose activity has no verify rule or whose member already
  carried the target value AT the commitment (`observed_at <= coalesce(committed_at, created_at)`); `activity_finish`
  (113's body otherwise unchanged) decides it once at creation — `data` only when the activity HAS a verify rule AND
  the member is not already at the target; `user_activity_followups_due` gains the column, appended last.
  WHY: since D6 an unchanged facts push writes no row, so a follow-up committed while its fact was already at target
  can never receive an observation dated after the commitment (`docs/api-contract.md` §8b, §10).
  DELIBERATELY NOT CHANGED: `resolve_activity_followups` — `verify_mode` is ADVISORY and does not gate verification, so a
  fact that genuinely moves away and back still verifies a `self` row (`resolved_by = 'data'`). Awards, asks/grace limits,
  `mlp_item_pool`, `user_mlp` and RLS untouched (the column rides the table's existing policy).
  MIGRATION BEFORE CODE: the backend selects `verify_mode` in `GET /activity-followups` and `.../recent`, so commit
  `1803e8d` was pushed only after BOTH projects were applied (a push deploys both services).
  Dry run 2026-11-06 on live financial inside `BEGIN … ROLLBACK`: compiles; column `is_nullable NO`, default `'data'::text`;
  0 backfill disagreements; view column appended last; `activity_finish` → `data` for `d9f6e3b4…` (Sam `credit_utilization_band`
  high, target low) and `self` for `e7fc45b6-1c6d…` (Sam `has_emergency_buffer` already true); nothing persisted.
  Financial 2026-11-07: identity (conn role `postgres.gwxeaygksankbncptlle`, sysid 7678069749886157684, domain financial,
  PG 17.6, client UTF8); pre-check: 113 live, no `verify_mode` column, 0 follow-up rows (so the backfill was a no-op —
  `UPDATE 0`), `activity_finish` still 113's (no `verify_mode`, has `activity:no_followup_configured`); apply OK
  (one transaction, the DROP CONSTRAINT IF EXISTS NOTICE is expected); verify: column text NOT NULL default `'data'::text`,
  CHECK `uaf_verify_mode_valid` present and biting (23514 on `verify_mode = 'guess'`), 0 backfill disagreements, due view
  columns end `… lapses_at, verify_mode` with `security_invoker=true`, `activity_finish` ACL `service_role=X` only
  (no anon/authenticated), and in rolled-back transactions `activity_finish` returned `data` for the statement-date
  reminder and `self` for the buffer activity. After rollback: 0 follow-up rows; Sam's only `completed_items` row is the
  protected orientation seed (`06eef3f3…`, 2026-09-10).
  Moosii 2026-11-07: identity (conn role `postgres.szhihepbqzbbmxybluql`, sysid 7481590244898220655, domain moosii,
  PG 15.8, client UTF8); pre-check: 113 live (`lessons.verify_fact_key` present), no `verify_mode` column, 0 follow-up
  rows and 0 activity lessons at all (so the backfill was a no-op — `UPDATE 0`), `activity_finish` still 113's; apply OK;
  verify: column text NOT NULL default `'data'::text`, CHECK `uaf_verify_mode_valid` present — a throwaway row in a
  rolled-back transaction took the `data` default, accepted `'self'` and raised 23514 on `'guess'` (it also has to satisfy
  113's `uaf_open_iff_committed` / `uaf_done_iff_resolved_by`, hence `done` + `resolved_at` + `resolved_by`); 0 backfill
  disagreements; due view columns end `… lapses_at, verify_mode` with `security_invoker=true`; `activity_finish` ACL
  `service_role=X` only. After rollback: 0 follow-up rows. Cross-check: `md5(prosrc)` of `activity_finish` is
  `f1808f31…` on BOTH projects. Step 5 of the file's VERIFICATION is financial-only by design — Moosii has no
  verify-configured activity (no activity lessons yet).
  `src/types/database.types.ts` regenerated from Moosii after the apply: exactly 4 added lines (`verify_mode` on the
  table's Row/Insert/Update and on the due view), nothing else drifted; no `(supabase as any)` bridge was needed.
- **119 — authored reason labels + `user_track_reasons_for_user` (why an item is in the plan)** — **APPLIED financial (2026-11-09) · APPLIED Moosii (2026-11-09).**
  BOTH PROJECTS, schema + data + one new function (F83; `docs/FINDINGS-plan-reasons.md`, `api-contract.md` §11).
  `fact_track_rules.reason_label` text **NOT NULL** (populated first) and `new_user_tracks.reason_label` text
  **NULLABLE**, both CHECK `btrim(...) <> '' AND ... !~ '[0-9]'` — a member-facing sentence that explains a banded
  fact must not carry a number either (invariants 3, 12). `user_track_reasons_for_user(uuid)` returns ONE ROW PER
  REASON (`default|fact|demographic|questionnaire|insight|manual`) for the tracks that are actually active; SECURITY
  INVOKER, EXECUTE service_role only (the 094 rule), because `user_track_activations` is RLS-on with no policy and the
  reasons cannot be assembled client-side.
  WHY A COLUMN ON `new_user_tracks`, NOT A `kind → label` LOOKUP: the default arm's reason is per-TRACK. Moosii has 12
  `new_user_tracks` rows, financial 1; a lookup keyed by kind could hold only one sentence for the whole arm. WHY
  NULLABLE THERE: financial's single default track has authored copy, Moosii's 12 are parenting copy authored
  separately (Michelle) — they stay NULL, `GET /plan` returns `label: null`, and there is NO fallback text in code.
  ⚠ **THE FROZEN ALGORITHM IS NOT TOUCHED** (invariant 1): nothing here changes `generateFullMLP`, `computeUserMlp`,
  `user_active_tracks_for_user` or `mlp_item_pool`. The new function CALLS the active-tracks function and joins to it,
  so no reason row can add or remove a track. Both PRE-CHECK and VERIFICATION record `md5(prosrc)` of
  `user_active_tracks_for_user` and the apply is only accepted if they MATCH.
  MIGRATION BEFORE CODE: `GET /plan` reads `reason_label` and calls the new function, so the code commits were
  pushed only after BOTH projects were applied (a push deploys both services).
  Labels (Mark 2026-11-09): credit high "Because your cards are close to their limits"; credit moderate "Because your
  card balances are climbing"; buffer false "Because there isn't much set aside for surprises yet"; direct deposit
  false "Because we don't see a regular paycheck coming in"; new subscription "Because a new subscription showed up";
  `saving_for_home` "Because you're saving toward a home" and `wants_debt_payoff_plan` "Because you want a plan for
  paying down debt" (both proposed by Claude, approved; US spelling fixed in `13c83fe`); default track Getting
  Oriented "A starting point for everyone".
  Dry run 2026-11-07 on live financial inside `BEGIN … ROLLBACK`: compiles; nullability as intended; 7 labels + the
  default sentence; CHECK raised 23514 on a label containing `30%`; reasons for Sam and Sarah exactly as expected;
  0 orphan reasons; `md5(prosrc)` of the active-tracks function unchanged; grants service_role only; and after the
  rollback 0 `reason_label` columns and no function.
  Financial 2026-11-09: identity (conn role `postgres.gwxeaygksankbncptlle`, sysid 7678069749886157684, domain
  financial, PG 17.6, client UTF8); pre-check: both columns free, function free, 7 fact rules + 1 default track to
  cover, `user_track_activations` and `user_mlp_data` present, `uat_md5` **fdcb7204…**; apply OK (one transaction,
  `UPDATE 1` × 8, the two DROP CONSTRAINT IF EXISTS NOTICEs are expected); verify: `fact_track_rules.reason_label`
  is_nullable NO / `new_user_tracks.reason_label` YES, both CHECKs present and BITING (23514 for `'...30% utilized'`
  and for `'   '`, both rolled back), 0 rules without copy, all 8 labels read back verbatim, function ACL
  `service_role=X` only, `uat_md5` **fdcb7204… — IDENTICAL to pre-check**; and against live rows:
  Sam → Credit Health / fact / "Because your cards are close to their limits" / `credit_utilization_band=high`
  (estimated) + Getting Oriented / default / "A starting point for everyone"; Sarah → Building a Buffer / fact /
  "Because there isn't much set aside for surprises yet" / `has_emergency_buffer=false` (derived) + the same default;
  0 orphan reasons and 0 unexplained active tracks for both; an unknown user returns 0 rows, not an error.
  Moosii 2026-11-09: identity (conn role `postgres.szhihepbqzbbmxybluql`, sysid 7481590244898220655, domain moosii,
  PG 15.8, client UTF8); pre-check: both columns free, function free, **0 fact rules and 12 default tracks** (no
  Getting Oriented track here, so every populate UPDATE is a no-op — `UPDATE 0` × 8), prerequisites present,
  `uat_md5` **fdcb7204…** (identical to financial's — the fn + view pair of 037 is in sync across projects);
  apply OK; verify: nullability NO / YES as on financial, both CHECKs present and the `new_user_tracks` one BITING
  (23514 for `'Track number 2'` and for `'  '`, both rolled back — `fact_track_rules` is empty here so only that
  half runs), **12 of 12 `new_user_tracks` rows `reason_label` NULL by design** (Moosii's parenting copy is a
  separate content task), 0 fact rules without copy, function ACL `service_role=X` only, `uat_md5`
  **fdcb7204… — IDENTICAL to pre-check**; and against a live user with a `"user"` row (`05184e2a…`): 12 active
  tracks → 12 `default` reasons, every label NULL, 0 orphan reasons and 0 unexplained tracks; unknown user 0 rows.
  NOTED, not caused by 119: Moosii has **13 users with `user_mlp` rows but only 6 with a `public."user"` row**, so
  the other 7 resolve to 0 active tracks today — their stored plans are stale and a rebuild would empty them. That
  is the empty-plan gap in `docs/FINDINGS-plan-reasons.md` §1 / item (i), now measured. For such a user `GET /plan`
  returns the stale items with `why: null` and empty `reasons` — honest, and no error.
- **120 — `activity_finish`: "Not for me" abandons a committed row (R15), AND the migration-115 restore** — **APPLIED financial (2026-11-10) · APPLIED Moosii (2026-11-10).**
  BOTH PROJECTS, one function. R15: `not_for_me` on an existing **committed** row sets `skipped`,
  `resolved_at = now()`, pays nothing and returns the updated row (`created: false`, `awarded: 0`); it leaves the due
  view at once. `resolved_by` stays **NULL**, not `'self'` — `uaf_done_iff_resolved_by CHECK ((status = 'done') =
  (resolved_by IS NOT NULL))` permits it only on a `done` row (23514 otherwise), and a FIRST-call `not_for_me` writes
  NULL too, so both paths produce an identical row (Mark approved keeping the constraint, 2026-11-10).
  ⚠ **IT ALSO REPAIRS A REGRESSION MIGRATION 118 SHIPPED.** 118 rebuilt `activity_finish` from **113's** body
  instead of the then-live **115's**, and 118's pre-check tested `prosrc LIKE '%activity:no_followup_configured%'` —
  a string present in 115's body too — so the rebase error passed unnoticed. Live on BOTH projects from 2026-11-07
  (md5 `f1808f31…`) this dropped: **F42** the `user_lesson_progress {is_completed:true}` upsert; **F44** `did_it` on a
  committed row resolving to done/self and paying `activity_did_it` once (it became a no-op, `awarded: 0`); and the
  **`FOR UPDATE`** row lock. `docs/api-contract.md` §10 documented 115 throughout, so the contract was right and the
  database wrong. 120 re-bases on 115's EXACT body, re-applies 118's `verify_mode` on top and adds R15 — one
  statement, so all four land together.
  **LESSON (why 118's guard was not enough):** a `LIKE` drift check is not a version check. 115 guarded on an exact
  md5; 120 does too, and its guard RAISEs a NOTICE NAMING the body it matched (`f1808f31…` = the regressed 118 body,
  `a4676266…` = 115's, `686e0937…` = 113's → refuse). Any future replacement of this function must do the same.
  UNCHANGED: awards, `resolve_activity_followups`, asks/grace limits, the due view, `mlp_item_pool`, `user_mlp`
  (invariants 1, 8), RLS. No new objects → `database.types.ts` unchanged.
  SECOND SURFACE: the reader never sends `not_for_me` on a committed row — `ActivityEndCard.tsx` returns early when a
  row exists and renders only "I did it" for a `committed` one. R15 is a backend capability with no client surface
  yet; exposing "changed my mind" is reader/RN work.
  Dry run 2026-11-10 on live financial inside `BEGIN … ROLLBACK`: guard matched the regressed 118 body and said so;
  all seven scenarios green; after the rollback 0 follow-ups for Sam and the body md5 back to `f1808f31…`.
  Financial 2026-11-10: identity (conn role `postgres.gwxeaygksankbncptlle`, sysid 7678069749886157684, domain
  financial, PG 17.6); pre-check: md5 `f1808f31…` with has_f42/has_f44/has_lock all `f` (the regression), EXECUTE
  anon/authenticated false + service_role true, 0 follow-ups for Sam; apply OK (the guard NOTICE named the matched
  body); verify: markers f42/f44/FOR UPDATE/R15/verify_mode all `t`, new md5 **`8274975e…`**, privileges unchanged
  (anon/authenticated false, service_role true), and the behaviour suite on Sam + `d9f6e3b4…`, each scenario in its
  own rolled-back transaction — (a) `later` → `not_for_me` gives `skipped` / `resolved_by` NULL / `resolved_at` set /
  `created false` / `awarded 0` and **0 due rows**; (b) a repeat `not_for_me` is a no-op and a `did_it` AFTER the
  abandon leaves it `skipped` / `awarded 0` (skipped is final); (c) **F44 restored** — `later` → `did_it` gives
  `done` / `self` / `awarded 5` (= `lessons.points`) and a second `did_it` pays 0; (d) **F42 restored** —
  `user_lesson_progress` goes from 0 rows to `is_completed true`; (e) `verify_mode` still `data` for the
  statement-date reminder and `self` for the buffer activity; (f) a first-call `not_for_me` is unchanged
  (`skipped` / NULL / `created true` / `awarded 0`). After every rollback Sam was back to 0 follow-ups.
  Moosii 2026-11-10: identity (conn role `postgres.szhihepbqzbbmxybluql`, sysid 7481590244898220655, domain
  moosii, PG 15.8); pre-check: the SAME regressed body, md5 `f1808f31…` with has_f42/has_f44/has_lock all `f`,
  EXECUTE anon/authenticated false + service_role true; apply OK (guard NOTICE named the matched body); verify:
  markers all `t`, new md5 **`8274975e…`** — **byte-identical to financial's**, so the two projects match again
  (invariant 4), privileges unchanged.
  Moosii now HAS an activity (`eed6fa04…` "A short meditation", published, `followup_after_days` 1, no verify
  rule, 5 points) and 2 follow-ups, created SINCE the 119 apply — so the behaviour suite ran here too, against
  real rows, each scenario in its own rolled-back transaction: (a) `not_for_me` on the real `committed` row gives
  `skipped` / `resolved_by` NULL / `resolved_at` set / `created false` / `awarded 0` and **0 due rows**; a repeat
  is a no-op and a `did_it` after it stays `skipped` / 0; (c) **F44** — `did_it` on that row gives `done` / `self`
  / `awarded 5` and a second pays 0; (d) **F42** — on the new-row path for a user with no follow-up,
  `user_lesson_progress` goes 0 rows → `is_completed true`, and `verify_mode` is `self` (the activity has no
  verify rule, per 118's rule). After the rollbacks both original follow-ups were untouched and the test user had
  0 progress rows.
  ⚠ **RESIDUAL DAMAGE, NOT repaired by 120** (120 only fixes the function; F42 fires on the NEW-row path):
  BOTH Moosii follow-ups were created while the regressed body was live, so both have a `completed_items` row but
  **NO `user_lesson_progress` row** — 2 real users whose "A short meditation" will not read as completed on the
  progress surface. The fix is a 2-row data repair (insert `user_lesson_progress {is_completed:true}` for those
  (user, lesson) pairs); it writes live user data, so it waits for its own go. Financial has no such rows: its
  only follow-up from the window was reset away.
- **125 — prompts lockdown: the open INSERT policy goes, one ACTIVE row per `prompt_type`** — **APPLIED financial (2026-11-13) · APPLIED Moosii (2026-11-13).**
  BOTH PROJECTS, same policy and same data shape. `public.prompts` carried a legacy
  `"Enable insert for authenticated users only"` INSERT TO authenticated **WITH CHECK (true)**. There is no UPDATE
  and no DELETE policy, so a client could never change an existing row — but ANY signed-in user could INSERT one,
  and six generation paths pick their row by `prompt_type` + `is_active` + `.single()`
  (`generateLessons.ts:50-54`, `generateQuiz.ts:51-55`, `generateQuestionnaire.ts:62-66`, `reviewLesson.ts:115-119`,
  `coverageAudit.ts:65-69`, `classifyUpdate.ts:49-53`). PostgREST `.single()` errors on zero OR >1 rows, so a second
  active row of a type is never silently substituted — it makes the query FAIL, i.e. one INSERT of
  `{prompt_type:'classify_update', is_active:true}` takes `/classify-update` down for every app user, and the same
  trick kills lesson/quiz/questionnaire generation, the reviewer or the coverage audit. Source: `docs/FINDINGS-roles.md` §6.
  125 drops that policy (no `IF EXISTS` — the pre-check asserts exactly one INSERT policy and that its name is the
  expected one, so a rename or a prior drop stops the file), and adds
  `prompts_one_active_per_type UNIQUE (prompt_type) WHERE is_active AND prompt_type <> 'segment'` so the invariant
  those six calls depend on is structural. **Segment rows are exempt on purpose**: segment content selects by explicit
  `prompts.id` (`generateSegmentContent.ts:50-55`), so many active segment rows are correct — that is the tone library
  (financial 1 of 1 active, Moosii 9 of 10). A NULL `prompt_type` is excluded by the predicate (0 such rows on either
  project).
  UNCHANGED, deliberately: both SELECT policies (`prompts_sel` is still `USING (true)` TO public, so anon can read
  every `system_message` — a separate decision), the other 17 tables carrying `INSERT … WITH CHECK (true)`
  (`docs/rls-sweep.md`), the missing `is_active` filter on `GET /tones` (`src/routes/tones.ts:64-67`), and all code.
  The backend writes `prompts` with the SERVICE ROLE (`/tones`, `/questionnaire-prompt`), which bypasses RLS, so no
  backend or CMS path loses a write it had. No new objects in `database.types.ts` (a policy and an index are not typed).
  Dry run 2026-11-13 on live financial inside `BEGIN … ROLLBACK`: pre-check, DROP POLICY, CREATE INDEX and VERIFY all
  green, then rolled back.
  Financial 2026-11-13: identity (host `aws-0-ca-central-1.pooler.supabase.com`, conn role
  `postgres.gwxeaygksankbncptlle`, sysid 7678069749886157684, domain financial); pre-check printed the policy name
  `'Enable insert for authenticated users only'` and **7 active non-segment rows, all unique per type**
  (`coverage_audit`, `lesson`, `questionnaire`, `quiz`, `review_best_practices`, `review_doc_grounded`,
  `review_factual_smell` — financial has no `classify_update` row); apply OK; verify in a FRESH session: `pg_policies`
  shows **no INSERT policy** and the 2 SELECT policies intact, `pg_indexes` shows
  `CREATE UNIQUE INDEX prompts_one_active_per_type ON public.prompts USING btree (prompt_type) WHERE (is_active AND (prompt_type <> 'segment'::text))`,
  8 prompt rows unchanged.
  Moosii 2026-11-13: dry run with ROLLBACK green first; identity (host `aws-0-us-east-1.pooler.supabase.com`, conn
  role `postgres.szhihepbqzbbmxybluql`, sysid 7481590244898220655, domain moosii); pre-check printed the SAME policy
  name and **8 active non-segment rows, all unique per type** (the 7 financial ones plus `classify_update`, which
  financial has no row for); apply OK; verify in a FRESH session: no INSERT policy, the 2 SELECT policies intact, the
  index definition **byte-identical to financial's**, 18 prompt rows / 17 active / **9 active segment rows** — the
  tone library, exempt by the predicate and the reason `prompt_type <> 'segment'` is in it. The two projects match
  again (invariant 4).

- **126 — approvals gating slice 1: `can_publish`, a structural publish precondition, super_admin-only archival** — **APPLIED financial (2026-11-14) · APPLIED Moosii (2026-11-14).**
  BOTH PROJECTS. Seven changes in one transaction: (1) `"user".can_publish` boolean NOT NULL DEFAULT false,
  set true for `role='super_admin'`, plus `CHECK (role IN ('user','admin','super_admin'))`;
  (2) `DROP TYPE public.role` — orphaned (no column, no code) and MISLABELLED (`'super'`, not `'super_admin'`,
  so anything adopting it would have broken the admin gate); (3) `DROP TABLE users_internal` — empty on both
  projects and read by nothing (`jwtAuth.ts:7`); the local checkouts name it ONLY in their generated
  `database.types.ts`, and `moosii-cms/TODO.md:47` already asked for the drop; (4) `quiz_questions.answer_status`
  DEFAULT `'approved'` → `'pending'`, no backfill; (5) `set_lesson_published` re-based on 068's body behind an
  EXACT md5 guard; (6) a `lessons` BEFORE INSERT OR UPDATE OF `is_published` trigger; (7) `tracks` + `lessons`
  BEFORE UPDATE OF `archived_at` triggers that gate on super_admin and audit into `content_approvals`.
  **ONE definition of "publishable"** — `lesson_publish_blocker(uuid)` returns NULL or the HINT — shared by the
  RPC and the trigger, because 118/115 and the 2026-11-11 rebuild-trigger defect were both two copies of one
  rule drifting apart.
  **Publish** now needs `can_publish` AND ≥1 segment AND every segment `seg_status='complete'` AND no
  `quiz_questions` on those segments with `answer_status <> 'approved'` AND neither the lesson nor its track
  archived. **Unpublish** needs `can_publish` OR `can_approve_clinical`, and re-checks no content.
  HINTs, all ERRCODE `check_violation` (23514), the `content_edit_policy_guard` pattern: `publish_not_permitted`,
  `unpublish_not_permitted`, `publish_not_approved`, `publish_quiz_pending`, `publish_archived`,
  `archive_not_permitted`.
  **Capability is checked by exactly ONE of the two points, never both**: the backend calls the RPC under the
  service role where `auth.uid()` is NULL and the actor is `p_actor_id`, so the RPC checks it and the trigger
  skips it; a Supabase-direct UPDATE has a real `auth.uid()` and no `p_actor_id`, so the trigger checks it. The
  CONTENT rules are checked by both, but the RPC checks them BEFORE its UPDATE, so the trigger is a no-op on
  that path, not a second refusal.
  `content_approvals`: `action` gains `archive`/`unarchive`, `entity_type` gains `track`, and `actor_id` is
  relaxed to nullable with `CHECK (actor_id IS NOT NULL OR action IN ('archive','unarchive'))` — invariant 7's
  guarantee is preserved exactly where it already applied, and a no-JWT archive (psql, SQL editor) is admitted
  explicitly with `actor_role='service'`.
  NOTHING IS REWRITTEN but `"user".can_publish`: every check runs only on a `false→true` transition, so the
  5 Moosii published lessons with pending quiz questions and the 4 published under archived tracks stay
  published. VERIFY asserts the counts before and after.
  **Local harness `docs/drafts/126-publish-gating/`** (PG 17 cluster from a read-only Moosii schema dump;
  restored schema verified identical to live — `set_lesson_published` `d418d1eb…`, `user_active_tracks_for_user`
  `fdcb7204…`, 355 policies). 32 cases green: every refusal HINT, both happy paths, publish/unpublish through
  BOTH the RPC and the direct path, an unknown id still `{found:false}`, a NULL actor still 22004, a lesson
  cannot be INSERTed already published, super_admin archive OK + audited, plain-admin and clinical-admin archive
  refused, no-JWT archive allowed and audited with a NULL actor, and a re-apply refused by the md5 guard.
  The suite caught a real defect in the first draft: `SELECT true INTO v_found` is NULL when no row matches, so
  an unknown lesson was reported `publish_not_approved` instead of `not_found` — fixed with `IF NOT FOUND`.
  Financial 2026-11-14: dry run with ROLLBACK green first; identity (host `aws-0-ca-central-1.pooler.supabase.com`,
  conn role `postgres.gwxeaygksankbncptlle`, sysid 7678069749886157684, domain financial); pre-check matched
  md5 `d418d1eb…`, 1 super_admin, 10 published+unarchived lessons of which 0 with a pending quiz; apply OK;
  verify in a FRESH session — `super_admin` 1/1 with `can_publish`, `users_internal` and `public.role` gone, quiz
  default `'pending'`, all three triggers present, `content_approvals` carrying the new `content_approvals_actor_required`
  CHECK, 10 published lessons unchanged, and the new body md5 **`4476a4ba64abf655b01a812b71d3f269`** —
  byte-identical to the harness. **Any future replacement of this function must guard on `4476a4ba…`.**
  Moosii 2026-11-14: dry run with ROLLBACK green first; identity (host `aws-0-us-east-1.pooler.supabase.com`,
  conn role `postgres.szhihepbqzbbmxybluql`, sysid 7481590244898220655, domain moosii); pre-check matched the
  SAME md5 `d418d1eb…`, **2 super_admins**, 11 published+unarchived lessons of which **5 carry a pending quiz
  question**; apply OK; verify in a FRESH session — 2/2 super_admins have `can_publish` and the **2 plain admins
  have none**, `users_internal` and `public.role` gone, quiz default `'pending'`, all 3 triggers present, the 11
  published lessons unchanged WITH their 5 pending quizzes, and body md5 **`4476a4ba…`** — byte-identical to
  financial's and to the harness, so the two projects match (invariant 4).
  ⚠ **Those 5 Moosii lessons are now one-way**: they stay published, but unpublishing any of them means it
  cannot be re-published until its quiz question is approved (`publish_quiz_pending`). Same for the 4 published
  lessons under archived tracks (`publish_archived`). Mark accepted this on 2026-11-13/14.
  ⚠ **The 2 plain admins lost publish and archive** on Moosii. Granting `can_publish` is a one-row UPDATE per
  user; archival is super_admin only by decision.
  `database.types.ts` regenerated from Moosii after this apply: `can_publish` on `user`, `users_internal` and the
  `role` enum gone, `lesson_publish_blocker` / `user_can_publish` / `user_can_unpublish` added
  (9 insertions, 29 deletions; `npx tsc --noEmit` clean, `npm test` 321/283 pass/0 fail/38 skipped).
  FOLLOW-UP, not in this slice: the routes still surface a refusal as **500 `db_error`** until slice 2 maps the
  HINT to 403/409.

- **127 — test accounts: `is_test_account`, a two-depth reset, and an audit of both** — **APPLIED financial (2026-11-18) · APPLIED Moosii (2026-11-18).**
  BOTH PROJECTS. Seven parts in one transaction: (a) `"user".is_test_account` boolean NOT NULL DEFAULT false,
  deliberately **UNGRANTED** — 112 revoked table-level INSERT/UPDATE from anon/authenticated and granted exactly
  4 INSERT / 10 UPDATE columns, so a NEW column is unwritable by a client and a self-write is refused 42501
  before any policy runs; (b) `test_account_flag_guard()` + a BEFORE UPDATE **OF is_test_account** trigger that
  raises `test_account_not_permitted` (23514) when `auth.uid()` is non-NULL and not super_admin; (c)
  `test_account_events` — append-only audit (`flag`/`unflag`/`reset_activity`/`reset_full`, actor, jsonb detail),
  RLS on, no client write grant, one super_admin SELECT policy; (d) `set_test_account(p_user, p_flag, p_actor)`
  and (e) `reset_test_account(p_user, p_depth, p_actor)`, both SECURITY DEFINER with a pinned `search_path` and
  EXECUTE for `service_role` only (094); (f) `onboarding_complete` SET NOT NULL; (g) a seed step flagging the two
  known CMS accounts, `actor_role='migration'`.
  **RLS is NOT one of the three guards.** The live UPDATE policy on `"user"` is a single `user_self_update` whose
  qual is `(id = auth.uid()) OR is_super_admin() OR (auth.role() = 'service_role')`, and policies OR together — so
  RLS alone permits an account to write its own row. The guards are PRIVILEGE (no column grant), TRIGGER, and the
  TS route check; the migration header records this.
  **`reset_test_account` depths**: `activity` wipes what the parent DID (the classify subtree by user_id and by
  child_id, `child_milestones`, the activity tables via a `to_regclass` + `format()` loop that handles
  `starred_items."user id"` and reports `quiz_user_progress` as `skipped_no_user_column`, `user_facts` where
  `source IN ('derived','manual')`, and zeroes `moosies` — 111's award trigger fires on INSERT only and nothing
  reverses it on DELETE); `full` additionally wipes onboarding, `user_facts` where `source IN ('platform_api',
  'estimated')`, `children`, and resets the profile columns. **Never touched at either depth:** the user row's
  identity, `role`, capabilities, or `user_facts` where `source='seed'` (the demo outcome story).
  **RE-RUNNABLE**, unlike 126 — every step is IF NOT EXISTS / DROP IF EXISTS + CREATE, the seed is idempotent
  (`changed:false`, no second audit row), and VERIFY passes on a second run.
  **Local harness `docs/drafts/127-test-accounts/`** (PG 17 cluster from a read-only Moosii schema dump; the
  fidelity gate is the grants on `"user"` — `authenticated` table UPDATE/INSERT `f`/`f`, column INSERT 4 /
  UPDATE 10 — plus 354 policies). The behaviour suite is a node test file
  (`src/lib/__tests__/testAccounts.db.test.ts`, skips without `MOOSIE_TEST_DB_URL`), 14 cases green.
  **It caught a real defect in the first draft**: the full reset set `birth_date = NULL`, but `"user".birth_date`
  is NOT NULL DEFAULT `now()` on both projects, so a full reset would have raised **23502 on every real account**.
  Fixed with `SET col = DEFAULT` for the columns that have one. An empty table would have hidden it.
  Two harness defects of my own, now encoded in its README: Supabase's `ALTER DEFAULT PRIVILEGES` must be applied
  AFTER the restore (before it they grant ALL on every restored table and destroy fidelity), and every expected
  failure needs a SAVEPOINT — a raised exception aborts the transaction and the next statement returns 25P02,
  which carries no HINT, making five *correct* refusals look broken.
  Financial 2026-11-18: identity confirmed read-only first (sysid 7678069749886157684, domain financial, PG 17.6);
  pre-check 3 users / 0 `onboarding_complete` NULLs / 0 true / 3 false, **1 of the 2** seed accounts present, 0
  missing an `auth.users` row, 360 policies; apply OK, `127 SEED: flagged 1`, `127 VERIFY OK`; post-apply
  verification (`docs/drafts/127-test-accounts/verify-live.sql`, read-only) green on all 7 sections — flag
  ungranted f/f/f, 112's grants still 4/10 with no table grant, the trigger column-scoped, the audit table RLS-on
  and write-closed with exactly 1 policy, all 3 functions SECURITY DEFINER + service_role-only,
  `onboarding_complete` NOT NULL, 1 flagged with 1 `flag`/`migration` event and none outside the seed list, and
  **0 reset events** — nothing was reset by the apply.
  ⚠ **`public."user"` is shared infra** (invariant 4): CMS login reads `role`, app onboarding reads the profile.
  Both surfaces are checked after each apply.
  Moosii 2026-11-18: identity confirmed read-only first (sysid 7481590244898220655, domain moosii, **PG 15.8** —
  the harness is PG 17, so the file was re-checked for anything newer than 15; it uses none); pre-check 10 users /
  0 NULLs / **7 true** / 3 false, **2 of the 2** seed accounts present, 0 missing an `auth.users` row, 354
  policies; apply OK, `127 SEED: flagged 2`, `127 VERIFY OK`; verify-live.sql green on all 7 sections, identical
  in shape to financial's — 2 flagged, 2 `flag`/`migration` events, none outside the seed list, 0 reset events,
  and the live data untouched (14 `completed_items`, 358 `children`, 96 moosies). The two projects now match
  (invariant 4).
  ⚠ The `SET NOT NULL` rewrote no row on either project: both had 0 `onboarding_complete` NULLs already. On
  Moosii 7 of the 10 users are onboarded, so a cold start there exercises the RESUMED path; financial's 3 are
  all `false`, so it exercises fresh onboarding.
  FOLLOW-UP, not in this file: the routes (`GET /users/test-accounts`, `PATCH /users/:id/test-account`,
  `POST /users/:id/reset`), `api-contract.md` §12 and the route tests are a separate commit, held; and
  moosii-rn's `onboarding_complete ?? true` coercion is a separate prompt in the app repo.

- **128 — catalog modes: one global mode over a grouped track catalog** — **APPLIED financial (2026-11-19) · APPLIED Moosii (2026-11-20).**
  BOTH PROJECTS, DIFFERENT BACKFILL (branched on `app_settings.domain`). `tracks` gains `test_group`
  (`live` | `mem` | `mdm` | `legacy`, NOT NULL) and `mode_archived`; an append-only
  `catalog_mode_switches` log whose latest row **by `seq`** IS the current mode; a BEFORE INSERT
  default and a BEFORE UPDATE OF archived_at manual-archive trigger on `tracks` (the CMS writes that
  table directly — invariant 4); the same-group rule over all five questionnaire→track paths, as
  statement-level AFTER triggers calling one whole-graph `assert_no_cross_group_links()`; and
  `switch_catalog_mode` / `set_track_group`, SECURITY DEFINER + pinned `search_path` +
  service_role-only EXECUTE (094).
  **NOT an MLP change** (invariant 1): archival is already the single filter plan selection honours
  (invariant 6, 045/046, preserved by 074), so a switch is a bulk archive/unarchive plus one
  `scope:all` rebuild. `mode_archived` is what makes it reversible — it records WHO archived a
  track, so a switch back never resurrects something a human shelved. Two CHECKs keep that honest
  (`mode_archived ⇒ archived_at IS NOT NULL`, `mode_archived ⇒ test_group <> 'legacy'`).
  ⚠ **Trigger order on `tracks` is load-bearing and asserted in VERIFY**: alphabetical, so
  `tracks_archive_guard_trg` (126) gets first refusal and writes its audit row before
  `tracks_mode_archived_sync_trg` normalises the flag. Renaming either reorders them.
  **RE-RUNNABLE** — all DDL is IF NOT EXISTS / DROP IF EXISTS + CREATE, the backfill only touches
  rows whose `test_group` is still NULL, and the seed log row is written only when the log is empty.
  Proven by a second apply in the harness.
  **Local harness `docs/drafts/128-catalog-modes/`** (PG 17 cluster from a read-only Moosii schema
  dump; nine steps: 127 → fixture → 128 → re-apply → 14 behaviour tests
  (`src/lib/__tests__/catalogModes.db.test.ts`) → an undo rehearsal that rolls back). The fixture
  reproduces the ONE real cross-group link, so the harness proves the backfill RESOLVES it rather
  than that a clean graph stays clean.
  **It caught three defects, all invisible on paper**: (1) `current_catalog_mode()` was missing its
  094 revoke/grant and was therefore callable with the anon key through PostgREST — 128's own VERIFY
  failed the apply and named it; (2) the log ordered by `switched_at`, which is the TRANSACTION
  timestamp, so two switches in one transaction tied and the tie-break fell to a random uuid, making
  "the current mode" non-deterministic (a test that passed and failed on alternate runs) — fixed
  with a `seq` identity column; (3) the undo revealed tracks archived BEFORE 128 existed, because it
  looked for `mode_archived` — which the backfill sets on the already-archived `mooselist` rows
  without touching their `archived_at`. The undo now reverses the two id sets the seed row names
  (`backfill_archived_ids` / `backfill_unarchived_ids`) and nothing else.
  Financial 2026-11-19: identity confirmed read-only first (sysid 7678069749886157684, domain
  financial, PG 17.6); pre-apply 7 tracks all active, 0 questionnaires, 126's guard present, 128 not
  applied, `content_approvals` 47 rows (2 `track`); apply OK —
  `128 VERIFY OK: domain=financial mode=live — groups live 7, mem 0, mdm 0, legacy 0 (0 archived,
  0 unarchived by the backfill); cross-group links 0`. Post-apply read-only verification: all 7
  tracks `live` and active, `mode_archived` 0 everywhere, one seed log row (`live`, actor_role
  `migration`, both id lists `[]`), `content_approvals` **still 47** — the apply archived nothing and
  wrote no audit row — all 7 functions SECURITY DEFINER with anon/authenticated `f` and service_role
  `t`, and the five `tracks` triggers in the required alphabetical order.
  **Post-apply `scope:all` rebuild** (amendment, Mark 2026-11-19): job
  `cd782ee9-6a21-47c8-99a7-10022c14404e`, **succeeded** in 1.6 s — 3 users processed, 3 succeeded, 0
  failed. Enqueued through `POST /jobs` with `FINANCIAL_INTERNAL_API_KEY`; the coalesced
  `enqueueRebuildAllIfIdle` route (`POST /mlp/rebuild-all`) needs an admin JWT, and with no rebuild
  in flight the two produce the same single job.
  Moosii 2026-11-20: identity confirmed read-only first (sysid 7481590244898220655, domain moosii,
  **PG 15.8** — the harness is PG 17, so the file was re-checked for anything newer than 15; it uses
  none); pre-apply 70 tracks / 16 active / 30 `mooselist` (0 of them active), 126's guard present,
  128 absent, `content_approvals` 75 rows (5 `track`). Apply OK —
  `128 VERIFY OK: domain=moosii mode=mem — groups live 30, mem 2, mdm 0, legacy 38 (15 archived,
  1 unarchived by the backfill); cross-group links 0`.
  ⚠ **DEVIATION from the measurement, approved (Mark, 2026-11-20): `legacy` is 38, not the measured
  37.** Cause: `test1120` (`b8147f76-12bb-4012-8a87-e18d715ae013`), created and archived through the
  CMS on 2026-11-20 12:12 between the measurement and the apply — one `archive` row with
  `actor_role='authenticated'`, i.e. 126's guard on the CMS path. Being already archived and not
  `mooselist`, the backfill only LABELLED it: no `archived_at` change, no audit row, no effect on any
  plan. It also explains the two other pre-apply deltas (70 tracks not 69, `content_approvals` 75 not
  74). Everything else matched exactly.
  Post-apply read-only verification: **30 `live`** (0 active, all 30 `mode_archived` — the switcher
  owns their pre-existing archival), **2 `mem`** (both visible: `New Parents` and the join-in),
  **38 `legacy`** (0 active, 0 `mode_archived`); active tracks **16 → 2**; mode `mem`;
  `content_approvals` **75 → 91 (+16)** = 15 `archive` + 1 `unarchive`, every one actor NULL /
  `actor_role='service'`; the seed log row's `backfill_archived_ids` holds 15 ids and **matches the
  rows that actually got an `archive` audit row exactly (0 mismatch)**, `backfill_unarchived_ids` is
  the join-in alone; the join-in is `mem` + visible + `mode_archived=false`; all 7 functions
  SECURITY DEFINER with anon/authenticated `f` and service_role `t`; and the five `tracks` triggers in
  the required alphabetical order.
  The 15 archived, with lesson counts: `Baby Sleep  - mm` (8), `Fine Motor | Typical Dev` (16),
  `Parental Sleep Problems` (5), **`Single parent challenges` (1 lesson, 1 PUBLISHED — accepted,
  Mark 2026-11-19)**, `test` (0), and 10 empty `… | Typical Dev` / `… | Standard` shells.
  ⚠ **STALE-PLAN WINDOW:** the apply changes which tracks are selectable but rewrites no plan, so
  `user_mlp` still held items from the 15 archived tracks until the `scope:all` rebuild ran. On Moosii
  that rebuild was triggered by Mark from the CMS MLP management screen, not by this seat — there is
  no local key for the Moosii service's `/jobs` and `POST /mlp/rebuild-all` needs an admin JWT.
  FOLLOW-UP, not in this file: the three routes, `api-contract.md` §13 and the route/unit tests are a
  separate commit.

- **129 — the approval image gate: an un-adjudicated candidate holds a segment out of `complete`** — **APPLIED financial (2026-11-25) · APPLIED Moosii (2026-11-25).**
  BOTH PROJECTS, schema only, **no rows written**. Slice A1's structural half.
  `recompute_seg_status` — the SINGLE writer of `segments.seg_status` — gains ONE clause: a card with
  **no approved image but an un-adjudicated candidate** keeps its segment `pending`. A replacement
  candidate **beside** an approved image does NOT block, which is the whole asymmetry: pressing
  regenerate on a published lesson must not drop it to `published_unreviewed`, because the live
  picture is still the approved one. A new `content_images_recompute()` + `content_images_recompute_trg`
  (AFTER INSERT OR DELETE OR UPDATE **OF status**) makes the gate fire on image movement without
  writing `seg_status` itself, so the single-writer rule is preserved.
  **Guarded on the EXACT pre-129 md5** `660ed036da2cf30d2886244d850e7dab`, compared after stripping
  CR — the 118/120 rule, not a `prosrc LIKE`. VERIFY asserts the new body carries the clause (matched
  on the SQL `ci.status = 'candidate'`, never on a comment's wording), the trigger's scope, the 094
  grants, and that the **056/066/092/093** function bodies are byte-identical
  (`sub_segments_reset_review` `947187be…`, `quiz_reset_review` `46edd210…`,
  `sub_segments_image_swap_review` `6d673726…`, `set_card_review_state` `4bb5e0cb…`).
  Post-129 body md5: `017a190fd685972a20924e1a98e16170`.
  **The file re-derives nothing.** Affected segments flip only when something next recomputes them
  (a card transition, an image change, or the stale-complete repair), so an apply cannot change what
  a parent sees on its own. Measured read-only before the apply: **financial 0 segments, Moosii 7**
  — and all 7 Moosii ones already have unapproved cards, i.e. they are already in the 25-segment
  stale-`complete` set (migration 056 ran no re-derive loop; `docs/FINDINGS-complete-with-draft-cards.md`).
  0 correctly-complete segments move on either project.
  **No type change** — functions and a trigger only, so `database.types.ts` is unaffected.
  **UNDO** (four steps, verbatim in the file header): drop the trigger, drop `content_images_recompute()`,
  restore `recompute_seg_status` to the pre-129 body quoted in §1 until it hashes back to
  `660ed036…` and re-apply the 094 revoke/grant, then `SELECT recompute_seg_status(id) FROM segments;`.
  Nothing this file wrote needs undoing.
  **Local harness `docs/drafts/129-approval-safety/`** (PG 17 cluster, port 55435, from a read-only
  Moosii schema dump; ten steps, including a **second apply that must be REFUSED by the md5 guard**
  and 17 behaviour tests, `src/lib/__tests__/approvalGate.db.test.ts`). One of those tests asserts the
  TypeScript `deriveSegStatus` and the SQL agree on every fixture segment — the duplication is
  deliberate (the gate must hold against CMS-direct writes too) and that test is what keeps it honest.
  ⚠ **The dump now already contains 127 and 128**, so this harness asserts they arrived with it
  rather than applying them; re-applying 128 against such a dump fails in its own VERIFY. 128's own
  `run.sh` still applies it and will hit that — logged in `docs/backlog.md` (P3).
  Financial 2026-11-25: identity confirmed read-only first (sysid 7678069749886157684, domain
  financial, PG 17.6); pre-apply the guard md5 matched, `content_images_recompute()` and the trigger
  name both free, 10 `complete` / 3 `pending` segments. Apply OK —
  `129 PRE-CHECK ok on domain financial` →
  `129 VERIFY ok: the gate is live, the trigger is scoped to status, 056/066/093 untouched`.
  Post-apply read-only verification: body md5 `017a190f…`; the trigger present and scoped to
  `UPDATE OF status`; both functions anon/authenticated `f`, service_role `t`; the four
  056/066/092/093 md5s **unchanged**; seg_status **still 10 `complete` / 3 `pending`**; **0** `complete`
  rows violating the new gate and **13/13 segments agreeing** with the gate predicate; lessons
  `10 published_reviewed` / `3 draft`, unchanged.
  Moosii 2026-11-25: identity confirmed read-only first (sysid 7481590244898220655, domain moosii,
  **PG 15.8** — the harness is PG 17, and the file uses nothing newer than 15); the file applied was
  byte-identical to the one that ran on financial (`git diff` clean). Pre-apply the guard md5 matched,
  both new names free, **31 `complete` / 139 `pending`**. Apply OK —
  `129 PRE-CHECK ok on domain moosii` →
  `129 VERIFY ok: the gate is live, the trigger is scoped to status, 056/066/093 untouched`.
  Post-apply read-only verification: body md5 `017a190f…`; the trigger present and scoped to
  `UPDATE OF status`; both functions anon/authenticated `f`, service_role `t`; the four
  056/066/092/093 md5s **unchanged**; seg_status **still 31 `complete` / 139 `pending`** — nothing
  moved, as expected from a file that writes no rows; lessons `11 published_reviewed` / `145 draft`,
  unchanged.
  **The 7 pending re-derivations, confirmed in place:** 7 `complete` segments now violate the gate,
  and **all 7 are inside the pre-existing stale set** — overlap 7, "blocked by the new gate but
  otherwise correctly complete" **0**. For scale: of 31 stored `complete`, 22 have unapproved cards
  and 3 are cardless (25 disagreeing with the derived value, the 056 defect), leaving 6 genuinely
  complete and untouched by this gate. The 7 flip the next time anything recomputes them.
  FOLLOW-UP, not in this file: the stale-`complete` repair + structural guard
  (`docs/FINDINGS-complete-with-draft-cards.md`, decisions still open) is what re-derives those 25.

- **130 — the stale-`complete` repair: re-derive `seg_status`, unpublish what loses its last reviewed segment** — **APPLIED financial (2026-11-26) · APPLIED Moosii (2026-11-26).**
  BOTH PROJECTS, **REVIEW REQUIRED**. Migration 056 added `sub_segments.review_state DEFAULT 'draft'`
  and ran **no re-derive loop**, so every segment already stored `complete` kept that value with
  all-draft cards — 25 Moosii segments since 2026-08-09; financial clean, its content all postdates
  056. Cause proven by an exact timestamp boundary: `docs/FINDINGS-complete-with-draft-cards.md`.
  Every reader gates on `seg_status` alone (the app's `useLesson.ts`, the three RLS SELECT policies,
  `lessons_review_status`, `lesson_publish_blocker`), so a stale row served unreviewed content AND
  reported itself `published_reviewed`.
  **Shape:** snapshot every segment first into `repair_130_snapshot` (the only thing the undo needs;
  RLS on, no policy, service_role only) → re-derive through `recompute_seg_status`, the single
  sanctioned writer, so **no `UPDATE … SET seg_status` appears in the file at all** → unpublish the
  lessons that lose their last `complete` segment **and are reachable** (own `archived_at` NULL and
  their track's too).
  **DECISIONS (Mark, 2026-11-25) D1–D9**, recommendations accepted: re-derive only (D1); unpublish
  the 4 reachable `mem` lessons here and leave the 3 `legacy` ones (D2 — unreachable, so
  unpublishing them is an editorial call); one `scope:all` rebuild after, because the unpublishes
  change `mlp_item_pool` while a re-derive alone would not (D3); re-derive the 12 orphans too,
  deletion backlogged (D4); the `sub_segments.review_state` column REVOKE ships with the
  reset-audit slice (D5); two migrations, repair then guard, so each has a clean undo (D6);
  `lesson_publish_blocker` and the RLS policies keying on CARD state is its own slice (D7); the 9
  unapproved quiz questions on 8 of these segments are **flagged only** — 126's blocker catches
  them on any re-publish and invariant 10 keeps the app from showing them (D8); 065's header gets a
  note and the view is unchanged (D9).
  ⚠ **It WIDENS `content_approvals_actor_required`** to allow a NULL `actor_id` when
  `actor_role = 'migration'`. An `unpublish` row previously had to name an actor, and
  `set_lesson_published` additionally demands `can_publish` — so a migration could only have
  audited itself by impersonating a super_admin, i.e. by putting a false name in an audit table
  (invariant 7 exists to stop exactly that). The alternatives were a false actor or no audit row at
  all. The undo restores the original CHECK, which requires deleting the actor-less rows first.
  **Knock-ons, all intended and VERIFIED rather than assumed:** `lessons.with_quiz` re-derives
  itself through 063's trigger on `segments` (7 Moosii lessons carry `true` and own a re-derived
  segment); `lessons_review_status` starts telling the truth; and the repair writes **no**
  `content_approvals` row for a re-derive, because resets are unaudited today — the snapshot table
  is the traceability.
  **RE-RUNNABLE**, and honest about it: the snapshot is taken once and NOT retaken, so a second
  apply still reports the change count relative to the ORIGINAL state while unpublishing 0.
  **Measured read-only 2026-11-26** — Moosii: 170 segments → **25 change, every one
  `complete` → `pending`, 0 the other way**, 12 orphans, 17 with a stale `approved_by`; 13 distinct
  lessons each with exactly ONE segment (so `complete_after = 0` for all); 7 published, of which 4
  reachable `mem` (unpublished) and 3 `legacy` (left alone). financial: 13 segments → **0**.
  Financial 2026-11-26: identity confirmed read-only first (sysid 7678069749886157684, domain
  financial, PG 17.6); 129's body live, and `repair_130_snapshot` / `seg_status_derived` /
  `segments_status_derived_guard_trg` all free; pre-apply 10 `complete` / 3 `pending` / 10
  published. Apply OK — `130 PRE-CHECK: 13 segment(s), 0 will change` →
  `130 SNAPSHOT: 13 segment(s) recorded` → `130 RE-DERIVE: 13 recomputed, 0 changed` →
  `130 UNPUBLISH: 0 lesson(s)` → `130 VERIFY ok`. Post-apply read-only: **0 segments changed, 0
  lessons unpublished, 0 `actor_role='migration'` audit rows**; 10 `complete` / 3 `pending` / 10
  published unchanged; `lessons_review_status` 10 `published_reviewed` / 3 `draft` unchanged; the
  snapshot holds all 13 segments; the widened CHECK in place; `repair_130_snapshot` RLS on with 0
  policies. **A pure no-op, as measured.**
  **UNDO** (verbatim in the file header, rehearsed in `docs/drafts/130-stale-complete/undo.sql`):
  drop 131's guard FIRST — it refuses the undo's own `seg_status` write — restore `seg_status` +
  `approved_by` from the snapshot, **then** `is_published` (126's content precondition refuses to
  re-publish a lesson with no `complete` segment, so the order is forced), restore the CHECK after
  deleting the actor-less rows, drop the snapshot, re-create the guard, then one `scope:all`
  rebuild. On Moosii the `seg_status` write needs the table owner (057 revokes the column), i.e. an
  apply via psql as `postgres`.

  Moosii 2026-11-26: identity confirmed read-only first (sysid 7481590244898220655, domain moosii,
  **PG 15.8**); the file applied was byte-identical to the one that ran on financial (`git diff`
  clean); 129's body live, all three new names free; pre-apply **31 `complete` / 139 `pending` / 11
  published**. Apply OK and EXACTLY as measured — `130 PRE-CHECK: 170 segment(s), 25 will change
  (25 complete->pending, 0 pending->complete)`, the 7 affected published lessons each NAMED with
  its group and reachability, then `130 SNAPSHOT: 170 segment(s) recorded` →
  `130 RE-DERIVE: 170 recomputed, 25 changed` (every id logged) → `130 UNPUBLISH: 4 lesson(s)` →
  `130 VERIFY ok`.
  **The 25:** 13 lesson-attached + **12 orphans**, all `complete` → `pending`, 0 the other way.
  **The 4 unpublished** (reachable `mem`, each with its own anonymous audit row — `unpublish`,
  `actor_id` NULL, `actor_role='migration'`, and `published_by` cleared): *Babyproofing Your Home
  for a Crawler* (7bdd7b8b), *Bringing your baby home from the hospital* (bcbd4eea), *Handling Your
  Newborn Safely* (9f707e77), *Newborn Feeding Basics* (ab0a4e77).
  **The 3 left alone** (`legacy`, tracks archived, so unreachable): *Balancing Work and Family
  Time*, *Managing Stress and Finding Support as a Single Mom*, *Understanding Your Premature
  Baby's Cues* — all three now report `published_unreviewed` with 9 / 7 / 8 cards awaiting
  editorial, which is the first time that view has told the truth about them.
  Post-apply read-only: **6 `complete` / 164 `pending` / 7 published**; snapshot covers all 170
  segments and records exactly 25 changed + 4 lessons; **0** segments disagree with
  `seg_status_derived`; 4 `actor_role='migration'` audit rows; `with_quiz` true on 4 lessons, down
  from 11 — re-derived by 063's trigger with no intervention; `lessons_review_status` now 149
  `draft` / 4 `published_reviewed` / 3 `published_unreviewed`.
  ⚠ **D8, as flagged:** 9 `pending` quiz questions still sit on 8 of the 25 re-derived segments.
  Untouched by design — 126's blocker catches them on any re-publish (`publish_quiz_pending`) and
  invariant 10 keeps the app from showing them.
  Note: `844f2a80` (*Understanding SIDS and Safe Sleep Practices*) is the **negative-control
  lesson** with the planted error. It was in the 25 and is unpublished; it was only RE-DERIVED —
  nothing regenerated it.
  **D3's `scope:all` MLP rebuild: DONE** — Mark fired it from the CMS on **2026-11-30** (this seat
  cannot: `INTERNAL_API_KEY` reaches only a local dev server, there is no local key for the Moosii
  service's `/jobs`, `POST /mlp/rebuild-all` needs an admin JWT, and a local server cannot stand in
  because `.env` carries `DOMAIN=financial` against Moosii's `SUPABASE_URL`, which the boot check
  correctly refuses — invariant 4). Job **`14466312-fbd1-4a5c-8f3c-078e9b1d1902`**, scope `all`,
  **succeeded in 1.94 s — 11 users processed, 11 succeeded, 0 failed** (four earlier runs the same
  afternoon, all succeeded identically).
  ⚠ **IT CLEARED 26 OF THE 33 STALE ROWS, NOT ALL 33** — and the 7 that remain are not a rebuild
  failure, they are a coverage gap worth knowing about. `rebuildAllUsers` enumerates
  `user_mlp_data` (`src/jobs/handlers/rebuildMlp.ts:703`), and that view is
  `FROM "user" u LEFT JOIN child_info` — so its row set is **exactly `public."user"`**, 11 rows.
  But `user_mlp` holds plans for **18** users. The other **7 are app parents with no
  `public."user"` row** (each has 1–2 children with complete birth data; plans last written
  2026-06-14 to 2026-07-04) — precisely the gap CLAUDE.md names under Data model, *"`public."user"`
  only partially covers the auth-uid space"*. A `scope:all` rebuild **cannot reach them**, so their
  plans are frozen: 7 rows still naming the 4 lessons 130 unpublished, and 27 rows naming
  unpublished lessons in total. `user_mlp_not_completed` does NOT filter `is_published`, so if one
  of those accounts can still sign in, its plan would offer a lesson the app can no longer open.
  Backlogged (P2) rather than fixed here: whether to widen the rebuild's user set or delete the
  orphan plans is a decision, and deleting per-user rows is not something an apply may do in
  passing. `mlp_item_pool` itself is a VIEW that EXPOSES `is_published` rather than filtering on it
  (the selection code filters), so it already reports those 4 as unpublished.
- **131 — `seg_status` may only ever hold the DERIVED value** — **APPLIED financial (2026-11-26) · APPLIED Moosii (2026-11-26).**
  BOTH PROJECTS, schema only, no rows, **REVIEW REQUIRED** (it refuses a write that is legal today).
  Extracts **`seg_status_derived(uuid)`** so the writer and the guard share ONE definition, rebases
  `recompute_seg_status` on it (behaviour identical; md5-guarded on the 129 body
  `017a190fd685972a20924e1a98e16170`), and adds `segments_status_derived_guard_trg` —
  `BEFORE UPDATE OF seg_status ON segments` — refusing any value that is not
  `seg_status_derived(id)`, **in either direction**, with `23514` and HINT `seg_status_not_derived`.
  "Wrong in the safe direction" is still wrong: a silent demotion would hide from the audit that
  the reset-audit slice is about to add.
  **Why extract rather than duplicate:** a guard that re-implemented the rule would eventually
  disagree with the writer it guards, and then the guard would be the bug.
  `src/lib/approvalSafety.ts deriveSegStatus` stays the TypeScript mirror, and
  `src/lib/__tests__/staleCompleteRepair.db.test.ts` asserts the two agree on every fixture segment.
  **Measured first:** `recompute_seg_status` is the ONLY function in `public` on either project
  whose body writes the column (1 row for a `SET seg_status` match on `prosrc`), and the only
  TypeScript path is that RPC (`src/lib/cardReview.ts:15`) — so the guard refuses nothing any
  caller does today. On Moosii 057 already revokes the column from every role but `postgres`;
  **on financial 057's revoke is ABSENT** (table-wide UPDATE to anon/authenticated/service_role, 23
  of 23 columns, restored by the schema dump that built it), so financial is the project this guard
  actually protects.
  ⚠ **INSERT is deliberately NOT guarded.** A segment is inserted before any card exists, so the
  derived value is always `pending` then and an INSERT guard would fire on every ordinary create.
  `create_lessons_with_segments` is the only function that inserts `segments` and never mentions
  `seg_status` (measured), so the column takes its `'pending'` DEFAULT. The residual hole is a
  hand-written `INSERT … (seg_status) VALUES ('complete')`, corrected by the first recompute.
  **PRE-CHECK refuses to guard a lying table:** if any row still disagrees with the derivation it
  raises and names 130, so the two cannot be applied out of order (D6). Proven in the harness.
  Post-131 md5s: `recompute_seg_status` **`1d6496aa4a2ca26c719493bcf056eae2`**,
  `seg_status_derived` `792e79f121ce93cfd9b53261429bf5ed`, `segments_status_derived_guard`
  `c6d50349250d4461339fcb97d320df4c`.
  **Trigger order on `segments`:** BEFORE triggers fire in NAME order, so
  `segments_status_derived_guard_trg` sorts before `set_updated_at_trigger` ('seg' < 'set') —
  harmless either way, since `set_updated_at` touches only `updated_at`. Renaming either reorders
  them; don't.
  Financial 2026-11-26: apply OK — `131 PRE-CHECK ok on domain financial — 0 disagreeing segments,
  13 segment(s) total` → `131 VERIFY: recompute_seg_status passed the guard on all 13 segment(s)` →
  `131 VERIFY: a hand-written seg_status UPDATE on 28036658… was refused, row unchanged` →
  `131 VERIFY ok`. Post-apply read-only: all three functions SECURITY DEFINER with
  anon/authenticated `f` and service_role `t`; the trigger present and scoped to
  `UPDATE OF seg_status`; 0 segments disagree with `seg_status_derived`.
  Moosii 2026-11-26: apply OK — `131 PRE-CHECK ok on domain moosii — 0 disagreeing segments, 170
  segment(s) total` → `131 VERIFY: recompute_seg_status passed the guard on all 170 segment(s)` →
  `131 VERIFY: a hand-written seg_status UPDATE on 001c90d5… was refused, row unchanged` →
  `131 VERIFY ok`. Post-apply read-only: the three md5s are **identical to financial's**, all three
  functions SECURITY DEFINER with anon/authenticated `f` and service_role `t`, the trigger present
  and scoped to `UPDATE OF seg_status`, and the `segments` trigger order is
  `content_edit_policy_guard_trg` → `segments_status_derived_guard_trg` →
  `segments_sync_with_quiz_trg` → `set_updated_at_trigger`.
  **Local harness `docs/drafts/130-stale-complete/`** (PG 17, port 55436) covers BOTH files in 12
  steps: 131-before-130 refused, 130 applied then re-applied as a no-op, 131 applied then refused
  by its md5 guard, **16 behaviour tests**, and an undo rehearsal that asserts the stale rows come
  BACK — the proof the undo is exact rather than merely clean.
  **UNDO:** drop the trigger, drop `segments_status_derived_guard()`, restore `recompute_seg_status`
  to the 129 body quoted in §2 (must hash back to `017a190f…`) with its 094 grants, drop
  `seg_status_derived(uuid)`. No rows written, nothing else to undo.

- **132 — `create_questionnaire_atom`: a generated questionnaire written in ONE transaction** —
  **APPLIED financial (2026-12-01) · APPLIED Moosii (2026-12-01).**
  BOTH PROJECTS, schema only, no rows. `generate_questionnaire` wrote the atom with FOUR
  PostgREST calls, i.e. four transactions, so a refusal on the last one left the earlier rows
  behind. That is not hypothetical: job `97a1bf97-dce8-405b-860a-6a0b07f820d5` (Moosii,
  2026-11-30 18:46Z) called gpt-4o, wrote questionnaire
  `c5e4d6ac-7be6-439f-870b-956932d55daf` ("Adoption Readiness") with 1 question and 4 answers,
  and was then refused on the rule insert by 128's same-group guard (mem host → live target).
  Those rows are still on Moosii, unreferenced and unpublished — cleanup is REVIEW REQUIRED and
  not part of this file; the sanctioned path is `DELETE /questionnaires/:id` (§2e-del), which
  cascades. A SECOND, unrelated orphan (`be4def92-c512-41dd-90c9-9d06b3b8e04e`, "crawling",
  `kind='checkin'`, legacy host, 2026-08-03) is NOT from this failure and must not be swept up
  with it — a check-in may legitimately have no routing rule.
  `create_questionnaire_atom(p_payload jsonb) RETURNS jsonb` writes the root, every question with
  its answers, and the routing rule LAST (where the guard fires) in one transaction. One jsonb
  payload so the column list lives in ONE place; every value read with `->>` and cast explicitly,
  unknown keys ignored; `response` optional (a check-in has no rule). Same reasoning as
  `set_lesson_published` (068). Validation of the model's output stays in `validateAtom`
  (`generateQuestionnaire.ts`), where it is unit-tested. 094 posture: SECURITY DEFINER,
  `SET search_path = public, pg_temp`, REVOKE from PUBLIC/anon/authenticated, GRANT EXECUTE to
  `service_role` only. Body md5 (CR stripped): **`98693859182288f5b4a5430a5b7e8a18`**.
  ⚠ **The VERIFY block was fixed BEFORE the first apply**, by a read-only preflight rather than by
  a failed apply. As first drafted it proved atomicity with a CROSS-GROUP probe only — and
  financial has exactly one catalog group (7 tracks, all `live`), so the "other group" track_id
  came back NULL, a NULL `track_id` is a legal rule, the atom would have been ACCEPTED and VERIFY
  would have called the function non-atomic and rolled the apply back. The same probe also omitted
  `onboarding_image`, which is NOT NULL and whose default a NAMED column passing NULL does not
  get, so it would have died on the FIRST insert and proven nothing while still printing a
  reassuring NOTICE. Now: probe 1 is universal (a rule pointing at a nonexistent `track_id` dies
  on `questionnaire_response_track_id_fkey`, 23503), probe 2 is 128's guard and is SKIPPED with a
  NOTICE where only one group exists, each probe must be REFUSED (an acceptance is an explicit
  failure, not inferred from a count), and the questionnaire, question AND answer counts must all
  be unchanged afterwards.
  Financial 2026-12-01: apply OK — `132 PRE-CHECK ok on domain financial` →
  `132 VERIFY: nonexistent track_id (FK 23503) -> refused (… violates foreign ke…), 0 rows left
  behind` → `132 VERIFY: one catalog group only on this project, so the cross-group probe was
  skipped` → `132 VERIFY ok: create_questionnaire_atom is atomic (1 probe(s)), SECURITY DEFINER,
  service_role only`. Post-apply read-only: `prosecdef=t`, `proconfig={"search_path=public,
  pg_temp"}`, anon/authenticated EXECUTE **false**, service_role **true**, body md5 as above;
  questionnaire/questions/answers/rules still **0 / 0 / 0 / 0**; zero rows named `132 VERIFY%`;
  all five of 128's group guards still enabled.
  Moosii 2026-12-01: apply OK — `132 PRE-CHECK ok on domain moosii` → `132 VERIFY: nonexistent
  track_id (FK 23503) -> refused (… violates foreign ke…), 0 rows left behind` → **`132 VERIFY:
  cross-group link (128 guard) -> refused (cross-group questionnaire link (1 in total).
  questionnaire_response.tr…), 0 rows left behind`** → `132 VERIFY ok: create_questionnaire_atom is
  atomic (2 probe(s)), SECURITY DEFINER, service_role only`. Moosii has THREE groups (live 31,
  legacy 39, mem 2), so **both** probes ran and probe 2 exercised 128's guard directly — the exact
  refusal that started this slice, now leaving nothing behind. Post-apply read-only: body md5
  **identical to financial's**, `prosecdef=t`, `proconfig={"search_path=public, pg_temp"}`,
  anon/authenticated EXECUTE false, service_role true; questionnaire/questions/answers/rules
  **6 / 6 / 23 / 4**, unchanged from the pre-apply baseline; zero rows named `132 VERIFY%`; all five
  of 128's group guards still enabled.
  ⚠ **CODE DEPENDENCY: the handler calls this function and does NOT degrade without it.** Both
  projects were applied BEFORE the slice was pushed, in that order.
  **UNDO:** `DROP FUNCTION IF EXISTS public.create_questionnaire_atom(jsonb);` and revert the
  handler to its four inserts. No rows written.

- **133 — `create_questionnaire_atom` also writes PER-ANSWER ACTIONS (and `points`)** —
  **APPLIED financial (2026-12-01) · APPLIED Moosii (2026-12-01).**
  BOTH PROJECTS, schema only, no rows, **REVIEW REQUIRED** (it replaces a live function the
  WORKING scored generator also calls). The check-in generator needs its actions inside the atom:
  132 covers the questionnaire, questions, answers and the routing rule, but
  `questionnaire_answer_actions` sat OUTSIDE it — and a check-in's routing IS those rows, with
  128's guard firing on their `track_id` / `tag_id`. Without this, the check-in generator would be
  back where `generate_questionnaire` started on 2026-11-30: a questionnaire written, then a
  refusal on a later statement leaving it behind.
  Two ADDITIVE payload keys (`questions[].answers[].actions[]`, `questionnaire.points`); the
  returned jsonb gains `actions_written`; a payload with neither behaves exactly as under 132.
  Action payloads are policed by the table's own `qaa_payload_matches_type` CHECK rather than
  re-implemented, so there is ONE definition of a valid action.
  ⚠ **`points`.** The column is nullable `DEFAULT 7` and the scored generator does not send it,
  so it has always stored 7 BY DEFAULT. This function now NAMES the column, and a named column
  passing NULL does **not** fall back to its default — that would store NULL, which the payout
  trigger reads as "use `user_configurations.moosi_to_add`" (111). Hence `coalesce(payload, 7)`,
  plus a PRE-CHECK that **asserts the column default is still `'7'::smallint`**: if anyone changes
  it, the apply fails loudly instead of quietly diverging. A scored questionnaire's stored value is
  therefore identical before and after, and the VERIFY proves it.
  **md5-guarded on 132's EXACT body** `98693859182288f5b4a5430a5b7e8a18` (identical on both
  projects, confirmed 2026-12-01) — not a substring, which is the trap 118 fell into and 120
  repaired. `CREATE OR REPLACE` keeps the grants; the VERIFY re-asserts the 094 posture anyway.
  **VERIFY proves atomicity twice on live data, both rolled back:** a full check-in atom writes its
  action, produces NO routing rule and defaults `points` to 7; and an action pointing at a
  nonexistent track is refused and takes the whole atom with it — the 2026-11-30 failure shape,
  moved to the actions.
  Financial 2026-12-01: apply OK — `133 PRE-CHECK ok on domain financial (132 body confirmed)` →
  `133 VERIFY: a check-in atom wrote 1 action, no routing rule, points defaulted to 7 — rolled
  back cleanly` → `133 VERIFY: a bad action was refused (… violates fore…) and took the whole atom
  with it` → `133 VERIFY ok`. Moosii 2026-12-01: identical output, same two NOTICEs.
  Post-apply read-only, BOTH projects: new body md5 **`1d09a15223a1dceaa3a0d476a064539d`**
  (identical on financial and Moosii), `prosecdef=t`, `proconfig={"search_path=public, pg_temp"}`,
  anon/authenticated EXECUTE **false**, service_role **true**; the body writes
  `questionnaire_answer_actions`, returns `actions_written` and coalesces `points` to 7;
  `questionnaire.points` default still `'7'::smallint`; all five of 128's group guards enabled;
  zero surviving probe rows. Counts unchanged by the apply — financial **0/0/0/0/0**, Moosii
  **6 questionnaires / 6 questions / 23 answers / 2 actions / 4 rules**, both equal to their
  pre-apply baselines.
  **UNDO:** restore 132's body verbatim from `migrations/132_create_questionnaire_atom.sql` (it
  must hash back to `98693859…`) and revert the handler. No rows written.

- **134 — a UNIQUE index on (track_id, internal_name) for LIVE lessons** —
  **APPLIED financial (2026-12-01) · APPLIED Moosii (2026-12-01).**
  BOTH PROJECTS, schema only, no rows. The spreadsheet import's STABLE KEY. `lesson_name` cannot
  be it: the import writes the sheet's Short Title there only as a placeholder and the
  `generate_lesson_titles` job REWRITES it, so 061's `lessons_track_name_active_uq` stops matching
  the moment titles are generated and a second import of the same sheet would create a full set of
  duplicates. `internal_name` comes from the sheet and nothing ever rewrites it.
  ⚠ **TWO CORRECTIONS to the brief, both found by measuring first.** (1) The brief asked to ADD
  `lessons.internal_name`; it has existed since **047** and is populated on 154/156 Moosii lessons
  (11/13 financial), so this file adds only the index and the PRE-CHECK asserts the column rather
  than creating it. (2) The brief specified `WHERE internal_name IS NOT NULL`. **That index cannot
  be created on Moosii** — two groups already collide under it, both in `New Parents`: *"Safe Sleep
  Setup for Newborns"* (3 rows) and *"Newborn Bathing Basics"* (2 rows), and in both the LIVE row
  is unique while the duplicates are ARCHIVED. So the predicate also carries
  `AND archived_at IS NULL`, which makes it creatable (**zero** conflicts on both projects), matches
  061 so the two keys behave alike, and preserves invariant 9's exemption — an archived lesson does
  not hold its handle hostage, so a sheet row is re-importable once its lesson is archived.
  No `CONCURRENTLY` (it cannot run in a transaction; a partial run leaves an INVALID index).
  PRE-CHECK counts conflicts and NAMES the first offender. VERIFY asserts unique + valid + the
  exact predicate, then proves BOTH behaviours on live data inside a sub-transaction that always
  rolls back: a duplicate live handle is **REFUSED**, an archived holder does **NOT** block reuse.
  Financial 2026-12-01: apply OK — `134 PRE-CHECK ok on domain financial — internal_name present,
  0 live conflicts` → `CREATE INDEX` → `134 VERIFY: duplicate live handle REFUSED, archived handle
  REUSABLE, 0 rows left behind` → `134 VERIFY ok`. Post-apply read-only: the index exists,
  `indisvalid = t`, predicate `((internal_name IS NOT NULL) AND (archived_at IS NULL))`, sitting
  beside `lessons_track_name_active_uq`; lessons/segments still **13 / 13**; zero rows named
  `134 VERIFY%`; zero live (track_id, internal_name) groups with more than one row.
  Moosii 2026-12-01: apply OK — same output, `0 live conflicts`, both VERIFY probes passing. This
  is the project the predicate correction was found on: the two archived-duplicate groups in
  `New Parents` are still there, and the index coexists with them exactly because of
  `archived_at IS NULL`. Post-apply read-only: index present, `indisvalid = t`, same predicate,
  beside `lessons_track_name_active_uq`; lessons/segments still **156 / 170**; zero rows named
  `134 VERIFY%`; zero live (track_id, internal_name) groups with more than one row.
  **UNDO:** `DROP INDEX IF EXISTS public.lessons_track_internal_name_active_uq;` (no rows written)

- **135 — `jobs.heartbeat_at` + `jobs.instance_id`** —
  **APPLIED financial (2026-12-01) · APPLIED Moosii (2026-12-01).**
  BOTH PROJECTS, schema only, no rows, **ADDITIVE** (two nullable columns with no default, no
  backfill, plus one partial index).
  **WHY.** The only cleanup was `reapStaleJobs`: fail `running` jobs older than 10 minutes, ONCE
  at startup. Measured against real runs that is wrong twice over — a single
  `generate_sub_segment_image` has run **1245 s (20.8 min)**, so a periodic 10-minute rule would
  kill LIVE work; and a job killed by a redeploy at minute 4 is younger than the cutoff, so the
  startup sweep skips it and nothing ever sweeps again — it stays `running` for ever.
  ⚠ **AND A BLANKET "EVERYTHING RUNNING AT BOOT IS DEAD" SWEEP WOULD BE WORSE.** Render deploys
  OVERLAP: *"your original instance continues to receive all incoming traffic while the new
  instance is spinning up"*, and SIGTERM reaches the old instance only *"After 60 seconds"*
  (render.com/docs/deploys, checked 2026-12-01). So at the moment a new instance boots, the old
  one is still running jobs. This corrects the recommendation in
  `docs/FINDINGS-track-pipeline.md` §6, which proposed exactly that sweep before the overlap was
  checked.
  **WHAT THE COLUMNS BUY.** `heartbeat_at`, refreshed every 30 s by the owning process, replaces
  an age guess with a LIVENESS signal — a 21-minute job beating is healthy, a 4-minute job whose
  process died is not — so the sweep can be frequent (60 s) with a short threshold (3 min, six
  missed beats) and never race a long job. `instance_id` records which process owns a job, so the
  SIGTERM handler fails exactly ITS OWN work and leaves the overlapping instance's alone.
  `idx_jobs_running_heartbeat` is partial on `status = 'running'`, the sweep's only read pattern.
  The decision itself is pure and unit-tested (`src/jobs/orphans.ts`, 17 tests).
  Financial 2026-12-01: apply OK — `135 PRE-CHECK ok on domain financial — both column names
  free` → `ALTER TABLE` → `CREATE INDEX` → `135 VERIFY ok: … nullable and defaultless, the
  partial index is valid, 0 rows backfilled, and a two-column-free insert still works`. The VERIFY
  proves the additive claim rather than asserting it: it INSERTS a job naming neither new column,
  inside a sub-transaction that always rolls back. Post-apply read-only: both columns
  `is_nullable = YES` with no default, index `indisvalid = t` and partial on running, and of 247
  existing jobs **0** carry a heartbeat or an instance (nothing backfilled); 0 still `running`.
  Moosii 2026-12-01: apply OK — same output, `both column names free` → `ALTER TABLE` →
  `CREATE INDEX` → `135 VERIFY ok`. Post-apply read-only: both columns nullable with no default,
  index `indisvalid = t` and partial on running, and of **674** existing jobs **0** carry a
  heartbeat or an instance; 0 still `running`; no probe row survived.
  ⚠ **CODE DEPENDENCY: the code WRITES these columns**, so it was not deployed until both applies
  were done. `database.types.ts` was regenerated from Moosii in the same pass and the temporary
  `(supabase as any)` bridge in `src/jobs/runner.ts` (`db135`) is GONE — the runner is fully typed
  again. That regeneration also picked up three things earlier migrations had left untyped:
  `repair_130_snapshot` (130), `create_questionnaire_atom` (132/133) and `seg_status_derived`
  (129/131). 39 insertions, no deletions, no CLI drift (supabase 3.1.0 as pinned).
  **UNDO:** `DROP INDEX IF EXISTS public.idx_jobs_running_heartbeat;` then
  `ALTER TABLE public.jobs DROP COLUMN IF EXISTS heartbeat_at, DROP COLUMN IF EXISTS instance_id;`
  and revert the runner to the startup-only reaper. No rows written.

- **136 — `jobs.stop_requested_at`, and `'stopped'` as a job status** —
  **APPLIED financial (2026-12-01) · APPLIED Moosii (2026-12-01).**
  BOTH PROJECTS, schema only, no rows. **Part (a) ADDITIVE; part (b) REVIEW REQUIRED.**
  **WHY.** The track pipeline runs 10–20 minutes, so Stop has to work mid-stage, and a stopped run
  has to be distinguishable from a failed one. Neither existed: no stop mechanism of any kind, and
  `jobs_status_check` admitted exactly four statuses.
  **(a) `stop_requested_at`** — nullable, no default, no backfill, no index (read by primary key,
  never scanned). A request, not a state: the pipeline parent reads it before each stage and the
  two batch handlers read it between units, finish the unit in flight, and end `stopped` with
  their partial results. A timestamp rather than a boolean so a stop racing a natural finish is
  diagnosable.
  **(b) `'stopped'`** — REVIEW REQUIRED. Reporting a deliberate stop as `failed` would corrupt the
  one signal the CMS, the rebuild coalescer (`listOpenRebuilds` filters queued/running) and the
  orphan sweep all branch on. PostgreSQL cannot widen a CHECK in place, so it is DROP + ADD in ONE
  transaction — `jobs` is never unconstrained from another session's view — re-added under the
  SAME name, so nothing referring to it by name changes. The new set is a strict superset, so no
  existing row can be invalidated; asserted anyway.
  PRE-CHECK asserts the constraint is still the expected FOUR-value version (naming what it found
  if not), refuses an already-widened one, and counts **zero rows outside the new set** — without
  which the `ADD` would abort with a bare 23514 and no clue. VERIFY proves BEHAVIOUR rather than
  the definition string: it inserts **all five** statuses AND a sixth (`'paused'`) that must be
  refused, in a sub-transaction that always rolls back.
  Financial 2026-12-01: apply OK — `136 PRE-CHECK ok on domain financial — column free, constraint
  is the expected 4-value version, 0 rows outside the new 5-value set` → `ALTER TABLE` x3 →
  `136 VERIFY ok: … accepts all five statuses and refuses a sixth`. Moosii 2026-12-01: identical
  output. Post-apply read-only on BOTH: the column nullable with no default; the constraint under
  the same name with exactly the five values; `jobs_pkey` + `jobs_status_check` the only
  constraints (nothing else disturbed by the DROP); **financial 247 jobs / Moosii 674 jobs, 0 with
  a stop flag, 0 `stopped`, 0 probe rows**; status distributions unchanged (financial 236
  succeeded / 11 failed, Moosii 598 / 76).
  `database.types.ts` regenerated from Moosii in the same pass — **3 insertions, no deletions**,
  exactly `stop_requested_at` in Row/Insert/Update — and the temporary `(supabase as any)` bridge
  in `src/jobs/stopFlag.ts` (`db136`) is GONE; the module is fully typed.
  **UNDO:** `ALTER TABLE public.jobs DROP CONSTRAINT jobs_status_check;` then — **after** failing
  any `'stopped'` rows, or the re-add refuses — re-add the four-value CHECK, then
  `ALTER TABLE public.jobs DROP COLUMN IF EXISTS stop_requested_at;`
- **138 — delete the legacy `Speech & Language | Typical Dev` track (767a1d87)** —
  **MOOSII ONLY · APPLIED Moosii (2026-12-02).** REVIEW REQUIRED: three row DELETEs, no DDL,
  not reversible as the same row. 128's backfill swept this empty shell into `legacy` + archived;
  the real Speech curriculum is now `3caf78fa` (16 lessons, imported 2026-12-02). A manual delete
  failed on two references — `questionnaire_answer_actions` 8bd49863 (RESTRICT; `add_track` on the
  unpublished `crawling` questionnaire be4def92) and `new_user_tracks` 30c43a4c (NO ACTION) — both
  of which it removes first. PRE-CHECK matches id AND name, re-measures 0 lessons / 0 `user_tracks`
  / 0 `questionnaire_responses_tracks`, pins both dependents by id, sweeps EVERY FK targeting
  `tracks` for any other reference, and requires the replacement track to exist with lessons.
  Dry-run of the PRE-CHECK alone against live Moosii inside `BEGIN TRANSACTION READ ONLY` passed.
  ⚠ **A FULL REHEARSAL CAUGHT A BUG THE PRE-CHECK DRY RUN COULD NOT.** `RAISE EXCEPTION '138
  VERIFY: track % still present'` had a placeholder and no argument. PL/pgSQL compiles a DO block
  WHOLE, so it raised `too few parameters specified for RAISE` at compile time on every run,
  whether or not that branch would be taken — the three DELETEs ran and then VERIFY failed. The
  earlier dry run had exercised the PRE-CHECK block ONLY, so it never compiled the VERIFY block.
  Fixed in its own commit before applying, then re-rehearsed clean. **Lesson: rehearse the WHOLE
  file with `COMMIT` → `ROLLBACK`, not just the PRE-CHECK** — see "Applying a new migration".
  Moosii 2026-12-02 (go from Mark; identity confirmed: `current_user` = postgres, system_identifier
  7481590244898220655, domain moosii; file = HEAD). Rehearsed with `COMMIT` → `ROLLBACK` first.
  Apply OK — `138 PRE-CHECK ok: domain=moosii, track=767a1d87 (Speech & Language | Typical Dev)
  0 lessons / 0 users, dependents 1+1, replacement 3caf78fa has 16 lesson(s)` → `DELETE 1` ×3 →
  `138 VERIFY ok: track gone, 0 dangling refs, questionnaire+answer intact, new_user_tracks now 12
  row(s)` → `COMMIT`. Post-apply read-only: the track, the `questionnaire_answer_actions` row and
  the `new_user_tracks` row are all gone; questionnaire `be4def92` and answer `01c0466b` both
  intact; exactly ONE track named Speech remains (`3caf78fa`, live, 16 lessons). No types regen
  (no column or table change).
  **Consequence accepted by Mark:** removing the `new_user_tracks` row takes Speech out of the
  default arm of every plan, and `3caf78fa` is NOT added — see 139's entry for the same gap.
  **UNDO:** none for the row identity; the full column values are in the file header, and an
  explicit id on re-insert restores the FK graph.
- **140 — delete the JULY Fine Motor cohort (the duplicate half of a double-imported track)** —
  **MOOSII ONLY · APPLIED Moosii (2026-12-02).** DESTRUCTIVE AND IRREVERSIBLE — 16 lessons and all
  their content removed. No DDL.
  **WHY.** `Fine Motor | Typical Dev` (9f15b0ff) held **32 lessons where Michelle's sheet has 16**.
  It was imported twice — JULY `2026-07-25 12:23:54.976036+00` (priority 110..260) and DEC02
  `2026-12-02 21:12:00.834635+00` (priority 300..660) — and both cohorts are the SAME 16 skills in
  the SAME sheet order, each with a full generated segment (98 cards + 16 quiz questions). Proven by
  a 1:1 pairing on sheet order: July "Spotting the Baby Grip: Palmer Grasp Reflex" = Dec02 "Palmer
  Grasp Reflex", for all 16.
  **WHY NOTHING STOPPED THE SECOND IMPORT** (root cause, NOT fixed by this file — see
  `docs/backlog.md`): invariant 9's idempotency key is `(track_id, lesson_name)` and `lesson_name`
  is the parent-facing title the LLM writes FRESH every run (July "Spotting the Baby Grip: Palmer
  Grasp Reflex" vs Dec02 "Discovering the first baby grip"). 062's insert-or-select saw no conflict
  and inserted all 16. The sheet's stable Short Title lands in `internal_name`, which is not 061's
  conflict target — and July's rows do not carry it at all (that import supplied none, so 062's
  `coalesce(nullif(btrim(l.internal_name),''), l.lesson_name)` fell back to the generated title).
  **No key could have matched, and a third import would add 16 more.**
  **WHY JULY WENT.** Dec02's `internal_name` is the sheet Short Title verbatim (July's traces to
  nothing); Dec02 carries the AGE BANDS from the weeks column, `min_child_age` 0,0,0,1 for 0/2/4/8
  weeks, where **every** July lesson is 0; and Dec02 was generated on the current prompt stack. Cost
  of dropping July: 3 approved images on one lesson (Palmer Grasp Reflex, cards 1/3/5) and 6
  `content_findings`. Same tone row (67a24417) and comparable card counts, so no voice difference.
  **HOW.** The cohort is a **FROZEN 16-id list**, not a `created_at` predicate, so what runs cannot
  drift between writing and applying. Deletes bottom-up with every row count ASSERTED. All the FKs
  are CASCADE, so the order is not strictly required — it exists so each count can be checked and so
  every AFTER trigger fires while its parent row still exists.
  Verified inert or harmless on Moosii before applying: `content_edit_policy_guard` returns NULL
  unless the domain is financial or onward (it WOULD have blocked this there, and only for a
  published lesson); `sub_segments_reset_review` → `recompute_seg_status` lands on `'pending'` via
  `seg_status_derived`'s zero-card arm, which 131's derived-only guard accepts, and is a no-op on an
  already-deleted segment; the `with_quiz` sync triggers are no-ops (invariant 10, all false); and
  the P0001 storage trigger invariant 5 warns about was dropped by **054**, so deleting
  `content_images` in SQL cannot raise. Zero rows in every user-facing table (`completed_items`,
  `user_lesson_progress`, `starred_items`, `quiz_response`, `quiz_user_progress`,
  `user_activity_followups`, `lesson_tags`, `lesson_source_documents`, `questions_legacy`) and in
  both `fact_entry_map` RESTRICT FKs — all asserted in the PRE-CHECK, plus a generic
  `pg_constraint` sweep of every FK pointing at `lessons`.
  Moosii 2026-12-02 (go from Mark; identity confirmed: `current_user` = postgres, system_identifier
  7481590244898220655, domain moosii, PG 15.8; file = HEAD). **Rehearsed first against live with
  `COMMIT` → `ROLLBACK`** — PRE-CHECK ok, all seven counts exact, VERIFY ok, 32 lessons still there
  afterwards. Apply OK — `140 PRE-CHECK ok: domain=moosii, Fine Motor | Typical Dev holds 32 lessons
  (16 July @ … + 16 Dec02 @ …); July cohort is 16 frozen ids, none published, all cards draft, all
  segments pending, no unexpected or RESTRICT references` → steps `6 content_findings`,
  `101 content_images (3 approved + 98 candidate)`, `64 quiz_answers`, `16 quiz_questions`,
  `98 sub_segments`, `16 segments`, `16 lessons` → `140 VERIFY ok: … now holds 16 lessons (the Dec02
  sheet cohort), 98 cards, 16 quiz questions, all draft/pending, with_quiz false; track still
  live+unarchived and in new_user_tracks; no July row or orphan remains` → `COMMIT`.
  Post-apply read-only: 16 lessons, all at `2026-12-02 21:12`, the 16 `internal_name`s matching the
  sheet in priority order with bands 0,0,0,1; 98 cards, 16 quiz questions, 98 `content_images`;
  **0 orphan segments, 0 orphan cards**; and **every live unarchived track with lessons now reports
  exactly ONE import batch** (Adoption 7, Bottle Feeding 6, Fine Motor 16, Gross Motor 16, Military
  1, Postpartum Depression 6, Safety 16, Sleep 16, Speech & Language 16). No types regen (no column
  or table change).
  ⚠ **ACCEPTED CONSEQUENCE — orphaned storage.** 101 image files under `illustrations/…` in the
  `lessons` bucket and 3 `image_assets` rows are left behind. `sub_segments_image_fkey` is ON DELETE
  RESTRICT on the PARENT side (`sub_segments.image` → `image_assets.url`), so it did not block
  deleting the cards; those rows simply stopped being referenced. The tidy path is the backend's
  `purgeImagesForSubSegments` (`src/storage/purgeImages.ts`), which removes the storage object BEFORE
  the DB rows — but that is backend code and an apply is the only sanctioned write to a live
  database, so this file did the DB half only. Filed in `docs/backlog.md`.
  **UNDO:** NONE. A hard delete of generated content — no archival flag, no copy kept.
- **139 — unarchive `Sleep | Typical Dev` (e76d8561) so it shows in the live catalog** —
  **MOOSII ONLY · APPLIED Moosii (2026-12-02).** One row, one column: `archived_at` → NULL.
  128 archived it with the rest of Michelle's July "Typ Dev" set; on 2026-12-02 22:44:08 Mark set
  `test_group = 'live'` directly in Supabase but left `archived_at` set, and the CMS lists filter
  on `archived_at IS NULL`, not on the group — a live track that was still archived, so it never
  appeared. `set_track_group` could no longer fix it: the branch that clears `archived_at`
  (128:691-695) needs the row to be `legacy` AND archived, and the manual edit had already made it
  `live`, so the call would fall to 128:697 and set only the group. Hence the direct guarded UPDATE.
  Moosii 2026-12-02 (go from Mark; identity confirmed: `current_user` = postgres, system_identifier
  7481590244898220655, domain moosii, PG 15.8; file = HEAD): apply OK —
  `139 PRE-CHECK ok: domain=moosii, track=e76d8561 (Sleep | Typical Dev) test_group=live,
  archived_at=2026-11-20 12:14:40.895004+00, mode_archived=false, 0 lessons` → `UPDATE 1` →
  `139 VERIFY ok: live and unarchived, 1 audit row (actor_role service), still in
  new_user_tracks, still 0 lessons` → `COMMIT`. Post-apply read-only: `live`, `archived_at` NULL,
  `mode_archived` false, 0 lessons, present in `new_user_tracks`; `content_approvals` gained
  exactly one row — `unarchive`, actor_id NULL, actor_role `service`, 22:50:22. No types regen
  (no column or table change).
  Two triggers fired as intended: `tracks_mode_archived_sync` (no-op, flag already false) and
  `archive_guard`, whose own comment permits a no-JWT call and records it as `service` — so the
  audit says `service`, not Mark; the CMS Unarchive button would have attributed it to him.
  ⚠ **`new_user_tracks` drift, the real finding here.** That table is the "every member gets it"
  default arm (CROSS JOINed in `user_active_tracks_for_user`: 037:59, 045:50, 074:167, 119:177) and
  it still names the EMPTY July originals. The two tracks rebuilt as NEW rows carry content that
  reaches nobody through that arm: `b27a8728` Gross Motor (16 lessons) and `3caf78fa` Speech
  (16 lessons) are absent from it, while the revived originals (Fine Motor 16 — 32 until 140
  de-duplicated it, Safety 16) are wired correctly. Reconciling that list against the tracks that actually hold content is unscheduled
  work — see `docs/backlog.md`.
- **137 — admit the `onward` domain: widen the domain CHECK; onward BLOCKS published edits** —
  **APPLIED financial (2026-12-02) · APPLIED Moosii (2026-12-02).** REVIEW REQUIRED (DROP/ADD CHECK + function
  replace). FINANCIAL then MOOSII; onward inherits it through the post-137 dump and never runs it
  by hand.
  Financial 2026-12-02 (go from Mark; identity confirmed: pooler user = financial's ref,
  system_identifier 7678069749886157684, domain financial; file = HEAD): apply OK —
  `137 PRE-CHECK ok: domain=financial, guard body=ca26e28a0a0fb88b641485f6a0b5d961, check=064` →
  `ALTER TABLE` x2, `COMMENT`, `CREATE FUNCTION`, `COMMENT` → `137 VERIFY ok: body
  b5e3082372d185a5d34b68748500bee9, branch-only diff from 086, 5 triggers, CHECK widened and
  validated` → `COMMIT`. Post-apply read-only: the constraint is the three-value form, validated;
  the other four `app_settings` constraints and all five rows unchanged (domain still
  `financial`); guard body `b5e30823…`, still SECURITY DEFINER, `search_path=public`, owner and
  ACL unchanged; 5 triggers; 13 lessons / 10 published, untouched. No types regen (no column or
  table change).
  Moosii 2026-12-02 (second go from Mark; identity confirmed: pooler user = Moosii's ref,
  system_identifier 7481590244898220655, domain moosii, PG 15.8; file = HEAD): apply OK —
  `137 PRE-CHECK ok: domain=moosii, guard body=ca26e28a0a0fb88b641485f6a0b5d961, check=064` →
  `ALTER TABLE` x2, `COMMENT`, `CREATE FUNCTION`, `COMMENT` → `137 VERIFY ok: body
  b5e3082372d185a5d34b68748500bee9, branch-only diff from 086, 5 triggers, CHECK widened and
  validated` → `COMMIT`. Post-apply read-only: identical to financial — three-value constraint,
  validated; other constraints and all five `app_settings` rows unchanged (domain still `moosii`,
  so the guard still returns early: WARN, as before); guard body `b5e30823…` with owner, ACL,
  SECURITY DEFINER and `search_path` unchanged; 5 triggers; 204 lessons / 7 published. No types
  regen. **A Moosii schema dump taken from now on is the one onward's bootstrap accepts.**
  **(a)** `app_settings_domain_valid` (064) → `value IN ('moosii','financial','onward')`, DROP + ADD in
  one transaction under the same name; ADD re-validates the existing rows (one domain row per
  project — both pass). **(b)** `content_edit_policy_guard()` (086's body) with ONE changed
  condition — `IS DISTINCT FROM 'financial'` → `IS DISTINCT FROM 'financial' AND IS DISTINCT FROM
  'onward'` (D2, Mark 2026-12-02), which keeps an unseeded DB returning early exactly as before.
  Exact-md5 guarded: body `ca26e28a0a0fb88b641485f6a0b5d961` (086, live on both 2026-12-02) →
  `b5e3082372d185a5d34b68748500bee9` (137). VERIFY proves the diff is the branch alone (swapping
  it back reproduces 086's hash), the five triggers, the truth table (moosii/NULL warn,
  financial/onward block) and the validated CHECK. **Rows affected: 0.**
  **UNDO:** the commented block at the foot of the file (restores 064's CHECK and 086's body; refuses
  to run on the onward project).

Onward track (`migrations/onward/`, *** ONWARD ONLY ***, psql with `-v` parameters):
- **Schema restore (not a file) — DONE on onward 2026-12-02** (Mark's go). Mark's own `pg_dump` of
  Moosii after 137 (schema-only, `public`, with privileges, no owners), minus 13 lines that cannot
  run there (`CREATE SCHEMA public;` and the 12 `ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin`),
  restored with `psql --single-transaction -v ON_ERROR_STOP=1`: exit 0. Onward system_identifier
  **7709921036448056681**. Structure = Moosii exactly (117 tables all RLS-on, 35 views, 9
  sequences, 60 functions, 356 policies, 96 triggers; function-body and policy fingerprints equal;
  137's guard `b5e30823…`; zero rows). **Privileges did NOT match** — see 000a.
- **141 — three unique indexes that make the import's duplicates impossible** —
  **APPLIED financial (2026-12-02) · APPLIED Moosii (2026-12-03) · onward inherits it through the
  dump.** SHARED (financial · onward · Moosii). ADDITIVE: three
  `CREATE INDEX` + three `COMMENT`, no rows read or written. The PRE-CHECK refuses if any of the
  three indexes already exists OR if any existing row would conflict, so the file either installs
  all three or changes nothing.
  **WHY.** Re-importing a sheet into a track that already held its lessons created a SECOND copy
  of every row (that is what 140 cleaned up). `internal_name` is the import's stable key and 134
  already made it unique per track among live lessons — but the route compared RAW strings, so a
  title differing only in case, in internal spacing, or in which apostrophe Excel autocorrected it
  to was a different key: it missed the existence check AND slipped past 134's index. Two further
  races had no guard at all — two imports creating the same track name in one group (a
  double-clicked Import), and two `track_pipeline` jobs generating over each other on one track.
  **(a)** `lessons_track_internal_name_norm_uq` — `(track_id, NORMALISED internal_name)`
  `WHERE internal_name IS NOT NULL AND archived_at IS NULL`. Normalisation, in order: fold the 9
  quote/apostrophe variants and NBSP to ASCII → `btrim` → collapse `[[:space:]]+` to one space →
  `lower`. **ADDITIVE TO 134, not a replacement** — 134's raw index enforces a strict subset
  (equal raw strings normalise equal), so it adds no coverage, but dropping it would be a second
  riskier change for no gain and `importConflicts.ts` maps both names to the same 409.
  **(b)** `tracks_name_group_active_uq` — `((lower(btrim(track_name))), test_group)` among tracks
  that are **not MANUALLY archived**. Mode-hidden tracks (`mode_archived = true`) still hold their
  name, because a catalog switch brings them back — the same distinction `nameClash()`
  (`src/lib/trackImport.ts`) makes. Only `archived_at IS NOT NULL AND mode_archived = false` frees
  a name.
  **(c)** `jobs_one_active_pipeline_per_track_uq` — `((input->>'track_id'))`
  `WHERE type = 'track_pipeline' AND status IN ('queued','running')`. A job leaves the index the
  moment it reaches succeeded/failed/stopped, so **Resume** (a new job from a finished one) and
  Stop-then-rerun still work; a pipeline job with no `track_id` is unconstrained (NULLs do not
  conflict).
  ⚠ **(a)'s EXPRESSION MUST MATCH `internalNameKey` IN `src/lib/importNormalise.ts` CHARACTER FOR
  CHARACTER** — both files say so. Safe direction of drift: the CODE must be at least as
  aggressive. If the code folds more, a row is reported `exists` and skipped (visible in the
  response); if the INDEX folds more, the import dies on 23505.
  ⚠ **Every non-ASCII character is written as `chr(<code point>)`, on purpose** — a literal curly
  quote or NBSP in the file would be read through a Windows code page unless `PGCLIENTENCODING=UTF8`
  is set (the mojibake trap), and an index built from mojibake folds the wrong characters. `chr()`
  is IMMUTABLE and encoding-proof, so the file is pure ASCII. The VERIFY block evaluates **the
  index's own expression** on two inputs and asserts they fold to one, so a typo in it fails at
  apply time.
  **No `CONCURRENTLY`** (README rule); the three tables are tiny (76 tracks, ~5k lessons, ~700
  jobs on Moosii) so the plain form inside BEGIN/COMMIT is milliseconds.
  **Conflicts: ZERO on both live projects**, proven read-only before writing the file (financial
  and Moosii, all three conflict classes) — which is what makes this ADDITIVE rather than REVIEW
  REQUIRED.
  **Rehearsed on financial 2026-12-02** (whole file, `COMMIT` → `ROLLBACK`,
  `-v ON_ERROR_STOP=1`) before the apply, per the rehearsal rule below.
  **Financial 2026-12-02** (go from Mark in the build brief; identity confirmed:
  `system_identifier` 7678069749886157684, domain `financial`, PG 17.6; file = HEAD, committed
  before the apply): apply OK — `141 PRE-CHECK ok on domain financial: none of the three indexes
  exist, and 0 conflicts in all three (lessons normalised handle / track name+group / active
  pipelines) — so this apply is ADDITIVE` → `CREATE INDEX` + `COMMENT` ×3 → `141 VERIFY ok: 3
  valid unique indexes created; normalisation folds case, NBSP, spacing and curly quotes (verified
  against the index's own expression); 13 live lessons, 0 rows written` → `COMMIT`.
  Post-apply read-only: all three indexes present, `indisunique` and `indisvalid`, on `lessons`,
  `tracks` and `jobs`; the lessons index's definition still carries the `chr(8217)` fold (so no
  encoding damage); **134's `lessons_track_internal_name_active_uq` intact alongside it**; 13 live
  lessons, 7 tracks, domain still `financial` — nothing written.
  **Moosii 2026-12-03** (second go from Mark; identity confirmed: `system_identifier`
  7481590244898220655, domain `moosii`, PG 15.8; file = HEAD, unchanged since the financial
  apply). Whole-file rehearsal first (`COMMIT` → `ROLLBACK`, `-v ON_ERROR_STOP=1`) — identical
  output to the apply below, so the PL/pgSQL in BOTH `DO` blocks compiled before anything was
  committed. Apply OK — `141 PRE-CHECK ok on domain moosii: none of the three indexes exist, and
  0 conflicts in all three (lessons normalised handle / track name+group / active pipelines) — so
  this apply is ADDITIVE` → `CREATE INDEX` + `COMMENT` ×3 → `141 VERIFY ok: 3 valid unique indexes
  created; normalisation folds case, NBSP, spacing and curly quotes (verified against the index's
  own expression); 249 live lessons, 0 rows written` → `COMMIT`.
  Post-apply read-only: all three indexes present, `indisunique` and `indisvalid`, on `lessons`,
  `tracks` and `jobs`; the lessons index's definition still carries the `chr(8217)` fold (no
  encoding damage on PG 15 either); **134's `lessons_track_internal_name_active_uq` intact
  alongside it**; 249 live lessons, 76 tracks, domain still `moosii` — nothing written.
  **PG 15 vs PG 17 made no difference**: every function in the index expressions (`chr`,
  `translate`, `btrim`, `regexp_replace`, `lower`, `jsonb ->>`) is IMMUTABLE in both, and the
  VERIFY block proved the fold by evaluating the index's own expression on this server.
  **CODE DEPENDENCY — one-way only.** The backend tolerates this file not being applied: the
  normalised existence check and the response counts work without it and the 409 mappings simply
  never fire. What must NOT happen is the reverse — code WITHOUT the normalised existence check
  running against these indexes, which would insert and hit 23505. The check ships in the same
  commit as this file, so the two cannot separate.
  No types regen (no column or table change; `database.types.ts` does not carry indexes).
  **UNDO:** `DROP INDEX IF EXISTS` on all three names. No rows are written, so the undo is
  complete.
- **142 — `tracks.is_activity_track`, and a trigger that freezes it once the track has lessons** —
  **APPLIED financial · onward · Moosii (all three 2026-12-04, Mark's "go all 3").** SHARED
  (financial · onward · Moosii), applied in that order. ADDITIVE: one
  `ADD COLUMN IF NOT EXISTS ... NOT NULL DEFAULT false`, one new function + trigger, two
  `COMMENT`s. No rows are read for a decision and none is written — every existing track keeps
  `false`, which is exactly today's behaviour.
  **WHY (decision A1, Mark 2026-12-04, `docs/FINDINGS-activity-tracks.md`).** Activities get their
  OWN tracks and the MLP merges them into the path; nothing mixes lessons and activities inside one
  track. The flag is the single place that decision is recorded: `generate_lessons` reads
  `prompt_type = 'activity_set'` on a flagged track, and all three insert paths stamp
  `lessons.kind` from it (the output schema has no `kind` field and deliberately never gets one).
  **WHY THE GUARD.** Flipping the flag is SILENT — it does not restamp the lessons already on the
  track — so a flip after generation would leave a flagged track full of `kind='lesson'` rows (or
  the reverse). `BEFORE UPDATE OF is_activity_track` → `public.tracks_activity_flag_guard()`
  RAISEs `check_violation` with **`HINT = 'activity_track_has_lessons'`** when the track has any
  lesson; the message names the track and the count. The HINT is the stable string the CMS keys
  off. A track with no lessons flips freely, either way.
  **IT REFUSES A CHANGE, NOT A MENTION.** The guard's first test is
  `NEW.is_activity_track IS DISTINCT FROM OLD.is_activity_track`, and it `RETURN NEW`s for
  everything else. `BEFORE UPDATE OF is_activity_track` fires whenever the column is in the SET
  list WHATEVER the value, and the CMS saves a track by writing its whole fixed column list every
  time — so without `IS DISTINCT FROM` every ordinary track edit would start failing the moment
  the track had one lesson. That is the common path, not an edge case, so VERIFY probes it
  explicitly (Mark, 2026-12-04). The function is SECURITY DEFINER,
  `search_path = public, pg_temp`, REVOKEd from PUBLIC/anon/authenticated and GRANTed to
  `service_role` (the standing rule; a trigger fires regardless of EXECUTE privilege).
  **NOT TOUCHED, stated explicitly in the header:** `create_lessons_with_segments` (107 already
  passes `coalesce(l.kind,'lesson')` through `jsonb_populate_recordset`, so the payload gaining
  `kind` needs no DB change), `mlp_item_pool`, `user_active_tracks_for_user`, RLS and grants
  (`tracks` carries TABLE-level privileges for anon/authenticated, so the new column is readable
  without a `GRANT SELECT (col)` — unlike 107 on `lessons`, which is column-granted).
  **INVARIANTS 1 AND 8 ARE NOT AFFECTED** — the MLP pool is an explicit column list over `lessons`
  UNION ALL `questionnaire` with no `kind` and no join to `tracks`.
  **PRE-CHECK:** `domain IN ('financial','onward','moosii')`; fingerprints every existing `tracks`
  row (count, live count, and an md5 over id + the 10 mutable columns) into a temp table.
  **VERIFY (4a–4e):** the column is `boolean NOT NULL DEFAULT false`; 0 rows flagged; row count,
  live count and fingerprint all unchanged; the trigger exists and its definition carries
  `BEFORE UPDATE OF is_activity_track` + `FOR EACH ROW`; then the guard is EXERCISED in rolled-back
  sub-blocks — a NEGATIVE probe on a track that has lessons must raise `check_violation` AND report
  `PG_EXCEPTION_HINT = 'activity_track_has_lessons'`, and a POSITIVE probe on a track with none
  must succeed and is then undone by a sentinel `RAISE EXCEPTION 'probe_142_rollback'`; and a
  SAME-VALUE probe on a track that HAS lessons — `SET is_activity_track = is_activity_track,
  track_name = track_name` — which must SUCCEED (a `check_violation` there is reported as "the
  guard refused a same-value update … or every CMS track save breaks"), undone by its own
  sentinel. After the probes VERIFY re-proves both 0 rows flagged AND the fingerprint, so no
  probe can leave anything behind — the same-value one writes `track_name` and, through
  `set_updated_at_trigger`, `updated_at`.
  **Rehearsal (COMMIT→ROLLBACK, financial, 2026-12-04, `-X -v ON_ERROR_STOP=1`):** psql exit 0 —
  `142 PRE-CHECK ok: domain=financial; 7 existing track(s) fingerprinted, none flagged yet` →
  `ALTER TABLE` / `CREATE FUNCTION` / `REVOKE` / `GRANT` / `CREATE TRIGGER` / `COMMENT` ×2 →
  `142 VERIFY ok: tracks.is_activity_track boolean NOT NULL DEFAULT false, 0 flagged;
  7 existing track(s) unchanged (same count, same live count, same fingerprint);
  tracks_activity_flag_guard_trg is BEFORE UPDATE OF is_activity_track FOR EACH ROW; guard
  exercised: refused-with-lessons + allowed-when-empty, same-value-allowed; nothing left behind
  (fingerprint re-checked after the probes)` → `ROLLBACK`.
  **Re-rehearsed unchanged after the same-value probe was added (financial, 2026-12-04, Mark's
  request before the go):** identical output, psql exit 0, with all three probes reported —
  `refused-with-lessons + allowed-when-empty, same-value-allowed`.
  **CODE DEPENDENCY — one-way only.** The code shipping with it tolerates the column being absent
  on a deployment that has not applied yet: every read goes through an untyped client (three
  "142 bridge" sites), a missing column simply reads as undefined, and `isActivityTrack()` treats
  anything but `true` as an ordinary lesson track. The reverse is also safe — the column with no
  code is just an unread boolean.
  **TYPES.** `npm run gen:types` generates from MOOSII, so it runs only after the MOOSII apply; the
  three "142 bridge" casts come out in the same pass.
  **APPLY — all three, 2026-12-04, Mark's one go.** The working-tree file was confirmed identical
  to the commit first (`41af18f`, 298 lines, 17,778 bytes, 0 CR, md5 `a9a88290e937a36d9b21246d7e72a75d`)
  and ran exactly as committed on each project, with identity confirmed read-only before each:
  * **financial** (`postgres`, system_identifier 7678069749886157684, `domain=financial`, PG 17.6;
    7 tracks / 7 live, 13 lessons of which 3 already `kind='activity'`; no column, no function).
    `BEGIN` → `142 PRE-CHECK ok: domain=financial; 7 existing track(s) fingerprinted, none flagged
    yet (the column does not exist)` → `ALTER TABLE` / `COMMENT` / `CREATE FUNCTION` / `COMMENT` /
    `REVOKE` / `GRANT` / `DROP TRIGGER` (skipping notice) / `CREATE TRIGGER` →
    `142 VERIFY ok: … guard exercised: refused-with-lessons + allowed-when-empty,
    same-value-allowed; nothing left behind (fingerprint re-checked after the probes)` → `COMMIT`,
    psql exit 0.
  * **onward** (system_identifier 7709921036448056681, `domain=onward`, PG 17.12; 30 tracks / 30
    live, 10 lessons across 3 tracks, 1 already an activity). Same sequence, PRE-CHECK and VERIFY
    both naming **30** existing tracks, all three probes fired, `COMMIT`, psql exit 0.
  * **Moosii** (system_identifier 7481590244898220655, `domain=moosii`, **PG 15.8**; 76 tracks /
    38 live, 252 lessons across 31 tracks, 2 already activities, 5 triggers on `tracks`).
    **Whole-file rehearsal first** (`COMMIT`→`ROLLBACK`, `-X -v ON_ERROR_STOP=1`): identical
    output to the apply, so both `DO` blocks compiled on PG 15 before anything was committed —
    including `information_schema.columns.column_default`, which renders as `false` on 15 exactly
    as on 17, and the three sub-transaction probes. Then the apply: same sequence, PRE-CHECK and
    VERIFY both naming **76** existing tracks, all three probes fired, `COMMIT`, psql exit 0.
  **Post-apply, read-only, on each:** the column is `boolean` / `is_nullable=NO` /
  `column_default=false`; **0 rows flagged** on all three (7, 30 and 76 tracks, live counts
  unchanged at 7, 30 and 38); `tracks_activity_flag_guard` is `prosecdef=t` with
  `proconfig={"search_path=public, pg_temp"}` and ACL exactly
  `postgres=X/postgres | service_role=X/postgres` — so anon and authenticated hold no EXECUTE;
  `pg_get_triggerdef` is `CREATE TRIGGER tracks_activity_flag_guard_trg BEFORE UPDATE OF
  is_activity_track ON public.tracks FOR EACH ROW EXECUTE FUNCTION tracks_activity_flag_guard()`;
  `tracks` went 5 → 6 non-internal triggers on each; `anon`/`authenticated` still hold table-level
  SELECT on `tracks`, so the new column needed no column grant (as the header predicted).
  **Moosii's two existing activities are untouched (A5):** "A short meditation" and "Singing and
  Music Time", both `kind='activity'` on the **New Parents** track, which is `is_activity_track =
  false` — the one pre-existing case the decision deliberately leaves as it is. Nothing was
  written on any project beyond the DDL: every fingerprint matched before and after the probes.
  **TYPES REGENERATED** in the same commit (`npm run gen:types`, from Moosii, after its apply):
  exactly **3 added lines** — `is_activity_track: boolean` on `tracks` Row, and
  `is_activity_track?: boolean` on Insert and Update. Nothing else moved. The five
  "142 bridge" sites are gone: `coverageAudit.ts` folds the column into its typed track select and
  loses its own extra read, `generateLessons.ts` reads it through the typed client with no cast,
  `jobPreconditions.activityTrackRef` is typed, `routes/lessons.ts` coverage-accept is typed, and
  `routes/tracks.ts` keeps `db` (it used it before 142 for its RPCs) with the comment rewritten to
  say why the local type's flag stays OPTIONAL — the else-branch placeholder is a track that does
  not exist yet, and the real flag is read back from the INSERT before `lessonKind` is computed.
  `npx tsc --noEmit` clean; `npm test` 816 tests, 705 pass, 0 fail, 111 skipped.
  **UNDO:** `DROP TRIGGER tracks_activity_flag_guard_trg ON public.tracks;`
  `DROP FUNCTION public.tracks_activity_flag_guard();`
  `ALTER TABLE public.tracks DROP COLUMN is_activity_track;`. Nothing else is written, so the undo
  is complete (any `lessons.kind` already stamped on a flagged track is data, not schema, and
  survives deliberately).
- **onward/000a — make onward's `public` privileges exactly Moosii's** — **APPLIED onward
  (2026-12-04). Ran BEFORE 000.** The restore left onward with 1,540 grants Moosii does not have (all to
  anon/authenticated: 217 table, 1,253 column, 70 function — 26 SECURITY DEFINER functions such as
  `set_card_review_state` and `reset_test_account` callable with the anon key). Cause: the trap in
  the checklist below. GENERATED from Moosii's live ACLs (read-only): REVOKE ALL from PUBLIC/anon/
  authenticated/service_role on all 161 relations and 60 functions, then 598 GRANTs re-creating
  Moosii's exactly. Fingerprint-guarded: PRE-CHECK requires onward's post-restore
  `eeb6fcdfceaac226a36e245bb2753fe4` (3,969) or Moosii's `6faaf06b156b801a3bb61f0d37ed8335` (3,226,
  re-run); VERIFY requires Moosii's. **Tested 2026-12-02 on a throwaway local PG 17** set up with
  onward's exact default privileges: the same restore reproduced `eeb6fcdf…` byte-for-byte; the
  file ran clean twice (start → Moosii's fingerprint; re-run no-op); anon lost EXECUTE on
  `set_card_review_state` / `reset_test_account`, `is_admin` stayed open, PG 17 `MAINTAIN` is gone.
  What remains anon-executable among SECURITY DEFINER functions is Moosii's own set: 12 trigger
  functions (not callable via the API) and `renumber_track_priorities` /
  `renumber_track_priority_order`, kept open on purpose by 094/095 (they raise unless `is_admin()`).
  Onward 2026-12-04: PRE-CHECK dry-evaluated read-only first (fingerprint `eeb6fcdfceaac226a36e245bb2753fe4`,
  3,969 grants — exactly the documented post-restore state), then a full COMMIT→ROLLBACK rehearsal
  clean, then applied: `onward 000a PRE-CHECK ok: system_identifier 7709921036448056681, fingerprint
  eeb6fcdfceaac226a36e245bb2753fe4 (3969 grants)` → `onward 000a VERIFY ok: privileges = Moosii's
  (3226 grants); SECURITY DEFINER functions anon can execute (besides is_admin/is_super_admin): 14`
  → COMMIT. Post-apply read-only, onward vs Moosii — **identical on all four**: anon table grants
  896/896, authenticated 1016/1016, anon EXECUTE on public functions 24/24, authenticated 26/26
  (60 functions either side, excluding Supabase's `rls_auto_enable`). Before the apply those were
  1064 / 1064 / 61 / 61 — i.e. anon could execute EVERY public function.
- **onward/000 — bootstrap a fresh onward project** — **APPLIED onward (2026-12-04),** after the
  one-line VERIFY fix recorded at the foot of this entry. Run once on a NEW project restored from a
  post-137 Moosii schema dump. Adds what a dump does not carry (the onward
  equivalent of financial's 087 + 088 + 128's seed): the three `auth.users` triggers; the three
  `storage.objects` triggers; `sync_image_assets_from_storage` rebuilt from the dumped body with
  ONLY the project ref swapped for the `onward_ref` parameter; the `lessons` bucket; seed rows
  `app_settings ('domain','onward')`, `consts` (Moosii's values), `catalog_mode_switches` mode
  `live`. NO prompt rows (generation off, D4), no cron, no Vault — VERIFY asserts all three empty.
  PRE-CHECK refuses unless `app_settings` is empty (or already onward), the schema is 136+137, the
  ref is not Moosii's or financial's, and the five trigger-function bodies are the known ones.
  Onward 2026-12-04: all 8 PRE-CHECK conditions dry-evaluated read-only — all PASS. The full
  COMMIT→ROLLBACK rehearsal then FAILED in VERIFY, writing nothing (psql exit 3, whole transaction
  rolled back; onward re-verified unchanged afterwards — `app_settings`/`consts`/`catalog_mode_switches`
  all 0 rows, no buckets, sync function still naming Moosii, 000a's privileges intact).
  ⚠ **THE TRAP — a `to_regclass` guard does NOT protect a static reference to a missing relation.**
  VERIFY's line `IF to_regclass('cron.job') IS NOT NULL AND EXISTS (SELECT 1 FROM cron.job)` raises
  `ERROR: relation "cron.job" does not exist`. PL/pgSQL PLANS the whole IF condition before
  evaluating it, so `cron.job` must resolve even though the guard is false; `AND` does not
  short-circuit at plan time. **pg_cron is deliberately NOT enabled on onward** (stand-up step 4),
  so `cron.job` is absent there and present on financial and Moosii — which is why this file, the
  only onward-only one, is where it surfaces. (`vault.secrets` on the next line is safe today only
  because supabase_vault IS a new-project default; the same line would fail if it were not.)
  **FIXED (committed 2026-12-04, Mark's go):** both guards nested with a dynamic
  `EXECUTE 'SELECT EXISTS (…)' INTO v_any`, so the relation is never planned unless it exists.
  `vault.secrets` got the same shape even though supabase_vault IS a new-project default —
  relying on that is what caused this. Only VERIFY changed; PRE-CHECK, the installed objects and
  the seeds are untouched.
  Onward 2026-12-04, second rehearsal clean, then applied: `onward 000 PRE-CHECK ok: ref
  kgidcpuvsktqwwrzyvne, domain row (none yet)` → 6 × (DROP TRIGGER … skipping / CREATE TRIGGER) →
  `onward 000: sync_image_assets_from_storage now targets https://kgidcpuvsktqwwrzyvne.supabase.co`
  → 4 × `INSERT 0 1` (bucket, domain, consts, catalog_mode_switches) → `onward 000 VERIFY ok: 6
  triggers, sync → kgidcpuvsktqwwrzyvne, lessons bucket, domain/consts/catalog seeded, no prompts`
  → COMMIT, psql exit 0.
  Post-apply read-only: `app_settings.domain` = `onward`; `consts` row 1 (mlp_limit 20, daily 50,
  moosi 10); `current_catalog_mode()` = `live`; `lessons` bucket public, 52428800; all 6 named
  triggers present; the sync function targets `https://kgidcpuvsktqwwrzyvne.supabase.co` and names
  neither other project; `prompts`/`prompt_blocks` 0/0 (D4); 000a's 896 anon table grants intact;
  0 tracks, 0 lessons, 0 auth users.
  ⚠ **The file's own rolled-back trigger check (foot of the file) was never run** — the local
  sandbox refused the `INSERT INTO auth.users`, rollback or not. **Both halves are nonetheless
  proven at runtime (2026-12-04), so the check is moot:** Mark's dashboard sign-up fired
  `create_new_user` (see 001 below), and step 17's smoke test uploaded an image, after which a
  read-only check found 1 `storage.objects` row and 1 `image_assets` row whose `url` carries
  onward's own project ref — `sync_image_assets_from_storage` fires and points at the right
  project. Smoke test record: `docs/onward-standup.md` step 17.
- **onward/001 — Mark's CMS profile** — **APPLIED onward (2026-12-04).** After Mark's onward auth
  account exists (`mark_uid` parameter, supplied at apply time — the repo does not commit account
  uids or emails): `super_admin`, `can_review_editorial = true`, `can_approve_clinical = false`,
  `can_publish = false` (D1). VERIFY asserts zero clinical approvers and zero publishers on the
  whole project.
  Onward 2026-12-04: before applying, a read-only check confirmed 000's `new_user_trigger` had
  fired for the dashboard-created account — `public."user"` row present, role `user`, all three
  capabilities false, and one `user_configurations` row (which only exists because 000 seeded
  `consts`). **That is the runtime proof of the sign-up trigger that 000's own rolled-back check
  could not supply.** COMMIT→ROLLBACK rehearsal clean, then applied: PRE-CHECK ok → `INSERT 0 1`
  (the ON CONFLICT DO UPDATE branch, raising the existing row) → `onward 001 VERIFY ok:
  super_admin, editorial only; 0 clinical approvers, 0 publishers` → COMMIT, psql exit 0.
  Post-apply read-only: 1 user on onward, role `super_admin`, `can_review_editorial = t`,
  `can_approve_clinical = f`, `can_publish = f`; project-wide **0 clinical approvers, 0
  publishers** (D1 holds as a property of the project, not just of Mark's row).
- **onward/002 — the generation seed (slice 2)** — **APPLIED onward (2026-12-04).** onward was restored
  from a schema-only dump, so `prompts`, `prompt_blocks` (the `card_positions` singleton
  included), `content_size_profiles`, `voice_lint_rules` and `topics` are all EMPTY and nothing
  can be generated. 002 seeds the v1 set from `docs/cancer/onward-prompts-draft.md` (Mark's
  approved v1 voice, 2026-12-04): 7 `prompts` rows (segment — the DEFAULT tone "Steady
  Companion" — quiz, the three reviewers, lesson, coverage_audit), 5 `prompt_blocks`
  (tone/steady_companion, structure/onward_arc, structure/activity_v1,
  card_positions/card_positions_v1, grounding/grounding_v1), 1 size profile, 26
  `voice_lint_rules` and 8 topics.
  **Provenance is marked per value in the file.** (a) VERBATIM from live Moosii, md5-asserted at
  generation time: `grounding_v1`, the segment and quiz `scope`, the `output_schema` for segment,
  quiz and all three reviewers (identical on Moosii and financial — checked), and the four
  internal-term lint rules. (a') VERBATIM from live FINANCIAL: the `lesson` and `coverage_audit`
  `output_schema`, which differ from Moosii's in exactly one way — `min_child_age` /
  `max_child_age` are typed `["integer","null"]`. **onward has no age axis (D5), so Moosii's
  integer-only schema would force the model to invent month numbers.** (b) everything else is
  rewritten for onward, following financial's rows (themselves the de-parented Moosii text).
  PRE-CHECK refuses unless `app_settings.domain = 'onward'` AND all five tables are empty.
  VERIFY checks the counts, that the active prompt types are exactly the expected seven, that the
  (c) list (`classify_update`, `questionnaire`, `questionnaire_checkin`, `lesson_titles`) is
  absent, that the default segment tone has all four layers wired with a NULL `length_block_id`
  and a `gpt-*` model, that the quiz is `gpt-*` too (segment content and quiz hardcode
  `getLLMClient("openai")`), that `review_best_practices` carries BOTH the `{{card_positions}}`
  token and a `card_positions_block_id`, that the three name-resolved blocks exist, that every
  copied `output_schema` still matches its recorded md5, that both curriculum schemas accept a
  null age, and that **no seeded text names a baby, child or parent**.
  ⚠ That last check is WORD-BOUNDARY based (`~* '\y<word>\y'`), with the plural and derived
  forms spelled out, NOT the naive substring check the brief asked for — which is unsatisfiable
  and wrong: `min_child_age` is the schema's own field name and MUST appear in two prompts
  (underscore is a word character, so a boundary check does not see "child" there), while
  "moment" contains "mom" and "transparency" contains "parent".
  ⚠ `card_positions_v1` is NOT the byte-verbatim copy Mark asked for. It cannot be: Moosii's row
  says "Parents read cards", "a tired parent" and "the infant will exhibit", and its takeaway rule
  ("Memorable beats warm") contradicts onward's own structure block, which ends on an invitation
  at the reader's own pace — the two layers are concatenated into one prompt. It is Moosii's row
  with the wording swapped and that one rule aligned; financial's row is the same kind of swap.
  ⚠ `voice_lint_rules` patterns are LITERAL phrases, not regex (`src/lib/voiceLint.ts` escapes
  them), so the draft's eight regex rules became 22 rows and three could not be expressed at all:
  the percentage rule (no character classes, and `%` can never match), the emoji range, and
  bare "won"/"lost" — dropped deliberately, because `won` matches "won't".
  Drafted 2026-12-04 and dry-run end to end first on a throwaway local PG 17.11 cluster against
  stub tables (PRE-CHECK ok → 16 inserts → VERIFY ok → COMMIT, psql exit 0), with all three
  PRE-CHECK refusals exercised (already-seeded, wrong domain, absent domain row). That dry run
  caught two real defects: a trailing `--` comment had swallowed an INSERT, and — with
  `core.autocrlf=true` — a CRLF checkout would have silently seeded carriage returns into all 11
  text columns, which is why VERIFY now refuses a CRLF copy and `.gitattributes` pins the file to
  LF.
  Onward 2026-12-04 (Mark's go; ⚠1–⚠3 above accepted as drafted): identity confirmed read-only
  first — `postgres.kgidcpuvsktqwwrzyvne`, system_identifier **7709921036448056681**, PG 17.12,
  `app_settings.domain` = `onward`, all five tables 0 rows. COMMIT→ROLLBACK rehearsal on onward
  itself clean (same notices, `ROLLBACK`, psql exit 0; re-checked after — still 0 rows
  everywhere). Then applied, the file exactly as committed:
  `onward 002 PRE-CHECK ok: domain=onward; prompts, prompt_blocks, size profiles, lint rules and
  topics all empty` → `INSERT 0 1` ×6 → `INSERT 0 8` → `INSERT 0 26` → `INSERT 0 1` ×7 →
  `onward 002 VERIFY ok: 7 prompts (segment default tone wired, 3 reviewers, lesson +
  coverage_audit on the null-age schema), 5 blocks, 1 size profile, 26 lint rules, 8 topics;
  schema hashes match; no banned word in any seeded text` → COMMIT, psql exit 0.
  Post-apply read-only: 7 / 5 / 1 / 26 / 8 rows. The verbatim claims hold against live —
  `grounding_v1` md5 `17d937caf1097e817e047e9980d12b8b` (541 chars, = Moosii); segment schema
  `d8d80213…`, quiz `a7a28a4b…`, best-practices `cf4463f4…`, doc-grounded `a03d7fb1…`,
  factual-smell `bb77e645…` (all = Moosii); lesson `59a008ae…` and coverage_audit `f642eb19…`
  (both = FINANCIAL, and both differ from Moosii's `9622db83…` / `f4f8ae64…` — the null-age
  schemas, as intended). Wiring by name: segment → `steady_companion` + `onward_arc` +
  `onward_standard` + `card_positions_v1`, `length_block_id` NULL; `review_best_practices` →
  `card_positions_v1`; quiz → nothing (voice is in its system_message). **0 text columns contain a
  carriage return**, and none of `classify_update` / `questionnaire` / `questionnaire_checkin` /
  `lesson_titles` exists. All 26 lint rules are severity `error`, so all 26 also feed the "## Avoid"
  prevention block in the generation prompt.

- **onward/003 — the 29 demo tracks** — **APPLIED onward (2026-12-04).**
  The catalogue onward's demo runs on. Source is `docs/cancer/onward-tracks-insert.xlsx`, sheet
  "Tracks", rows 2–30 — all 29 carry `insert = Y`. The file is GENERATED from the workbook, not
  retyped, so every name and description is byte-for-byte the sheet's (all plain ASCII; no quoting
  hazards). Blue columns are the data; the ten grey columns (journey_phase … hold_reason) are
  reference only and are NOT stored.
  **Mapping:** `track_name`/`description` → the same columns; `track_type` → the EXACT value the
  onward CMS registry offers — `foundations` / `transition` / `physical` / `emotional` / `life`
  (lowercase values, Capitalized labels; `moosii-cms src/domains/onward.ts` `trackTypes`, read-only
  2026-12-04), so the sheet's Capitalized text is the label and the lowercase value is what is
  stored; sheet `order` 1–29 → `tracks."order"` (reserved word, quoted); the same sequence →
  `tracks.priority = slot * 50` (T01 = 50 … T29 = 1450), which is the CMS reorder convention, not
  an invention — `renumber_track_priority_order` sets `priority = u.ord * 50` for the ids in
  displayed order and the CMS lists tracks `.order('priority', { ascending: true, nullsFirst:
  false })` (`moosii-cms src/data/tracks.ts:200`, RPC at `:250`, "Re-space ALL ordered tracks to
  50,100,150…"), so LOWER sorts FIRST and T01 leads; `created_by` → `onward-workbook` on all 29;
  `test_group` → `live` (NOT NULL, no default, CHECK in live/mem/mdm/legacy); `default_track = Y`
  on T01 → one `public.new_user_tracks` row, the same insert pattern as financial's 084 §7.
  `weight` (30), `mode_archived` (false), `archived_at`, `last_updated` and
  `new_user_tracks.reason_label` are all left at their defaults.
  **`track_code` (T01…T29) is NOT STORED** — `tracks` has no internal-name/code/slug column (14
  columns, checked read-only), so per the brief it is skipped. It survives as the `slot` and the
  trailing comment in the seed table, and as the deterministic uuid
  `0d030000-0000-4000-8000-0000000000NN` where NN is the T-number — so a later migration can name a
  track without a name lookup.
  **Flags (in the file's header, none blocking):** 1. BOTH `"order"` and `priority` carry the
  sequence, by different conventions — `"order"` the literal 1–29 (read by nothing in this
  backend; on Moosii 48 of ~70 tracks still sit on the default `order = 2`), `priority` the
  `slot * 50` the CMS sorts by. `priority` is ALSO what the MLP reads as `track_priority`
  (`src/jobs/handlers/rebuildMlp.ts:487`), so the sequence is not purely cosmetic — it is the track
  ordering the plan builder sees. Mark's instruction, 2026-12-04. 2. `track_type` is stored
  lowercase per the registry, which also agrees with the one pre-existing onward track
  (`emotional`), so the project ends up with one spelling per type and every row resolves in the
  CMS dropdown; the column itself is free text with no CHECK, and none of the five is the one
  string that changes behaviour (`Age`, `src/mlp/generateFullMLP.ts:209`). 3. `tracks.track_name`
  has NO unique index, unlike `lessons` since 061, so the PRE-CHECK is the ONLY duplicate
  protection. 4. the two HOLD notes sit in a reader-facing column. 5. the pre-existing track is
  left untouched so it keeps `order = 2` AND `priority = 100`, both tying with T02; neither column
  is unique, so only those two sort in an undefined order relative to each other, and one
  drag-and-drop in the CMS re-spaces all 30.
  **PRE-CHECK:** domain = `onward`; 29 seed rows with 29 distinct names; none of those names already
  live (case-insensitive, trimmed); records the pre-insert row counts so VERIFY can prove nothing
  else moved. **VERIFY:** 29 rows `created_by = onward-workbook`, all `test_group = live`, every
  field equal to the seed table (name, description, type, order, priority, created_by, test_group,
  not archived), T18 and T29 descriptions beginning `HOLD:` and exactly 2 such rows, T01 in
  `new_user_tracks` exactly once and that table up by exactly 1, `tracks` up by exactly 29, 29
  distinct order values AND 29 distinct priorities, every row at `priority = slot * 50`, that
  `priority ASC` really starts `Getting Started < After the Bell: What Now? < Your Follow-up Care`,
  and no carriage return in any seeded text (the 002 CRLF trap; the file is pinned `text eol=lf` in
  `.gitattributes`).
  **Rehearsal (COMMIT→ROLLBACK, onward, 2026-12-04; re-run unchanged after the priority and
  track_type edits):** `INSERT 0 29` into the seed table →
  `onward 003 PRE-CHECK ok: domain=onward; 29 seed rows, 29 distinct names, none of them already
  live; 1 existing track(s) will be left untouched` → `INSERT 0 29` + `INSERT 0 1` → `onward 003
  VERIFY ok: 29 tracks created_by onward-workbook, all test_group live, every field matching the
  sheet; T01 Getting Started registered in new_user_tracks exactly once; T18 and T29 descriptions
  begin HOLD:; no carriage returns; pre-existing rows untouched` → `ROLLBACK`, psql exit 0 (the
  VERIFY notice now also names the lowercase track_type and `priority = slot * 50`). A
  read-only re-check after it proved nothing was written (tracks 1, workbook-tracks 0,
  new_user_tracks 0).
  **APPLY (onward, 2026-12-04, Mark's go).** Identity confirmed read-only first: `postgres`,
  system_identifier 7709921036448056681, PG 17.12, `domain = onward`, 1 track and 0
  `new_user_tracks` rows; the working-tree file identical to the commit (323 lines, 23,685 bytes,
  0 CR). The file ran exactly as committed:
  `BEGIN` → `CREATE TABLE` → `INSERT 0 29` (seed table) → `CREATE TABLE` →
  `NOTICE: onward 003 PRE-CHECK ok: domain=onward; 29 seed rows, 29 distinct names, none of them
  already live; 1 existing track(s) will be left untouched` → `INSERT 0 29` (tracks) →
  `INSERT 0 1` (new_user_tracks) →
  `NOTICE: onward 003 VERIFY ok: 29 tracks created_by onward-workbook, all test_group live, every
  field matching the sheet (track_type lowercase per the onward CMS registry, priority = slot * 50
  so priority ASC gives workbook order); T01 Getting Started registered in new_user_tracks exactly
  once; T18 and T29 descriptions begin HOLD:; no carriage returns; pre-existing rows untouched`
  → `COMMIT`, psql exit 0.
  **Post-apply, read-only:** `tracks` 30 (29 workbook + the one pre-existing), `new_user_tracks` 1
  = Getting Started at priority 50. track_type now holds exactly the five registry values —
  physical 11, emotional 8, life 6, foundations 3, transition 2 — and nothing else in the project.
  29 distinct priorities, 50 … 1450; `priority ASC` gives Getting Started, After the Bell: What
  Now?, Your Follow-up Care, Rebuilding Energy … Welcome Back, Getting Through Treatment Days,
  Facing a Recurrence. The two HOLD rows are When Mood Is Low (900) and Facing a Recurrence (1450).
  0 rows with a carriage return, 0 off-default weights, 0 archived, 0 mode_archived. The one tie
  predicted by flag 5 is visible: `Preparing for a checkup` and `After the Bell: What Now?` both
  sit at priority 100 / order 2.

- **onward/004 — the `activity_set` prompt row** — **APPLIED onward (2026-12-05, Mark's go) ·
  rehearsed 2026-12-04.** *** ONWARD ONLY ***. ADDITIVE: ONE `INSERT` into `public.prompts`. No DDL, no
  UPDATE, no DELETE, and it flags no track.
  **WHY.** 142 gave `tracks` the `is_activity_track` flag and decision A2 routes
  `generate_lessons` on a flagged track to `prompt_type = 'activity_set'` — but 142 deliberately
  seeded no prompt rows, because that is one file per domain. This is onward's. Until it is
  applied, flagging an onward track makes generation fail with the intended sentence, "no
  activity_set prompt for this domain …" (`src/lib/activityTracks.ts`).
  **ONE ROW, STRUCTURALLY.** `prompts_one_active_per_type` (partial unique on `prompt_type` WHERE
  `is_active AND prompt_type <> 'segment'`) already makes a second active row impossible, which is
  what the loader needs — it reads `.eq(prompt_type).eq(is_active,true).single()`.
  **THE SCHEMA IS COPIED, NOT RETYPED.** The statement is an `INSERT … SELECT` from the live
  active `lesson` row, so `output_schema` is byte-identical by construction. PRE-CHECK asserts the
  SOURCE row's md5 is `59a008aea88e96e03e9d6e22114d9332` (the hash onward/002 already guards —
  financial's null-age variant, D5); VERIFY asserts the NEW row's md5 equals BOTH that constant AND
  the live lesson row's, so the two cannot drift and the constant cannot go stale unnoticed. The
  schema keeps its internal name `lesson_stubs` and its `lesson_name` / `min_child_age` fields on
  purpose — byte-identical means byte-identical, one handler code path parses both, and the
  system_message tells the model those historical names carry activities here.
  **MODEL SETTINGS COPIED TOO**, in the same SELECT: `model`, `temperature`, `max_tokens`,
  `question_count`, `scope`, `tone` and all four block ids. On onward that is gpt-4o / 0.7 / 3000 /
  1 with scope, tone and every block id NULL. `default` false, `is_active` true.
  **THE SYSTEM MESSAGE** (9,374 chars, written for this file from Mark's brief) keeps the lesson
  row's MECHANICAL instructions so the stubs stay valid for the shared schema and for
  `createLessonStubs` — clinical preamble, NO DEVELOPMENTAL WINDOW, TOPIC, PRIORITY banding,
  SAFETY_SENSITIVE, the two-names rule, OUTPUT. What it replaces is the curriculum reasoning:
  activities are things the reader DOES, small enough for a low-energy day, offered as an
  INVITATION with no target/streak/homework; **the anti-redundancy rule is INVERTED on purpose**
  (the lesson prompt rejects an overlapping TOPIC, this one allows two activities about the same
  thing and rejects the same ACTION twice — variety of KIND is the bar); movement is gentle,
  self-paced everyday activity only, with no distance, duration, step count, intensity, pace,
  heart rate, reps/sets or progression, and every movement item tells the reader to check with
  their care team AND is `safety_sensitive`; strength training, neuropathy and lymphedema are never
  proposed, and AUTHOR INSTRUCTIONS explicitly cannot lift that or the movement boundary (the one
  capped author override); no medical, medication, supplement or diet-target advice; no battle
  language; never the word "survivor".
  **PRE-CHECK:** `domain = 'onward'`; ZERO `activity_set` rows (active or not); exactly one active
  `lesson` row; its `output_schema` md5 as above; fingerprints the 7 existing `prompts` rows.
  **VERIFY (3a–3h):** exactly 1 active non-default `activity_set` row; `prompts` up by exactly 1
  and the eight active types are the expected set; the schema hash matches the constant AND the
  lesson row AND is still the null-age variant; every copied model setting equals the lesson row's
  (`IS NOT DISTINCT FROM`, so NULLs compare equal) and the model is `gpt-%`; **the 7 pre-existing
  rows are unchanged** (same fingerprint — this file may only INSERT); no carriage return in the
  seeded text (the 002/003 CRLF trap; the file is pinned `text eol=lf` in `.gitattributes`); the
  onward/002 banned-word list finds nothing (the schema's own `min_child_age` field names are not
  matched — `\y` does not break on an underscore); and seven guardrail phrases must still be
  present by name (`strength training`, `neuropathy`, `lymphedema`, `care team`, `survivor`,
  `battle language`, `invitation`), which catches an edit that reworded one away.
  **Rehearsal (COMMIT→ROLLBACK, onward, 2026-12-04, `-X -v ON_ERROR_STOP=1`):** psql exit 0 —
  `onward 004 PRE-CHECK ok: domain=onward; no activity_set row yet; the active lesson row carries
  the expected output_schema (md5 59a008aea88e96e03e9d6e22114d9332); 7 existing prompts row(s)
  fingerprinted` → `INSERT 0 1` → `onward 004 VERIFY ok: 1 active activity_set row (non-default,
  9374 chars), output_schema byte-identical to the lesson row (md5 59a008…, null-age variant),
  model/temperature/max_tokens/question_count and all four block ids copied from it; 8 active
  prompt_types; the 7 pre-existing rows unchanged (same fingerprint); no carriage return, no banned
  word, all 7 guardrail phrases present` → `ROLLBACK`. A read-only re-check after it proved nothing
  was written (7 prompts rows, 0 `activity_set`).
  **APPLY (onward, 2026-12-05, Mark's go).** Identity confirmed read-only first: `postgres`,
  system_identifier 7709921036448056681, PG 17.12, `domain = onward`, 7 prompts rows, 0
  `activity_set`, the active lesson row still at md5 `59a008aea88e96e03e9d6e22114d9332`; the
  working-tree file identical to the commit (`caf8874`, 410 lines, 24,637 bytes, 0 CR, md5
  `950813645dc6de53791bbc4c58f1656f`). The file ran exactly as committed:
  `BEGIN` → `CREATE TABLE` (temp fingerprint) →
  `NOTICE: onward 004 PRE-CHECK ok: domain=onward; no activity_set row yet; the active lesson row
  carries the expected output_schema (md5 59a008aea88e96e03e9d6e22114d9332); 7 existing prompts
  row(s) fingerprinted` → `INSERT 0 1` →
  `NOTICE: onward 004 VERIFY ok: 1 active activity_set row (non-default, 9374 chars),
  output_schema byte-identical to the lesson row (md5 59a008aea88e96e03e9d6e22114d9332, null-age
  variant), model/temperature/max_tokens/question_count and all four block ids copied from it; 8
  active prompt_types; the 7 pre-existing rows unchanged (same fingerprint); no carriage return,
  no banned word, all 7 guardrail phrases present` → `COMMIT`, psql exit 0.
  **Post-apply, read-only:** `prompts` 8. The `activity_set` row is `is_active`, not `default`,
  gpt-4o / 0.7 / 3000 / 1 with NULL scope and tone — every one identical to the `lesson` row —
  system_message 9,374 chars with no CR, and `output_schema` md5 equal to the lesson row's
  (`59a008aea88e96e03e9d6e22114d9332`). The eight active types are
  `activity_set,coverage_audit,lesson,quiz,review_best_practices,review_doc_grounded,review_factual_smell,segment`.
  **NO TYPES REGEN** — no column or table change.
  **UNDO:** `DELETE FROM public.prompts WHERE prompt_type = 'activity_set';` (onward only). Nothing
  else is written.

- **143 — `tracks.classifier_eligible`: the classifier's own eligibility flag** — **APPLIED ON
  ALL THREE (2026-12-06): financial, then onward, then Moosii, each on its own go.** Rehearsed
  clean on all three the same day. SHARED (`moosii|financial|onward`).
  ADDITIVE and INERT: one `ADD COLUMN IF NOT EXISTS classifier_eligible boolean NOT NULL DEFAULT
  true` + a `COMMENT`. No trigger, no backfill, no data change — every existing row reads `true`,
  which is exactly today's behaviour.
  **WHY.** `assembleCatalog()` is the SINGLE DOOR the classifier sees: it loads the unarchived
  tracks, `applyGate` drops any proposal whose `track_id` is not in that catalogue, so a track
  absent from the catalogue cannot be auto-added by any classify path. Until now the only way to
  keep a track out was to ARCHIVE it — which also hides it from the CMS and the app and stops
  content being written for it (invariant 6). This flag separates the two: *a human may put people
  on this track; the classifier may not.* Needed first for onward, whose demo catalogue contains
  two tracks that must never be auto-added (see `onward/008`), and asked for as the GUARD BEFORE
  the free-text slice (Mark, 2026-12-06; `docs/FINDINGS-onward-freetext.md` §4, option B).
  **NOT ARCHIVAL, deliberately:** a flagged track stays visible everywhere, keeps its published
  lessons in `mlp_item_pool`, and plans that already include it are untouched. A human can still
  add it by hand — this is not a "nobody may ever reach it" switch (open question Q1 in the
  findings).
  **PRE-CHECK:** `app_settings.domain IN ('moosii','financial','onward')` — it ACCEPTS onward (the
  109-136 trap: every shared file in that range RAISEs on it); `public.tracks` present; and if the
  column already exists, it must already be NOT NULL with DEFAULT true (so a half-made column is
  caught instead of accepted).
  **VERIFY:** type `boolean`, NOT NULL, DEFAULT `true`; **zero rows are already `false`** (proving
  the file is inert on its own); the `tracks` row count unchanged; and
  `has_column_privilege('anon'|'authenticated','public.tracks','classifier_eligible','SELECT')`
  both true — 107 needed an explicit `GRANT SELECT (kind)` on `lessons` because that table is
  column-granted, whereas `tracks` is table-granted (142's precedent), so the new column inherits
  and the app/CMS readers keep working.
  **REHEARSALS (2026-12-06, COMMIT->ROLLBACK, psql exit 0 each, wrote nothing).** financial:
  `143 PRE-CHECK ok: domain=financial, public.tracks present with 7 row(s), classifier_eligible
  absent` -> `143 VERIFY ok: tracks.classifier_eligible boolean NOT NULL DEFAULT true; all 7
  track(s) eligible (inert, as intended); anon and authenticated can SELECT it with no explicit
  grant`. onward: the same with **31** rows. Moosii (PG 15.8): the same with **76** rows.
  **CODE SIDE (shipped ahead of the apply, tolerating the old schema per CLAUDE.md).**
  `src/lib/classifyCatalog.ts` now filters on the column, through `loadCatalogTracks`
  (`src/lib/classifierEligibility.ts`, pure + unit-tested): on `42703`/`PGRST204` — the column
  missing, i.e. this project has not applied 143 yet — it retries UNFILTERED and warns loudly that
  every unarchived track is proposable until the migration lands; any OTHER error throws. There is
  exactly ONE `tracks` query in that file, asserted by the test.
  **APPLIED (financial, 2026-12-06, Mark's go).** Identity confirmed read-only first: user
  `postgres`, system_identifier **7678069749886157684**, PG **17.6**, `domain = financial`, 7
  tracks, `classifier_eligible` absent; the working-tree file byte-identical to the commit
  (`git diff HEAD` empty, 169 lines, 0 CR, md5 `090f464e93286337394c1b4c9f772c58`). Verbatim:
  `143 PRE-CHECK ok: domain=financial, public.tracks present with 7 row(s), classifier_eligible
  absent` -> `ALTER TABLE` + `COMMENT` -> `143 VERIFY ok: tracks.classifier_eligible boolean NOT
  NULL DEFAULT true; all 7 track(s) eligible (inert, as intended); anon and authenticated can
  SELECT it with no explicit grant` -> `COMMIT`, psql exit 0.
  **Post-apply, read-only (financial):** `boolean`, `is_nullable = NO`, `column_default = true`;
  7 tracks, **7 eligible / 0 ineligible** (so the apply changed no behaviour, as intended);
  `has_column_privilege` true for BOTH `anon` and `authenticated` with no explicit grant; the
  column comment present.
  **APPLIED (onward, 2026-12-06, Mark's go).** Identity confirmed read-only first: `postgres`,
  system_identifier **7709921036448056681**, PG **17.12**, `domain = onward`, 31 tracks, column
  absent; and all three relevant track rows read back by id BEFORE the apply (T15 *Living with Fear
  of Recurrence*, T18 *When Mood Is Low*, T29 *Facing a Recurrence* — the last two with descriptions
  beginning `HOLD:`). File byte-identical to its commit. Verbatim: `143 PRE-CHECK ok: domain=onward,
  public.tracks present with 31 row(s), classifier_eligible absent` -> `ALTER TABLE` + `COMMENT` ->
  `143 VERIFY ok: tracks.classifier_eligible boolean NOT NULL DEFAULT true; all 31 track(s) eligible
  (inert, as intended); anon and authenticated can SELECT it with no explicit grant` -> `COMMIT`,
  psql exit 0. (`onward/008` was applied immediately after, in the same session — see its entry.)
  **APPLIED (Moosii, 2026-12-06, Mark's go).** Identity confirmed read-only first: `postgres`,
  system_identifier **7481590244898220655**, PG **15.8**, `domain = moosii`, **76 tracks of which 38
  archived**, column absent; file byte-identical to its commit. Verbatim: `143 PRE-CHECK ok:
  domain=moosii, public.tracks present with 76 row(s), classifier_eligible absent` -> `ALTER TABLE` +
  `COMMENT` -> `143 VERIFY ok: tracks.classifier_eligible boolean NOT NULL DEFAULT true; all 76
  track(s) eligible (inert, as intended); anon and authenticated can SELECT it with no explicit
  grant` -> `COMMIT`, psql exit 0.
  **Post-apply, read-only (Moosii):** `boolean` / NOT NULL / DEFAULT `true`; 76 tracks, **76
  eligible / 0 ineligible**; `has_column_privilege` true for both `anon` and `authenticated`; and
  the catalogue `assembleCatalog()` now sees is **38** tracks — unchanged, because all 38 exclusions
  are archival, exactly as before 143.
  **TYPES REGENERATED** after the Moosii apply (`npm run gen:types`, which reads MOOSII, so it had
  to be last): the diff is **exactly 3 lines** — `classifier_eligible: boolean` on `tracks` Row and
  `classifier_eligible?: boolean` on Insert and Update. Nothing else moved. The stale
  `(db as any)` bridge in `classifyCatalog.ts` — which existed for `archived_at`, not for this
  column — was dropped in the same pass; only the thenable->Promise cast remains, which says nothing
  about the row shape. `npx tsc --noEmit` clean, `npm test` 857/746 pass/111 skipped/0 fail.
  **UNDO:** `ALTER TABLE public.tracks DROP COLUMN classifier_eligible;`
  **APPLY ORDER WAS: financial -> onward -> Moosii, each on its own go** (Mark, 2026-12-06).

- **144 — the self-reported physical-symptom layer: `symptom_responses` + `symptom_detections`** —
  **APPLIED ON ALL THREE (2026-12-06 — financial Go A, onward Go B, Moosii Go D).** SHARED
  (`moosii|financial|onward`). ADDITIVE: two NEW tables and nothing else — no column on an existing
  table, no trigger, no data, no change to any existing object.
  **WHY** (Mark, 2026-12-06): onward's free text comes from adults living after cancer, and a
  self-reported NEW or CHANGED physical symptom is its own signal — not distress, not child health.
  The model extracts it; CODE acts: every proposed enrichment for that update is dropped
  (`applySymptomGate`), and ONE fixed "contact your care team" response is shown, which REPLACES the
  ack and sits below a child's emergency, above same_day.
  **WHY A THIRD SIBLING rather than reuse** — all three alternatives were considered and rejected:
  `health_responses` + a new band would drag the CHILD-health layer back on (it also needs
  health_red_flags + health_urgency_rules and `child_health` in the prompt schema, and onward has
  child health deliberately OFF); `distress_responses` + a new tier would put a physical symptom
  inside the distress machinery, where `narrowDistress` exists precisely to strip symptom wording
  OUT and `downgraded_from` + invariant 11's never-downgrade rule apply; `response_templates` + a new
  key has no `resources`, no `is_provisional`, and `selectVariant` deliberately ROTATES variants so
  acks don't repeat, while a fixed safety-adjacent response must be byte-identical every time.
  **`symptom_responses`** (7 cols) mirrors `health_responses` field for field: `kind` UNIQUE with a
  CHECK pinning it to `'self_reported'`, `message`, `resources jsonb DEFAULT '[]'`,
  **`is_provisional` DEFAULT true** (invariant 11 — and 009 deliberately does NOT name the column, so
  no future edit can seed clinical copy as signed off).
  **`symptom_detections`** (11 cols) is `distress_detections` minus `child_id` (there is no child
  here by construction), plus `suppressed_track_ids uuid[]` + `suppressed_reason` — the only record
  of which proposals never reached the plan. Three semantic CHECKs: `row_is_notable`
  (`present OR parse_failed` — never a silent "no symptom" row, the
  `distress_detections_row_is_notable` analog), `reason_valid`, and `suppression_coherent`
  (`(cardinality(suppressed_track_ids) = 0) = (suppressed_reason IS NULL)` — the audit may not say
  "I dropped these" without saying why, nor claim a reason with nothing dropped). FKs: `event_id`
  to `user_update_events` ON DELETE CASCADE, and **`user_id` to `auth.users(id)` ON DELETE
  CASCADE**; 4 indexes.
  **WHY `auth.users` AND NOT `public."user"`** (asked 2026-12-06): neither sibling has ANY FK on
  `user_id` (measured read-only on all three — only `event_id` is constrained), and
  `public."user"` only PARTIALLY covers the auth-uid space, so a FK there would reject the audit
  insert for exactly the users most likely to have no row — and the insert is deliberately
  non-throwing, so the audit row would vanish SILENTLY. `auth.users` covers every signed-in user
  and is the established convention (076, decision D1). The VERIFY asserts the FK targets
  `auth.users` and that **no** FK targets `public."user"`.
  **`reason_valid` accepts TWO values** — `'symptom_reported'` and `'symptom_unreadable'`
  (Mark, 2026-12-06: an unreadable symptom answer must not let a track through either). The VERIFY
  reads `pg_get_constraintdef` and asserts both literals are in the clause, because existence by
  name would not catch a typo in the new value — and a rejected insert would LOSE the record of
  what the gate dropped while the proposals stayed dropped.
  **RLS: both tables RLS-ON with NO POLICY** — backend-only, like `distress_detections` and
  `health_detections`. DELIBERATELY TIGHTER than `distress_responses`/`health_responses`, which
  carry a signed-in read policy: the copy reaches the client inside the `/classify-update` response,
  so nothing needs a direct read. The file also REVOKEs the default anon/authenticated table grants
  Supabase hands every new table — moot under RLS-with-no-policy, but the repo's convention for
  backend-only objects and defence in depth if a policy is ever added by mistake.
  **PRE-CHECK:** domain in `moosii|financial|onward` (accepts onward — the 109–136 trap);
  `user_update_events` present (the FK target); and if either table already exists it must already
  have the expected column count, so a half-made table is caught instead of accepted.
  **VERIFY:** both column counts; RLS on and **0 policies** on both; **anon and authenticated hold
  NOTHING** (checked per privilege per table via `has_table_privilege`) while service_role can read
  the copy and write the audit; both tables EMPTY (this file seeds nothing); all 5 semantic CHECKs
  present AND validated by name; the `reason_valid` clause accepts both gate reasons; exactly 1 FK
  to `user_update_events` and exactly 1 to `auth.users`, both `confdeltype='c'`, and NONE to
  `public."user"`; 4 named indexes.
  **REHEARSALS (2026-12-06, COMMIT->ROLLBACK, psql exit 0 each, wrote nothing):** identical VERIFY
  notice on financial, onward and Moosii — `144 VERIFY ok: symptom_responses (7 cols) +
  symptom_detections (11 cols) created EMPTY; RLS on with 0 policies on both (backend-only); anon
  and authenticated hold nothing, service_role reads the copy and writes the audit; 5 semantic CHECKs
  validated (suppressed_reason accepts symptom_reported | symptom_unreadable); FK to
  user_update_events AND to auth.users, both ON DELETE CASCADE, and none to public."user"; 4
  indexes.` Re-rehearsed clean on all three after the FK and CHECK additions (2026-12-06).
  **INERT ON APPLY.** Nothing changes until a project seeds the response row AND its active
  `classify_update` prompt requires `physical_symptom` — neither is true anywhere today (measured
  read-only on all three, 2026-12-06: financial and onward have NO active classify_update prompt at
  all; Moosii's requires `distress` + `child_health` and NOT `physical_symptom`).
  **TYPES REGEN REQUIRED after the MOOSII apply** (two new tables; `gen:types` reads Moosii).
  **UNDO:** `DROP TABLE public.symptom_detections; DROP TABLE public.symptom_responses;`
  **APPLY ORDER: financial -> onward -> Moosii, each on its own go.**
  **FINANCIAL APPLY (2026-12-06, Go A — 144 then 145 in the same go).** Identity confirmed first:
  `postgres`, system_identifier **7678069749886157684**, PG **17.6**, `app_settings` domain row
  `financial`. Pre-state read-only: both tables ABSENT, `reset_test_account` at
  `7e1e60942f0eb69381ebc06bc2639e9c`. `psql exit 0`; PRE-CHECK notice `144 PRE-CHECK ok:
  domain=financial, user_update_events present; symptom_responses absent, symptom_detections
  absent`, then the VERIFY notice above verbatim. Independent post-check: `symptom_responses` 0
  rows, `symptom_detections` 0 rows, 0 policies across both. INERT as predicted — financial still
  has no active `classify_update` prompt, so no request touches either table.
  **ONWARD APPLY (2026-12-06, Go B — 144, then 145, then onward/009).** Identity confirmed:
  system_identifier **7709921036448056681**, PG **17.12**, domain row `onward`, `demo_mode='true'`.
  Pre-state: both tables ABSENT, `reset_test_account` at `7e1e6094...`, `distress_responses` 0 rows.
  `psql exit 0`; `144 PRE-CHECK ok: domain=onward, ...` then the VERIFY notice above verbatim.
  Post-check after the whole go: `symptom_responses` 1 row, `symptom_detections` 0, 0 policies.
  **MOOSII APPLY (2026-12-06, Go D — 144 then 145).** Identity confirmed: system_identifier
  **7481590244898220655**, PG **15.8**, domain row `moosii`. Pre-state: both tables ABSENT,
  `reset_test_account` at `7e1e6094...`, 1 active `classify_update` prompt. `psql exit 0`;
  `144 PRE-CHECK ok: domain=moosii, ...` then the VERIFY notice above verbatim. Post-check: both
  tables 0 rows, 0 policies. **STILL INERT ON MOOSII** — its active prompt's `output_schema.required`
  is `["relevant","signals","proposed_enrichments","distress","child_health"]`, with NO
  `physical_symptom`, so `expectSymptom` is false and neither table is read or written (measured
  read-only after the apply). **TYPES REGENERATED in the same pass** (`npm run gen:types`): the diff
  is +82 lines and nothing else — `symptom_detections` and `symptom_responses` only. The `auth.users`
  FK does not appear under `Relationships` because the generator lists `public`-schema relationships
  only; the `user_update_events` one does. The three `(db as any)` bridges in
  `src/routes/classifyUpdate.ts`, which existed ONLY because these two tables were missing from the
  generated types, were DROPPED in the same pass (`npx tsc --noEmit` clean, `npm test` 892/781
  pass/111 skipped/0 fail).

- **145 — `reset_test_account` also clears `symptom_detections`** — **APPLIED FINANCIAL
  ON ALL THREE (2026-12-06 — financial Go A, onward Go B, Moosii Go D).** SHARED
  (`moosii|financial|onward`).
  **CLASS: *** REVIEW REQUIRED *** — it REPLACES AN EXISTING FUNCTION others rely on.**
  **REVIEWED AND APPROVED by the planning chat (2026-12-06)**, and it now travels WITH 144 —
  144 FIRST, then 145, in the same go per project.
  **WHY** (asked 2026-12-06): `reset_test_account` (127) deletes the classify subtree BY NAME,
  leaf-first, so the counts are reported and nothing depends on a cascade — invariant 5's lesson,
  written into its own comment. Its detections loop is a LITERAL list,
  `ARRAY['distress_detections','health_detections']`, and 144 adds a third audit table to that
  subtree. What the gap costs TODAY is small but real: every row this backend writes has an
  `event_id` (the insert is gated on it, `src/routes/classifyUpdate.ts`) and the FK is ON DELETE
  CASCADE, so deleting the events one statement later does remove them — but the reset's report
  would silently omit the table, the removal would depend on exactly the cascade this function
  refuses to depend on, and a row with a NULL `event_id` would survive a FULL reset forever. The
  gap is in the contract, not yet in the data.
  **WHY A SEPARATE BLOCK AND NOT THE ARRAY:** `symptom_detections` has NO `child_id` column, and
  the loop's shared statement is `WHERE user_id = $1 OR child_id = ANY($2)` — adding the table to
  the array would raise **42703** on every reset. The new block is user-keyed only, `to_regclass`-
  guarded (so it is safe on a project without 144), counted the same way, and placed in step 1
  immediately before the events are deleted.
  **WHAT CHANGES:** ten lines inside one function body. Same signature, same SECURITY DEFINER, same
  `search_path`, same privileges (restated), no other statement touched, no table altered.
  **THE GUARD IS AN EXACT md5 OF THE WHOLE LIVE BODY**, never a substring (CLAUDE.md: 118 reverted
  115 for three days behind a `prosrc LIKE` check two bodies both satisfied). ONE known version is
  accepted — 127's, `md5(replace(prosrc, chr(13), ''))` = **`7e1e60942f0eb69381ebc06bc2639e9c`**
  (10,914 chars) — and **measured read-only on all three projects 2026-12-06, financial, onward and
  Moosii all carry exactly that body**, so one expected value covers every apply. The file was
  GENERATED from `migrations/127_test_accounts.sql` in git, whose body hashes to the same value, so
  what runs is 127's text plus the insertion rather than a retyping. After: md5
  **`6f18457ca39086c8466441d995c25166`** (11,649 chars), asserted by the VERIFY.
  **PRE-CHECK:** domain in `moosii|financial|onward`; `symptom_detections` present (so **144 must
  be applied first** — otherwise this file would install a no-op); exactly 1
  `public.reset_test_account`; live body md5 is 127's — and a body already at the NEW md5 is
  reported as already applied rather than rewritten.
  **VERIFY:** new body md5 exact; the `symptom_detections` DELETE appears **exactly once** and is
  counted in the returned report; the distress/health loop is still there (this file adds a table,
  never removes one); identity arguments, SECURITY DEFINER and `search_path=public, pg_temp`
  unchanged; anon/authenticated cannot EXECUTE and service_role can.
  **REHEARSALS (2026-12-06, COMMIT->ROLLBACK, psql exit 0 each, wrote nothing):** run WITH 144 in
  the same rolled-back transaction on financial, onward and Moosii — identical notices on all
  three, `145 PRE-CHECK ok: ... its body is 127's known version (md5 7e1e6094...)` then
  `145 VERIFY ok: reset_test_account body md5 6f18457c... (was 7e1e6094...); the symptom_detections
  DELETE appears exactly once and is counted in the report; the distress/health loop is untouched;
  signature, SECURITY DEFINER, search_path and privileges (service_role only) all unchanged.`
  **UNDO:** re-apply 127's section (e) — the body in git is the prior version.
  **APPLY ORDER: financial -> onward -> Moosii, each on its own go, 144 first.**
  **FINANCIAL APPLY (2026-12-06, Go A, immediately after 144).** `psql exit 0`; PRE-CHECK notice
  `145 PRE-CHECK ok: domain=financial, symptom_detections present (144 applied), exactly 1
  reset_test_account and its body is 127's known version (md5 7e1e60942f0eb69381ebc06bc2639e9c)`,
  then the VERIFY notice above verbatim. Independent post-check: body md5 now
  **`6f18457ca39086c8466441d995c25166`** and the body names `symptom_detections`.
  **ONWARD APPLY (2026-12-06, Go B, immediately after 144)** and **MOOSII APPLY (2026-12-06,
  Go D, immediately after 144).** `psql exit 0` on both; the PRE-CHECK matched 127's body
  (`7e1e6094...`) on each — the one expected prior value held on all three projects, as measured —
  and the VERIFY notice above came back verbatim, differing only in the domain. Post-check on each:
  body md5 **`6f18457ca39086c8466441d995c25166`**. All three projects now report
  `symptom_detections` in the reset's `deleted` map, at both depths.

- **147 — delayed onboarding: `ask_on_visit` / `is_required`, `user_onboarding_asks`,
  `due_onboarding_questions()` + `mark_onboarding_questions_shown()`** — **APPLIED ON ALL THREE,
  2026-12-13** (two goes: financial, then onward → Moosii). REVIEWED AND APPROVED
  (design partner, 2026-12-13) WITH FOUR CHANGES, re-dry-run clean on financial before the apply.
  SHARED
  (`moosii|financial|onward`) — **identical objects on all three, onward included, no per-domain
  branch.**
  **CLASS: *** REVIEW REQUIRED *** — two reasons: it GRANTS `EXECUTE` to `authenticated` on TWO new
  SECURITY DEFINER functions, and it REPLACES `public.reset_test_account` (the third time: 145, 146,
  now 147).**
  **WHY** (backlog, via Mark's brief 2026-12-13): each onboarding question gets an "Ask on visit"
  number in the CMS; on a new visit the app asks the database which questions are due and shows them
  on the home screen. Mark's rules, settled in that brief: required vs skippable per question;
  required first then `sort_order`; a skippable question returns next visit and stops after ONE
  global limit (default 3) with a signup skip counting as one try; a required question stays due on
  every visit until answered; **a visit is one `app_open` row in `user_activity_events` (146)**, so
  the visit count is 0 during signup.
  **WHAT:** (1) two columns on `demographic_questions` — `ask_on_visit integer NOT NULL DEFAULT 1`
  with `CHECK (>= 1)`, and `is_required boolean NOT NULL DEFAULT true`; **both defaults preserve
  pre-147 behaviour exactly**, and the file states that the database does NOT enforce that an answer
  exists, before or after. (2) `user_onboarding_asks` — 6 columns, PK `(user_id, question_id)`, RLS
  on with NO policy, client privileges revoked, `user_id` FK to **`auth.users(id)`** and
  `question_id` to `demographic_questions(id)`, both ON DELETE CASCADE, two named CHECKs
  (`shown_count >= 0`, `last_shown_visit >= 0`) and `last_shown_at timestamptz NOT NULL` (no CHECK:
  it is always server `now()` from the function, never a parameter). No extra index: the PK is the
  only access path.
  (3) TWO settings — `onboarding_max_asks = '3'` behind `app_settings_onboarding_positive`
  (positive integer) and `onboarding_reask_min_hours = '20'` behind
  `app_settings_onboarding_reask_valid` (NON-negative: 0 disables the gap) — two constraints rather
  than one because the second allows zero and the first does not, exactly how 113 splits
  `app_settings_followup_positive` from `app_settings_followup_bonus_valid`; read in ONE call by
  `onboarding_ask_limits() RETURNS TABLE (max_asks, reask_min_hours)` (`SECURITY DEFINER`,
  **`EXECUTE service_role` only**: `activity_followup_limits()`'s exact shape, narrower because no
  client needs the numbers). (4)
  `due_onboarding_questions() RETURNS TABLE (question_id uuid, is_required boolean)` — SECURITY
  DEFINER, `search_path = public, pg_temp`, caller from `auth.uid()` (`onboarding:no_user`, `28000`),
  SEVEN due conditions, `ORDER BY is_required DESC, sort_order, id`, `EXECUTE authenticated` only; it
  RAISES `onboarding:limit_missing` / `onboarding:reask_gap_missing` (both `22023`) rather than
  falling back to a number in code — a missing gap setting is NOT silently "no gap".
  (5) `mark_onboarding_questions_shown(uuid[]) RETURNS integer` — one `INSERT … ON CONFLICT DO UPDATE
  … WHERE last_shown_visit < EXCLUDED.last_shown_visit`, so a re-render in the same visit changes
  nothing and is not counted; it stamps `last_shown_at = now()` on insert and on every counted
  update, so the gap is measured from the LATEST ask; it does NOT require the question to be due, which is how a signup skip
  at visit count 0 is recorded. (6) `reset_test_account` gains ONE line
  (`['user_onboarding_asks','user_id']` in `v_activity`, covering BOTH depths), guarded on the EXACT
  md5 of 146's live body (`5e8f72b1effdd7f4f7a614886305fa56`, re-confirmed against `pg_proc` on
  financial 2026-12-13) and producing **`7ce795a32d42c6b57727bef821f1f4f6`**. The embedded body was
  built FROM 146's committed section text, not re-typed, and both md5s were computed twice by
  independent routes. (7) `user_activity_events`'s table COMMENT is rewritten: it now has a SECOND
  reader, and the prohibition (never distress/symptom detection, never an MLP input) is restated.
  **PRE-CHECK** accepts `financial | onward | moosii` (lowercase, as stored), requires 146 and
  `public."user".onboarding_complete` to be present, asserts the shape of a half-made table, and
  records in a `ON COMMIT DROP` temp table whether THIS run is the one adding the columns — so
  VERIFY's "every existing row reads `ask_on_visit = 1` / `is_required = true`" is **asserted on the
  first run and reported-only on a re-run**, the same lesson as 146's VERIFY row count.
  **DRY-RUN NOTICES (financial 2026-12-13, rolled back):** `147 PRE-CHECK ok: domain=financial, 146
  present, onboarding_complete present; demographic_questions columns being added by this run,
  user_onboarding_asks absent, reset_test_account body is 146's known version (md5
  5e8f72b1effdd7f4f7a614886305fa56)` → `147 VERIFY ok: … user_onboarding_asks (6 cols, PK (user_id,
  question_id)) holds 0 row(s) (this file seeds none), RLS on with 0 policies … onboarding_max_asks =
  3 … reset_test_account body md5 7ce795a32d42c6b57727bef821f1f4f6 (was
  5e8f72b1effdd7f4f7a614886305fa56) …`.
  **PROBES, all passing** (same transaction, same ROLLBACK, on the EXISTING financial test account —
  no `auth.users` or `public."user"` row was created or deleted): nothing due at visit 0 or 1; at
  visit 2 `probe_req! > probe_ans! > probe_skip? > probe_v1?` — required before skippable even though
  the skippable one has the lower `sort_order`, and an unanswered `ask_on_visit = 1` question is in
  the list; still due at visit 3 when never shown; marking 4 ids records 4 and the same visit then
  has nothing due; marking again in the same visit records 0 and leaves `shown_count` at 1; due again
  at visit 4; at `shown_count = 3` the two skippable questions drop out and both required ones remain;
  an answered question disappears; marking [answered, inactive, unknown] records 0, leaves the
  answered question's pre-existing row untouched and writes nothing for the inactive one; onboarding
  incomplete returns no rows (never an error); a signup skip at visit 0 records `shown_count 1 /
  last_shown_visit 0` and the question is due again at visit 2; both reset depths clear 4 rows and
  report 4 in the `deleted` map; no signed-in caller is `28000 onboarding:no_user` on both functions;
  the `anon` ROLE is refused `42501` on both functions, on `onboarding_ask_limit()` and on the table
  itself; the `authenticated` ROLE can call the functions but holds no privilege on the table.
  **Post-rollback read-only check:** table ABSENT, 0 new columns, 0 new functions, no
  `onboarding_max_asks` row, `reset_test_account` still at `5e8f72b1…`, 0 demographic questions, 0
  activity rows, test account's `onboarding_complete` still `false`, and the only two
  `test_account_events` rows are 24 days and 2 days old. **Nothing was written.**
  **THE REVIEW'S FOUR CHANGES (2026-12-13), and nothing else:** (i) `last_shown_at timestamptz NOT
  NULL` on `user_onboarding_asks` (6 → **7 columns**; the PRE-CHECK and VERIFY shape assertions moved
  with it, and a 6-column copy is now explicitly refused as the pre-review draft). (ii) the second
  setting `onboarding_reask_min_hours`, default **20**, non-negative, with its own CHECK. (iii) the
  gap in the due rule: a SKIPPABLE question that HAS a counter row is due only once
  `now() - last_shown_at >= that many hours` — required questions and never-shown questions are
  unaffected, and `0` collapses it back to count-only. **HOURS, not calendar days:** there is no
  reliable local time zone for a parent and a UTC day boundary is 7pm US Eastern, so "the next day"
  would mean "this evening" for much of the audience (Mark, 2026-12-13). (iv) scratch-file check —
  `.147_md5.tmp` was NEVER committed (the DRAFT commit `f37a171` holds exactly five files), so there
  was nothing to remove and no `.gitignore` entry was needed.
  **ACCESSOR SHAPE, as the review asked me to choose and say:** ONE function returning BOTH settings
  (`onboarding_ask_limits()`), not two scalars — that is `activity_followup_limits()`'s shape, and
  two scalars would mean two SECURITY DEFINER functions and two grants for one concept. The
  pre-review scalar `onboarding_ask_limit()` is dropped by this file (`DROP FUNCTION IF EXISTS`,
  defensive only — it was never applied) and VERIFY refuses to pass if it survives.
  **The reset body is UNCHANGED by the revision:** still `7ce795a32d42c6b57727bef821f1f4f6`, asserted
  after every edit.
  **APPLY RECORD — FINANCIAL, 2026-12-13** (from the committed file at `e288626`, working tree
  confirmed identical to HEAD first; `psql exit 0`, `COMMIT`). Identity: `postgres`,
  system_identifier **7678069749886157684**, PG **17.6**, `app_settings.domain = financial`.
  Pre-state: `user_onboarding_asks` ABSENT, `reset_test_account` at `5e8f72b1…`.
  PRE-CHECK: `147 PRE-CHECK ok: domain=financial, 146 present, onboarding_complete present;
  demographic_questions columns being added by this run, user_onboarding_asks absent,
  reset_test_account body is 146's known version (md5 5e8f72b1effdd7f4f7a614886305fa56)`.
  VERIFY: `147 VERIFY ok: … user_onboarding_asks (7 cols incl. last_shown_at timestamptz NOT NULL,
  PK (user_id, question_id)) holds 0 row(s) … onboarding_max_asks = 3 and onboarding_reask_min_hours
  = 20 behind app_settings_onboarding_positive and app_settings_onboarding_reask_valid, read in ONE
  call by onboarding_ask_limits() (service_role only, no client; the pre-review scalar
  onboarding_ask_limit() is gone) … reset_test_account body md5 7ce795a32d42c6b57727bef821f1f4f6
  (was 5e8f72b1effdd7f4f7a614886305fa56)`. One expected NOTICE on the way through:
  `function public.onboarding_ask_limit() does not exist, skipping` — the defensive DROP.
  **READ-ONLY POST-CHECK (financial, after the apply):** `user_onboarding_asks` 7 columns / 0 rows /
  RLS on / **0 policies** / **0** client table privileges across anon × authenticated × 7 privileges;
  PK `(user_id, question_id)`; FKs `user_id → auth.users` and `question_id → demographic_questions`,
  both `confdeltype = c`; `last_shown_at` is `timestamp with time zone`, NOT NULL.
  `demographic_questions`: `ask_on_visit` integer NOT NULL DEFAULT 1, `is_required` boolean NOT NULL
  DEFAULT true, **0** rows off the defaults. Settings `onboarding_max_asks = 3`,
  `onboarding_reask_min_hours = 20`; both new CHECKs present alongside the four pre-existing ones.
  `onboarding_ask_limits()` returns `3 asks / 20 h`. All three functions SECURITY DEFINER;
  `authenticated` yes / `anon` **no** on the two app-facing ones, `authenticated` **no** on the limit
  reader; **0 PUBLIC EXECUTE acl entries** across all three. `reset_test_account` at
  `7ce795a32d42c6b57727bef821f1f4f6` and names the new table in `v_activity`. Unchanged: `auth.users`
  3, `public."user"` 3, `user_activity_events` 0, `demographic_questions` 0, `test_account_events` 2,
  `distress_detections` 0.
  **ONE DOC CORRECTION the post-check forced** (not a file change): `service_role` DOES hold EXECUTE
  on the two app-facing functions — `proacl` is
  `{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}` — from Supabase's
  `ALTER DEFAULT PRIVILEGES` on new functions, not from any grant in this file. **146's
  `log_activity_event` has carried the same ACL since it was applied**, so the contract's claim that
  either was "not granted to service_role" was wrong in §14 and §15; both are now corrected. It is
  harmless (that credential bypasses RLS anyway) and nothing was revoked.
  **APPLY RECORD — ONWARD, 2026-12-13** (same committed file, working tree re-confirmed identical to
  HEAD; `psql exit 0`, `COMMIT`). Identity: `postgres`, system_identifier **7709921036448056681**,
  PG **17.12**, `app_settings.domain = onward`. Pre-state: table ABSENT, `reset_test_account` at
  `5e8f72b1…`, 0 demographic questions / answers / responses, 0 activity rows, no `onboarding%`
  settings, 146 present. PRE-CHECK and VERIFY notices identical to financial's, `0 question row(s)`.
  **APPLY RECORD — MOOSII, 2026-12-13** (`psql exit 0`, `COMMIT`). Identity: `postgres`,
  system_identifier **7481590244898220655**, PG **15.8**, `app_settings.domain = moosii`. Pre-state:
  table ABSENT, `reset_test_account` at `5e8f72b1…`, **2 demographic questions** (`financial`,
  `parental_status`, both active), 8 answers, 14 responses, 3 activity rows, no `onboarding%`
  settings. VERIFY here is the only place the defaults assertion ran against REAL rows:
  `2 question row(s), 0 of them off the defaults (asserted zero: this run added the columns)` —
  everything else identical. **This is the only project where the file ran on PG 15**;
  `make_interval`, `aclexplode`, `has_function_privilege`, `ON CONFLICT ON CONSTRAINT … DO UPDATE …
  WHERE` and the `WITH ORDINALITY` reads all behave identically.
  **READ-ONLY POST-CHECK, identical across onward and Moosii:** `user_onboarding_asks` 7 columns / 0
  rows / RLS on / **0 policies** / **0** client table privileges; PK `(user_id, question_id)`; FKs to
  `auth.users` and `demographic_questions` both `confdeltype = c` and **0** to `public."user"`; 2
  validated CHECKs; `last_shown_at` `timestamp with time zone` NOT NULL; `ask_on_visit` /
  `is_required` at their defaults with **0** rows off them (onward 0 questions, Moosii 2);
  `onboarding_max_asks = 3` + `onboarding_reask_min_hours = 20` with both new CHECKs validated;
  `onboarding_ask_limits()` → `3 asks / 20 h`; all three functions SECURITY DEFINER with
  `search_path` pinned (3 of 3), `authenticated` yes / `anon` no on the two app-facing and
  `authenticated` **no** on the limit reader, **0 PUBLIC EXECUTE acl entries**; `reset_test_account`
  at `7ce795a32d42c6b57727bef821f1f4f6` naming the new table. Unchanged — onward: `auth.users` 1,
  `public."user"` 1, 0 activity rows, `distress_detections` 2; Moosii: `auth.users` 11,
  `public."user"` 11, 3 activity rows, 8 demographic answers, 14 responses, `distress_detections` 1.
  **TYPES REGENERATED after the Moosii apply** (`npm run gen:types`): **+60 lines, 0 deletions** — the
  two columns on `demographic_questions`, `user_onboarding_asks` (Row/Insert/Update plus its
  public-schema FK to `demographic_questions`; the `auth.users` FK is absent because the generator
  lists `public` relationships only) and all three functions in `Functions`
  (`due_onboarding_questions` and `onboarding_ask_limits` as row-set returns,
  `mark_onboarding_questions_shown` with `Returns: number`). **No `(supabase as any)` bridge was
  needed or removed** — nothing in `src/` reads any of it. `npx tsc --noEmit` clean; `npm test` 915
  tests / 804 pass / 111 skipped / 0 fail.
  **APPLY ORDER: financial -> onward -> Moosii, each on its own go** — financial on 2026-12-13, then
  onward and Moosii on Mark's second go the same day.

- **150 — track-intro drafting: `prompt_blocks.block_type` gains `track_intro`, plus the prompt rows for
  moosii and financial** — **DRAFT (pending apply).** SHARED. Widens one CHECK on all three; seeds three
  rows on moosii and financial (`prompts` `track_intro_draft`; blocks `track_intro_voice_v1`, which differs
  per domain, and `track_intro_rules_v1`). **Onward gets the CHECK only**; its rows are onward/012. Requires
  148 + 149 and 110's exact CHECK text. Not re-runnable. Until it is applied, both drafting jobs fail with
  `track_intro_prompt_missing` and nothing else changes. Contract §16. **NO TYPES REGEN.**
- **onward/012 — the track-intro drafting prompt for onward** — **DRAFT (pending apply).** *** ONWARD
  ONLY ***. Three rows; the prompt and rules text are identical to 150's (a unit test compares them), the
  voice is onward's own. Requires 150.
  **LOCAL PROOF for both** (2026-12-13, `docs/drafts/150-track-intro-draft/run.sh`, PG 17, post-149 Moosii
  schema dump): 150 applies with each of the three domain values, 012 on onward only, every refusal fires,
  and both track-intro DB suites pass.

- **153 — `renumber_track_items`: re-space a WHOLE track, lessons and questionnaires together** —
  **APPLIED ON ALL THREE** (financial and onward 2026-12-15, Moosii 2026-12-16; three goes, in that order). SHARED, identical on
  all three, **ADDITIVE and ZERO ROWS CHANGED on every project**: it adds one function and alters nothing
  that exists. `renumber_track_priorities` is LEFT IN PLACE, UNCHANGED (md5 `0129f056…` before and after).
  *** REVIEW REQUIRED ***: a new SECURITY DEFINER function with function grants.
  **WHY:** the CMS's Track order screen lists every unarchived item of a track — lessons, activities,
  questionnaires, check-ins — and the plan builder orders them on ONE shared priority line
  (`mlp_item_pool` UNION ALLs lessons of ANY `kind`, archived excluded, with `questionnaire`;
  `generateFullMLP.ts:222` sorts by `priority ?? 9999`, lower first, NULL last, ties NOT broken by kind).
  `renumber_track_priorities` re-spaces LESSONS ONLY to 50/100/150…, so every questionnaire of the track
  is left behind and out of place.
  **WHAT:** `renumber_track_items(p_track_id uuid, p_items jsonb) RETURNS integer`, where `p_items` is an
  ordered array of `{ "kind": "lesson" | "questionnaire", "id": uuid }`. Writes
  `priority = 300 + 20 * (0-based position)` to both tables in one transaction, and only where the number
  changes, so an unmoved item keeps its `updated_at`; returns how many moved. Refuses, writing nothing,
  unless the list is EXACTLY every unarchived lesson (any `kind`) and every questionnaire of the track —
  no missing item, extra, duplicate or other track's item. **Archived lessons are not sent, are refused if
  sent, and keep their numbers.** Guard and grants are `renumber_track_priorities`' exactly: `is_admin()`
  or `not authorized`, EXECUTE to PUBLIC/anon/authenticated/service_role — so `anon` reaches it and is
  refused BY THE GUARD. (095 deliberately left `anon` on the sibling: "the CMS calls them; guarded by
  `is_admin()`"; onward/000a reproduced it. Revoking `anon` from BOTH is worth doing and is backlog, not
  this file's business.) Contract §18. Re-runnable in effect but PRE-CHECK refuses a second apply.
  **NO TYPES REGEN NEEDED** for the table types, but `gen:types` does list RPCs — regenerated after the
  Moosii apply, with the other two projects' applies.
  **VERIFY runs the function for real on throwaway rows and rolls them back** (151's probe pattern: writes
  inside a `BEGIN … EXCEPTION` block, `RAISE 'ROLLBACK_THE_PROBE'`, the report survives in a variable).
  It proves a mixed list re-spaces BOTH tables in the order sent with an activity among them, the archived
  lesson keeps 777 and another track's lesson keeps 99, no column but `priority` changed, the same order
  again moves 0 and stamps no `updated_at`, seven refusals each write nothing, a signed-in non-admin and
  `anon` both get `not authorized`, the role is reset and 0 probe rows are left behind.
  **APPLY RECORD — FINANCIAL, 2026-12-15** (from the committed file; `psql exit 0`, `COMMIT`). Identity:
  `postgres`, system_identifier **7678069749886157684**, PG **17.6**, `app_settings.domain = financial`.
  PRE-CHECK: `domain=financial, renumber_track_priorities and mlp_item_pool present, renumber_track_items
  absent, 1 admin user(s) for the probe`. All three VERIFY notices ok. Read back afterwards: the function
  SECURITY DEFINER with `search_path=public`, `RETURNS integer`, EXECUTE held by PUBLIC/anon/authenticated/
  service_role, the sibling's body md5 unchanged at `0129f056…`, 0 probe rows left, and tracks/lessons/
  questionnaire counts 7 / 13 / 0 — unchanged.
  **BOOKKEEPING NOTE:** the DRAFT commit `0593433` already carried this entry reading "APPLIED ON
  FINANCIAL" and dated it 2026-12-13, before the apply had run and on the wrong day. The apply then
  happened as described; the date is corrected to 2026-12-15 here. Nothing about the apply itself
  changed — only this file was briefly ahead of it.
  **APPLY RECORD — ONWARD, 2026-12-15** (same committed file, tree re-confirmed identical to HEAD;
  `psql exit 0`, `COMMIT`). Identity: `postgres`, system_identifier **7709921036448056681**, PG **17.12**,
  `app_settings.domain = onward`. PRE-CHECK found the function absent and **1 admin** for the probe; all
  three VERIFY notices ok, wording identical to financial's.
  **APPLY RECORD — MOOSII, 2026-12-16** (`psql exit 0`, `COMMIT`). Identity: `postgres`,
  system_identifier **7481590244898220655**, PG **15.8**, `app_settings.domain = moosii`; **6 admins**,
  and the only project where the probe ran beside real content (74 tracks, 313 lessons, 27
  questionnaires). The function ran for real on PG 15 here — `jsonb_array_elements … WITH ORDINALITY`,
  `GET DIAGNOSTICS`, `IS DISTINCT FROM` and `aclexplode` all behave as on 17.
  **LIVE PRIORITIES PROVEN UNTOUCHED ON MOOSII:** a digest of every `lessons` and `questionnaire`
  `(id, priority)` pair taken read-only BEFORE the apply and again after is the same both times —
  `9dc0de4ea9a490fe547564749bc4c51e`.
  **READ-ONLY POST-CHECK, identical on both:** `renumber_track_items` SECURITY DEFINER,
  `{search_path=public}`, `RETURNS integer`, args `(p_track_id uuid, p_items jsonb)`, body md5
  **`41fd035b5361b5411d47177ab24f2292`** — the same on all three; ACL
  `{=X/postgres,postgres=X/postgres,anon=X/postgres,authenticated=X/postgres,service_role=X/postgres}`;
  0 probe rows left; row counts unchanged (onward 31/31/0, Moosii 74/313/27).
  **Two cross-project facts the post-check turned up, neither a problem:**
  (a) `renumber_track_priorities` has **two different bodies** in the fleet — `ee93bfb6…` on onward AND
  Moosii, `0129f056…` on financial. 153 does not touch it, and its guard and grants are the same
  everywhere, so nothing here depends on which body a project holds; worth a look on its own, since the
  CMS calls it today. (b) On onward the sibling's `proacl` ARRAY ORDER differs
  (`{postgres=X/postgres,=X/postgres,…}`, because onward/000a rebuilt it by REVOKE-then-GRANT), so a
  naive string comparison of the two ACLs returns false there. The grant SETS are identical — same five
  grantees, same EXECUTE, same grantor — which is why VERIFY compares privileges role by role rather
  than comparing the strings.
  **TYPES REGENERATED after the Moosii apply:** `+1 line, 0 deletions` —
  `renumber_track_items: { Args: { p_items: Json; p_track_id: string }; Returns: number }` in
  `Functions`, and nothing else in the 7.9k. No `(supabase as any)` bridge needed or removed: nothing in
  `src/` calls it, and nothing should — the CMS calls it directly on Supabase. `tsc --noEmit` clean;
  `npm test` 954 tests / 833 pass / 121 skipped / 0 fail.

- **152 — screening questionnaires, 0–12 weeks: the seed** — **APPLIED ON ALL THREE, 2026-12-14** (financial,
  then onward, then Moosii, each after Mark's go; from `d08645d`). Financial and onward: the NOTICE, zero rows.
  Moosii: VERIFY ok, 20 / 120 / 360 / 60 / 72, all unpublished; read back afterwards, no `user_mlp` or
  `user_mlp_mods` row names any of the 20, and the 7 earlier questionnaires are identical (counts, text,
  `updated_at`, `sequence` NULL). *** MOOSII ONLY ***
  (on financial and onward it writes nothing and says so). **GENERATED** from
  `data/screening/screening-0-12-weeks.json` by `npm run gen:screening`; a test fails if the file and the
  script disagree. Requires 151. Writes 20 questionnaires / 120 questions / 360 answers / 60 bands / 72
  floors through `create_questionnaire_atom`, all unpublished, no routing. PRE-CHECK: the five host tracks
  by id (live group, unarchived), no item code exists, no lesson (archived ones included) or questionnaire
  at a target track + priority. VERIFY: exact counts, the stored wording against an md5 from the document
  (which also refuses a wrong psql encoding: set `PGCLIENTENCODING=UTF8`), sequences, floors on red-flag
  questions only, every achievable total in exactly one band, no routing. Not re-runnable.
  **LOCAL PROOF** (2026-12-14, same harness as 151): all of it, every refusal, and the documented undo.
- **151 — screening questionnaires: `sequence` + `item_code`, `questionnaire_risk_bands`,
  `questionnaire_answer_risk_floors`, and `create_questionnaire_atom` learns all of them** — **APPLIED ON ALL
  THREE, 2026-12-14** (financial, then onward, then Moosii, each after Mark's go; from `d08645d`). Identity
  confirmed by `system_identifier` each time; PRE-CHECK found 133's body on all three; VERIFY ok on all three;
  read back afterwards: body md5 `8481bf18…`, both tables RLS on with no policy, the three columns, `btree_gist`
  1.7 in `extensions`. Types regenerated after the Moosii apply. SHARED, **SCHEMA ONLY, ZERO ROWS on every project.** *** REVIEW
  REQUIRED ***: it replaces a function both questionnaire generators call, and installs **`btree_gist`**
  into `extensions` (available and trusted on all three, installed on none, checked 2026-12-14) for the
  constraint that refuses overlapping bands. Both tables are backend-only (RLS on, no policy, client
  grants revoked). Existing rows are not updated. PRE-CHECK: domain, nothing already present, 133's exact
  body md5 `1d09a15223a1dceaa3a0d476a064539d`; the new body md5 is **`8481bf18fbca5d5425cb407cf3834ef5`**. The VERIFY runs a
  scored and a check-in payload through the OLD body and the NEW one and compares every row, proves a
  banded payload and an overlap refusal, and reads both tables as anon and authenticated (refused).
  Contract §17. Not re-runnable. Regenerate types after the Moosii apply.
  **LOCAL PROOF** (2026-12-14, `docs/drafts/151-screening-questionnaires/run.sh`, PG 17, Moosii schema
  plus its content rows): applies with each of the three domain values and every refusal fires.
- **148 — track intros: `track_intros`, `user_track_intro_seen`, three app functions, two CMS
  functions** — **APPLIED ON ALL THREE, 2026-12-13.** SHARED, identical on every project, onward
  included; seeds no rows. ADDITIVE: alters nothing that exists (it does grant `EXECUTE` to
  `authenticated` on three new SECURITY DEFINER functions). Contract §16. PRE-CHECK: domain accepted,
  neither table exists. Not re-runnable.
- **149 — track intros: `content_approvals.entity_type` gains `track_intro`; `reset_test_account`
  clears `user_track_intro_seen`** — **APPLIED ON ALL THREE, 2026-12-13.** *** REVIEW REQUIRED ***:
  replaces a CHECK on the audit table and replaces `reset_test_account` for the fourth time. Requires
  148. PRE-CHECK demands 126's exact CHECK text and 147's exact body md5
  (`7ce795a32d42c6b57727bef821f1f4f6`); the new body md5 is **`7b9bcfcb2981edbc315fa97b9aa6cb37`**
  (147's committed text plus one `v_activity` line). Until it is applied, approving an intro fails
  whole and the route answers 503.
  **LOCAL PROOF for both** (2026-12-13, `docs/drafts/148-track-intros/run.sh`, PG 17, post-147 Moosii
  schema dump): both files apply with each of the three domain values, every refusal fires, and the 8
  behaviour cases in `src/lib/__tests__/trackIntros.db.test.ts` pass.
  **APPLY RECORD for both — FINANCIAL, 2026-12-13** (the committed files at `d81bde8`, 148 then 149, each
  `psql exit 0`, `COMMIT`). Identity: `postgres`, system_identifier **7678069749886157684**,
  `app_settings.domain = financial`. Both PRE-CHECKs and both VERIFYs passed. Read-only post-check: both
  tables empty; `reset_test_account` at `7b9bcfcb2981edbc315fa97b9aa6cb37`; the CHECK accepts
  `track_intro`; no `anon` or `PUBLIC` EXECUTE on any of the five functions or the reset.
  **APPLY RECORD for both — ONWARD, then MOOSII, 2026-12-13** (the same files, unchanged since `d81bde8`;
  each `psql exit 0`, `COMMIT`). Identities: onward system_identifier **7709921036448056681**, PG 17.12;
  Moosii **7481590244898220655**, PG 15.8. PRE-CHECKs, VERIFYs and the read-only post-check matched
  financial's on both. Types regenerated from Moosii afterwards.

- **146 — the app-activity log: `user_activity_events` + `log_activity_event()`** — **APPLIED ON
  ALL THREE, 2026-12-11** (three goes, in the order financial → onward → Moosii). REVIEWED AND
  APPROVED (design partner, 2026-12-11) WITH THREE CHANGES, re-dry-run clean on financial before
  the first apply. SHARED
  (`moosii|financial|onward`) — **identical table and function on all three, onward included, no
  per-domain branch.**
  **CLASS: *** REVIEW REQUIRED *** — two reasons: it GRANTS `EXECUTE` to `authenticated` on a new
  SECURITY DEFINER function (the first app-callable writer in this repo), and it REPLACES
  `public.reset_test_account`.**
  **WHY** (backlog, via Mark's brief 2026-12-11; `docs/FINDINGS-activity-log.md`): nothing in the
  schema records an app open, a session or a last-active time. `auth.users.last_sign_in_at` moves on
  token refresh, and `user_mlp.created_at` is re-stamped for EVERY user by any `scope:all` rebuild.
  **WHAT:** (1) `user_activity_events` — 8 columns, RLS on with NO policy, client privileges
  revoked, `user_id` FK to **`auth.users(id)` ON DELETE CASCADE** (the house convention — see the
  review changes below), 4 named CHECKs (event allow-list; platform allow-list; `app_version ~
  '^[0-9A-Za-z.+-]{1,32}$'`; and the tying CHECK — `app_open` neither id, `lesson_open` only
  `lesson_id`, `questionnaire_open` only `questionnaire_id`), one index on
  `(user_id, occurred_at DESC)`. NO free-text column, and the table comment forbids it ever feeding
  distress/symptom detection. (2) `log_activity_event(text,uuid,uuid,text,text) RETURNS boolean` —
  SECURITY DEFINER, `search_path = public, pg_temp`, user from `auth.uid()` (no user parameter),
  `occurred_at` always server `now()` (no timestamp parameter), **arguments validated BEFORE the
  dedupe** with named `22023` errors (`activity_log:bad_event_type`, `activity_log:bad_platform`,
  `activity_log:bad_app_version`), then `app_open` suppressed to one per user per 30 minutes
  returning `false`, **no locking by design** (Mark: a rare double insert is acceptable);
  `EXECUTE` revoked from PUBLIC and anon, granted to `authenticated` only.
  (3) `reset_test_account` gains ONE line.
  **THE RESET CHANGE IS ONE ARRAY ENTRY, GENERATED FROM THE LIVE BODY** (psql read `prosrc` on
  2026-12-11, md5 `6f18457ca39086c8466441d995c25166`, **identical on all three**, i.e. 145's
  version) — `['user_activity_events','user_id'],` added to `v_activity`. That covers BOTH depths:
  step 2 loops `v_activity` unconditionally and `full` runs step 2 and THEN `v_onboarding`. After:
  md5 **`5e8f72b1effdd7f4f7a614886305fa56`** (11,733 chars), asserted by the VERIFY.
  **PRE-CHECK:** `app_settings.domain` IN (`'financial'`, `'onward'`, `'moosii'`) — ⚠ the stored
  values are LOWERCASE on all three (measured 2026-12-11); the brief said `'Moosii'`, which would
  have RAISEd on the Moosii apply. Also: all three FK targets present; an existing table must
  already have 8 columns; exactly 1 `reset_test_account` whose body md5 is 145's — and a body
  already at this file's md5 is reported as a re-run rather than rewritten.
  **VERIFY:** table exists, 8 columns, and its **row count is REPORTED, not asserted** (this file
  seeds none, but a re-run after the app has started logging must still pass); RLS on with
  **0 policies**; `anon` and
  `authenticated` hold **no** table privilege (checked per privilege per role); 4 named CHECKs
  present AND validated; the index present; `log_activity_event` exists once, is SECURITY DEFINER,
  pins `search_path`, is executable by `authenticated` and NOT by `anon` or **PUBLIC** (grantee oid
  0 via `aclexplode`, plus a NULL-acl guard, because default privileges include PUBLIC EXECUTE);
  the new reset body md5 exact, it names `user_activity_events`, the entry is in `v_activity`, the
  classify subtree deletes survive, and the signature/SECURITY DEFINER/privileges are unchanged.
  **THE REVIEW'S THREE CHANGES (design partner, 2026-12-11; nothing else moved, and the reset body
  and its md5 are byte-identical to the reviewed draft):** (1) `user_id` now references
  **`auth.users(id)` ON DELETE CASCADE** instead of `public."user"(id)` — the house convention
  (076/113/144, stated in CLAUDE.md), because `public."user"` only PARTIALLY covers the auth-uid
  space and a parent with no profile row would otherwise get 23503 on `app_open`; the PRE-CHECK FK
  test and the column comment moved with it. (2) `p_platform` and `p_app_version` are validated
  **BEFORE** the 30-minute `app_open` dedupe, with named `22023` errors
  (`activity_log:bad_platform`, `activity_log:bad_app_version`) — previously a bad argument inside
  the window was swallowed as a quiet `false` and never reached the CHECK. The CHECKs remain the
  authority. (3) VERIFY (a) no longer RAISEs when the table holds rows; it reports the count, so a
  re-run after the app starts logging still passes.
  **RE-DRY RUN AFTER THE REVISION (financial, 2026-12-11, whole file in a transaction ending
  ROLLBACK, `psql exit 0`, wrote nothing):** `146 PRE-CHECK ok: domain=financial, FK targets
  present, user_activity_events absent, reset_test_account body is 145's known version (md5
  6f18457ca...)` → `146 VERIFY ok: ... holds 0 row(s) (this file seeds none) ...`
  Behaviour was then exercised in the same rolled-back transaction with a faked
  `request.jwt.claims`: `user_id` FK confirmed to target `auth.users` with **0** constraints on the
  table referencing `public."user"`; first `app_open` → `true`, second within 30 min → `false`;
  **bad platform and bad `app_version` INSIDE the 30-minute window now refused with
  `activity_log:bad_platform` / `activity_log:bad_app_version` (22023)** rather than returning
  `false`; `lesson_open` twice in a row → `true` both times (only `app_open` is capped);
  `lesson_open` with no id → 23514; unknown event type → `activity_log:bad_event_type` (22023);
  `questionnaire_open` given a lesson id → 23514; unknown `lesson_id` → 23503; **a caller with NO
  `public."user"` row logged an event successfully** (an auth user created inside the rolled-back
  transaction, its trigger-made profile row deleted, no pre-existing row touched); a uuid in
  neither table → 23503; anonymous caller → `activity_log:no_user` (28000); and a real
  `activity`-depth reset reported `user_activity_events: 5` and left 0 rows for that user.
  **UNDO:** `DROP FUNCTION public.log_activity_event(text,uuid,uuid,text,text); DROP TABLE
  public.user_activity_events;` and restore `reset_test_account` from 145 (the body in git is the
  prior version).
  **APPLY ORDER: financial -> onward -> Moosii, each on its own go** — all three given and all
  three applied on 2026-12-11.
  **APPLIED — FINANCIAL, 2026-12-11** (`postgres`, system_identifier `7678069749886157684`,
  PG 17.6, `app_settings.domain = financial`; run from the committed file at `2a8835f`,
  `psql exit 0`, `COMMIT`). PRE-CHECK: `146 PRE-CHECK ok: domain=financial, FK targets present,
  user_activity_events absent, reset_test_account body is 145's known version (md5
  6f18457ca39086c8466441d995c25166)`. VERIFY: `146 VERIFY ok: user_activity_events (8 cols) holds 0
  row(s) (this file seeds none), with RLS on and 0 policies; anon and authenticated hold NO table
  privilege; 4 named CHECKs validated (type, platform, app_version, item-matches-type); the
  (user_id, occurred_at DESC) index present. log_activity_event is SECURITY DEFINER with
  search_path pinned, executable by authenticated and NOT by anon or PUBLIC. reset_test_account
  body md5 5e8f72b1effdd7f4f7a614886305fa56 (was 6f18457ca39086c8466441d995c25166) and now clears
  user_activity_events at BOTH depths via v_activity, with the classify subtree untouched. Nothing
  reads the table yet.`
  Independent read-only post-check: 8 columns, 0 rows, RLS on, **0 policies**; the three FKs are
  `user_id -> auth.users` (CASCADE), `lesson_id -> lessons`, `questionnaire_id -> questionnaire`,
  with **0** constraints referencing `public."user"`; 4 validated CHECKs; `anon`/`authenticated`
  hold no table privilege; `log_activity_event` SECURITY DEFINER, executable by `authenticated`,
  not by `anon`, and **PUBLIC holds no EXECUTE** (0 acl entries for grantee 0); the body carries
  both new named errors; `reset_test_account` at `5e8f72b1effdd7f4f7a614886305fa56` and naming the
  new table. `auth.users` 3 / `public."user"` 3 unchanged, `distress_detections` and
  `symptom_detections` still 0 rows.
  **APPLIED — ONWARD, 2026-12-11** (`postgres`, system_identifier `7709921036448056681`, PG 17.12,
  `app_settings.domain = onward`; committed file at `0131dc9`, unchanged, `psql exit 0`, `COMMIT`).
  PRE-CHECK: `146 PRE-CHECK ok: domain=onward, FK targets present, user_activity_events absent,
  reset_test_account body is 145's known version (md5 6f18457ca39086c8466441d995c25166)`; VERIFY
  notice identical to financial's, `holds 0 row(s)`. Post-check identical to financial's across
  every row, and onward's live classify audits were untouched (`distress_detections` 2,
  `symptom_detections` 2, `user_update_events` 3 — unchanged from 2026-12-06).
  **APPLIED — MOOSII, 2026-12-11** (`postgres`, system_identifier `7481590244898220655`, PG 15.8,
  `app_settings.domain = moosii`; committed file at `0131dc9`, unchanged, `psql exit 0`, `COMMIT`).
  PRE-CHECK: `146 PRE-CHECK ok: domain=moosii, FK targets present, user_activity_events absent,
  reset_test_account body is 145's known version (md5 6f18457ca39086c8466441d995c25166)`; VERIFY
  notice identical, `holds 0 row(s)`. Post-check identical across every row; `auth.users` 11 /
  `public."user"` 11 and 304 lessons unchanged. **This is the only project where the file ran on
  PG 15** — `aclexplode`, `has_function_privilege` and the regex CHECK all behave identically.
  **TYPES REGENERATED after the Moosii apply** (`npm run gen:types`): **+101 lines, 0 deletions** —
  `user_activity_events` (Row/Insert/Update plus its public-schema FK relationships; the
  `auth.users` FK is absent because the generator lists `public` relationships only) AND
  `log_activity_event` in `Functions` with all five args and `Returns: boolean`. **No
  `(supabase as any)` bridge was needed or removed** — nothing in `src/` reads either object.
  `npx tsc --noEmit` clean; `npm test` 892 tests / 781 pass / 111 skipped / 0 fail.

- **onward/005 — demo mode + Mark's approve/publish** — **APPLIED onward (2026-12-06, Mark's go),
  rehearsed the same day.** *** ONWARD ONLY ***. **CLASS: REVIEW REQUIRED — this is a capability change, the
  first file to loosen a clinical gate.** One `INSERT … ON CONFLICT` into `app_settings`, one
  `ADD CONSTRAINT`, one `COMMENT`, and an `UPDATE` of TWO columns on ONE `public."user"` row.
  **WHY (Mark, 2026-12-05).** The current onward project (ref `kgidcpuvsktqwwrzyvne`, free org) is
  **demo-only**; Mark approves and publishes the demo content himself. The real pilot database is
  created fresh later with **D1 intact** and is rebuilt from 000a + 000 + 001 in the paid org. This
  project is wiped, never promoted — so the capability cannot leak into the pilot by already being
  there.
  **WHAT GOVERNS `app_settings` KEYS — NOTHING DOES** (answered from the live catalog, onward
  2026-12-06). The table carries `app_settings_pkey PRIMARY KEY (key)` and four per-key VALUE
  checks, every one shaped `key <> '<name>' OR value <matches>`: `app_settings_domain_valid`,
  `app_settings_grounding_max_chars_valid`, `app_settings_followup_positive`,
  `app_settings_followup_bonus_valid`. There is **no key whitelist**, so a new key needs no
  constraint change. 005 nevertheless adds `app_settings_demo_mode_valid`
  (`key <> 'demo_mode' OR value IN ('true','false')`) in the same house shape 110 and 113 used for
  their keys — ⚠ **a judgement call**: it makes "demo_mode is the word true or false" structural
  (CLAUDE.md invariant 3) and is provably INERT on financial and Moosii (neither has a demo_mode
  row), but it is the one line that puts a constraint on onward which the other two projects lack.
  Strike it in review and nothing else in the file changes.
  **D1 AFTER THIS FILE.** onward/001's VERIFY asserts "0 clinical approvers and 0 publishers" on
  this project. 005 deliberately breaks that assertion, by decision, on THIS database only. The
  two files disagree on purpose; a boot check that makes the disagreement loud rather than silent
  is PROPOSED, not built (see `docs/onward-standup.md`).
  **NOT TOUCHED:** `role` (already super_admin), `can_review_editorial` (already true — VERIFY
  asserts it did not move), 137's published-content edit block (D2 still applies: a published
  lesson is still edit-locked on onward), `is_test_account` (deliberately kept out of the SET list,
  so 127's `BEFORE UPDATE OF is_test_account` trigger never fires), and every other row anywhere.
  **THE UID IS NEVER COMMITTED OR PRINTED.** Passed as `-v mark_uid=<uid>`, as in 001. ⚠ Unlike
  001, which used `SELECT set_config(...)` and therefore **echoed the uid to stdout**, 005 carries
  it through a temp table and loads it in a `DO` block, so no run of this file prints it. (psql does
  not interpolate variables inside dollar-quoted text, which is why it is two steps.)
  **PRE-CHECK — four refusals.** `app_settings.domain = 'onward'`; **this exact project** by
  `pg_control_system().system_identifier = 7709921036448056681` (a domain row can be edited, a
  system identifier cannot — this is what stops a financial or Moosii connection string); exactly
  ONE super_admin **and it is the uid passed in**; ZERO non-admin users (a real app parent here
  would mean it is not a demo any more).
  **VERIFY.** `demo_mode = 'true'` and the CHECK present and validated; the `domain` row untouched
  and no other setting's value moved, row count +1 exactly; **exactly one clinical approver and
  exactly one publisher, and every such row is that uid** (`bool_and(id = v_uid)` — note
  `min(uuid)` does not exist in PostgreSQL); `role` and `can_review_editorial` unchanged against a
  pre-write fingerprint; no other user row changed, none added or removed.
  **REHEARSAL (onward, 2026-12-06, COMMIT→ROLLBACK, psql exit 0, provably wrote nothing):**
  `onward 005 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, 1 super_admin
  (the uid passed in), 0 non-admin users; 1 user row(s) and 1 app_settings row(s) fingerprinted` →
  `INSERT 0 1` + `UPDATE 1` → `onward 005 VERIFY ok: demo_mode = true (value CHECK present and
  validated, domain row untouched); exactly 1 clinical approver and 1 publisher, both the uid
  passed in; role still super_admin and can_review_editorial unchanged; no other user row and no
  other setting moved` → `ROLLBACK`. Post-rehearsal read-only: `app_settings` still 1 row, 0
  demo_mode rows, 0 clinical approvers, 0 publishers, constraint absent.
  **APPLIED (onward, 2026-12-06, Mark's go).** Identity confirmed read-only first: user `postgres`,
  system_identifier 7709921036448056681, PG 17.12, `domain = onward`; the working-tree file
  byte-identical to the commit (`git diff HEAD` empty, 270 lines, 0 CR, md5
  `fc16159013a90091cec1028acf853a61`). The uid was resolved READ-ONLY from
  `auth.users` by the email Mark named — exactly ONE matching auth user, holding the ONE
  `super_admin` row (`super_admin` / review t / clinical f / publish f), 0 non-admin users — and
  passed as `-v mark_uid=…` without ever being printed. Verbatim:
  `onward 005 PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, 1 super_admin
  (the uid passed in), 0 non-admin users; 1 user row(s) and 1 app_settings row(s) fingerprinted` →
  `ALTER TABLE` ×2 + `INSERT 0 1` + `COMMENT` + `UPDATE 1` → `onward 005 VERIFY ok: demo_mode =
  true (value CHECK present and validated, domain row untouched); exactly 1 clinical approver and 1
  publisher, both the uid passed in; role still super_admin and can_review_editorial unchanged; no
  other user row and no other setting moved` → `COMMIT`, psql exit 0.
  **Post-apply, read-only:** `app_settings` 2 rows — `demo_mode = true` (updated 2026-12-06) and
  `domain = onward` (still 2026-12-04, untouched); `app_settings_demo_mode_valid` present and
  `convalidated = t`; 1 user row, `super_admin`, review/clinical/publish all t, `is_test_account`
  f; exactly 1 clinical approver and 1 publisher and `bool_and` confirms every such row is that
  email's account. Content untouched: 23 lessons, **0 published**, 0 `published_by`, 31 tracks, 1
  `content_approvals` row — all exactly as before, so D2/137 (published content is edit-blocked) is
  unaffected and nothing has been published yet.
  **NO TYPES REGEN** — no column or table change (`app_settings` gains a ROW, not a column).
  **UNDO:** `UPDATE public."user" SET can_approve_clinical = false, can_publish = false WHERE id =
  '<uid>'; DELETE FROM public.app_settings WHERE key = 'demo_mode'; ALTER TABLE
  public.app_settings DROP CONSTRAINT app_settings_demo_mode_valid;` (onward only).

- **onward/006 — seed `grounding_max_chars`** — **APPLIED onward (2026-12-06, Mark's go),
  rehearsed the same day.** *** ONWARD ONLY ***. ADDITIVE: ONE `INSERT … ON CONFLICT DO NOTHING` into
  `app_settings`. No DDL, no UPDATE, no DELETE, no parameters.
  **WHY.** Migration 110 put the REFERENCE-DOCUMENT size cap in `app_settings.grounding_max_chars`
  and left **no fallback number in code** on purpose — a missing cap FAILS the job before the LLM
  call (`parseGroundingMaxChars`, `src/lib/grounding.ts:42`). 110 seeded the row on financial and
  Moosii; onward never got it, because onward was built from a SCHEMA dump and a schema dump
  carries objects, not rows. So any onward generation run with `use_source_documents` was failing
  with "app_settings.grounding_max_chars is missing" — correctly, but for no good reason.
  **THE VALUE IS THE HOUSE VALUE, not a new one:** `30000`, read read-only 2026-12-06 — Moosii
  `30000`, financial `30000`. The two already agree, so onward joins them.
  **NO DDL, AND THE DATABASE VALIDATES THE WRITE.** `app_settings_grounding_max_chars_valid`
  (`key <> 'grounding_max_chars' OR value ~ '^[1-9][0-9]*$'`) arrived with the dump, so the INSERT
  is checked rather than trusted — and the PRE-CHECK asserts that constraint is present AND
  `convalidated` before writing, because otherwise this file would be seeding an unconstrained cap.
  **PRE-CHECK:** domain = `onward`; `system_identifier = 7709921036448056681`; the row is absent OR
  already exactly `30000` (a DIFFERENT existing value refuses the run — that would be a deliberate
  local override, and silently overwriting it is exactly what a migration must not do); the value
  CHECK present and validated.
  **VERIFY:** the value is `30000` and parses under the code's own rule `^[1-9][0-9]*$`; no
  pre-existing `app_settings` value moved and the count grew by exactly one; `domain = onward` and
  `demo_mode = true` are still what 000 and 005 left.
  **REHEARSAL (onward, 2026-12-06, COMMIT→ROLLBACK, psql exit 0, wrote nothing):** `onward 006
  PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681; grounding_max_chars absent;
  the value CHECK is present and validated; 2 app_settings row(s) fingerprinted` → `INSERT 0 1` →
  `onward 006 VERIFY ok: grounding_max_chars = 30000 (parses as a positive integer, matches Moosii
  and financial); 3 app_settings row(s) now (demo_mode,domain,grounding_max_chars); domain=onward
  and demo_mode=true untouched; no pre-existing value moved` → `ROLLBACK`. State after the
  rehearsal: `app_settings` still 2 rows (`demo_mode,domain`).
  ⚠ **DELIBERATELY NOT SEEDED, and still absent on onward:** `followup_max_asks`,
  `followup_grace_days`, `followup_verified_bonus` — migration 113's row-seeds, also lost to the
  schema dump. They gate the ACTIVITY FOLLOW-UP feature, a separate decision from document
  grounding, so they are not bundled in here. After 006 onward's `app_settings` is exactly
  `demo_mode, domain, grounding_max_chars`.
  **APPLIED (onward, 2026-12-06, Mark's go).** Identity confirmed read-only first (`postgres`,
  system_identifier 7709921036448056681, `domain = onward`); working-tree file byte-identical to
  the commit. Verbatim: `onward 006 PRE-CHECK ok: domain=onward,
  system_identifier=7709921036448056681; grounding_max_chars absent; the value CHECK is present and
  validated; 2 app_settings row(s) fingerprinted` → `INSERT 0 1` → `onward 006 VERIFY ok:
  grounding_max_chars = 30000 (parses as a positive integer, matches Moosii and financial); 3
  app_settings row(s) now (demo_mode,domain,grounding_max_chars); domain=onward and demo_mode=true
  untouched; no pre-existing value moved` → `COMMIT`, psql exit 0.
  **Post-apply, read-only:** `app_settings` 3 rows — `demo_mode true` (2026-12-06),
  `domain onward` (still 2026-12-04, untouched), `grounding_max_chars 30000` (2026-12-06).
  **NO TYPES REGEN** — a ROW, not a column.
  **UNDO:** `DELETE FROM public.app_settings WHERE key = 'grounding_max_chars';` (onward only).

- **onward/007 — seed the three activity-follow-up settings** — **APPLIED onward (2026-12-06,
  Mark's go), rehearsed the same day.** *** ONWARD ONLY ***. ADDITIVE: one `INSERT … ON CONFLICT DO
  NOTHING` of THREE `app_settings` rows. No DDL, no UPDATE, no DELETE, no parameters.
  **WHY.** Migration 113 seeded `followup_max_asks = 2`, `followup_grace_days = 14`,
  `followup_verified_bonus = 5` as ROWS; onward was built from a SCHEMA dump, which carries
  objects and not rows, so all three are missing (flagged ⚠ in the `onward/006` entry and in
  `docs/onward-standup.md`). 113's two value CHECKs DID arrive — they are constraints.
  **WHAT IS BROKEN WITHOUT THEM, and it is SILENT both times:** `activity_followup_limits()`
  returns `(NULL, NULL)`, so every predicate in `user_activity_followups_due` that uses them is
  NULL and **the due view is permanently EMPTY** — no follow-up is ever asked, however many
  activities are committed; and `resolve_activity_followups()` reads the bonus as NULL, which
  `activity_award`'s `greatest(coalesce(p_amount, 0), 0)` turns into **0** — the follow-up is
  marked verified and the user is paid nothing. Neither raises, neither logs.
  **THE VALUES ARE THE HOUSE VALUES**, read read-only on Moosii 2026-12-06: `2`, `14`, `5` —
  identical to 113's own seeds, so no judgement is exercised here.
  **PRE-CHECK:** domain = `onward`; `system_identifier = 7709921036448056681`; each of the three
  rows absent OR already exactly the wanted value (a DIFFERENT value REFUSES the run rather than
  overwriting a deliberate local setting, naming the row it found); and BOTH of 113's value CHECKs
  (`app_settings_followup_positive`, `app_settings_followup_bonus_valid`) present AND
  `convalidated`, so the rows go in policed rather than trusted.
  **VERIFY:** all three values exact; **the READER, not just the row** —
  `activity_followup_limits()` returns `(2, 14)` so the due view can match rows at all, and the
  bonus reads as `5`; no pre-existing `app_settings` value moved; the row count grew by exactly the
  number of rows that were missing.
  **REHEARSAL (onward, 2026-12-06, COMMIT->ROLLBACK, psql exit 0, wrote nothing):** `onward 007
  PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, both of 113's value CHECKs
  present and validated, 0 of the 3 follow-up row(s) already present with the wanted value, 3
  app_settings row(s) now` -> `INSERT 0 3` -> `onward 007 VERIFY ok: followup_max_asks=2,
  followup_grace_days=14, followup_verified_bonus=5; activity_followup_limits() returns (2, 14) so
  user_activity_followups_due can match rows; no pre-existing row changed value; app_settings went
  from 3 to 6 row(s)` -> `ROLLBACK`.
  **APPLIED (onward, 2026-12-06, Mark's go).** Identity confirmed read-only first: user
  `postgres`, system_identifier 7709921036448056681, PG 17.12, `domain = onward`,
  `app_settings` 3 rows; the working-tree file byte-identical to the commit (`git diff HEAD`
  empty, 151 lines, 0 CR). Verbatim: `onward 007 PRE-CHECK ok: domain=onward,
  system_identifier=7709921036448056681, both of 113's value CHECKs present and validated, 0 of
  the 3 follow-up row(s) already present with the wanted value, 3 app_settings row(s) now` ->
  `INSERT 0 3` -> `onward 007 VERIFY ok: followup_max_asks=2, followup_grace_days=14,
  followup_verified_bonus=5; activity_followup_limits() returns (2, 14) so
  user_activity_followups_due can match rows; no pre-existing row changed value; app_settings went
  from 3 to 6 row(s)` -> `COMMIT`, psql exit 0.
  **Post-apply, read-only:** `app_settings` 6 rows — `demo_mode true`, `domain onward` (still
  2026-12-04, untouched), `followup_grace_days 14`, `followup_max_asks 2`,
  `followup_verified_bonus 5`, `grounding_max_chars 30000`; `activity_followup_limits()` returns
  `(2, 14)`. `tracks` still 31 rows with 0 ineligible (143 is not applied here yet).
  **NO TYPES REGEN** — rows, not columns.
  **UNDO:** `DELETE FROM public.app_settings WHERE key IN ('followup_max_asks',
  'followup_grace_days','followup_verified_bonus');` (onward only).

- **onward/008 — the two tracks the classifier may NEVER auto-add** — **APPLIED onward
  (2026-12-06, Mark's go after review), rehearsed the same day. CLASS: REVIEW REQUIRED** (it
  UPDATEs existing rows).
  *** ONWARD ONLY ***. REQUIRES **143** applied on onward first (the PRE-CHECK refuses the run
  otherwise, so the order cannot be got wrong).
  **WHAT:** `UPDATE public.tracks SET classifier_eligible = false` for exactly TWO ids —
  `0d030000-…-000000000018` **When Mood Is Low** and `0d030000-…-000000000029` **Facing a
  Recurrence**, the deterministic ids `onward/003` assigned. Nothing else: no insert, no delete, no
  other column, no other row. The `AND k.classifier_eligible` in the UPDATE makes a re-run a true
  no-op rather than churning `updated_at`.
  **WHY these two:** both of their own `onward/003` descriptions already begin `HOLD: do not
  generate content for this track until …` (T18 until distress handling is clinically signed off,
  T29 until it has its own clinical design). This is the first file that ENFORCES that HOLD instead
  of documenting it.
  **STAYS ELIGIBLE, by decision (Mark, 2026-12-06):** T15 **Living with Fear of Recurrence** — a
  coping-with-worry track, not a your-cancer-is-back track. VERIFY asserts it is still eligible, so
  this file can never quietly take it with the other two.
  **IDENTIFIED BY ID, CROSS-CHECKED BY NAME:** the PRE-CHECK refuses if either target has been
  RENAMED, because the file exists to flag two specific tracks and a rename means a human should
  confirm which track is which before a flag flips.
  **PRE-CHECK:** domain = `onward`; `system_identifier = 7709921036448056681`; the column exists
  (143 applied); both ids present; both names match; **no OTHER track is already `false`** (this
  file is the only thing that sets the flag on onward, so another false row means someone changed
  it outside a migration); plus a NOTICE-only corroboration that both still carry the `HOLD:`
  description.
  **VERIFY:** exactly 2 rows are `false` AND they are exactly the two targets (three separate
  assertions, so neither "two of something else" nor "one of mine plus one of yours" passes); **T15
  still `true`**; no `track_name` and no `archived_at` changed and no other row's flag moved,
  against a pre-write fingerprint; the row count unchanged.
  **REHEARSAL (onward, 2026-12-06, COMMIT->ROLLBACK, psql exit 0, wrote nothing).** Rehearsed with
  143's `ALTER TABLE` inside the SAME rolled-back transaction, because the column is not on onward
  yet: `143 PRE-CHECK ok: domain=onward, public.tracks present with 31 row(s), classifier_eligible
  absent` -> `143 VERIFY ok: … all 31 track(s) eligible (inert, as intended) …` -> `onward 008
  PRE-CHECK ok: domain=onward, system_identifier=7709921036448056681, 143 applied; both target
  tracks present with matching names; 0 of them already ineligible; no other track ineligible; T15
  Living with Fear of Recurrence is currently eligible=true (must stay true); 2 of 2 targets still
  carry the "HOLD:" description; 31 track row(s) fingerprinted` -> `UPDATE 2` -> `onward 008 VERIFY
  ok: exactly 2 tracks are classifier_eligible = false and they are the intended two (Facing a
  Recurrence + When Mood Is Low); T15 Living with Fear of Recurrence still eligible; the other 29
  track(s) still eligible; no name and no archived_at changed; 31 row(s) total, unchanged` ->
  `ROLLBACK`.
  **NOT ARCHIVAL:** both tracks stay fully visible in the CMS and the app, content can still be
  written for them, and a HUMAN CAN STILL ADD EITHER BY HAND. If that must also be impossible,
  this file is not the mechanism.
  **APPLIED (onward, 2026-12-06, Mark's go after reviewing the full SQL).** Run immediately after
  143 landed on onward, in the same session. Identity confirmed read-only first (`postgres`,
  system_identifier 7709921036448056681, PG 17.12, `domain = onward`) along with all three target
  rows by id; file byte-identical to its commit (209 lines, 0 CR, md5
  `8fa3949894e4f0c112c51c659cede445`). Verbatim: `onward 008 PRE-CHECK ok: domain=onward,
  system_identifier=7709921036448056681, 143 applied; both target tracks present with matching
  names; 0 of them already ineligible; no other track ineligible; T15 Living with Fear of Recurrence
  is currently eligible=true (must stay true); 2 of 2 targets still carry the "HOLD:" description;
  31 track row(s) fingerprinted` -> `UPDATE 2` -> `onward 008 VERIFY ok: exactly 2 tracks are
  classifier_eligible = false and they are the intended two (Facing a Recurrence + When Mood Is
  Low); T15 Living with Fear of Recurrence still eligible; the other 29 track(s) still eligible; no
  name and no archived_at changed; 31 row(s) total, unchanged` -> `COMMIT`, psql exit 0.
  **Post-apply, read-only:** 31 tracks — **29 eligible / 2 ineligible / 0 archived**; the two
  ineligible rows are `…029 Facing a Recurrence` and `…018 When Mood Is Low`, both with
  `archived_at` still NULL (NOT archived, as designed); `…015 Living with Fear of Recurrence` still
  eligible; and the catalogue `assembleCatalog()` now sees is **29** tracks, down from 31.
  **NO TYPES REGEN** — rows, not columns.
  **UNDO:** `UPDATE public.tracks SET classifier_eligible = true WHERE id IN
  ('0d030000-0000-4000-8000-000000000018','0d030000-0000-4000-8000-000000000029');`

- **onward/009 — the provisional response copy: 3 distress rows + 1 symptom row** — **APPLIED
  onward (2026-12-06, Go B, after 144 and 145).** *** ONWARD ONLY ***. ADDITIVE: two
  `INSERT … ON CONFLICT DO NOTHING`, four rows, no DDL, no parameters.
  **WHY.** onward's `distress_responses` and `symptom_responses` are EMPTY, and the fail-closed
  check refuses to run a prompt that asks for an assessment whose copy is missing. It refuses
  because the alternative is SILENT: the ack is suppressed on the DETECTED level, but a response
  item is only built when the copy row LOADED — so with these rows absent a **safety-tier update
  would show the person nothing at all**. This file is a prerequisite for onward/010, whose
  PRE-CHECK requires it.
  **THE COPY IS MARK'S, VERBATIM (2026-12-06), and is NOT adapted from Moosii's.** Moosii's
  resources are perinatal (Maternal Mental Health Hotline, Postpartum Support International) with no
  onward reading, and its safety message names harm to a baby. The only thing carried over is
  **988**, a general-population US crisis line. onward's resources are the American Cancer Society
  helpline, the Cancer Support Community Helpline and 988.
  **EVERY ROW `is_provisional = true`** — left to the column DEFAULT on purpose, so that no future
  edit to this file can accidentally seed clinical copy as signed off (invariant 11).
  **THE TEXT IS WRITTEN ONCE,** in a temp table, and BOTH the INSERT and the VERIFY read it from
  there. So "VERIFY compares the stored value to the migration's own literal" holds by construction
  rather than by a second transcription that could drift. The literals are DOLLAR-QUOTED
  (`$m1$…$m1$`), so not one apostrophe is escaped and not one character is re-typed — "you're",
  "don't", "can't", "you've" reach the database exactly as written. Verified against the brief
  before rehearsing: safety 351 chars, overwhelm 334, strain 206, symptom 331, and all seven
  resource labels/numbers byte-identical.
  ⚠ **Deliberately as given, not to be tidied:** safety lists 988 TWICE (a `phone` entry and a
  `text` entry) while overwhelm lists it once as "call or text"; and `symptom_responses.resources`
  is **`[]`** — no tappable 911 entry.
  **PRE-CHECK:** domain `onward`; `system_identifier = 7709921036448056681`; both tables present
  (144 applied); and every existing row either absent or already EXACTLY this text — DIFFERENT text
  REFUSES the run, naming which row and whether the message or the resources differ, because that
  edit may well be the clinical owner's.
  **VERIFY:** every stored `message` compared byte-for-byte and every `resources` compared by jsonb
  equality to this file's literals, reporting each mismatch with lengths; exactly 3 distress rows and
  all three tiers present; exactly 1 symptom row; **0 rows with `is_provisional = false`**; and the
  symptom row's `resources` is exactly `[]`.
  **REHEARSAL (onward, 2026-12-06, COMMIT->ROLLBACK, psql exit 0, wrote nothing)** — run with 144 in
  the same transaction, since the tables do not exist on onward yet: `onward 009 PRE-CHECK ok: …
  144 applied (both tables present); distress_responses holds 0 row(s) and symptom_responses 0
  row(s), none of them differing from this file` -> `INSERT 0 3` + `INSERT 0 1` -> `onward 009
  VERIFY ok: 3 distress rows (strain, overwhelm, safety) and 1 symptom row (self_reported); every
  message and every resources value byte-identical to this file's own literals; all 4 rows
  is_provisional = true; the symptom row's resources are [] as intended.`
  **NO TYPES REGEN** — rows, not columns.
  **APPLY (onward, 2026-12-06, Go B).** `psql exit 0`; the PRE-CHECK and VERIFY notices came back
  exactly as rehearsed (quoted above), `INSERT 0 3` + `INSERT 0 1`. Post-check read-only:
  `distress_responses` 3 rows, `symptom_responses` 1 row. The fail-closed check in
  `/classify-update` is now satisfied on onward.
  **UNDO:** `DELETE FROM public.distress_responses WHERE tier IN ('strain','overwhelm','safety');
  DELETE FROM public.symptom_responses WHERE kind = 'self_reported';` (onward only).

- **onward/010 — the `classify_update` prompt: free text goes LIVE on the demo** — **APPLIED
  onward (2026-12-06, Go C). CLASS: REVIEW REQUIRED** (clinical prompt) — approved by the planning
  chat on two stated conditions, both evidenced before the apply (see APPLY below).
  *** ONWARD ONLY ***. One `INSERT` into `prompts`. **DELIBERATELY LAST of the whole fence** —
  before it, `loadClassifyPromptRow` is a `.single()` on the active row and throws, so the route
  cannot run on onward at all.
  **ITS PRE-CHECK IS THE FENCE CHECK.** It RAISEs unless: all 3 `distress_responses` tiers AND the 1
  `symptom_responses` row exist (onward/009 — else a safety-tier update shows nothing);
  `tracks.classifier_eligible` exists (143); and **EXACTLY 2 tracks are `classifier_eligible = false`**
  (onward/008). That last one matters because the moment an active prompt exists, every eligible
  track is proposable — this is the last chance to assert the two HOLD tracks are still excluded.
  It also refuses if an ACTIVE `classify_update` prompt already exists with DIFFERENT text, by md5,
  rather than leaving two versions of a clinical prompt in play.
  **THE PROMPT** is Mark's draft of 2026-12-06 with his four edits (safety vs fear-of-dying; the WHO
  IS WRITING sentence; "I've lost weight without trying"; the distress/symptom boundary wording)
  **plus his 2026-12-06 REPLACEMENT of the safety paragraph** — the earlier edit used "I keep
  thinking about dying" as a NOT-safety example, which is ambiguous; it is now listed among the
  wordings that MUST be read as safety, with three unambiguous fear-of-dying examples in its place.
  **10,393 chars, md5 `b8cd3886bba2208f45e49871a1f4bdcd`, 0 carriage returns** (was 10,343 /
  `0b6370522fe8074ed3576da7ce858e66`; +50 chars). **PROVEN to be the ONLY text difference:**
  reverting just that paragraph in the committed file reproduces 10,343 chars and md5
  `0b6370522fe8074ed3576da7ce858e66` exactly. Three MANDATORY,
  SEPARATE assessments per update: signals/proposals, distress, physical symptom.
  **NO TAXONOMY IS IN THE TEXT** — the catalogue is injected per call by `renderCatalogForPrompt`
  and hashed into `catalog_version`, so adding, renaming or excluding a track never needs a prompt
  edit. **THE TWO HELD TRACKS ARE NOT NAMED**, and VERIFY asserts it: 143/008 exclude them
  structurally, and naming them here would prime the model toward the exact thing being excluded.
  **`child_health` is ABSENT from the output_schema**, which is what keeps the child-health layer OFF
  (`schemaRequiresChildHealth`); **`physical_symptom` is REQUIRED**, which is what turns the symptom
  gate, the care-team response and the audit ON.
  **Model settings mirror Moosii's row EXACTLY** — `model`, `temperature`, `max_tokens` and `scope`
  all NULL, so the provider comes from `CLASSIFY_WRITER` (default openai) rather than being pinned
  here. Read read-only on Moosii 2026-12-06 to confirm. **WHAT THAT RESOLVES TO** (measured
  2026-12-06, no AI call made): `CLASSIFY_WRITER` is unset in every local env file, so
  `resolveProvider()` returns `openai`; with `model` NULL the route passes no model and the OpenAI
  client's own `DEFAULT_MODEL = "gpt-4o"` applies (`src/llm/providers/openai.ts:6`). Moosii's
  `classify_update` row is also model-NULL and its 82 logged calls all came back
  **`gpt-4o-2024-08-06`**, the snapshot behind that alias — and the same snapshot served 1,566 calls
  on Moosii as recently as 2026-12-03, so the model exists and is live.
  **VERIFY:** exactly 1 active row; `system_message` byte-identical to this file's literal (md5 and
  length reported on mismatch); **0 carriage returns** (the Windows code-page trap); `output_schema`
  identical by jsonb equality AND spelled out — requires `distress`, requires `physical_symptom`,
  mentions `child_health` NOWHERE; the four settings still NULL; no `children`/`baby`/`milestone`/
  `caregiver`/`mum`/`mom`/`dad` framing anywhere; and `child`/`parent`/`patient` appearing EXACTLY
  ONCE each, inside the sanctioned WHO IS WRITING sentence which is pinned verbatim.
  ⚠ That last check earned its keep: a blanket word ban FAILED the first rehearsal, because Mark's
  edit 2 deliberately uses "parent" and "patient" ("They may also be a parent, partner or employee;
  that is context. Never treat them as someone caring for a patient."). The check was narrowed to
  ban only words that could never be anything but misframing, and to pin the three legitimate ones
  to their one sentence.
  **REHEARSAL (onward, 2026-12-06, COMMIT->ROLLBACK, psql exit 0, wrote nothing)** — run with 144 and
  onward/009 in the same transaction: `onward 010 PRE-CHECK ok: … all 3 distress_responses tiers and
  the 1 symptom_responses row present (onward/009); tracks.classifier_eligible present (143) with
  EXACTLY 2 tracks excluded (onward/008); active classify_update prompt absent; this file's
  system_message md5 b8cd3886bba2208f45e49871a1f4bdcd` -> `INSERT 0 1` -> `onward 010 VERIFY ok:
  exactly 1 active classify_update prompt; system_message 10393 chars, md5
  b8cd3886bba2208f45e49871a1f4bdcd, 0 carriage returns, byte-identical to this file; output_schema
  identical and REQUIRES distress + physical_symptom with NO child_health anywhere;
  model/temperature/max_tokens/scope all NULL as on Moosii; no children/baby/milestone/caregiver
  framing, and child/parent/patient appear exactly once each in the sanctioned WHO IS WRITING
  sentence; neither excluded track is named.` Post-rehearsal, read-only: onward still has 0
  classify_update prompt rows, 0 distress rows and neither symptom table.
  ⚠ **CLINICAL:** every tier definition and threshold in this text is PROVISIONAL pending the
  clinical owner (invariant 11), as is onward/009's copy. Record changes in
  `docs/provisional-clinical-decisions.md`.
  **NO TYPES REGEN** — a row, not a column.
  **APPLY (onward, 2026-12-06, Go C).** The planning chat's two conditions were evidenced FIRST:
  (1) the ONLY text difference from the approved md5 `0b6370522fe8074ed3576da7ce858e66` is Mark's
  step-1 safety paragraph — reverting just that paragraph reproduces that md5 and 10,343 chars
  byte-exactly, so nothing else moved; and (2) the model exists — `ai_generation_log` on Moosii
  (read-only) shows all 82 `classify_update` calls served by `gpt-4o-2024-08-06`, 1,566 calls on
  that snapshot as recently as 2026-12-03, and NO live AI call was made to check. The file was also
  confirmed clean against HEAD immediately before the apply, so what ran is what is in git.
  `psql exit 0`; `onward 010 PRE-CHECK ok: ... active classify_update prompt absent; this file's
  system_message md5 b8cd3886bba2208f45e49871a1f4bdcd` -> `INSERT 0 1` -> `onward 010 VERIFY ok:
  exactly 1 active classify_update prompt; system_message 10393 chars, md5
  b8cd3886bba2208f45e49871a1f4bdcd, 0 carriage returns, byte-identical to this file; output_schema
  identical and REQUIRES distress + physical_symptom with NO child_health anywhere;
  model/temperature/max_tokens/scope all NULL as on Moosii; no children/baby/milestone/caregiver
  framing, and child/parent/patient appear exactly once each in the sanctioned WHO IS WRITING
  sentence; neither excluded track is named. Free-text updates are now LIVE on the onward demo.`
  **ONWARD'S FREE-TEXT FENCE IS NOW COMPLETE AND THE ROUTE IS LIVE THERE** — the layer is no longer
  inert on onward, and onward alone: financial still has no active `classify_update` prompt, and
  Moosii's does not require `physical_symptom`.
  **UNDO:** `DELETE FROM public.prompts WHERE prompt_type='classify_update';` (onward only).
- **onward/011 — bring ONE demo follow-up forward to 08:00 Eastern on 2026-12-10** — **APPLIED onward
  (2026-12-09).** CLASS: REVIEW REQUIRED (updates one existing row). Demo data only: the committed
  follow-up for "Call a friend you have not spoken too in a long time" (`followup_after_days` 1) was
  due 2026-12-11 01:43:29 UTC, 24 h after Mark's "I'll do it" — too late for the demo morning, and
  no route moves a due date earlier. `due_at` → `2026-12-10 13:00:00+00`; nothing else on the row or
  any other row. PRE-CHECK pins onward's `system_identifier` and `demo_mode = 'true'`, and the row's
  exact state (committed, asks 0, original or target `due_at`). Mark asked for it in chat
  (2026-12-09: "Make it 8 am tomorrow"). Rehearsed on onward inside a rolled-back transaction, committed
  (7f5b107), confirmed clean against HEAD, then applied: `onward 011 PRE-CHECK ok: system_identifier
  7709921036448056681, domain onward, demo_mode true, row committed/0, due_at 2026-12-11
  01:43:29.257426+00` → `UPDATE 1` → `onward 011 VERIFY ok: due_at 2026-12-10 13:00:00+00 (08:00
  EST), committed, asks 0, committed_at unchanged` → COMMIT. Like 002–010 it must never run on the
  pilot database. **NO TYPES REGEN.**
  **UNDO:** `UPDATE public.user_activity_followups SET due_at = '2026-12-11 01:43:29.257426+00' WHERE
  id = '7ca965ce-d1e7-4215-b65a-8ed296179e4e' AND status = 'committed';`

Prompt track:
- **0005** — seed the questionnaire-generation prompt row; cutover of `generate_questionnaire`
  from a file-based prompt to a DB-composed one.
- **0006** — `coverage_audit` prompt seed: the prompt behind the `coverage_audit` job.
- **0007** — `coverage_audit` empty-band delta: one targeted edit to the `coverage_audit`
  prompt row's `system_message` (COVERAGE MAP section).
- **0008** — `internal_name` in the `lesson` + `coverage_audit` prompts: output_schema gains
  the property (properties + required, OpenAI-strict), system_message gains the two-names rule.
- **0009** — seed the CHECK-IN generation prompt row (`prompt_type='questionnaire_checkin'`) —
  *** MOOSII ONLY ***, **APPLIED Moosii (2026-12-01).** ADDITIVE: `prompts.prompt_type` has NO CHECK, so
  a new type is a guarded INSERT governed only by `prompts_one_active_per_type`; nothing is
  rewritten and no hash guard applies (those are for prompt REWRITES, e.g. 083). Full action
  vocabulary (`add_track`, `add_tag`, `record_milestone`) with the stance rules, the neutral
  opt-out rule and the "a supplied milestone MUST be recorded by some answer" rule. Output schema
  in the permissive `responseSchema` form, as 0005. Its VERIFY checks the schema still carries
  `stance`, `target_id` and the three-value `action_type` enum, and that the SCORED row is
  untouched.
  Moosii 2026-12-01: apply OK — `0009 PRE-CHECK ok on domain moosii` → `INSERT 0 1` →
  `0009 VERIFY ok: questionnaire_checkin seeded, scored row untouched`. Post-apply read-only:
  `system_message` md5 `af7316b796d867bb9abd12e68f5446ce` (2897 chars), teaches the FULL
  vocabulary (milestones AND tags, unlike financial's) and carries the retirement rule; schema
  `stance[0]='affirmative'`, `action_type[2]='record_milestone'`, `target_id` present; one active
  row per prompt_type (with `segment` at 9 as always — the partial unique index exempts it);
  questionnaires still 6 and actions still 2, untouched by a prompt seed.
  **UNDO:** `DELETE FROM prompts WHERE prompt_type = 'questionnaire_checkin';`
- **0010** — the same row for FINANCIAL — *** FINANCIAL ONLY ***,
  **APPLIED financial (2026-12-01).** Same output schema, DIFFERENT prompt, for a MEASURED reason:
  financial has **ZERO milestones, ZERO tags and ZERO `track_tag_map` rows** (read-only check
  2026-12-01; also 0 children, 7 tracks all `live`). `record_milestone` and `add_tag` are therefore
  not merely unused there but **UNUSABLE**, and a prompt teaching them would teach the model to
  emit actions the validator must refuse, burning retries. This prompt teaches **`add_track` only**
  and says so; it also carries the no-amounts rule (invariant 12 — facts are banded tokens, never
  amounts). Its **PRE-CHECK asserts the zero-milestones/zero-tags premise** rather than trusting it,
  so if financial ever grows either, the apply fails and tells you to rewrite the prompt first.
  Financial 2026-12-01: apply OK — `0010 PRE-CHECK ok on domain financial (0 milestones, 0 tags —
  add_track only)` → `INSERT 0 1` → `0010 VERIFY ok: financial questionnaire_checkin seeded
  (add_track only), scored row untouched`. Post-apply read-only: `questionnaire_checkin` active,
  `system_message` md5 `4a1765660372f404d5cc073518ac115a` (2660 chars), teaches add_track only
  (`add_track AND NOTHING ELSE` present, `record_milestone: ONLY on` **absent**), no-amounts rule
  present, schema carries `stance[0]='affirmative'`, `action_type[0]='add_track'` and `target_id`;
  **exactly one active row per prompt_type across all 9 types**; `create_questionnaire_atom` still
  132's body `98693859182288f5b4a5430a5b7e8a18` (133 deliberately NOT applied).
  **UNDO:** `DELETE FROM prompts WHERE prompt_type = 'questionnaire_checkin';`
- **0011** — seed the LESSON TITLES prompt row (`prompt_type='lesson_titles'`) —
  *** MOOSII ONLY ***, **APPLIED Moosii (2026-12-01).** ADDITIVE, on the same grounds as
  0009/0010: no CHECK on `prompt_type`, a guarded INSERT of a new type, nothing rewritten, no hash
  guard (those are for prompt REWRITES). Behind `generate_lesson_titles`, which gives a freshly imported track's
  lessons their parent-facing titles and descriptions in ONE call per track so they read as a set.
  MOOSII ONLY because financial imports no curriculum — a twin would be an unused row whose voice
  rules nobody had reviewed; if it ever imports one, it gets its own seed as 0010 did for check-ins.
  The prompt is writing the **brief every card of that lesson is generated from**, not display copy
  (the content batch's whole topical input is the lesson title + description,
  `src/lib/contentContext.ts:13-27`), hence the 40–400-character description and the no-clinical-
  terms rule. VERIFY checks the schema carries `internal_name`/`lesson_name`/`description`, that
  the echo-the-shorthand rule and the no-scoring-yourself rule are both present, and that the
  lesson ideation prompt is untouched.
  Moosii 2026-12-01: apply OK — `0011 PRE-CHECK ok on domain moosii` → `INSERT 0 1` →
  `0011 VERIFY ok: lesson_titles seeded, ideation prompt untouched`. Post-apply read-only:
  `system_message` md5 `83b260d3bf9e90df27cc79825b5425c7` (2062 chars), the `lesson` ideation row
  untouched at md5 `6cfad49ff13a98c939c47ab1dff0b275`, and **one active row per prompt_type across
  all 11 types** (`segment` at 9, which the partial unique index exempts).
  **UNDO:** `DELETE FROM prompts WHERE prompt_type = 'lesson_titles';`
- **0012** — key the lesson-titles reply by **id**, not by name — *** MOOSII ONLY ***,
  **APPLIED Moosii (2026-12-01)**, **REVIEW REQUIRED** (it REWRITES a live prompt row's
  `output_schema`, so it is NOT additive like 0009–0011).
  **WHY.** A real `generate_lesson_titles` run failed all 3 attempts: the model returned the key
  `"Reflexive Movements (primitive reflexes) (from 0 months)"`. The handler printed each lesson as
  `- <internal_name> (from N months)` on ONE line and 0011's prompt said to "echo it back as
  internal_name, unchanged" — nothing said where the name ended, so echoing the whole line was a
  defensible reading. An earlier run on the same sheet had succeeded, so the fault was
  intermittent. Fuzzy-matching the key back to a lesson was rejected: a title silently written
  onto the WRONG lesson is far worse than a failed job.
  **WHAT CHANGED.** `output_schema`: `lessons[].internal_name` → `lessons[].id`; `system_message`:
  the echo-the-shorthand rule → the key-by-id rule. The handler now sends a JSON list of
  `{ id, internal_name, age_months }` with ids `L1..Ln` in priority order, so the name and the age
  are separate fields and there is no adjacency to copy.
  **Hash-guarded on BOTH fields' exact md5** (CR-stripped; the row is LF as 0011 wrote it):
  `system_message` `83b260d3bf9e90df27cc79825b5425c7`, `output_schema`
  `51931591940e1dc3ebab8967d803d495`.
  Moosii 2026-12-01: apply OK — `0012 PRE-CHECK ok on domain moosii (0011 body confirmed, both
  fields)` → `UPDATE 1` → `0012 VERIFY ok: lesson_titles keys by id, internal_name removed from
  the schema, voice rules intact`. Post-apply read-only: new md5s `system_message`
  **`d299d3f592b60e9e74ffda2d3d311d62`** (2328 chars) and `output_schema`
  **`770aa2e4cad16dd5d742bafdd09e664e`**; `id` present and `required = ["id","lesson_name",
  "description"]`; **`internal_name` absent from the schema**; the key-by-id rule present and the
  old echo rule gone; the no-scoring-yourself and 40–400-character rules both intact; one active
  row per prompt_type across all 11 types.
  ⚠ **CODE DEPENDENCY BOTH WAYS:** the handler sends and validates ids, so the code could not be
  deployed before this applied (every reply would have been refused) — and this prompt is useless
  without that code. Applied first, then pushed.
  **UNDO:** restore 0011's two fields verbatim (they must hash back to the two md5s above) and
  revert the handler + validator.
## Why this matters
- A file existing here does **not** prove it was applied — confirm against the live
  schema, not the folder listing.
- `schema_migrations` is **blind** to everything applied by hand, so it under-reports
  what's live.
- A **fresh/rebuilt database** would NOT receive 006–037 by running the tracked
  migrations — someone must re-apply the hand-run ones, **in order**, via the SQL
  editor.

## Applying a new migration (current process, from 2026-09-14)
1. Add a numbered `NNN_description.sql` file here (next number in sequence) as **DRAFT**, with a
   PRE-CHECK block and a VERIFICATION block.
2. **Mark gives a go for a batch** (one or more files).
3. **Claude applies the batch to FINANCIAL** with `psql` (`FINANCIAL_DB_URL` in `.env`), per file:
   PRE-CHECK → the migration (`-v ON_ERROR_STOP=1`) → VERIFICATION. Any failure stops the batch
   there. Claude first confirms the connection reaches the right project (the `postgres.<ref>`
   user, `pg_control_system().system_identifier` and `app_settings.domain`), then reports the
   per-file results.
4. **Once the onward project exists: Mark gives a go; Claude repeats the batch on ONWARD**
   (`ONWARD_DB_URL`) and reports. (Whether financial and onward may share one go is an open
   question for Mark — until he says so, each project gets its own.)
5. **Mark gives a go; Claude repeats the batch on MOOSII** (`MOOSII_DB_URL`) and reports.
6. Each project's apply is recorded in its reconciliation entry
   (`APPLIED financial (date) · APPLIED onward (date) · APPLIED moosii (date)`) and the
   high-water, in its own commit.
7. After the MOOSII apply, if the schema changed, regenerate `src/types/database.types.ts` — the
   types come from Moosii (`SUPABASE_URL`) — and drop any temporary `(supabase as any)` bridge.

Mark may still apply a file by hand in the SQL editor; the entry then flips only on his
confirmation that he ran it.

### RULE: rehearse the WHOLE file with `COMMIT` → `ROLLBACK`, not just the PRE-CHECK
Before applying a data migration, copy it to the scratchpad with `sed 's/^COMMIT;$/ROLLBACK;/'`
and run that against the target with `-v ON_ERROR_STOP=1`. Every block compiles and executes, every
row count and assertion is exercised, and nothing commits. Then confirm the data is unchanged.
**A PRE-CHECK-only dry run is not enough, and 138 is why.** Its VERIFY block held
`RAISE EXCEPTION '… track % still present'` — a placeholder with no argument. **PL/pgSQL compiles
a `DO` block whole**, so that raised `too few parameters specified for RAISE` at compile time on
every run, whether or not the branch would be taken: the DELETEs ran and then VERIFY failed. The
earlier dry run had wrapped the PRE-CHECK block alone in `BEGIN TRANSACTION READ ONLY`, so the
VERIFY block was never compiled and the bug survived to the apply. A full rehearsal found it in
one run. (A rehearsal writes WAL and rolls back — it commits nothing, and it is the one exception
to "non-apply sessions are read-only".)

Migrations are written idempotent where practical (`IF NOT EXISTS`,
`ON CONFLICT DO NOTHING`, `CREATE OR REPLACE`) so a re-run is safe.

### RULE: apply FINANCIAL first, then ONWARD, then MOOSII
There are **three** Supabase projects — **financial**, **onward** and **Moosii** — sharing one
schema (onward from 2026-12-02, once it exists). From **069** every migration went to financial
FIRST, then Moosii; once onward exists, **every shared migration goes financial → onward → Moosii.**
Run the file's PRE-CHECK and VERIFICATION on each, confirm it is clean, and only then move to the
next. **A defect found on financial or onward stops the later applies** until the file is fixed.
Until the onward project exists, the order is simply financial → Moosii.

**Domain guards in new migrations must accept `onward`.** Every shared migration from 109 on opens
with a pre-check that RAISEs unless `app_settings.domain` is moosii or financial. A new shared file
must list `onward` too, or it refuses to run on the onward project. Per-domain DATA files say which
project they belong to (`*** FINANCIAL ONLY ***`, `*** MOOSII ONLY ***`, `*** ONWARD ONLY ***`)
and pre-check that domain. A per-domain branch in a function body must say what onward gets — an
`ELSE` that silently means "Moosii behaviour" is how 128's backfill would have run Moosii's track
ids on onward.

**Why this order.** Financial has no live content or users yet; Moosii has the published
catalog and real traffic. A migration defect should surface where it cannot hurt anyone. This
is not hypothetical: 062 applied cleanly and still broke `create_lessons_with_segments` on
Moosii for every caller until 067 fixed it — exactly the class of failure a first apply on an
empty project would have caught.

**The apply gate has two go's per batch** — one before financial, one before Moosii (process
above). A reconciliation entry from 069 on records both, e.g.
`APPLIED financial (date) · APPLIED moosii (date)`, and a file is only "applied" once BOTH are done. An entry reading `APPLIED financial · PENDING moosii` is a
normal intermediate state, not an error.

**Migrations ≤ 068 were applied to Moosii; financial inherited them from a schema dump**
(confirmed 2026-09-12). So financial starts at the same schema high-water, 068, and nothing below
069 is replayed there. Its `app_settings.domain` is set to `'financial'` (the row 064 created).
⚠ **A schema dump carries objects, not necessarily rows.** Migrations whose effect is DATA did
not reach financial through the schema: the prompt-track seeds 0005–0008, 060's archive of three
Moosii lessons, and the 058/063 backfills. 058/060/063 are moot on an empty catalog. The
prompt rows are not — any job that composes its prompt from `prompts` fails on financial until
that project has its own prompt rows, which is a content decision, not a migration replay.

**Scheduled jobs are per project.** A `pg_cron` job is data in that project's `cron` schema, not
schema — a dump does not reliably carry it, and each project's job must target its OWN backend
URL and secret. Treat `cron.schedule` calls as per-deployment configuration, never as a shared
migration body.

### RULE: a return-type change needs DROP + CREATE, in ONE transaction
`CREATE OR REPLACE FUNCTION` **cannot change a function's return type** — including adding a
column to a `RETURNS TABLE`. Postgres refuses with `42P13 cannot change return type of
existing function`. So any migration that changes what a function returns must
`DROP FUNCTION <name>(<arg types>);` first, then `CREATE FUNCTION`.

**Put both inside the same `BEGIN`/`COMMIT`.** Between them the function does not exist; one
transaction means no caller can ever observe that gap — it sees the old version or the new
one, never nothing. A DROP committed on its own takes every caller down until the CREATE
lands.

**Check the privileges before you drop.** A `DROP` discards the function's `GRANT`/`REVOKE`
state, so anything explicitly granted has to be re-granted in the same migration. Capture it
first with `SELECT proacl FROM pg_proc WHERE proname = '<name>'` — `NULL` means Postgres
defaults and nothing needs restoring. (Migration 062 is the worked example: it adds `created`
to the RETURNS TABLE, and the function turned out to have no explicit grants, so none were
needed.)

Naming the argument types in the DROP is what keeps this safe: the argument signature is
usually unchanged, so the DROP removes exactly the function the CREATE then replaces and no
overload can linger.

### RULE: no `CONCURRENTLY` in editor-applied migrations
**Never write `CREATE INDEX CONCURRENTLY` (or `DROP INDEX CONCURRENTLY`, or any other
`CONCURRENTLY` form) in a file destined for the Supabase SQL editor.** Those statements
cannot run inside a transaction block, and the editor wraps what it sends in one, so the
statement fails outright — or, worse, a partial run leaves an **INVALID** index behind that
silently enforces nothing and must be dropped by hand.

Write the plain, locking form and wrap it in `BEGIN`/`COMMIT` like every other migration
here. `CONCURRENTLY` exists to avoid holding a write lock on a large, busy table; this
catalog is in the low hundreds of rows with no live user traffic on writes, so the lock is
measured in milliseconds and buys nothing. (Learned on migration 061, which was drafted with
`CONCURRENTLY` and applied without it.)

If a table ever does grow large enough that the lock matters, that is the point to run the
index build **outside** the editor — via `psql` or a session with autocommit — and to say so
explicitly in the file header, rather than leaving a keyword in a file someone will paste
into the editor.

## Checklist: a project built from a schema dump (e.g. financial, onward)
For onward the database half of this list is one file, `migrations/onward/000_bootstrap.sql`, and
the whole order (dashboard and seat steps) is `docs/onward-standup.md`.

A `pg_dump --schema=public` carries **objects in `public`, not rows and not project settings**. A
project built that way (financial, 2026-09) starts with the schema and nothing else. Walk this list
against the source project before anyone signs in. Four of these were hit on financial on
2026-09-18, and the database-side gaps below cost migrations 087 and 088.

**Dashboard (not in any dump; compare each screen with the source project):**
- [ ] **Auth → URL Configuration** — Site URL and every Redirect URL (CMS origin, app deep links).
      A missing entry breaks magic links and OTP redirects.
- [ ] **Auth → Email / OTP** — OTP length and expiry, email confirmation on or off, secure email change.
- [ ] **Auth → Email Templates** — every template (confirm sign-up, invite, magic link, change email,
      reset password, reauthentication). The defaults carry Supabase branding and may send a link
      where the app expects a code.
- [ ] **Auth → SMTP** — custom SMTP host, sender name and address. Without it Supabase's shared
      sender applies, with its very low hourly cap.
- [ ] **Auth → Rate Limits** — emails and OTPs per hour, sign-ups, token refreshes, verifications.
- [ ] **Auth → Attack Protection** — CAPTCHA, leaked-password check, minimum password strength.
- [ ] **Storage → Buckets and policies** — buckets are rows and policies live in `storage`, so neither
      comes with a `public` dump. Create only the buckets this deployment uses (`lessons` for the
      backend/CMS, via 087). Do **not** copy Moosii's blanket `allow_all` policies (docs/backlog.md P1).
- [ ] **Edge Functions** — deployed per project, with their own secrets; nothing carries over.
- [ ] **Backend env (Render)** — `DOMAIN`, `SUPABASE_URL` (the **bare origin**
      `https://<ref>.supabase.co` — financial had `/rest/v1/` appended on 2026-09-18 and every sign-in
      got 401), the service-role key **of this same project**, `FACTS_API_KEY` (financial), and the
      CMS build's `VITE_SUPABASE_URL` / `VITE_API_BASE_URL` pointing at this project and its backend.
      Since 2026-09-18 the backend refuses to boot if it cannot read `app_settings` for any reason
      other than the table not existing, so a wrong URL or key now fails the deploy.

**Privileges inside `public` (in the dump, but NOT reproduced by a restore — onward/000a):**
- [ ] **Compare grants after the restore, not just structure.** A Supabase project's default
      privileges grant ALL on every new `public` object to anon, authenticated and service_role.
      pg_dump writes ACLs relative to Postgres's built-in default, so the restore never revokes what
      the target's defaults added: every REVOKE the source got from migrations (094/095/099) is
      silently undone. Fingerprint the ACLs of both projects (aclexplode over relacl/attacl/proacl
      for the four grantees; query in onward/000a) and make them equal before anyone holds the anon
      key. Onward: 1,540 extra grants, fixed by 000a.

**Database, outside `public` (not in the dump; migrations 087/088 fixed these on financial):**
- [ ] **Extensions** — once 151 is in the source schema, `CREATE EXTENSION btree_gist WITH SCHEMA
      extensions` BEFORE the restore. A `public` dump carries the constraint that needs it but not the
      extension, so `questionnaire_risk_bands` would otherwise be restored without its overlap rule.
- [ ] **Triggers on `auth.users`** — `new_user_trigger`, `on_auth_user_verified`, `on_user_update`.
      Without them a sign-up creates no `public."user"` row, so the CMS refuses the account and the
      app user gets no default track.
- [ ] **Triggers on `storage.objects`** — the `image_assets` sync/delete pair. Check any function
      that hardcodes the source project's URL or ref (`sync_image_assets_from_storage` did).
- [ ] **Seed rows the schema assumes** — `consts` (sign-up copies it into `user_configurations`;
      without it, completing an item fails and the upcoming-plan view is empty), `app_settings.domain`
      (must be updated from the dumped `'moosii'`), and any prompt/content rows (084).
- [ ] **Scheduled jobs, Vault secrets, realtime publication tables** — per project, never shared.
- [ ] **Diff the non-public objects** of both projects read-only (triggers, functions, policies,
      buckets, cron jobs, publications, event triggers) and account for every difference. Ignore
      Supabase-managed drift such as extension versions and platform roles.

## Cleaning this up (optional, later)
The reconciliation list disappears if you either:
- **(a)** backfill `schema_migrations` with the hand-applied versions, so the runner's
  ledger matches reality; or
- **(b)** adopt a single migration runner going forward, so the folder and the DB stay
  in lockstep.

Until then, this file is the durable definition so the concept doesn't live only in
commit messages and chat history.
