# FINDINGS — create a track's lessons from Michelle's spreadsheet

**Investigated 2026-12-01.** Read-only: every DB read inside `BEGIN TRANSACTION READ ONLY … ROLLBACK`.
No code, no migrations, no writes. Includes the addendum of the same day (weeks→months, the
priority scheme, `test_group 'mem'`, the source stamp).

**The headline: the lesson half of this import needs almost no new backend.**
`POST /lessons/coverage-accept` is already a synchronous, idempotent, all-or-nothing bulk
lesson-stub creator taking exactly the fields a sheet row maps to — its own header even
anticipates "direct callers (import)". What is genuinely missing is (a) a track-create path on
the backend, (b) the AI title+description step, and (c) one decision about age precision.

---

## 1. MEASURE — the sheet names against Moosii's catalog

Every track whose name resembles a sheet name:

| track | id | group | archived | created_by | lessons | published |
|---|---|---|---|---|---|---|
| **Gross Motor \| Typical Dev** | `3e2203cc-a01b-4630-a46c-7615f0133c2d` | **legacy** | **yes** | `(null)` | **0** | 0 |
| Fine Motor \| Typical Dev | `9f15b0ff-6d94-45da-90ae-0d37047b2aeb` | legacy | yes | `(null)` | **16** | 0 |
| Sleep \| Typical Dev | `e76d8561-aa77-46dc-8788-000786ce69e2` | legacy | yes | `(null)` | 0 | 0 |
| Speech & Language \| Typical Dev | `767a1d87-3796-4028-815b-e48923eaf880` | legacy | yes | `(null)` | 0 | 0 |
| Social, Emotional, & Sensory \| Typical Dev | `351aaa24-c8e0-46f1-804d-80436bcafea5` | legacy | yes | `(null)` | 0 | 0 |
| Cognitive \| Typical Dev | `c13d8112-9822-42c8-91bf-e157dafb0e46` | legacy | yes | `(null)` | 0 | 0 |
| Safety \| Standard | `8a295f49-d68a-41c6-bc65-7f0014d80cd4` | legacy | yes | `(null)` | 0 | 0 |
| Feeding & Nutrition \| Bottle \| Typical Dev | `67d72278-…` | legacy | yes | `(null)` | 0 | 0 |
| Feeding & Nutrition \| Breastfeeding \| Typical Dev | `b96ff227-…` | legacy | yes | `(null)` | 0 | 0 |
| Baby Sleep - mm | `3f9cfcf4-…` | legacy | yes | `(null)` | 8 | 0 |
| Parental Sleep Problems | `487dcc6d-…` | legacy | yes | `markmun99@gmail.com` | 5 | 0 |
| Parental Sleep Issues - co-parenting Mom | `f5fa4061-…` | legacy | yes | `legacy` | 6 | 0 |
| Nutrition on a Budget | `fb595a03-…` | legacy | yes | `legacy` | 0 | 0 |
| Feeding: Bottle Feeding | `34d08003-…` | **live** | no | **mooselist** | 6 | 0 |
| Feeding: Breastfeeding | `23c32263-…` | **live** | no | **mooselist** | 0 | 0 |
| Feeding: Both/Undecided | `4fb3751f-…` | **live** | no | **mooselist** | 0 | 0 |

**No sheet name is one of the 30 `created_by='mooselist'` tracks.** That cohort is all `live`,
all unarchived, and is organised by *parent situation* (Adoption, Twins and Multiples, High Risk:
NICU Grad, Parenting Style: …) — not by developmental domain. The only overlap is the three
`Feeding:` tracks, which are feeding-*method* tracks, not Michelle's "Feeding & Nutrition" domain.

So **every sheet maps to a `legacy`, archived, mostly-empty track from an earlier era**, created
by nobody (`created_by` NULL). Two things follow:

