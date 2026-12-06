# FINDINGS — free-text updates on the onward DEMO

**Brief:** investigate first, write no code. **Decision being implemented (Mark, 2026-12-06):** the
onward demo **shows everything, including free-text updates**, and **the distress check still runs
first on every update**. This report is what that would take, what it must never be able to do, and
a slice plan. Nothing here is built; no file outside this one was touched.

**Scope note.** This is the DEMO project only (ref `kgidcpuvsktqwwrzyvne`, system_identifier
`7709921036448056681`, `demo_mode = true` since `onward/005`). The pilot database is a different
project, rebuilt from `000a` + `000` + `001` with D1 intact — none of this reaches it unless it is
deliberately re-applied there. See the banner in `docs/onward-standup.md`.

All database facts below were read **read-only** on 2026-12-06 (`BEGIN TRANSACTION READ ONLY … ROLLBACK`).

---

## TL;DR

1. **`POST /classify-update` cannot be called without a child today — and that is the ONLY hard
   blocker.** It is three lines of route validation, not a data-model problem: the database already
   allows a childless update (`user_update_events.child_id`, `distress_detections.child_id` and
   `health_detections.child_id` are all **NULLABLE**), and `apply_classification` touches
   `p_child_id` in exactly one statement — the `child_milestones` insert, which selects zero rows
   when there are no milestone facts, and onward has **0** `milestones` rows.
2. **Distress works with no child at all**, structurally. It is computed on every call, independent
   of signals, proposals and apply; the child-symptom narrowing is the only child-shaped part and it
   **self-disables** when child health is off (no health spans → nothing to narrow against).
3. **Child health should stay OFF on onward, and turns off twice over for free** — omit
   `child_health` from the prompt's `required` (`schemaRequiresChildHealth`,
   `src/routes/classifyUpdate.ts:140-143`) and leave `health_red_flags` empty
   (`loadHealthContext` returns null on zero flags, `:114`). Seeding Moosii's 20 flags / 24 rules on
   onward would be actively wrong: they are paediatric.
4. ⚠ **"When Mood Is Low" and "Facing a Recurrence" ALREADY EXIST on onward as unarchived tracks**
   (priorities 900 and 1450, both seeded by `onward/003`), so they are in the classifier's catalog
   **the moment a `classify_update` prompt row is seeded**. Nothing else is holding them back. This
   is the one finding that needs a decision before any build starts — see §4.
5. **Zero rows in every classify reference table on onward** (prompt, distress_responses,
   response_templates, health tables, milestones, children, questionnaires, fact vocabulary). The
   track catalogue is the only thing already populated: 31 unarchived tracks, every one with a
   description.
6. **No MLP code changes, and none should be proposed** (invariant 1). The applied-track path runs
   the frozen algorithm, and onward's shape was measured returning in ~1 ms (§6).

---

## 1. What `POST /classify-update` needs to work with no child

### 1a. The three places a child is required

| # | Where | What happens |
|---|---|---|
| 1 | `src/routes/classifyUpdate.ts:297` | **CONSOLE mode** (a `user_id` is named, admin-gated): no `child_id` → `400 invalid_request "child_id is required"` |
| 2 | `src/routes/classifyUpdate.ts:305` | **APP mode** (self-scoped): same `400` |
| 3 | `src/routes/classifyUpdate.ts:310` | APP mode also requires `children.parent_id = caller` → else `403 forbidden`. Applies to admins identically, no role bypass |

The type itself is `child_id: string` — non-optional (`CallerScope`, `:269`).

**So: yes, `child_id` has to become optional.** Everything downstream of that gate already copes.

### 1b. Everything downstream already tolerates no child — verified, not assumed

