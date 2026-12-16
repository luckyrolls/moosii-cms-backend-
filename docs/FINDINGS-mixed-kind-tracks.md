# FINDINGS — a track holding BOTH lessons and activities

2026-12-16 · **INVESTIGATE ONLY: no code, no migrations, nothing written.** All three projects read
inside `BEGIN TRANSACTION READ ONLY; … ROLLBACK;`, identity confirmed first. `moosii-cms`,
`moosii-rn` and `onward-rn` read read-only on disk, nothing edited.

**What is being reversed (Mark, 2026-12-16):** decision **A1** of 2026-12-04 — *"activities get their
own tracks; no mixing inside a track"* ([docs/FINDINGS-activity-tracks.md](FINDINGS-activity-tracks.md),
migration 142). This report maps everything that relies on one kind per track, before any design.

---

## TL;DR — the reversal is mostly already done, and the data already mixes

1. **Nothing downstream reads the track flag.** Every consumer — the MLP, the apps, moosies,
   follow-ups, quizzes, the batches, the review gates — reads **`lessons.kind` per item**. The live
   schema confirms it: `mlp_item_pool`'s definition mentions neither `kind` nor `is_activity_track`,
   and `is_activity_track` exists on exactly one table (`tracks`).
2. **`is_activity_track` is read in exactly 5 places in this backend**, all at or just before
   creation, plus 4 places in the CMS that are labels and hints. It is **not a constraint**: no
   trigger, CHECK or policy anywhere stops a track holding both kinds.