- **`Gross Motor | Typical Dev` already exists and is empty** — but it is `legacy`, archived, and
  it is the **host of the orphan "crawling" check-in** (`be4def92-…`, see
  [FINDINGS-checkin-generator.md](FINDINGS-checkin-generator.md) §2). Importing into it means
  un-archiving a legacy track, which `tracks_mode_archived_not_legacy` and the whole catalog-mode
  design push against. **Creating a NEW `mem` track is the right call** (as the addendum decided),
  and the name will then exist twice in different groups — which is normal under 128 (each group
  has its own tracks) but will read oddly in any list that shows all groups.
- **`Fine Motor | Typical Dev` holds 16 lessons** — the same count as sheet 1 has rows. Worth a
  look before importing sheet 2: it may be an earlier hand-import of the same workbook, in which
  case there is prior art (and possibly prior naming) to match or deliberately discard.

Cohorts for context: `mooselist` 30 (all live), `legacy` 14, `(null)` 12, `milestone-batch-2026-07`
10, `markmun99@gmail.com` 6.

## 2. Lesson schema — and yes, weeks lose precision

Naming, three columns (`information_schema`, verified):

| column | type | null | default | what it is |
|---|---|---|---|---|
| `lesson_name` | text | **NO** | `'missing name'` | **parent-facing title** |
| `internal_name` | text | yes | — | **curator handle**; the RPC coalesces absent → `lesson_name` |
| `abbreviated_title` | text | **NO** | `'Abbreviated Title defult'` *(sic)* | **effectively dead** |
| `description` | text | yes | `'missing description'` | parent-facing blurb — and see §4 |

Measured: 154 of 156 lessons have `internal_name`; **155 of 156 still carry the default
`abbreviated_title`**, and in every generated lesson `internal_name` is *identical* to
`lesson_name`. So Mark's mapping — Short Title → `internal_name`, AI title → `lesson_name` — is
the first time those two columns would actually differ. That is a feature, not a problem, but it
means the CMS's list views should be checked for which one they show.