| Consumer | Behaviour with no child |
|---|---|
| `loadChildAgeMonths(child_id)` (`:127-131`) | `maybeSingle()` → `null` → "unknown age". Already the documented H-D3 path |
| `user_update_events` insert (`:443`) | `child_id` is **NULLABLE** in the database |
| `distress_detections` insert (`:470`) | `child_id` **NULLABLE** |
| `health_detections` insert (`:480`) | `child_id` **NULLABLE** |
| `apply_classification(p_user_id, p_child_id, …)` (`:501`) | `p_child_id` appears in **one** statement in the function body — `SELECT p_child_id, (elem->>'milestone_id')::uuid, 'classify', p_event_id::text, …`, i.e. the `child_milestones` insert driven by `p_milestones`. With `p_milestones = []` it selects nothing, so a NULL child is never written. There is no `IF p_child_id IS NULL` guard, and none is needed on that path |
| `user_track_activations` | **has no `child_id` column at all** (id, user_id, track_id, source, source_ref, confidence, created_at) |
| `child_milestones.child_id` | **NOT NULL** — the one hard constraint, and unreachable while onward has 0 `milestones` rows, so `resolveMilestoneFacts` always returns `[]` |
| `narrowDistress` (`src/classify/distressNarrowing.ts:30`) | `healthSpans` is `[]` with health off → returns the tier untouched. The child-symptom backstop disappears correctly rather than misfiring |
| `findRedundantQuestionnaires` | `[]` on an empty id list, and onward has 0 questionnaires |
| `assembleAck` | Keys on tracks/milestones; with no milestones it can only reach `track_added`, `track_added_plural`, `nothing_matched` |

### 1c. The shape of the change (for the build slice, not decided here)

The clean lever is a **domain capability**, not a per-route `if`. `src/lib/ageAxis.ts` already
establishes the pattern — `domainHasAgeAxis(domain)` is true only for moosii — and the CMS registry
already carries `subject: 'self'` for onward and financial (`moosii-cms src/domains/onward.ts:11`).
A `domainHasChildModel(domain)` predicate (false for financial and onward) would make `child_id`
**required on moosii and optional elsewhere**, keep the ownership check for the case where a child
IS supplied, and leave moosii byte-identical.

Two things the slice must not get wrong:

- **Do not make `child_id` optional on moosii.** Moosii's whole classify contract is child-scoped,
  the ownership check at `:310` is a real security boundary, and `child_milestones` is NOT NULL
  there with 20-odd milestones live.
- **`CallerScope.child_id` becomes `string | null`**, which will surface at every call site — that
  is the point, and it is how the compiler proves nothing else dereferences it.

---

## 2. What an onward `classify_update` prompt needs

Onward has **no `classify_update` prompt row** (0 active), which is the second reason nothing
happens today. `prompts_one_active_per_type` (partial unique on `prompt_type WHERE is_active AND
prompt_type <> 'segment'`) means exactly one active row, which is what the `.single()` loader needs
(`loadClassifyPromptRow`, `:47-58`).

### 2a. The track taxonomy comes from the DATABASE, not the prompt

This is the most important thing for whoever writes it: **the 31 onward tracks must NOT be written
into the system_message.** The catalogue is assembled per call and rendered into the USER message:

- `assembleCatalog()` (`src/lib/classifyCatalog.ts:32`) reads every **unarchived** track with its
  `description`, plus add-track routing rules from `questionnaire_response_with_track_tag`.
- `renderCatalogForPrompt()` (`:105`) emits `TRACKS — you may propose ONLY track_id values from
  this list:` followed by `[uuid] Name — description` per track.
- `applyGate` (`:155-165`) then **drops any proposal whose `track_id` is not in that catalogue**,
  and anything below the 0.6 confidence floor.

So the system_message's job is the *judgement*, and the DB supplies the *vocabulary*. Onward is
already in good shape for this: all 31 tracks have descriptions (23–253 characters, median ~190).
Two are thin and would weaken routing — **"Preparing for a checkup" (23 chars)** and **"Small
Steps" (62 chars)** — worth filling in before trusting the classifier.

### 2b. What has to be rewritten from Moosii's row

Moosii's active row is **8,824 characters, 133 lines**, with `model`, `temperature` and
`max_tokens` all NULL (provider defaults). Of those 133 lines: **13 mention a child, 9 a parent, 12
a milestone, 1 a baby/toddler/infant.** Its opening is *"You read a parent's free-form update about
their child…"* — so this is a genuine rewrite, not a search-and-replace.

