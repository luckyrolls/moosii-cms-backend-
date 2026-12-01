# FINDINGS — check-in questionnaire generator

**Investigated 2026-12-01** (read-only; all DB reads in `BEGIN TRANSACTION READ ONLY … ROLLBACK`).
Written up after the fact: the BUILD brief of the same day cited this file as its source, but it
did not exist — the investigation had been reported in chat only. This is that report, recorded
where the brief expected it, plus what building the slice then proved or changed.

---

## 1. Does the existing check-in data model support it? Yes — no schema change for the actions

| | |
|---|---|
| `action_type` vocabulary | `add_track \| add_tag \| record_milestone` — CHECK, `migrations/047a_checkins_foundation.sql:137-138` |
| payload shape | `qaa_payload_matches_type` forces exactly ONE target column per type, other two NULL — 047a:146-153 |
| one milestone per answer | partial unique index, migration 051 |
| cross-group | 128's `assert_no_cross_group_links()` already covers `questionnaire_answer_actions.track_id` **and** `.tag_id` (expanded through `track_tag_map`) |
| FKs | track / tag / milestone all `ON DELETE RESTRICT`; `answer_id` CASCADE |

**MULTI-SELECT DOES NOT EXIST, and that is an app limitation, not a schema one.** The storage is
ready — `questionnaire_user_answers`'s `UNIQUE (user_id, questionnaire_id, question_id,
created_at)` deliberately includes `created_at` (047a:98), so N answer rows per question already
insert cleanly, and the check-in routing arm is per-answer-row anyway. But the app is
single-select *at the type level*: `useFinishQuestionnaire.ts:13` declares
`selections: Record<string, string>` ("questionId → answerId") and `:43-48` emits **one row per
answered question**. No component in `moosii-rn/src` branches on `question.type`;
`useQuestionnaire.ts:64` selects it and passes it to the domain type, where it dies.

So a multi-select question would be *stored* correctly and *rendered* as single-choice, with one
answer recorded. v1 is single-choice only, by decision. Making it real is a **moosii-rn slice**:
`selections` becomes `Record<string, string[]>`, the UI allows multi-tap, the insert fans out.
**Flagged for that seat; nothing was changed there.**

### Two doc defects found in passing
- **047a:131 lists `questionnaire_answer_actions.repeat_after_days` as "confirmed".** It does not
  exist on live Moosii — a read errors with `column qaa.repeat_after_days does not exist`.
  Migration **053** moved check-in cadence off the ACTION and onto the **ANSWER**
  (`questionnaire_answers.repeat_after_days`). Corrected in 047a in this slice, along with the
  now-orphaned CHECK constraint that referenced it (which would have broken anyone rebuilding a
  local harness from these files).
- **`questionnaire_questions.milestone_id`** (047a §4) is read by **nothing** — not the backend,
  not the app, not the CMS. Milestone mapping lives on `questionnaire.milestone_id` and on the
  action. A dead column; do not be tempted to use it.

## 2. The hand-built check-in — a shape reference, with warnings

One exists on Moosii: **`be4def92-c512-41dd-90c9-9d06b3b8e04e` "crawling"**, `kind='checkin'`,
host *Gross Motor | Typical Dev* (**legacy**), `age=2`, `priority=500`, `points=7`,
**`is_published=false`**, `milestone_id` → the `crawling` milestone, `topic_id` set, no defer.

Rows: **1** questionnaire · **1** question (`type` = **empty string**, `answer_status='draft'`) ·
**2** answers · **2** actions · **0** `questionnaire_response` rules (correct — check-ins have no
bands).

| answer | score | answer `repeat_after_days` | action |
|---|---|---|---|
| `yes` | 0 | — | `add_track` → Speech & Language \| Typical Dev |
| `no` | 0 | **6** | `add_track` → Feeding & Nutrition \| Breastfeeding \| Typical Dev |

Three things to take from it, two cautionary:

- **ZERO `record_milestone` actions exist in production.** `child_milestones` holds 3 rows, all
  `source='classify'`. The check-in milestone writer has **never fired**, so the retirement
  mechanism this generator depends on is unexercised code.
- The content is nonsense (a crawling check-in routing "yes" to Speech & Language, "no" to
  Breastfeeding). Shape reference only — never a content exemplar.
- **Zero `questionnaire_user_answers` rows exist for any check-in** (1 user-answer row in total,
  diagnostic). The check-in path has never run end to end against the app.

**`type` convention, confirmed:** the CMS writes **no** `type` when adding a question
(`useAddQuestion`, moosii-cms `src/data/questionnaires.ts:333-337`), so the column default `''`
is what every hand-built check-in carries. Diagnostics carry `'Single Selection'` because the
scored generator writes it. Neither surface *expects* a value. The generator therefore writes
`''` — matching the existing check-in rows rather than inventing a vocabulary (`CHECKIN_QUESTION_TYPE`,
`src/lib/checkinAtom.ts`). `'Single Selection'` would be defensible and more informative in the
CMS list; it is a one-line change if that is preferred.

## 3. The prompt row is a seed — additive, and TWO files

`prompts.prompt_type` has **no CHECK**; the only constraint is the partial unique index
`prompts_one_active_per_type ON prompts(prompt_type) WHERE is_active AND prompt_type <> 'segment'`.
So a new type is a guarded INSERT: nothing rewritten, no hash guard (those are for prompt
*rewrites*, e.g. 083). **ADDITIVE.**

It is on the **prompt track**, and it is **two files**, because financial's content is its own:

> **financial has ZERO milestones, ZERO tags and ZERO `track_tag_map` rows** (read-only,
> 2026-12-01: milestones 0, tags 0, track_tag_map 0, children 0; 7 tracks, all `live`).

So `record_milestone` and `add_tag` are not merely unused there — they are **unusable**, and a
prompt teaching them would teach the model to emit actions the validator must refuse, burning
retries. Hence **0009 = MOOSII ONLY** (full vocabulary) and **0010 = FINANCIAL ONLY**
(`add_track` only, and its PRE-CHECK asserts the zero-milestones/zero-tags premise rather than
trusting it). A financial-generated check-in therefore exercises `add_track` and cannot exercise
the milestone path at all — which is why the slice's proof is a dry-run against Moosii ids.

## 4. Approval — the same single gate, and three real gaps

Generated check-ins do **not** follow an editorial → clinical ladder. That ladder is cards only
(`review_state` → `seg_status` → `lessons_review_status`). Questionnaires have one action:
`POST /questionnaires/:id/publish` sets `is_published=true` **and marks every question
`answer_status='approved'`** in a blanket update ([questionnaires.ts:40-44](../src/routes/questionnaires.ts));
`409 no_questions` if there are none; unpublish reverts both. **Admin role only** — no capability
gate (those 5 checks are lessons/segments). The app's gate is the same flag
(`useQuestionnaire.ts:28` filters `answer_status='approved'`).

The gaps, worst first:

1. **Nothing resets on edit.** The only non-internal triggers on `questionnaire_questions`,
   `questionnaire_answers` and `questionnaire_answer_actions` are `set_updated_at_trigger` and
   128's group guards — there is no analogue of the 066 content-edit resets. Editing an answer's
   text, or re-pointing its `add_track`, changes what a **published, live** check-in does to
   parents with no re-approval and no audit. For a check-in that means a changed track grant or
   a changed permanent milestone fact.
2. **Actions are outside the approval surface entirely.** Publish touches question
   `answer_status` and nothing else; the CMS writes actions granular per-row
   (`data/questionnaires.ts:505-520`, deliberately not set-replace), so "approved" never said
   anything about them.
3. **A draft check-in is readable by every signed-in user.** `questionnaire` carries both a
   legacy blanket `Enable read access for all users` (authenticated, `USING true`) and
   `qn_sel (auth.uid() IS NOT NULL)`; neither filters `is_published`. Only the app's own query
   keeps drafts invisible. Belongs in `docs/rls-sweep.md`.

Hardening 1 and 2 is **CK3**; 3 is **CK6**. Both out of scope for the generator slice.

## 5. What the CMS needs

- **The door sets the kind today**, not a control: `/questionnaires/new` → diagnostic,
  `/checkins/new` → checkin, and [QuestionnaireCreate.tsx:9-11](file) states "There is no kind
  control and no conversion". A `type` dropdown inside one Generate modal cuts against that —
  **recommend a Generate button on the Check-ins list opening the same modal in check-in mode.**
  The modal exists only on the diagnostic side today (`GenerateQuestionnaireModal.tsx:93`).
- The per-answer action editor, all three action types and the milestone/track/tag pickers
  **already exist** (`data/questionnaires.ts:505-640`), so generated output lands in a screen
  that can already review and edit it.
- **Pickers are already mode-scoped**: `trackPickerOptions` → `inTrackPicker` = "only a track the
  current mode shows, never Legacy" (`lib/catalog.ts:190-216`), with a deliberate `keep` escape
  hatch that leaves an already-named track on offer, marked. Which path produced Mark's mem→live
  pair is not provable from the backend — the `keep` hatch and a mode switch mid-edit are both
  consistent with it — so the CMS need is **surfacing the 409**, not more filtering.
- Genuinely new: multi-select pickers for `target_track_ids[]` / `tag_ids[]` and a single
  milestone picker, scoped to the **host's** group rather than the current mode (they can
  differ, which is how this bug happened).

## 6. What the code made awkward (and what was done about it)

- **Multi-select** — moved out of v1 (§1).
- **`milestone_ids[]` plural vs singular retirement** — resolved before building: the input takes
  **ONE** `milestone_id`, because suppression reads the single `questionnaire.milestone_id` (§8).
- **Multi-child parents can never retire a check-in** (§7). Unresolved, out of scope.
- **All three allow-lists empty** is contradictory with "≥1 answer carries an action" → now a
  `400 empty_action_targets` decided from the input alone, before any read.
- **Check-ins can only ADD, forever.** 048/049's arm hardcodes `add = true`; there is no removal
  vocabulary. A wrongly-granted track stays until a human deletes the action row, and the grant
  is already in `user_active_tracks`.
- **A recurring check-in pays on every ask.** `trigger_add_moosies` exempts only diagnostics from
  repeat payment (112/F33); `kind='checkin'` pays `questionnaire.points` on every completion row
  and the column defaults to **7**. So the generator writes `points` **explicitly** (supplied, else
  7) instead of inheriting it, and migration 133's PRE-CHECK asserts the column default is still 7
  so the scored path's stored value cannot drift from it.
- **Scores are meaningless but present.** The app writes `totalScore = 0` for check-ins
  (`useFinishQuestionnaire.ts:60-68`); the generator writes explicit zeros and the model is not
  asked for scores at all.
- **128's guard is statement-level and whole-table**, so it re-scans every questionnaire link per
  INSERT and can fail your write with someone else's violation. Atomicity (132/133) makes that
  cost nothing, but the message can mislead.
- **A three-column action object cannot be asked of the model.** OpenAI strict structured outputs
  put every property of every object in `required` (`toStrictSchema`,
  `src/llm/providers/openai.ts:13-27`), so `{action_type, track_id, tag_id, milestone_id}` would
  force all three ids on every action — precisely what `qaa_payload_matches_type` forbids. The
  model emits **one `target_id`** and the handler fans it out (`ACTION_TARGET_COLUMN`). Found
  while building; it changed the output schema.

## 7. Which child? Nothing says — and the two surfaces disagree

The app never names a child in the questionnaire flow. The backend infers, and the read and write
paths infer **differently**:

| | resolution |
|---|---|
| **Writer** `recordCheckinMilestones.ts:103-118` | **exactly one child or nothing** — counts `children` by `parent_id`; 0 or 2+ → writes nothing, one structured skip log per fact |
| **Suppression** `rebuildMlp.ts:80-94` | **the youngest child** — `ORDER BY birth_year DESC, birth_month DESC, created_at DESC LIMIT 1`, always picks one |

**So for any parent with 2+ children, a generated check-in can never retire:** the fact is never
written, suppression never fires, and the check-in returns on every interval forever. The
asymmetry is deliberate and in the safe direction (a permanent fact with no un-record path beats
re-asking), but it is a known hole that widens as multi-child families arrive.

**Second surface — moosii-rn**, which already has the pattern to copy: the parent-update flow has
a child picker ("defaults to the youngest child; multi-child families can switch" —
`ParentUpdateCard.tsx:10`, `ParentUpdateSheet.tsx:37`). The questionnaire flow has none. Closing
the hole means `questionnaire_user_answers` (or the completion) carrying a `child_id` — a
migration **plus** an app slice. Out of scope; **flagged for the moosii-rn seat.**

## 8. Recording the milestone suppresses — but only through `questionnaire.milestone_id`

Suppression reads **`questionnaire.milestone_id`** and nothing else: `rebuildMlp.ts:69-71` selects
the pooled questionnaires that have one, `:97-104` loads that child's `child_milestones`,
`:119-122` suppresses only where the mapped milestone **is** a resolved fact. It never looks at
`questionnaire_answer_actions.milestone_id`.

So recording a milestone suppresses every questionnaire mapped to it for that child — **including
this check-in only if the generator also stamps `questionnaire.milestone_id` with the same
milestone the action records.** The contract warned the two "should match" with "no parallel
mapping added", but nothing enforced it. Get it wrong and the check-in writes a permanent fact and
keeps asking forever: the symptom looks like broken suppression and the cause is a missing column
value.

**Made structural in this slice.** The generator stamps the questionnaire with exactly the
milestone its answers record; the validator refuses an atom whose recorded milestone is not the
supplied one, and refuses a supplied milestone that **no** answer records (a questionnaire mapped
to a fact nothing in it can produce). A check-in asking about more than one milestone is therefore
impossible by construction — hence the input taking one `milestone_id`, not an array.

Suppression's failure direction stays safe: any doubt — missing child, dangling mapping, RLS
hiccup, error — logs and yields an empty exclusion, so the questionnaire **surfaces**
(`rebuildMlp.ts:101`, `:115`, `:635`). A bug there over-asks; it cannot silently hide content.

---

## Follow-ups this leaves

| | |
|---|---|
| **moosii-rn** | multi-select answers (§1); a `child_id` on the answer flow (§7) |
| **CK3** | questionnaire approval hardening — reset on edit, actions inside the approval surface, an audit row (§4.1, §4.2) |
| **CK6** | the `questionnaire` RLS read policies — drafts are readable by any signed-in user (§4.3) |
| **moosii-cms** | a Generate door on the Check-ins list; host-group-scoped multi-pickers (§5) |
| **Unscheduled** | the 2+ children retirement hole (§7) — needs a decision before it needs code |