**Ages are INTEGER MONTHS**, `min_child_age` default 0, `max_child_age` default 999 (999 = the
"no max" sentinel; 15 lessons use it). The distribution confirms months — bands like 0–3, 0–6,
6–12, 12–36, 36–48, 72–999. `generateLessons.ts:16-17` says so in as many words ("developmental
window lower bound (months)").

**⚠ Weeks 0/2/4/8 → `floor(weeks / 4.345)` = 0, 0, 0, 1.** Sheet 1's four distinct onsets
collapse to **two** values: twelve lessons at `min_child_age = 0` and four at `1`. The sheet's
whole developmental progression — reflexes → head control → rolling → forearm propping — becomes
two buckets, and inside month 0 the only ordering left is `priority`. The precision is not
recoverable later from the imported rows, because the weeks are never stored.

Three ways out, for Mark to pick:
1. **Accept it.** Order carries the progression (priority 300…680); the age gate only decides
   *when the lesson may appear at all*, and "month 0" is honest for a 0–8-week lesson.
2. **Store the weeks in `curator_note`** alongside the source stamp (see the addendum below) —
   costs nothing, keeps the data for a future weeks-aware slice, and the existing 8 lessons
   already use exactly that format (`"wk0-2 — Megan's workbook, Sleep tab"`).
3. **A weeks column** — a migration, and it would have to reach `mlp_item_pool` and the age gate
   to mean anything. Not this slice.

Recommend **1 + 2**: accept month precision now, stamp the weeks so nothing is lost.

**There is NO sequence column on lessons.** Ordering *is* `priority` (int, default 1000) — see the
addendum. `kind` is `'lesson' | 'activity'` (CHECK `lessons_kind_valid`), 154 lessons / 2
activities today; an import writes `'lesson'`.

**Two traps in the lesson table:**
- **`track_id` is NULLABLE with a DEFAULT of `'2076eb8c-4d5b-4b52-86c9-6b22ecc47192'`** — the
  *New Parents* track. An insert that forgets `track_id` silently lands 16 lessons in New Parents.
- **`with_quiz` is NOT NULL default true but is DERIVED and read-only** (invariant 10, migration
  063). The RPC deliberately does not set it; an import must not either.

## 3. Track schema — thinner than expected

| column | type | null | default |
|---|---|---|---|
| `track_name` | text | **yes** (!) | — |
| `test_group` | text | **NO** | **none** — must be supplied |
| `weight` | smallint | NO | 30 |
| `priority` | int | yes | 100 |
| `order` | numeric | yes | 2 |
| `track_type` | text | yes | — |
| `description` | text | yes | — |
| `mode_archived` | bool | NO | false |

CHECKs: `tracks_test_group_valid` (`live|mem|mdm|legacy`), `tracks_mode_archived_implies_archived`,
`tracks_mode_archived_not_legacy`, `tracks_weight_positive`.

So a new track needs **`test_group` and nothing else** — `'mem'` per the addendum. Everything else
defaults, including `weight = 30`, which is what the MLP round-robin uses.

**"Segment: Typical Dev" and "Sub Category" map to NOTHING existing.** There is no segment or
sub-category concept on `tracks`. The nearest column is `track_type`, which is a free-text grab
bag of 15 values including `'Type4'` and `'type1'` (30 tracks have it NULL). `topics` is a
closed 12-row vocabulary (`development`, `safety`, `feeding`, `baby_sleep`, …) but it attaches to
*lessons*, not tracks. **Recommendation: put "Gross Motor" in `track_name`, fold "Typical Dev"
into the name as today's legacy tracks do (`Gross Motor | Typical Dev`), and leave `track_type`
alone** rather than inventing a 16th value. If the sheet's Segment is to become real structure,
that is its own slice with a migration.

**Tracks have NO age columns.** The question "how does track min/max age relate to lesson ages"
has no answer in the schema: age gating is per lesson only (`mlp_item_pool.min_child_age` /
`max_child_age` come from the lesson). Nothing to reconcile.

## 4. What the content batch actually reads — and it DOES see the description

The §2f content batch **does not generate a title or a description.** It writes cards only. Its
per-lesson input, exactly:

- `generateSegmentContent.ts:242-243` selects `lesson_name, min_child_age, max_child_age, kind`.
- `:280-284` passes `lessonTitle` (= `lesson_name`), the two ages, `segmentName`, and
  **`segmentDescription`**.
- `contentContext.ts:13-27` renders those into the `## Context` block: `Lesson title: …`, the age
  window, `Lesson part: …` (only when the segment name differs from the lesson title), and
  `Description: <segment description>`.

**The lesson's `description` reaches the prompt — but by a COPY, not a read.**
`create_lessons_with_segments` inserts the segment as
`(lesson_id, segment_name, description) ← (ins.lesson_name, ins.description)`. Measured: all 170
segments have a non-empty description, and for the Adoption/Military lessons the segment name and
description are verbatim copies of the lesson's.

Two consequences that matter to this slice:

1. **A good description at import time is exactly what makes the content good**, because it is
   copied onto the segment the content batch reads. So the AI description is not cosmetic — it is
   the content brief.
2. **⚠ It is a one-time copy.** Editing `lessons.description` afterwards does **not** update
   `segments.description`, so a later description fix silently fails to improve generation. If the
   import writes a thin description and someone improves it in the CMS lesson screen, the batch
   will still generate from the thin one.

**So: is a short internal name enough?** No. On a bare import with no description, the model would
see `Lesson title: Midline Breakthrough`, an age window of 0–999 months, and nothing else —
`Description:` would be the default `'missing description'` string copied onto the segment. The
title+description step is a **prerequisite** for usable content, not a nicety.

## 5. Existing endpoints — the bulk creator already exists

| | |
|---|---|
| **`POST /lessons/coverage-accept`** ([lessons.ts:287](../src/routes/lessons.ts)) | **bulk, sync, no LLM.** Takes `{track_id, proposals[]}` where each proposal is `{lesson_name, description, min_child_age, max_child_age, topic, priority}` plus optional `safety_sensitive, band_rationale, curator_note, internal_name`. Resolves topic NAME → id and **fails loud 422 `unresolved_topic`** on any miss, inserting nothing. Then one call to the atomic RPC. Returns `{lessons_created, lessons_existing, lessons[]}` |
| `POST /lessons/generate` | the LLM ideation path (`generate_lessons` job) — writes the same nine-field stubs via the same RPC (`generateLessons.ts:242-254`) |
| **track create** | **does not exist on the backend.** The CMS inserts directly: moosii-cms `src/data/tracks.ts:82`, `.insert({...trackColumns(v), created_by, test_group})` |

`create_lessons_with_segments(jsonb)` is the shared primitive and it is already everything an
import wants: **idempotent per (track_id, lesson_name)** against the 061 partial unique index
`lessons_track_name_active_uq … WHERE archived_at IS NULL` (invariant 9 / migration 062), it
collapses intra-batch duplicates with `DISTINCT ON`, it creates **one segment per NEW lesson
only**, it sets `internal_name = coalesce(nullif(btrim(internal_name),''), lesson_name)`, and it
returns `created` per row so reused rows are distinguishable.

**Review state of a new lesson:** `is_published = false`, its single segment at
`seg_status='pending'` (measured on all 8 Adoption/Military segments), no cards, so nothing is
editorially or clinically approved and `lessons_review_status` shows it as awaiting everything.
Exactly the state the content batch expects (§2f skips published and approved work).

## 6. Where the title+description step belongs

**Recommend: its own small job (`generate_lesson_titles`), run between import and the content
batch — not a step inside the import, and not a phase of the content batch.**

Why not the other two:
- **Inside the import** would make a sheet upload an LLM-calling, minutes-long request. The import
  should stay synchronous and all-or-nothing (its whole value is a fast, reviewable dry run); the
  async job pattern exists precisely so the CMS never holds a connection open for AI work.
- **A first phase of the content batch** would put a *write to the lesson row* inside a batch
  whose contract is "per-segment content units" with per-unit skip reasons and a per-lesson
  report. It would also have to re-copy the description onto the segment (§4's one-time copy),
  which is a second, differently-shaped write. The batch is already two kinds of work; three is
  worse.

Shape: one job per **track** (not per lesson) — one LLM call that sees all 16 internal names plus
the track name and description, so the titles come out as a coherent *set* rather than 16
independent guesses, and repetition across lessons can be avoided. Writes `lesson_name` +
`description` on each row, and **must also update that lesson's `segments.description`** (the §4
trap) or the content batch will still read `'missing description'`.

**DB-composed prompt, new `prompt_type = 'lesson_titles'`** — additive, a guarded INSERT on the
prompt track, no CHECK on `prompt_type` to change (same as 0009/0010 just proved).

**Cost, from measured `ai_generation_log` averages** (not estimates):

| operation | model | calls | avg in | avg out | avg ms |
|---|---|---|---|---|---|
| `lesson_generate` | gpt-4o-2024-08-06 | 28 | 1367 | 508 | 5939 |
| `segment_content` | gpt-4o-2024-08-06 | 101 | 814 | 371 | 5139 |
| `questionnaire_generate` | gpt-4o-2024-08-06 | 35 | 860 | 137 | 3516 |

`lesson_generate` is the closest analogue (one call, N lessons out). A titles call for a 16-row
sheet should land near **~1,400 tokens in and ~900–1,100 out** — roughly **90 output tokens per
lesson**, one call per sheet, ~6 s. Against that, the content batch for the same sheet is 16
segments × ~1,185 tokens ≈ **19,000 tokens**, so the titles step is **under 10%** of what the
import's own content run will cost. I have deliberately not priced it in dollars — that depends on
the `prompts` row's model, which is a config choice.

## 7. Smallest repeatable slice

**Backend, two pieces:**

1. **`POST /tracks/import`** — `{track: {track_name, description?, test_group}, lessons: [{internal_name, min_child_age, priority, curator_note}], dry_run?}`.
   All-or-nothing, synchronous, no LLM. `dry_run: true` returns the resolved plan — the track that
   would be created *or matched*, each lesson with its computed age and priority, and which names
   already exist in the target track — and writes nothing. The real run creates the track (the one
   genuinely new capability) and then delegates the lessons to the **existing**
   `create_lessons_with_segments` path, so import-created and ideation-created stubs stay
   byte-identical.
   *Alternative that needs no new endpoint at all:* the CMS creates the track with its existing
   direct insert, then POSTs to `coverage-accept`. Cheaper, but then "all-or-nothing" spans two
   calls and a half-done import is possible — which is the thing a spreadsheet import most needs
   to be immune to. **Recommend the endpoint.**
2. **`generate_lesson_titles` job** — §6.

**CMS:** parse the `.xlsx` client-side (no file ever reaches the backend — matches the addendum's
"uploaded per import, never stored"), show the parsed grid with the computed month and priority
per row and the questionnaire rows visibly skipped, call `dry_run` and render its verdict, then
confirm. Then the existing Generate-titles → content batch → image batch buttons.

**What makes this awkward, in order of how much it will bite:**

- **`topic` is required and fails loud.** `coverage-accept` demands a topic NAME per lesson and
  422s on any miss; the sheet has no topic column. Either the import supplies one for the whole
  sheet (`development` for Gross Motor — it exists) or the titles step picks per lesson from the
  12 allowed names. A per-sheet default is simpler and honest.
- **Re-importing the same sheet is SAFE but confusing.** The RPC is insert-or-select on
  `(track_id, lesson_name)` — but the key is the **parent-facing title**, which the AI generates
  *after* the import. So a re-import of the same sheet, before titles are generated, matches on
  whatever `lesson_name` the first import wrote; if the import writes the Short Title into
  `lesson_name` as a placeholder and the titles job then rewrites it, a **second import of the
  same sheet will NOT match and will create 16 duplicates.** This is the sharpest edge in the
  whole slice. Fix: have the import write the Short Title to **both** `internal_name` and
  `lesson_name`, and have the titles job match on `internal_name` — then make the dry run report
  existing `internal_name` collisions, not `lesson_name` ones.
- **Two sheets, one track name, different groups** (§1) — a list showing all groups will show
  "Gross Motor | Typical Dev" twice. Cosmetic, but tell Michelle before she sees it.
- **Priority collisions on re-import** are harmless (priority is not unique) but a partial
  re-import would leave two lessons sharing a slot, and the MLP breaks that tie arbitrarily.

## 8. The frozen MLP and `card_positions`

**Nothing in this import touches either.** The import writes *data* the frozen algorithm reads —
`lessons.priority`, the age window — and no code in `src/mlp/` changes. `card_positions` is a
segment-content concern (one shared `prompt_blocks` singleton, invariant 2); an import creates no
cards and never reaches it.

Two true statements worth keeping separate: the algorithm is frozen (invariant 1), and the data it
consumes is ours to write. The only way this slice could touch the algorithm is if someone decided
weeks needed to reach the age gate (§2, option 3) — which is why that is not in this slice.

New lessons are drafts, so they **do not enter a plan until published**: `mlp_item_pool` exposes
`is_published` and the selection code filters it. Measured: the pool holds **153 lesson rows, only
7 published**.

---

## Addendum — priority, group, and the source stamp

**(a) Lower number = earlier. Confirmed, twice over.** `generateFullMLP.ts:222` sorts a track's
items with `(a.priority ?? 9999) - (b.priority ?? 9999)`, and `:231` sorts tracks the same way. So
ascending, and **NULL sorts to the bottom** via the 9999 fallback — which is the deprioritisation
bug migration 034 fixed for questionnaires, and the reason the questionnaire generator refuses to
write NULL priority. An import must always write one.

**(b) Lesson priority is compared WITHIN A TRACK ONLY.** `generateFullMLP.ts:215-222` filters the
pool to one track and *then* sorts, building a per-track queue; across tracks the interleave is a
weighted round-robin on `tracks.weight` (default 30), with `tracks.priority` deciding cycle order
(`:231`). A lesson's priority therefore never competes with another track's lessons — so Mark's
300…680 scheme does not have to be globally unique, and the questionnaire slots at 380/480/580/680
cost nothing while empty.

**Measured ranges** (live + mem):

| group | track | lessons | priorities |
|---|---|---|---|
| live | Adoption | 7 | 160, 210, 310, 410, 720, 810, 920 |
| live | Feeding: Bottle Feeding | 6 | 100, 200, 310, 410, 520, 630 |
| live | Twins and Multiples | 6 | 100, 110, 120, 200, 210, 300 |
| live | Stay-At-Home Parent Support | 6 | 100, 200, 210, 300, 310, 400 |
| live | Postpartum Depression | 6 | 100, 200, 400, 600, 800, 1000 |
| live | Military | 1 | 180 |
| mem | Baby Is Crawling | 6 | 60, 150, 305, 460, 720, 1010 |
| mem | New Parents | 33 | 10 … 1000 (32 distinct) |

Pool-wide, lesson priorities run **3 … 6000**. So **300–680 sits comfortably mid-range** and
matches the house spacing (multiples of 10, gaps for insertion).

**(c) ⚠ YES — the CMS reorder OVERWRITES the whole scheme.**
`renumber_track_priorities(p_track_id, p_ordered_ids)` is `SECURITY DEFINER`, admin-gated, and does:

```sql
update lessons l set priority = u.ord * 50
from unnest(p_ordered_ids) with ordinality as u(id, ord)
where l.id = u.id and l.track_id = p_track_id;
```

**`ord * 50`** — so one drag in the CMS reorder UI rewrites every listed lesson to 50, 100, 150, …
and the 300+20× scheme, the 20-unit spacing and the reserved questionnaire slots are all gone. It
only touches the ids it is handed, so a partial list leaves the rest alone — which can interleave
the two schemes. (`renumber_track_priority_order(p_ordered_ids)` does the same to `tracks.priority`.)

Nothing to fix here — it is the intended behaviour of a manual reorder — but **the import's
priority scheme is advisory, not durable**, and the reserved questionnaire slots will not survive
a reorder. If the slots matter, the questionnaires need to exist (even as drafts) before anyone
reorders the track.

**(d) `test_group = 'mem'`** is the right choice and needs nothing new: the column is NOT NULL with
no default, so every creator already supplies it, and `'mem'` is in `tracks_test_group_valid`. Two
consequences: the track is invisible in `live` mode (the CMS picker calls it "hidden in this
mode"), and **the check-in/questionnaire same-group rule (128) will confine anything hosted there
to `mem` tracks** — relevant the moment the skipped questionnaire rows come back.

**(e) The source stamp belongs in `curator_note` — and the precedent is already there.**
`lessons.curator_note` is text, nullable, documented as "human-supplied provenance" (migrations
011/044) and **carried through `create_lessons_with_segments` and `coverage-accept` already**.
Measured: 8 lessons use it, all in exactly this shape —

> `wk0-2 — Megan's workbook, Sleep tab`

So a stamp like `wk8 — Michelle's curriculum, Gross Motor sheet, row 16` matches an established
convention, needs no migration, and is where §2's weeks can be preserved for free. (The other
candidate, `band_rationale`, is in use on 103 lessons for the model's age-band reasoning — don't
overload it.)

---

## Addendum 2 — topics: how many, what they actually do, and a shared "suggest a topic" step

### 12 topics, a closed vocabulary

`topics` is 7 columns — `name` (snake_case key), `label` (display text), `color`, `icon_name`,
`sort_order`, `id`, `created_at` — and holds **12 rows**, all seeded 2026-05-28:

| name | label | color | sort |
|---|---|---|---|
| `safety` | Safety | `#E8602C` | 0 |
| `infant_health` | Infant health | `#E8602C` | 1 |
| `feeding` | Feeding | `#E8602C` | 2 |
| `baby_sleep` | Baby sleep | `#E8602C` | 3 |
| `development` | Development | `#E8602C` | 4 |
| `premie` | Premie | `#E8602C` | 5 |
| `connecting` | Connecting | `#E8602C` | 6 |
| `parent_physical` | Parent health | `#D98AAE` | 7 |
| `parent_mental` | Mental health | `#D98AAE` | 8 |
| `relationships` | Relationships | `#D98AAE` | 9 |
| `life_logistics` | Work & family | `#D98AAE` | 10 |
| `checkin` | Check-in | `#9B6BB0` | 11 |

`name` ≠ `label` for four of them (`life_logistics` → "Work & family", `parent_physical` →
"Parent health", `parent_mental` → "Mental health", `baby_sleep` → "Baby sleep"), and only
`safety` has an `icon_name`. The colour grouping is deliberate: orange = about the baby, pink =
about the parent, purple = the check-in.

Coverage today: **lessons 137 of 156 have a topic** (19 without), **questionnaires 2 of 6**.
Most-used on lessons: `development` 30, `parent_mental` 20, `baby_sleep` 17, `safety` 13,
`feeding` 12, `life_logistics` 12.

### What topic does — three uses, and only one of them is display

**1. App display — a label and a colour chip, on upcoming plan items only.**
`user_mlp_not_completed` is the **only** view exposing `topic_label` / `topic_color` (checked
across every view), and the app reads both: `useUpcomingMlp.ts:34` selects them, `:88-89` maps
them to `topicLabel` / `topicColor` on the card. `useCompletedItems.ts:69-70` and
`useFavorites.ts:47-48` hardcode them to **null** — so the chip appears on the plan, not on
completed or favourited items. (moosii-rn, read-only.)

**2. ⚠ IMAGE ART DIRECTION — not display at all.** This is the use that matters most and is
easiest to miss. `generateSubSegmentImage.ts:50-60` resolves `lesson.topic_id` → `topics.name`,
and `assemble.ts:145-158` loads `prompts/image/topics/<name>.md` as the OVERLAY on the image
prompt, falling back to `_generic.md` when the file is absent (`overlayUsed = topicName` only when
`fs.access` succeeds). So a lesson's topic **changes how its images are drawn** — who is in the
frame, the emotional register, the topic traps (CLAUDE.md, "Prompt model: base + overlay").

**But only 3 of the 12 topics have an overlay.** `prompts/image/topics/` holds exactly
`_generic.md`, `baby_sleep.md`, `feeding.md`, `parent_mental.md` — and `git log --name-status` on
that directory shows those four files added in one commit and **never any deletion**. So the other
nine topics resolve to `_generic` today, and choosing between them changes nothing about the
image. (Financial, by contrast, has 8 of its own: accounts, credit, debt, income, money mindset,
planning, saving, spending.)

A loose end I cannot close from here: `content_images.topic_name` records the overlay that was
*used* (null when `_generic`, `generateSubSegmentImage.ts:233`), and it holds **50 images stamped
`development`, 47 `safety`, 46 `relationships`, 46 `parent_mental`, 23 `life_logistics`, 15
`connecting`, 15 `infant_health`, 13 `parent_physical`** — against 74 on `_generic`. Those stamps
cannot have come from files in this repo's history. Either they predate the current resolution or
an earlier code path wrote the requested name rather than the resolved one. Worth one look before
anyone trusts `topic_name` as evidence of which overlay shaped an image.

**3. The MLP does NOT use topic at all.** `mlp_item_pool` has no topic column (its 10 are
`item_id, item_type, track_id, priority, item_name, item_description, min_child_age,
max_child_age, is_published, with_quiz`), and nothing in `src/mlp/` or `rebuildMlp.ts` reads
`lessons.topic_id` or `questionnaire.topic_id`. Selection, age gating, suppression and ranking are
all topic-blind.

⚠ **Naming trap:** `questionnaire.defer_topic` sounds like a topic and is **not** — it is
`FOREIGN KEY (defer_topic) REFERENCES tracks(id)`, the topic-mention deferral of migration 042
(`rebuildMlp.ts:235-252`). Anything reasoning about "topic in the MLP" will find this and be
wrong.

**So: topic is low-risk to set and non-trivial to get right.** It cannot misroute a lesson or
reorder a plan; it can only put the wrong word and colour on a card, and — for 3 of 12 values —
point the image generator at the wrong art direction.

### A shared "AI suggests a topic" step: yes, and it is partly built twice already

The suggestion pattern **exists, and is duplicated:**

- `generateLessons.ts:225-238` — the model emits a topic NAME per lesson; the handler resolves it
  against the full `topics` list and **fails loud with every offender named** plus the allowed set,
  inserting nothing.
- `lessons.ts:313-341` (`coverage-accept`) — the same resolution again, as a `422
  unresolved_topic`, with its own copy of the `normalize` helper and the same message shape.

Both normalise with `trim().toLowerCase()` and match on `topics.name`. Neither is shared code.

Meanwhile **neither questionnaire generator suggests a topic at all** — the scored path takes
`topic_id` as an optional input (`generateQuestionnaire.ts` `Input.topic_id`) and the new check-in
path does the same (`CheckinInput.topic_id`). The model is never asked, so in practice a generated
questionnaire has no topic unless a human picked one — which is exactly what the measurement shows:
**4 of 6 questionnaires have none.**

**Recommended shape — one pure module, three callers:**

```
src/lib/topicSuggest.ts   (pure)
  topicAllowList(topics)            -> the prompt fragment: name + label + one-line "use when"
  resolveTopicName(name, topics)    -> { topic_id } | { unresolved: name }
  topicResolveError(misses, topics) -> the one message shape, named offenders + allowed set
```

- **Pure and unit-tested**, like `checkinAtom.ts` / `approvalSafety.ts`: the resolution rule is a
  string-normalisation decision, which is exactly the kind of thing that should not live inside a
  handler.
- **The model only ever returns a `name`**, never an id — ids invite hallucinated uuids, and a name
  outside the 12 is caught by the resolver rather than by an FK error. Validation is the same
  allow-list discipline the check-in actions use.
- **Three callers:** the lesson import's titles job (§6 — a topic per lesson alongside title and
  description, so the import needs no per-sheet topic default and §7's awkwardness disappears), the
  scored questionnaire generator, and the check-in generator. The two existing copies in
  `generateLessons.ts` and `coverage-accept` collapse into it.
- **Fail-loud stays fail-loud.** A topic outside the list must not be silently coerced to
  `development` or NULL: for a lesson it would mis-colour a card and mis-point the image overlay,
  and the existing handlers already treat it as a hard stop. One behaviour, one message, one place.
- **Cost: nothing measurable.** Folded into the titles call (§6) it adds ~12 lines of allow-list to
  the prompt and one word per lesson to the output — inside the ~90 output-tokens-per-lesson
  already estimated. As a field on the questionnaire schemas it is one extra property.

**One caveat worth stating before this is built:** suggesting a topic is only as valuable as what
reads it. Today that is a card label, a colour, and — for `baby_sleep`, `feeding` and
`parent_mental` — the image overlay. If the nine missing overlays are wanted, that is the slice
that makes topic suggestion genuinely load-bearing, and it is a prompt-authoring job, not a code
one.

---

## Proposed slice plan

**Backend (one slice, ~2 pieces):**
1. `POST /tracks/import` — sync, all-or-nothing, `dry_run`; creates the `mem` track, delegates
   lessons to `create_lessons_with_segments`; writes Short Title to **both** `internal_name` and
   `lesson_name`; computes `min_child_age = floor(weeks/4.345)`, no max; `priority = 300 + 20×row`;
   stamps `curator_note` with file/sheet/row **and the original weeks**; per-sheet `topic`.
   Contract §2 + `rls-sweep.md` (a backend track write is new).
2. `generate_lesson_titles` job + prompt-track seed (`prompt_type='lesson_titles'`, additive) —
   one call per track, writes `lesson_name` + `description`, **and the segment's description**.
   It also suggests the TOPIC per lesson (Addendum 2), which removes §7's per-sheet topic default.
3. `src/lib/topicSuggest.ts` — the pure allow-list + resolver, replacing the two duplicated copies
   in `generateLessons.ts` and `coverage-accept`, and wired into both questionnaire generators.

**CMS (separate slice):** client-side xlsx parse → preview grid (computed month, priority, skipped
questionnaire rows) → dry run → confirm → the existing Generate-titles / content / image buttons.

**Decisions needed before building:** the age-precision option (§2 — recommend accept + stamp);
the per-sheet topic; and whether `Gross Motor | Typical Dev` existing as an archived legacy track
is acceptable alongside a new `mem` one (§1).

**Out of scope here and unchanged:** questionnaire rows, publishing, financial, and anything in
`src/mlp/`.