| Moosii concept | onward |
|---|---|
| "a parent's update about their child" | a person's update about **themselves** (`subject: 'self'`) |
| signal types: milestone / concern / need | **milestone must go** — onward has 0 `milestones` rows and the CMS registry notes the workbook's "milestone" means *finishing a track*, a different thing. Keep concern / need |
| child facts, `fact_track_rules` routing | **none.** 0 rows in `fact_keys`, `fact_values`, `fact_track_rules`, `user_facts` on onward; facts are financial's mechanism (`api-contract.md` §8) |
| `child_health` in `required` | **omit it**, which is the switch that turns health off in code (§3) |
| paediatric red-flag vocabulary | not rendered at all when `health_red_flags` is empty |

Three onward-specific rules the prompt needs that Moosii's does not have, all inherited from the
voice work already approved for onward (`onward/002`, `onward/004`):

1. **Never the word "survivor", no battle language** — and the `onward/002` banned-word check
   (baby / child / parent families, word-boundary based) must pass over the new system_message, the
   same guard 002 and 004 used.
2. **Movement and symptoms are not advice.** `onward/004`'s activity rules are the precedent: no
   distances, durations, intensities or rep counts, and a care-team reminder. A classifier does not
   give advice, but its *ack* and any response copy can drift into it.
3. **Never propose the forbidden tracks** (§4) — belt and braces only. The prompt is the *soft*
   layer; §4 argues the hard layer must be structural, because a prompt is not an access control.

### 2c. Line endings

Moosii's row is **CRLF**. A new onward seed should be written LF and pinned (`text eol=lf` in
`.gitattributes`, as `onward/004` and `005` are) — and if a later migration ever rewrites it under
an md5 guard, the guard must normalise CR first (`migrations/README.md`, the 120 lesson).

---

## 3. Which distress and health tables need seed rows

### 3a. Distress — SEED, and mark provisional

Detection already works with zero rows: the tier is computed in the retry loop
(`resolveClassification`) on every call. What is missing is the **copy**:
`loadDistressResponse` (`:85-95`) warns `no distress_responses row for tier=…` and returns `null`,
so `responses[]` comes back empty and the parent-facing moment is silent.

| Table | Rows needed | Moosii's shape |
|---|---|---|
| `distress_responses` | **3** — `safety`, `overwhelm`, `strain` | exactly those three, all `is_provisional = true` |
| `response_templates` | the ack variants for keys **`track_added`, `track_added_plural`, `nothing_matched`** | Moosii has 5 keys; `milestone_recorded` and `milestone_only` are **unreachable** on onward (no milestones) and should not be seeded |

**Every response row seeded `is_provisional = true`**, and each decision recorded in
`docs/provisional-clinical-decisions.md` — which today holds D1–D13 and H-D1..H-D9 for Moosii.
onward needs its own block (suggest `O-D1…`), because the copy is **oncology** copy: a distress
message that is right for a new parent is not right for someone mid-treatment, and the resources
(`resources` jsonb) must point at cancer-support services, not parenting ones.

⚠ **`safety` tier copy is the sharpest item in this whole report.** Onward's population includes
people in active treatment and people facing recurrence; a safety-tier message with the wrong
signposting is worse than none. It needs a named human owner before the demo shows it — and
invariant 11 says distress is never downgraded and outranks everything, so this path WILL be
exercised the first time someone types something dark into the demo.

### 3b. Child health — DO NOT SEED on onward

Recommendation: **leave `health_red_flags`, `health_urgency_rules` and `health_responses` empty**,
and omit `child_health` from the prompt's `required`. That turns child health off at two
independent layers:

- `loadHealthContext()` returns `null` when there are zero active flags
  (`src/routes/classifyUpdate.ts:114`), and
- `health = healthLoaded && schemaRequiresChildHealth(promptRow.output_schema)` (`:327`) is null
  unless the schema requires it.