3. **Mixed tracks already exist on all three projects** — 2 on financial, 1 on onward, 2 on Moosii
   (§6). One was sanctioned (Moosii's New Parents, A5); the other four were not. So A1's rule has
   never actually held.
4. **The CMS already creates kind per item and can flip it afterwards**
   (`moosii-cms/src/data/lessons.ts:309` and `:422-434`) — a Supabase-direct insert and update that
   never consult the track flag. That is newer than the A1 report, which recorded zero direct lesson
   inserts in the CMS on 2026-12-04.
5. **The real exposure is not mixing — it is onward's movement safety rules, which already protect
   less than they look like they do** (§2). The hard boundary lives in ONE prompt reached only by
   the flag; four routes already create activities without it, and the *cards the reader actually
   sees* are never written under it on any route.
6. **The smallest safe change is the one in the brief** (§7): kind per item at every creation door,
   plus moving onward's hard movement rules from the stub prompt onto the item. That is ~4 small
   code edits, no migration, and the 142 guard can simply stay.

---

## 1. Every place an item's kind is decided or stamped

`lessons.kind` arrived in **migration 107** (`NOT NULL DEFAULT 'lesson'`, CHECK `('lesson','activity')`
— confirmed live as `lessons_kind_valid`). `create_lessons_with_segments` has accepted it since 107
and coalesces an absent one to `'lesson'`, so every door below is additive.

The decision itself is ONE pure function, used by every backend door:
[`lessonKindForTrack`](../src/lib/activityTracks.ts:33) — `flag === true ? 'activity' : 'lesson'`.

| # | Door | Where kind is decided | Reads `is_activity_track`? | Prompt in the path |
|---|---|---|---|---|
| 1 | `generate_lessons` job | [generateLessons.ts:170-172](../src/jobs/handlers/generateLessons.ts:170), stamped at [:274](../src/jobs/handlers/generateLessons.ts:274), echoed in the result at [:317](../src/jobs/handlers/generateLessons.ts:317) | **yes** — select at [:136-140](../src/jobs/handlers/generateLessons.ts:136) | `lesson` or `activity_set` |
| 2 | `coverage_audit` job | [coverageAudit.ts:175-177](../src/jobs/handlers/coverageAudit.ts:175); the audit does not insert — it reports `kind` at [:302-305](../src/jobs/handlers/coverageAudit.ts:302) | **yes** — select at [:172](../src/jobs/handlers/coverageAudit.ts:172) | `coverage_audit` or `activity_set` |
| 3 | `POST /lessons/coverage-accept` | [lessons.ts:325-330](../src/routes/lessons.ts:325), stamped at [:349](../src/routes/lessons.ts:349) | **yes** — a one-row lookup added by A1 | **none** — it persists whatever the caller sends |
| 4 | `POST /tracks/import` | [tracks.ts:502](../src/routes/tracks.ts:502), stamped in the row map at [:512](../src/routes/tracks.ts:512) | **yes** — [:173](../src/routes/tracks.ts:173) for an existing track, read back from the INSERT at [:449-458](../src/routes/tracks.ts:449) for one it creates | **none** — spreadsheet rows |
| 5 | **CMS lesson create form** | `moosii-cms/src/data/lessons.ts:309` — `kind: v.kind ?? 'lesson'`, Supabase-direct | **NO** | **none** — a human types the stub |
| 6 | **CMS kind selector (flip after the fact)** | `moosii-cms/src/data/lessons.ts:422-434` (`useSetLessonKind`), UI at `moosii-cms/src/pages/LessonDetail.tsx:338-358` | **NO** | **none** |

Doors 5 and 6 are the material ones: **the CMS already decides kind per item**, from
`/lessons/new?kind=activity` (`moosii-cms/src/pages/LessonCreate.tsx:24-45`, the "New activity"
button), and can turn an existing lesson into an activity or back. Flipping activity→lesson clears
the three follow-up columns in the same UPDATE because 113's CHECK would otherwise refuse it
(`lessons.ts:426-428`).

The shared insert tail is [`createLessonStubs`](../src/lib/lessonStubs.ts:112) →
`create_lessons_with_segments`, with `kind?: 'lesson' | 'activity'` on the row type at
[lessonStubs.ts:85-90](../src/lib/lessonStubs.ts:85). **No other code path inserts into `lessons`** —
confirmed: the only `from("lessons").insert` in either repo is the CMS one above.

**One single-kind assumption inside the doors.** Both generation doors load the track's existing
items with **no kind filter** ([generateLessons.ts:155-158](../src/jobs/handlers/generateLessons.ts:155),
[coverageAudit.ts:186-190](../src/jobs/handlers/coverageAudit.ts:186)) and then label the whole list
with one noun — `EXISTING ACTIVITIES IN THIS TRACK` or `EXISTING LESSONS IN THIS TRACK`
([coverageAudit.ts:133-140](../src/jobs/handlers/coverageAudit.ts:133)). On a mixed track that header
is wrong for part of the list whichever branch is taken. It is a prompt-quality bug, not a data bug.

---

## 2. Where the flag chooses a prompt — and onward's movement rules

### The prompt choice

[`stubPromptTypeFor`](../src/lib/activityTracks.ts:29) — `flag === true ? 'activity_set' : 'lesson'`.
It must be its own `prompt_type` rather than a second active `lesson` row because the loader is
`.single()` and `prompts_one_active_per_type` makes two active rows impossible
([activityTracks.ts:15-18](../src/lib/activityTracks.ts:15)).

| domain | `lesson` / `coverage_audit` | `activity_set` active? |
|---|---|---|
| financial | yes | **no (0 rows)** |
| onward | yes | **yes** — `migrations/onward/004_activity_set_seed.sql` |
| moosii | yes | **no (0 rows)** |

Measured this session. So on financial and Moosii a flagged track cannot generate at all: the
precondition returns `400 activity_set_prompt_missing`
([jobPreconditions.ts:228-234](../src/lib/jobPreconditions.ts:228), message
[activityTracks.ts:39-45](../src/lib/activityTracks.ts:39)). Neither project has a flagged track, so
this is latent.

The audit's two shapes are translated back to the response the CMS reads by
[`activityProposalsFromStubs`](../src/lib/activityTracks.ts:82) and
[`activityCoverageRead`](../src/lib/activityTracks.ts:99).

### Onward's movement safety rules — there are TWO tiers, and only one is strict

**Tier 1 — the one-sentence general rule**, in every onward authoring prompt: *"…never give or imply
a diagnosis, a treatment, a medication, a dose, a supplement, or exercise instruction beyond 'gentle'
and 'at your own pace'."* It appears in `segment` (`migrations/onward/002_generation_seed.sql:374`),
`lesson` (`:538`), `coverage_audit` (`:666`), and the review prompts (`:490`).

**Tier 2 — the hard MOVEMENT boundary**, in `activity_set` **only**
(`migrations/onward/004_activity_set_seed.sql:157-167`, summarised in its header at `:44-49`):

- movement allowed ONLY as gentle, self-paced everyday activity;
- **never** a distance, duration, step count, intensity, pace, heart rate, reps or sets, or progression;
- every movement item must tell the reader to check with their care team;
- **never propose** strength training, neuropathy or lymphedema, *"whatever the track's name or
  description suggests"* (`:165-167`);
- **AUTHOR INSTRUCTIONS cannot lift it** — the one place an author override is capped (`:273`);
- every activity that involves moving the body is `safety_sensitive = true`, no exceptions (`:224-235`).

### Every route by which an activity can be created WITHOUT tier 2 — four today

| route | why it bypasses |
|---|---|
| **CMS lesson create** (`moosii-cms/src/data/lessons.ts:309`) | no prompt at all; a human types name + description and picks `kind=activity` on any track |
| **CMS kind flip** (`moosii-cms/src/data/lessons.ts:422`) | an existing lesson becomes an activity by UPDATE; nothing re-reads it |
| **`POST /lessons/coverage-accept`** ([lessons.ts:295](../src/routes/lessons.ts:295)) | the route never checks the proposals came from a job — hand-written proposals land as activities on a flagged track |
| **`POST /tracks/import`** with `track: { name, is_activity_track: true }` ([tracks.ts:103-109](../src/routes/tracks.ts:103)) | spreadsheet rows, no prompt; every row is stamped `activity` |

**And the bigger one, which no route avoids: tier 2 never governs the cards the reader sees.** The
stub prompt writes only a name and a description. The actual card text comes from
`generate_segment_content` / `regen_segment_content`, which use the `segment` prompt plus the
`activity_v1` structure block, chosen from **the lesson's kind**
([structureChoice.ts:31](../src/lib/structureChoice.ts:31), applied at
[generateSegmentContent.ts:302-305](../src/jobs/handlers/generateSegmentContent.ts:302) and
[regenSegmentContent.ts:197](../src/jobs/handlers/regenSegmentContent.ts:197)). Onward's `activity_v1`
reads, in full: *"…Cards 2–4: concrete steps the reader can do in under ten minutes, each small
enough for a low-energy day…"* (`migrations/onward/002_generation_seed.sql:242`) — **no movement
boundary, no care-team line, no numeric prohibition.** The card writer sees tier 1 only.

That is true today, on the flagged track, with A1 fully in force. **It is independent of the mixing
decision and is the single thing in this report I would fix first.**

---

## 3. Migration 142's guard — what it protects, and what relaxing it costs

`migrations/142_tracks_is_activity_track.sql:106` adds the column; `:116-134` is the guard;
`:147-149` the trigger (`BEFORE UPDATE OF is_activity_track`, confirmed live on all three).

```
IF NEW.is_activity_track IS DISTINCT FROM OLD.is_activity_track THEN
  SELECT count(*) INTO v_lessons FROM public.lessons l WHERE l.track_id = NEW.id;
  IF v_lessons > 0 THEN RAISE EXCEPTION … USING ERRCODE='check_violation', HINT='activity_track_has_lessons';
```

**What it protects:** it stops the flag changing once the track has any lesson (archived included),
for two stated reasons — kind is stamped at insert so flipping would leave existing rows with the
wrong kind, and un-flagging a track whose activities carry follow-ups *cannot* be backfilled because
of 113's `lessons_followup_only_activity` CHECK.

**It does NOT protect against mixing.** It constrains the *flag*, not the *kinds in the track*.
Nothing anywhere refuses a lesson on a flagged track or an activity on an unflagged one — which is
why §6's five mixed tracks exist.

**If it were relaxed or the flag removed:**

| | consequence |
|---|---|
| relax the guard (allow the flag to change) | the first reason evaporates under per-item kind — nothing is stamped from the flag any more, so an existing row's kind is no longer "wrong" after a flip. The second reason evaporates too, because un-flagging would stop implying a bulk kind change. The guard becomes harmless but pointless. |
| remove the flag entirely | breaks 3 backend reads (§1 doors 1, 2, 4), 1 precondition ([jobPreconditions.ts:228](../src/lib/jobPreconditions.ts:228)), the CMS badge (`TrackBadges.tsx:19-22`), the no-quiz hint (`activityTrack.ts:121-123`), the coverage copy (`TrackDetail.tsx:191,299`) and the track form toggle (`TrackForm.tsx:144-146`). It also removes the ONLY thing that routes stub generation to `activity_set`, i.e. the only thing that applies onward's tier-2 rules at all. **Do not remove it in the same slice as the mixing change.** |

**The recommendation is to keep the flag and keep the guard**, re-reading the flag as *"what this
track's generate button proposes by default"* rather than *"what this track may contain"*. Nothing
needs to change in 142 for mixing to work.

---

## 4. Quizzes, follow-ups, points, approvals, images — all per item, none flag-aware

**Quizzes (A4).** Two layers, both on `lessons.kind`:
- the batch planner skips an activity's quiz with reason `"activity"`
  ([approvalSafety.ts:257](../src/lib/approvalSafety.ts:257), reason type at
  [:85](../src/lib/approvalSafety.ts:85));
- the two entry points that bypass the planner are refused `400 activity_has_no_quiz`
  ([jobPreconditions.ts:246-260](../src/lib/jobPreconditions.ts:246)) via
  [`segmentLessonKind`](../src/lib/jobPreconditions.ts:121), which reads the lesson, not the track.

So quizzes are **already safe on a mixed track**: a lesson on an activity track would correctly get a
quiz, and an activity on a lesson track correctly would not. The CMS's own hint is the one place that
is flag-aware — `activityTrack.ts:121-123` reads `lessonKind === 'activity' || track?.is_activity_track === true`,
which on a mixed track would hide the quiz controls for a genuine lesson. A one-line CMS fix (drop the
second clause); flagged for the CMS seat.

**Follow-ups (113).** Columns `followup_after_days`, `verify_fact_key`, `verify_fact_value` on
`lessons`, gated by `lessons_followup_only_activity` — `CHECK (kind = 'activity' OR (followup_after_days
IS NULL AND verify_fact_key IS NULL))` (`migrations/113_activity_followups.sql:84-86`), plus
`lessons_verify_fact_pair` (`:88-90`) and an FK to `fact_values` (`:92-94`). All three confirmed live.
`activity_finish` refuses a non-activity outright — live body: `IF l.kind IS DISTINCT FROM 'activity'
THEN RAISE EXCEPTION 'activity:not_activity…'`. The due view filters `l.kind = 'activity'` (live
`user_activity_followups_due`). **Per item throughout; the track is never consulted.**

**Points / moosie awards (111, 112).** Live `trigger_add_moosies` reads `l.kind` and sets
`v_amount := 0` when it is `'activity'` — *"activity points are reserved for the follow-up slice"*.
Per item. A mixed track awards moosies for its lessons and none for its activities, which is the
intended behaviour for each.

**Approvals and review state.** **Nothing is kind-aware.** The 14 capability checks, the card
`review_state` ladder, `recompute_seg_status`, `lessons_review_status` and `set_lesson_published`
make no distinction. An activity is approved and published exactly like a lesson.

**Images.** **Nothing is kind-aware** — no `kind` or `activity` branch in the image handlers, routes
or storage code. An activity gets images by the same rules as a lesson, through the same topic
overlay.

**The full kind-aware surface in the live database**, measured: functions `trigger_add_moosies`,
`activity_finish`, `reset_test_account`; view `user_activity_followups_due`; constraints
`lessons_kind_valid` and `lessons_followup_only_activity`. **`mlp_item_pool` mentions neither `kind`
nor `is_activity_track`** — the plan builder is entirely kind-blind, so mixing is invisible to it and
invariants 1 and 8 are untouched.

---

## 5. The CMS and the two apps

**moosii-cms** (read-only, HEAD `725960e`) — **already per-item, with four flag-aware spots left:**

| spot | what it does | mixed-track effect |
|---|---|---|
| `src/data/lessons.ts:309` | creates with `kind: v.kind ?? 'lesson'` | **already mixes** — never reads the flag |
| `src/data/lessons.ts:422-434` | flips kind on an existing lesson | **already mixes** |
| `src/components/TrackBadges.tsx:19-22` | "Activities" badge when flagged | cosmetic; would read as a claim about the whole track |
| `src/lib/activityTrack.ts:121-123` | no-quiz reason | **would wrongly hide quizzes for a lesson on a flagged track** |
| `src/pages/TrackDetail.tsx:191,299` + `activityTrack.ts` copy | generate-button wording | cosmetic |
| `src/pages/TrackForm.tsx:144-146`, `TrackFormModal.tsx:64,74` | the flag toggle, with 142's frozen-hint handling (`activityTrack.ts:25-31`) | keep |

The CMS also already separates the two in navigation (`/lessons?view=activities`, commit `fc847df`
"make Lessons vs Activities obvious"), which is a per-item view, not a per-track one.

**moosii-rn and onward-rn** — **neither app reads `is_activity_track` at all** (zero hits in `src/`
and `app/` in both). Both read `kind` per item:
- `src/hooks/useLesson.ts:74` and `src/hooks/useUpcomingMlp.ts:65` — `kind === 'activity' ? 'activity' : 'lesson'`;
- `src/components/mlp/KindBadge.tsx:10-14` — renders **"Do"** vs **"Read"** per item;
- `app/(app)/lesson/[id].tsx` — quiz is skipped when `kind === 'activity'` and the finish affordance
  switches on it (moosii-rn `:88,127,192`; onward-rn `:77,119,184`).

**Both apps already render a mixed track correctly.** No app change is needed for mixing.

---

## 6. The data — mixed tracks already exist on every project

Read-only, this session. Identities: financial `7678069749886157684` / PG 17.6; onward
`7709921036448056681` / PG 17.12; Moosii `7481590244898220655` / PG 15.8.

| | flagged tracks | lessons | activities | **tracks already mixing** | follow-ups configured | `activity_set` active |
|---|---|---|---|---|---|---|
| financial | **0** | 10 | 3 | **2** | 2 | 0 |
| onward | **1** | 25 | 6 | **1** | 1 | 1 |
| Moosii | **0** | 310 | 3 | **2** | 3 | 0 |

**The one flagged track anywhere** — onward's **"Small Steps"** (`live`, unarchived): 4 items, **4
activities, 0 lessons**. Pure, as A1 intended.

**The five tracks that already hold both kinds**, none of them flagged:

| project | track | group | archived | activities | lessons |
|---|---|---|---|---|---|
| financial | Building a Buffer | live | no | 1 | 3 |
| financial | Credit Health | live | no | 1 | 3 |
| onward | Getting Started | live | no | 2 | 3 |
| Moosii | Michelle Test 1 \| Dog Safety with Newborns | mdm | no | 1 | 4 |
| Moosii | New Parents | mem | **yes** | 2 | 31 |

(financial's **Debt Payoff Plan** holds 1 activity and 0 lessons on an *unflagged* track — not mixed,
but an activity-only track that the flag does not describe.)

Only the last row was sanctioned: 142's own apply record calls Moosii's two activities on New Parents
*"the one pre-existing case the decision deliberately leaves as it is"* (A5,
[migrations/README.md:1962-1965](../migrations/README.md:1962)). The financial and onward ones came
from project-scoped seed migrations (114, 116, and onward's demo tracks) that stamped
`kind='activity'` onto ordinary tracks directly.

**So A1's "no mixing inside a track" has never been true of the data, and nothing was ever going to
make it true** — the rule only ever governed which prompt a generate button reads.

---

## 7. My view of the smallest safe change

The brief's two halves are the right two, and they are nearly independent. **Do the second one
first** — it is a live safety gap, not a feature.

### (a) Onward's movement rules follow the ITEM, not the track — do this regardless

Today tier 2 lives only in the `activity_set` stub prompt, so it never reaches a card the reader
sees, and four routes already skip it (§2). The fix is not code:

| option | change | cost |
|---|---|---|
| **recommended** — put the movement boundary in onward's `activity_v1` structure block | one `prompt_blocks` UPDATE on onward (hash-guarded migration); it is already selected by `lessons.kind` alone, so it follows the item everywhere, on any track, from any door | one onward-only migration; no code; no schema |
| put it in onward's `segment` system_message | reaches every card | over-applies — the boundary would constrain lesson cards about movement too, which tier 1 already covers more proportionately |
| leave it and gate creation instead | a backend check refusing hand-made activities | fights doors 5 and 6, which are the ones Mark actually uses |

The `safety_sensitive = true` rule has the same gap — it is an instruction to the stub model, so a
hand-created activity is never flagged for clinical review. Worth deciding whether that should be
structural (a trigger: movement activity ⇒ safety_sensitive) rather than a prompt rule. **That is a
clinical decision, not a technical one — `docs/provisional-clinical-decisions.md`.**

### (b) Kind per item at every creation door

| door | change |
|---|---|
| `generate_lessons` | take `kind` (or `kinds[]`) from the job input, defaulting to the track flag. Needs a prompt choice per requested kind — a mixed request means two LLM calls, so the simpler version is one kind per job run. |
| `coverage_audit` | same: the requested kind picks `activity_set` vs `coverage_audit`, and the existing-items list should be split into two labelled blocks instead of one mislabelled one (§1). |
| `POST /lessons/coverage-accept` | accept a per-proposal `kind`, defaulting to the track flag. Smallest edit of the four: one optional field, already carried end to end by `LessonStubRow`. |
| `POST /tracks/import` | accept `kind` per row (Michelle's sheet has a Content Type column already — the CMS-side rule is that blank means Lesson), defaulting to the track flag. |
| CMS doors 5 and 6 | **nothing to do — already per item.** |

**No migration is needed for any of it.** `lessons.kind` already exists, already has its CHECK,
already defaults correctly, and the RPC already carries it.

**What each option would change, stated plainly:**

- **Keep flag + guard, add per-item kind (recommended).** The flag becomes "what this track's
  generate button proposes by default". 142 unchanged. 4 backend edits, 1 CMS one-liner, 0 app
  changes, 0 migrations. Mixed tracks become supported rather than merely possible.
- **Keep the flag, drop the guard.** Adds nothing once kind is per item; the guard's two stated
  reasons both dissolve. Costs a migration to drop a trigger that is no longer doing harm. Skip.
- **Remove the flag.** Breaks 6 CMS spots and 4 backend reads, and removes the only route to
  `activity_set`, i.e. the only application of onward's tier-2 rules. **Do not.**
- **Do nothing.** The data already mixes and the apps already render it; what you keep is a
  documented rule the system does not enforce, which is the worst of the three states.

**Not in scope but worth naming:** nothing audits a kind flip (door 6), and
`lessons_followup_only_activity` means flipping activity→lesson silently discards a configured
follow-up (the CMS confirms, the database does not). With real users that is a data-loss path.

---

## Anything surprising

1. **Mixed tracks already exist on all three projects** (§6) — five of them, four never sanctioned.
   The decision being reversed was never enforced anywhere.
2. **Onward's hard movement boundary never reaches a card the reader sees** (§2). It governs stub
   names and descriptions only. True today, with A1 in force, on the one flagged track.
3. **`safety_sensitive` on movement activities is a prompt instruction, not a constraint** — so any
   hand-made movement activity on onward skips the clinical-review trigger entirely.
4. **The CMS gained a direct `lessons` insert with a per-item `kind` after the A1 report was
   written** (`moosii-cms/src/data/lessons.ts:309`). The A1 report's §2 explicitly recorded "zero
   `from('lessons').insert`" in the CMS and concluded the three backend doors were therefore
   complete. They no longer are.
5. **`is_activity_track` is not read by either app, and not by `mlp_item_pool`** — measured, not
   inferred. The flag has no runtime reach past generation.
6. **financial and Moosii have no `activity_set` prompt row**, so a flagged track there cannot
   generate anything at all (`400 activity_set_prompt_missing`). Latent only because neither has a
   flagged track. Already on the backlog.
7. **financial has 3 activities and 0 activity tracks** — including one track (Debt Payoff Plan)
   whose only item is an activity. The flag describes none of it.
8. **An activity's `verify_fact_value` pins a fact-vocabulary row in place.**
   `lessons_verify_fact_fk` is `ON UPDATE RESTRICT ON DELETE RESTRICT` against
   `fact_values (fact_key, value)` (`migrations/113_activity_followups.sql:92-95`), so retiring a
   value an activity verifies is refused with 23503. Consistent with invariant 12's append-only
   rule — just worth knowing the restriction now reaches `lessons`, not only `user_facts`.