`child_health` then comes back `null` in the response, which the contract already documents as
"null when not configured on this project/prompt" — financial is in exactly that state today. No
code change, no migration.

Seeding Moosii's 20 flags and 24 rules would be wrong, not merely redundant: they are paediatric
thresholds (infant fever by age in months, and so on) evaluated against a child's age, and onward
has no child and no age axis (D5, `src/lib/ageAxis.ts`).

**The adult-health question is left open on purpose** — see §8 Q3. An onward user reporting *their
own* new symptom is a real and foreseeable case, and it is NOT what the health tables model.

---

## 4. ⚠ What must NEVER be reachable — and it is reachable today

**Both named tracks exist on onward right now, unarchived, seeded by `onward/003`:**

| Track | `track_type` | `priority` | description |
|---|---|---|---|
| **When Mood Is Low** | emotional | 900 | 243 chars |
| **Facing a Recurrence** | emotional | 1450 | 148 chars |

A third is adjacent and Mark should decide on it explicitly: **"Living with Fear of Recurrence"**
(emotional, 750, 220 chars). It is a *coping-with-worry* track rather than a *your-cancer-is-back*
track, so it may well be fine — but a classifier reading "I'm terrified it's come back" could
reasonably reach for either it or "Facing a Recurrence", and the second is the one that must never
be auto-added.

### 4a. The reachability chain, end to end

1. `assembleCatalog()` loads **every unarchived track** — `.is("archived_at", null)`,
   `src/lib/classifyCatalog.ts:38-39`. No other filter. All 31 onward tracks, including those three.
2. `renderCatalogForPrompt()` hands the model their `track_id`s and descriptions (`:105-117`).
3. `applyGate` keeps any proposal whose id is in that catalogue and whose confidence ≥ 0.6
   (`src/routes/classifyUpdate.ts:161-163`) — so "it is in the catalogue" is exactly "it is
   proposable".
4. With `apply=true`, `apply_classification` writes `user_mlp_mods` + `user_track_activations`
   (`:499-505`), then `rebuildOneUser` recomputes the plan (`:526`).
5. In APP mode, `persist` and `apply` are **forced true** server-side (`:313`). So in the demo's own
   app-shaped path there is no dry-run to hide behind: a proposal that passes the gate is applied.

**The only thing stopping this today is the missing prompt row.** Seeding one (§2) opens the whole
chain in the same commit. That ordering matters: the guard must land **before or with** the prompt,
never after.

### 4b. Options for the hard block

A prompt instruction is not an access control, so the block belongs in code or schema. Four options:

| Option | How | Verdict |
|---|---|---|
| **A. Archive the two tracks** | set `archived_at` | **No.** Archival is the CMS/app visibility mechanism (invariant 6) — it would also hide them from the demo catalogue, and the demo is meant to *show* everything |
| **B. A `tracks` column, e.g. `classifier_eligible boolean NOT NULL DEFAULT true`** | one migration; `assembleCatalog` adds `.eq("classifier_eligible", true)` | **Recommended.** Structural (invariant 3), one read, one filter, visible in the CMS, and **inert on moosii and financial** because the default is true. Shared schema → its domain pre-check must accept `onward` |
| **C. An `app_settings` list of excluded track ids** | parse a value in `assembleCatalog` | Workable, but a uuid list in a text column is exactly the kind of thing that rots; no FK, no CMS affordance |
| **D. A code constant (deny-list of names/ids)** | a constant in `src/lib/` | Fast, but ids are per-project and names are editable in the CMS — a rename silently unblocks the track |

**B** is the recommendation. Whatever is chosen, two properties are non-negotiable:

- the filter sits in **`assembleCatalog()` and nowhere else** — it is the single door (step 1 above),
  and `applyGate` already enforces "catalogue or nothing";
- it is **testable without a model**: a unit test that an excluded track never appears in
  `renderCatalogForPrompt` output, and that `applyGate` drops a proposal naming it.

### 4c. Not the same thing as "the demo must not discuss these subjects"

The ban is on the **classifier auto-adding** them. The demo can still show both tracks in the CMS,
generate content for them, and let Mark add one to a plan **by hand**. If Mark wants them unreachable
*by any route* in the demo, that is a different and larger requirement — flagged as Q1 in §8.

---

## 5. The CMS registry flags to change

`moosii-cms/src/domains/onward.ts` (read-only from this seat; **a moosii-cms seat task — flagged,
not edited**, per CLAUDE.md "One Claude seat per repo"):

```
features: { milestones: false, distress: false, classifier: false, trackImport: false }
```

| Flag | Change | What it gates |
|---|---|---|
| `classifier` | **false → true** | the `/classify` route and nav entry (`src/nav.ts:67`) — the classify console |
| `distress` | **false → true** (if the demo edits/shows distress copy) | `/distress-responses`, the admin editor for the three provisional messages (`src/nav.ts:68`) |
| `milestones` | **stays false** | `/milestones` and the questionnaire-milestone pickers. Onward has no milestone taxonomy |
| `trackImport` | **stays false** | decision D6, unrelated |

Also in that file: the comment at line 26, **`// classifier: the console needs a child`** — that is
precisely the work item. `ClassifyConsole.tsx` requires one today:
`canSubmit = !!userId && !!childId && rawText.trim().length > 0 && !run.isPending` (:749) and it
sends `child_id: childId!` (:737), with a "Pick a child" selector at :781-785. The CMS change is
the mirror of §1c: no child picker when the domain has no child model, and no `child_id` in the
body. `ChildHealthPanel` (:265) is already conditional on `result.child_health` being non-null, so
it self-hides once §3b's "leave health off" holds.

---

## 6. Anything touching the frozen MLP

**Invariant 1 applies, and the answer is: nothing needs to change, and nothing should be proposed.**

- The applied path reaches the frozen algorithm: `apply_classification` → `rebuildOneUser` →
  `computeUserMlp` → `generateFullMLP` (`src/routes/classifyUpdate.ts:526`).
- **Measured on onward's real inputs, 2026-12-06** (read-only extract, then the pure function run in
  a child process under a kill timeout — the technique from `generateFullMLP.hang.test.ts`): 1
  active track, pool 0, `ages []`, `youngestAgeMonths null` → the live function returns in **1 ms**
  with 0 items, and the frozen pre-fix copy returns identically. No hang, on either version.
- **Why it is safe here:** onward has no `track_type = 'Age'` track (the tilt is gated on that exact
  string, `src/mlp/generateFullMLP.ts:209`) and every track has weight 30, so neither CHANGE-4
  defect condition exists.
- ⚠ **The one way to reintroduce the old hang on onward:** an `Age`-typed track **plus** at least one
  published item in it **plus** no usable age. Proved by re-running the same onward track with
  `track_type` forced to `'Age'`: the pre-fix copy hung (killed at 10 s), the live code returned in
  0 ms. The live code cannot hang — the finiteness guard throws `MlpInvalidWeights`, which
  `/mlp/recompute` turns into a logged 500 — but **do not set `track_type = 'Age'` on onward.** It
  would also be meaningless there (no age axis, D5).
- **The demo will look empty until content is published.** The candidate pool is
  `is_published = true` only (`loadUserMlpInputs`, `src/jobs/handlers/rebuildMlp.ts:510`), and onward
  has **23 lessons, 0 published**. So an applied track adds a `user_mlp_mods` row and the plan still
  comes back with 0 items. Demo mode exists precisely so Mark can publish (`onward/005`) — but
  publishing is a **prerequisite** for the free-text demo to show anything, not an afterthought.

---

## 7. Slice plan

### Slice 1 — the childless call path **(S)**
`domainHasChildModel(domain)` (pure, unit-tested, false for financial and onward); `child_id`
optional in both modes when the domain has no child model; `CallerScope.child_id: string | null`;
keep the ownership check when a child IS supplied. Moosii behaviour byte-identical, proven by a test
that moosii still 400s without a child. No migration. `api-contract.md` §2j updated.

### Slice 2 — the track guard **(S, and it must not come later)**
Option **B** from §4b: `tracks.classifier_eligible boolean NOT NULL DEFAULT true` + the one-line
filter in `assembleCatalog` + two unit tests. Then an ONWARD-ONLY data migration setting it false
for **"When Mood Is Low"** and **"Facing a Recurrence"** (and "Living with Fear of Recurrence" if
Mark says so). Shared schema change: the domain pre-check must accept `onward`, and the default
makes it inert on moosii and financial. **Ship with or before slice 3.**

### Slice 3 — the onward `classify_update` prompt **(M)**
One `prompts` row, ONWARD ONLY, in the `onward/00N` track: a rewritten 8.8k-character
system_message (self not child, concern/need not milestone, onward voice, banned-word check as in
002), and an `output_schema` requiring `relevant`, `signals`, `proposed_enrichments`, `distress`
and **not** `child_health`. Plus the two thin track descriptions filled in. Rehearse, apply, record.
This is the slice that actually needs Mark's voice review, like 002 did.

### Slice 4 — distress + ack copy **(M, blocked on a human)**
3 `distress_responses` rows and the 3 reachable `response_templates` keys, all
`is_provisional = true`, with oncology-appropriate resources; `docs/provisional-clinical-decisions.md`
gains an `O-D1…` block. **Blocked on whoever owns the `safety` copy** (§3a). The build is small;
the sign-off is not.

### Slice 5 — the CMS **(S, other repo)**
`features.classifier: true` (+ `distress: true` if slice 4 lands), and the console's child picker
made conditional. moosii-cms seat.

### Slice 6 — the demo content the whole thing rests on **(L, mostly Mark)**
Publish enough onward content for an applied track to produce a visible plan (§6). This is
authoring and approval work, not engineering, and it is the long pole.

**Suggested order:** 2 → 1 → 3 → 5, with 4 in parallel as soon as the copy owner exists, and 6
running throughout. Slice 2 first is deliberate: it is cheap, and after it lands no later slice can
open the forbidden path by accident.

---

## 8. Open questions

**Q1 — "never reachable": classifier-only, or by any route?** §4c reads it as "the classifier must
never auto-add them", which is what §4b's option B delivers. If it means Mark should not be able to
add them by hand in the demo either, that is a bigger change (publish/visibility, not catalogue) and
should be stated as such.

**Q2 — who owns the `safety` distress copy for onward?** Nobody named yet. Invariant 11 guarantees
this path runs the first time anyone types something dark into the demo, and the copy will be
oncology-facing. Options: hold the demo's distress copy back (detection audited, no message shown —
honest, but a visibly incomplete demo), or ship provisional copy with a prominent in-CMS marker.

**Q3 — the ADULT reporting their own symptom.** "I've got a new lump", "my temperature is 38.5".
Child health is paediatric and off (§3b); nothing else catches it. Today it would be classified as a
concern and possibly routed to a track — which may be acceptable, or may need an onward analogue of
the health band with a "contact your care team" response. This is a clinical decision and the single
biggest gap I can see in showing free text on a cancer product.

**Q4 — `source` values.** APP mode stamps `app` / `app_internal` and console stamps `cms_test`
(D13). On a demo driven by Mark's own admin login, every row will be `app_internal` or `cms_test`.
Is a `demo` source value wanted, so demo traffic is filterable later? Cheap to add now, awkward
later.

**Q5 — does the demo need `apply=true` at all?** APP mode forces persist+apply. A dry-run demo
(`persist=false, apply=false`, console mode) would show the classification and the distress response
with **zero writes** and would make §4 much less load-bearing. If "shows everything" can be satisfied
by a console dry run, slices 2 and 6 get a lot less urgent. Worth deciding before slice 1.

**Q6 — retention.** `user_update_events.raw_text` stores free text verbatim, and on a cancer product
that is health information about a real person, even in a demo. There is no retention or deletion
story for it today. Worth a decision before the demo is shown to anyone outside the team.
