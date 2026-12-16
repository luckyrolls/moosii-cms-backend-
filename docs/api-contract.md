# Moosii Backend — API Contract

> Shared interface contract between `moosii-cms-backend` (Node/TS + Express on
> Render — **live**) and `moosii-cms` (the SPA).
>
> **Single source of truth lives in the backend repo** at `docs/api-contract.md`.
> The CMS repo should point here rather than keep a copy — keeping two copies in
> sync is a maintenance trap.
>
> Items marked **DELIVERED** reflect actual returned shapes from running code —
> build the frontend client against them as written. Items marked `[DESIGN]` are
> designed-in-principle but not yet built.

---

## 0. What the rewrite is and isn't

**Is:** porting all backend logic out of BuildShip into Express + TypeScript on
Render. BuildShip was an opaque, buggy visual-orchestration black box; everything
it did becomes readable, versioned, debuggable code.

**Isn't:** a redesign of the data model, the job system, or the
candidate/approve lifecycle. Those are kept — the image slice already proves the
pattern. The DB contract (`content_images`, `jobs`, the atomic approve function)
is the *model*, not something to replace.

**Founding rules carried forward:** no BuildShip, ever. No Trigger.dev (plain
service is enough). AI work runs as async in-process jobs with a stale-job
reaper. Service-role key server-side (bypasses RLS). API keys live only on the
backend.

**Remaining work** is translating the not-yet-ported BuildShip flows
(questionnaire/MLP logic) into routes + TS functions. Content, quiz, and lesson
generation have been ported and are delivered.

---

## Conventions (decided)

- **Base URL:** Render service URL — frontend `VITE_API_BASE_URL`.
- **Auth — DELIVERED: JWT.** Browser calls send the Supabase access token
  (`Authorization: Bearer <jwt>`, from `supabase.auth.getSession()`). Backend
  verifies the token (`supabase.auth.getUser`) and requires
  `public."user".role IN ('admin','super_admin')` — `src/middleware/jwtAuth.ts:85-95`. It does NOT
  read `users_internal` (`jwtAuth.ts:7`; that table is empty on both projects —
  `docs/FINDINGS-roles.md` §1). `admin` and `super_admin` are indistinguishable to every route; the
  split exists only in RLS (§3 of that report). No `INTERNAL_API_KEY` browser path. Keep `INTERNAL_API_KEY` only for any
  server-to-server/cron path.
- **Content type:** `application/json`.
- **Async pattern (delivered):** AI/long work returns a `job_id` immediately
  (HTTP 202). The frontend polls the `jobs` table **directly via Supabase** — the
  backend provides **no** polling endpoint. Fire-and-forget, whole-job retry on
  failure (= re-fire generation; no dedicated retry route), no partial-resume.
  Jobs run in-process; a stale-job reaper marks abandoned `running` jobs failed
  (keys off `jobs.started_at`).
- **Errors — DELIVERED:** `{ error: { code: string, message: string } }` with
  appropriate HTTP status.
- **Health check — DELIVERED:** `GET /health → 200 { status: "ok" }`, **no
  auth**. Use for a "backend reachable?" indicator (the two halves deploy
  separately).
- **Version — DELIVERED:** `GET /version → 200 { commit, short, branch, source, domain, demo_mode }`,
  **no auth**. Reports the commit the running instance is on — `source:"render"`
  (from `RENDER_GIT_COMMIT`) in prod, `source:"git"` locally. Answers "what's
  deployed?" without opening the Render dashboard.
- **Domain — DELIVERED:** `domain: "moosii" | "financial" | "onward"` on `GET /version`, from the
  **required** `DOMAIN` env (`src/lib/domain.ts`). Validated at boot against that enum
  with **no default** — unset or unknown → the process exits with a clear message, so a
  mislabelled deploy fails on Render (the previous deploy stays live) rather than running.
  One codebase, one Supabase project per domain. The CMS reads `domain` at bootstrap and
  must **fail loud** if it is missing or differs from its own build-time domain — a CMS
  pointed at the wrong backend must never silently edit the other domain's content. Adding
  a domain = add it to the enum here AND in `src/lib/domain.ts` AND to the database CHECK
  `app_settings_domain_valid` (064, widened for `onward` by 137). Set `DOMAIN` on every
  Render service before deploying this change.
  **`onward`** (life after cancer, added 2026-12-02): its own Supabase project and Render service.
  Slice 1 is authoring only — no app, no reader, generation off (no provider keys, no prompt
  rows; every generation job fails cleanly). No age axis (`src/lib/ageAxis.ts`, D5); published
  content is edit-BLOCKED like financial (137). Facts and demo routes 404 there, as on Moosii.
  Stand-up: `docs/onward-standup.md`.
- **Demo mode — DELIVERED (2026-12-06):** `demo_mode: boolean` on `GET /version`, from
  `app_settings.demo_mode` (`migrations/onward/005_demo_mode.sql`). **Additive** — every existing
  field keeps its meaning. `true` means this database is a DEMO whose content is approved and
  published by its own operator rather than by a clinician; absent/`false` means a real deployment.
  **Read ONCE at boot** and cached for the process (`src/lib/demoMode.ts`), so `/version` still
  does no database work — it is the CMS's bootstrap call and the "what's deployed?" curl.
  **Only the exact string `'true'` counts**: `'TRUE'`, `'1'`, `'yes'` and `' true '` all read as
  NOT demo, which fails safe, and the database constrains the column to `'true'|'false'` anyway
  (`app_settings_demo_mode_valid`). The CMS is expected to key a persistent DEMO banner off this —
  it cannot read the row itself, because `app_settings` is RLS-on with **zero policies**, so the
  backend is the only door.
  **Paired boot gate, `onward` ONLY:** the same boot read refuses to start (exit 1) when
  `demo_mode` is not exactly `'true'` AND any user holds `can_approve_clinical` or `can_publish`.
  onward/001's VERIFY asserted "0 clinical approvers and 0 publishers" (decision D1) at APPLY time
  only; this makes it continuous, so a capability granted by hand afterwards cannot go unnoticed
  until something is published. The message names both exits: seed demo mode deliberately, or
  revoke the capability. moosii and financial are never gated — their approvers are legitimate.
  Decision module `src/lib/demoModeCheck.ts` (pure, unit-tested), boot half `src/lib/demoMode.ts`.

---

## 1. Image endpoints — DELIVERED (live; actual returned shapes)

Live on Render. Shapes below are what the backend actually returns — build the
frontend client against these.

### 1a. Generate image for one sub-segment
```
POST /sub-segments/:id/generate-image
Authorization: Bearer <jwt>
Body: {
  scene?: string,                   // hand-written SCENE (what THIS image depicts);
                                     //   non-empty → used verbatim, skips deriving the
                                     //   scene from card content; STYLE unchanged. Empty/
                                     //   absent → derived as before. Same field on regen
                                     //   (regen = re-fire this endpoint).
  instructions_override?: string,   // edits the STYLE (image_prompt) instructions path
  prompt_override?: string          // skip the LLM, use this as the final prompt
}
→ 202 { job_id: string }
```
Single `generate_sub_segment_image` job → new `content_images` candidate row
carrying this `job_id`. Backs "redo this one" + the prompt-tweak/compare loop.
The scene actually used (given or derived) is recorded on the row as
`content_images.scene`; `image_prompt` stays the full rendered prompt.
`prompt_override` skips the LLM entirely, so `scene` is left null on that row.

### 1a-del. Delete a card (sub-segment) — DELIVERED
```
DELETE /sub-segments/:id
Authorization: Bearer <jwt>            // admin
→ 200 { ok: true, seg_id, deleted_id, cards: [ { id, sequence } ] }   // renumbered survivors
→ 404 not_found                        // no such sub_segment
```
Deleting a card is **not** a direct CMS write: image cleanup has a strict ordered purge
(a storage trigger enforces clear-pointer → delete `content_images` → remove file → drop
`image_assets`, else P0001), owned by `purgeImagesForSubSegments` (service-role). The
endpoint runs, in order: (1) **purge images** (storage + `image_assets` + `content_images`;
best-effort on the file removal); (2) **delete the row** (`content_findings.sub_segment_id
ON DELETE CASCADE` clears its findings); (3) **renumber** the segment's remaining cards to
contiguous `1..N` by `sequence` — **mandatory**, since a gap breaks single-card regen
("card 5 of 4") and the `sequence == totalCards ⇒ takeaway` role detection; (4) **re-gate**
the segment (`segments.seg_status → 'pending'`, `approved_by → null`) because the structure
changed — same posture as content regen. Returns the renumbered survivor list.

### 1a-edit. Edit a card's text (sub-segment) — DELIVERED (migration 055)
```
PATCH /sub-segments/:id
Authorization: Bearer <jwt>            // admin
Body: { title?: string, content?: string }        // the ONLY editable fields
→ 200 { ok, sub_segment_id, changed: string[], approval_reset, approval_reset_detail }
→ 200 { ok, sub_segment_id, changed: [], approval_reset: false, noop: true, approval_reset_detail }
→ 400 no_fields | invalid_field     // no editable field given / non-string value
→ 404 not_found
```
**`approval_reset_detail` (added 2026-11-14, slice 2)** — every content-edit route now returns the
same breakdown of what the edit invalidated, because most of the invalidation happens in TRIGGERS
rather than in the route, and a route reporting only its own writes under-reports:
```
approval_reset: boolean                 // UNCHANGED meaning; still the simple "was approval lost"
approval_reset_detail: {
  scope: 'none' | 'card' | 'segment',   // 'segment' = the whole segment was re-gated
  seg_status: 'complete' | 'pending' | null,
  cards_reset_to_draft: number,         // 066 reset (text edit, add/delete/reorder)
  cards_demoted_to_editorial: number,   // image swap (092/093): clinically_approved → editorial_reviewed
  quiz_questions_reset: number          // a question knocked back to 'pending'
}
```
It is measured by snapshotting the segment's review state BEFORE the write and diffing after, so
trigger effects are included. `approval_reset` stays a **boolean** — widening it to the object
would have made `if (approval_reset)` true on every call. Routes returning it: `PATCH
/sub-segments/:id`, `DELETE /sub-segments/:id` (scope `segment` — a delete re-gates every
remaining card, invariant 2), `POST /content-images/:id/approve` (scope `card`).
**Paths that do NOT return `approval_reset_detail`, and why:** `POST /sub-segments/:id/upload-image` (it
returns the `approval_reset` boolean only — see §1g for what slice A1 changed about that value) and
`POST /content-images/:id/reject` change no review state (an upload lands a *candidate*; a reject
never touches `sub_segments.image`); the quiz routes move `answer_status` deliberately rather than
resetting anything; and **`generate_segment_content` / `regen_segment_content` are JOBS, not
routes** — they delete and re-insert every card, so the whole segment resets, and they report it
as `jobs.result.approval_reset` (asserted `true` by construction, not measured).

The **approval-integrity path** for human card edits. It replaces the CMS's old
Supabase-direct `sub_segments` text write, which stamped/logged/re-gated **nothing** — so an
approved segment stayed `seg_status='complete'` after its content changed, with no timestamp
and no actor. In one place the route: (1) **stamps** `updated_at = now()`, `updated_by =`
the JWT user (`sub_segments` gained `updated_at`/`updated_by`/`created_by` in 055); (2)
appends one **`content_edits`** audit row (`entity_type='sub_segment'`, `entity_id`,
`actor_id`, `actor_role`, `fields` = which fields changed — append-only, **no before/after
values**); (3) **re-gates** the segment via `reGateSegmentIfComplete` (an approved segment
drops to `'pending'`). **Actor is ALWAYS the verified JWT, never the body** (same rule as
`content_approvals`) — a client-supplied `actor_id`/`actor_role` is structurally ignored. A
true **no-op** (submitted values equal the current ones) writes/logs/re-gates nothing.
Editable fields are `title` and `content` only; image, `sequence`, and tone have their own
routes. `created_by` is nullable and **NULL = AI-generated** (no `'ai'` sentinel); backend
generate/regen inserts leave it NULL.

> **DEPRECATED:** CMS-direct Supabase writes to `sub_segments` **text** (`title`/`content`)
> are deprecated — they bypass stamping, the `content_edits` audit, and the re-gate, and
> re-introduce the approval-integrity bug. Card text edits must go through this route. (The
> CMS still owns non-text structural writes with their own re-gate: card add/reorder — a
> separate CMS slice folds those in.)

### 1b. Batch generate for a segment
```
POST /segments/:id/generate-images
Authorization: Bearer <jwt>
Body: {
  mode: "all" | "gaps" | "unapproved",
  concurrency?: number              // default 2 (Gemini rate-limit guard)
}
→ 202 { jobs: [{ sub_segment_id: string, job_id: string }] }
```
Fans out into N independent per-sub-segment jobs. Concurrency-capped. Each job
is returned paired with its `sub_segment_id` so the UI maps job → card directly.
- `all` — regenerate everything (tuning).
- `gaps` — only sub-segments lacking a *complete* image (resume failed/partial).
- `unapproved` — only sub-segments lacking an *approved* image.

### 1c. Approve a candidate
```
POST /content-images/:id/approve
Authorization: Bearer <jwt>
Body: { approved_by?: string }
→ 200 { ok: true, content_image_id, sub_segment_id, status, public_url, approved_at }
```
Wraps the atomic `approve_content_image(p_public_url, p_storage_path, ...)`
Postgres function. One transaction: supersede prior approved → approve target →
write `sub_segments.image` + `image_path`. The response returns `public_url`
directly so the frontend can update optimistically. Effect on the card's `review_state`:
- **Different picture on a `clinically_approved` card → `editorial_reviewed`** (awaiting clinical
  review; the text needs no re-edit) and `seg_status` is recomputed — so the segment leaves
  `complete` until a clinician approves again (migration 093, a trigger on `sub_segments.image`; it
  also covers the generate job's `auto_approve`).
- **Same picture re-written, or a card not yet clinically approved → unchanged.**
**⚠ CORRECTED BY SLICE A1 (migration 129).** This block used to add "the card was already reset to
draft when the candidate was generated/uploaded (migration 092)". It no longer is. A new candidate
now costs the card **at most its clinical stage, never its text approval**, and costs it **nothing
at all** when the card already has an approved image to fall back on — see §1g and §2c. What holds
the lesson back meanwhile is the GATE, not a reset: `recompute_seg_status` refuses `'complete'`
while any card has no approved image but does have a candidate (129). Approving the picture then
behaves exactly as above — 093 is unchanged.
The response shape is unchanged; the CMS must re-read the card/lesson after approving.

### 1d. Reject a candidate
```
POST /content-images/:id/reject
Authorization: Bearer <jwt>
→ 200 { ok: true, content_image_id, status: "rejected" }
```
Sets `status='rejected'` only; never touches the pointer; guarded against
rejecting an already-approved row.

### 1e. Job retry — RESOLVED: no dedicated route
Retry = re-fire generation (1a for one card, 1b `gaps` for a batch's stragglers).
The frontend's "regenerate" buttons call 1a/1b again.

### 1f. Approve a whole lesson (content + images + quiz) — DELIVERED
```
POST /lessons/:id/approve
Authorization: Bearer <jwt>
Body: { approved_by?: string }   // defaults to the authenticated user's id
→ 200 { ok: true, lesson_id, segments: [ { segment_id, quiz_approved, images_approved } ] }

POST /lessons/:id/unapprove
→ 200 { ok: true, lesson_id, segments: [ { segment_id, quiz_reverted, images_reverted } ] }
```
The app renders a lesson's three artifacts only when each is separately approved:
content cards on `segments.seg_status='complete'`, images on `sub_segments.image`,
quiz on `quiz_questions.answer_status='approved'`. Content + image approve existed;
**quiz had NO approve path (the bug — generated quizzes were stuck `pending`, so the
app showed "no questions").** This bulk approve crosses all three gates together, so
`approve` fans out to the lesson's segment(s) and per segment (atomically, via
`approve_segment_bundle`, migration 029): sets `seg_status='complete'`, flips every
`quiz_questions.answer_status → 'approved'`, and approves the **latest candidate**
image per card (reusing `approve_content_image` → writes `sub_segments.image`). Order
(migration 093): the cards that are `editorial_reviewed` when the call starts are remembered; the
quiz and images are approved; THEN only those remembered cards are promoted to
`clinically_approved`. So a new picture arriving with this sign-off ends clinically approved
(092: that write no longer resets the card), while a card that was ALREADY clinically approved and
gets a DIFFERENT picture drops to `editorial_reviewed` (1c's rule) and the segment's `seg_status`
comes back `pending` — the route reports it as returned, it is not an error; approving the lesson
again promotes it. Cards with no candidate stay imageless (valid); a segment with no content cards is refused
(409). **Pre-check:** `sub_segments.image` FKs to `image_assets.url` (populated by the
out-of-backend storage-upload flow); before approving, each candidate's URL is verified
present there — if any isn't, approve returns **409 `image_not_linkable`** naming the
card(s) and approves NOTHING (regenerate the image). This never silently approves a card
missing an image it was meant to have, and keeps a stray image from failing the atomic
bundle with an opaque FK error. `unapprove` is the full reverse (content/quiz → `pending`, approved images →
`candidate`, `sub_segments.image` cleared) — nothing regenerated, fully reversible.

**Migration 056 — this is now the bulk CLINICAL approve.** `POST /lessons/:id/approve` requires
**clinical capability** (moves cards `editorial_reviewed → clinically_approved`), so a lesson
must be editorial-approved first; `seg_status` is derived by recompute, not written. Pair with
`POST /lessons/:id/editorial-approve` (**editorial capability**; `draft → editorial_reviewed`
across the lesson) — the two-stage bulk flow is two actions for a whole lesson, not 34 clicks.

### 1f-review. Card review states + capability gating — DELIVERED (migration 056)

> **⚠️ BREAKING CHANGES (migration 056) — the CMS must be updated:**
> 1. **`POST /segments/:id/approve` and `POST /segments/:id/unapprove` are REMOVED → `404`.**
>    Replaced by `/clinical-approve`, `/editorial-approve`, and `/reject`.
> 2. **`POST /lessons/:id/approve` now requires CLINICAL capability → `403`** for any caller
>    without it (previously `200` for any admin). It is now the bulk *clinical* sign-off.
> 3. **`POST /lessons/:id/approve` and `POST /segments/:id/clinical-approve` now return
>    `409 editorial_review_required`** (naming the count of cards awaiting editorial review)
>    when any in-scope card is still `draft`, and **approve NOTHING** — not quiz, not images,
>    not cards. Post-backfill every card is `draft`, so the FIRST clinical approve of every
>    existing lesson 409s until it is editorial-approved. Do NOT read `200` as "approved" —
>    read `seg_status`. The CMS must call `editorial-approve` before `clinical-approve`.

`seg_status` is derived from `sub_segments.review_state` (`draft` → `editorial_reviewed` →
`clinically_approved`). **Role controls what you SEE; capability controls what you can SIGN**
(`user.can_review_editorial` / `can_approve_clinical`). Actor is always the verified JWT.
Optional `card_ids` in the body = surgical (one/some cards); omit = BULK (all cards in the
segment). Each transition recomputes `seg_status` atomically (segment-locked RPC).
```
POST /segments/:id/editorial-approve   // cap: editorial   draft → editorial_reviewed
POST /segments/:id/clinical-approve     // cap: clinical    editorial_reviewed → clinically_approved
                                        //   409 editorial_review_required if any in-scope card is draft
POST /segments/:id/reject               // Body: { stage: 'editorial'|'clinical', reason?, card_ids? }
                                        //   clinical reject → editorial_reviewed (cap clinical)
                                        //   editorial reject → draft (cap editorial); logs reason
POST /segments/:id/recompute-status     // any admin; derive seg_status from cards (no transition)
  → 200 { ok, segment_id, seg_status }
All → 200 { ok, segment_id, cards_updated, seg_status } | 403 forbidden | 404 not_found
```
- **Capability is enforced in the route** (403 without it); the transition RPC is `service_role`-
  only so a direct call can't bypass it. A `super_admin` with no clinical capability (e.g. Mark)
  is structurally 403 on `clinical-approve` and never lands on a clinical sign-off.
- **`clinical-approve` (and bulk `/lessons/:id/approve`) refuse with `409 editorial_review_required`
  and approve NOTHING** when any in-scope card is still `draft` — editorial must precede clinical,
  and partial success (some cards promoted, drafts left) is structurally impossible.
- `reject` logs `content_approvals(action='reject', reason)` and steps the card back one state —
  no separate `'rejected'` state.
- **`POST /segments/:id/recompute-status` is the CONTRACT the CMS slice targets:** call it after a
  card add/reorder instead of writing `seg_status` directly (a newly-added card is `draft`, so it
  derives `'pending'`; a reorder changes no state, so it's a safe no-op). The old
  `/segments/:id/approve` + `/unapprove` are **replaced** by `clinical-approve` / `editorial-approve`
  / `reject`.

### 1g. Upload an image for one card — DELIVERED
```
POST /sub-segments/:id/upload-image
Authorization: Bearer <jwt>                 // admin (SPA JWT)
Content-Type: image/png | image/jpeg | image/webp
Body: RAW image bytes (NOT multipart, NOT base64, no JSON wrapper)
→ 201 {
    ok: true, content_image_id, sub_segment_id, seg_id,
    status: "candidate", source: "uploaded",
    public_url, storage_path, width, height, bytes,   // width/height/bytes = the STORED WebP
    approval_reset: boolean
  }
→ 404 not_found          // no such sub_segment
→ 400 invalid_image      // body empty or not a parseable image
→ 400 image_out_of_spec  // fails the accept policy (message states actual dims + which rule)
→ 413                    // body over the 10 MB raw-body limit (middleware, not a crash)
→ 500 asset_not_registered  // stored file has no image_assets row (cleaned up)
→ 500 insert_failed         // content_images insert failed (file cleaned up, no orphan)
```
A human uploads one image for a card; it lands as a `content_images` **candidate**
(`source='uploaded'`). Approval is unchanged — the existing `POST /content-images/:id/approve`
writes the `sub_segments.image` pointer; **this route writes no pointer.**

**Synchronous 201, NOT the 202+poll job pattern** — an upload is not an LLM call, so there is
nothing to poll (the same deliberate deviation as §2j's classify route). The re-encode is a
fast in-process `sharp` call, not queued work.

**Raw body, scoped middleware.** `express.raw({ type: [image/png,image/jpeg,image/webp],
limit: '10mb' })` is mounted **on this route only**. The global `express.json()` 100 kB limit is
untouched — it ignores non-JSON content types, so an `image/*` body passes through it and is
parsed here into a Buffer.

**Accept policy — reject, never crop, never pad.** Cards are 1200×655 (~1.83:1); an upload is
rejected (`image_out_of_spec`) unless both hold: **aspect `width/height` ∈ [1.6, 2.1]** and
**`max(width, height) ≥ 1200`**. The message states the actual dimensions/aspect and which rule
failed (both, if both), so the CMS can show something actionable. A conforming file is stored via
the shared `uploadImage` helper (WebP, ≤1200 long edge, `illustrations/sub-segment-{id}/{imageId}.webp`).

**Stamping.** `uploaded_by` is taken from the **verified JWT (`req.user.id`), never the body**
(same rule as `content_approvals`). The three provenance fields
(`final_prompt`/`image_prompt`/`image_generator_name`) plus `scene` are NULL — allowed by the
migration's CHECK (`source<>'generated'`). On a post-upload failure the stored object is removed so
no orphan file or `image_assets` row is left.

**What the upload costs the card's review — CHANGED BY SLICE A1 (migration 129).** It used to send
the card to `'draft'`, spending its editorial review as well as its clinical one. Now
(`applyCandidateArrival`, `src/lib/cardReview.ts`):
- the card **already has an approved image** → **nothing moves.** The live picture is still the
  approved one, so a published lesson stays `published_reviewed` and openable.
- **no approved image**, card `clinically_approved` → drops to **`editorial_reviewed`**. The TEXT
  approval survives; only the clinical/visual sign-off is spent.
- a `draft` or `editorial_reviewed` card → **nothing moves** (nothing left to lose).

`approval_reset` keeps its exact meaning — *"did this cost an approval"* — so it is now **`false`
for a replacement candidate** where it used to be `true`. It is still a boolean and still the only
approval field this route returns (no `approval_reset_detail`).

**And the lesson is still held back until the picture is dealt with**, by the gate rather than by a
reset: `recompute_seg_status` (129) refuses `'complete'` while any card has **no approved image but
does have a candidate**. Approving the candidate, or rejecting it
(`POST /content-images/:id/reject`), re-opens the gate; a rejected or superseded row never blocks.
The re-derivation is fired by a recompute-only trigger on `content_images`, so it happens however
the image arrived — job, route or CMS-direct.

---

## 2. Content / lesson / quiz endpoints — DELIVERED

All flows below run through the same `POST /jobs` async-job pattern as images.
The backend reads prompts and model parameters from the DB (`prompts` +
`prompt_blocks` tables) — **the CMS sends references, not prompt text.**

### Job types in use
```ts
type JobType =
  | 'generate_sub_segment_image'  // §1a
  | 'generate_lessons'            // §2a
  | 'generate_segment_content'    // §2b
  | 'regen_segment_content'       // §2c
  | 'generate_quiz'               // §2d
  | 'generate_questionnaire'      // §2e
  | 'generate_track_content'      // §2f
  | 'generate_track_images'       // §2g
  | 'generate_track_intro'        // §16
  | 'generate_track_intros'       // §16
  | 'review_lesson'               // §2k
  | 'derive_facts'                // §8d (financial only)
  | 'seed_facts';                 // §8e (financial only, demo personas)
```

---

### 2a. Generate lesson stubs — DELIVERED
```
POST /jobs
Authorization: Bearer <jwt>
Body: {
  type: "generate_lessons",
  input: {
    track_id: string,         // required — track name + description read from `tracks`
    min_child_age: number,    // required — developmental window lower bound (months)
    max_child_age: number,    // required — developmental window upper bound (months)
    max_lessons: number,      // required — HARD CAP, not a target (>= 1). See below.
    additional_info?: string, // optional — author instructions (authoritative override)
    created_by?: string       // optional — user email/id stamped on inserted rows
  }
}
→ 202 { job_id: string }
```
**ACTIVITY TRACKS (A1/A2, migration 142).** When `tracks.is_activity_track` is true, this job
reads `prompt_type = 'activity_set'` instead of `'lesson'` — **the same stub output schema**, so
the request, the response and every downstream step are unchanged — and every inserted row is
stamped `lessons.kind = 'activity'`. The TRACK decides the kind: the output schema has no `kind`
field and deliberately never gets one, so no model and no caller can set it. `jobs.result` reports
both choices as `prompt_type` and `kind`. A domain that has flagged a track but not seeded its
prompt fails the job with **`no activity_set prompt for this domain: … Seed one for this
deployment, or clear tracks.is_activity_track.`** — seeding `activity_set` is a separate
per-domain step, so there is no fallback to the lesson prompt. `activity_set` must be its own
prompt_type rather than a second active `lesson` row: the loader is `.single()`, so two active rows
of one type fail every run instead of picking one. **The `coverage_audit` job reads the same row on
a flagged track** (§2m, 2026-12-05) — so one seeded `activity_set` row serves both generation
doors, and the CMS's door is the audit.

System prompt + output schema + model/params are composed from the DB `prompts`
row (`prompt_type = 'lesson'`, or `'activity_set'` on an activity track; `is_active = true`) —
NOT a source file. The
runtime user message supplies only data under bare section headers: TRACK
(name/description/developmental window), AVAILABLE TOPICS (the `topics.name` set,
injected verbatim), EXISTING LESSONS IN THIS TRACK (framed as "already covered —
enumerate only missing topics"), and AUTHOR INSTRUCTIONS (only when `additional_info`
is non-empty). **`max_lessons` is deliberately NOT shown to the model** — it is
coverage-driven and cap-blind (an anchored "maximum: N" makes a model self-limit no
matter the instruction); the cap is enforced only in code.

**Coverage-driven count (migration 028): `max_lessons` is a CAP, not a target.**
The model enumerates the DISTINCT topics the track needs (each with a one-sentence
`coverage_rationale` — existence justification, same discipline as `band_rationale`)
and emits one lesson per topic; the count EMERGES from coverage — it does not pad
toward the cap (a narrow track yields few lessons, by design). GAP-FILL: existing
lessons are treated as already covered, so a re-run enumerates only the missing
topics (empty track → full coverage; half-filled → the gaps; nothing missing →
empty set). The **cap is enforced in code, not prompt-trust**: if the model returns
more than `max_lessons`, the least-essential (highest priority values) are dropped
and surfaced (`coverage_truncated` / `topics_dropped`) so the human knows the track
wanted more than the cap allowed — a signal to re-run with a higher cap, not a
silent trim. Each lesson carries the nine-field stub contract (name, `internal_name`,
description, topic, min/max child age, priority, `band_rationale`, `safety_sensitive`).
`internal_name` is the curator's searchable catalog handle (vs the parent-facing
`lesson_name`); when author instructions supply a source title it goes VERBATIM into
`internal_name` and `lesson_name` is the rewrite, else it is AI-descriptive (migrations
0008 prompt / 047 RPC; the RPC coalesces absent/empty → `lesson_name`). The model
returns a `topic` NAME per lesson, resolved to `topic_id` via a normalized
(case-insensitive, trimmed) lookup against `topics.name`. **Any unresolved topic
fails the whole job before insert** (no partial write) — surfaced as an error naming
the offending lesson(s) and topic string(s).

**Writes directly to `lessons`** (not returned for the frontend to commit), via
the `create_lessons_with_segments` transaction: all lessons + their segments
commit atomically, or none do. Also creates one `segments` row per lesson
(1:1 lesson:segment model).

`jobs.result` on success:
```json
{
  "lessons_inserted": 5,
  "segments_inserted": 5,
  "lesson_ids": ["uuid", ...],
  "coverage_truncated": false,   // true = the model wanted MORE than max_lessons
  "topics_dropped": [],          // when truncated: names of the dropped (least-essential) lessons
  "lessons": [
    {
      "id": "uuid", "lesson_name": "...", "priority": 110,
      "topic": "feeding", "band_rationale": "...", "safety_sensitive": true,
      "coverage_rationale": "why this topic belongs, distinct from the others"
    }
  ],
  "author_instructions_used": false,
  "model": "gpt-4o-2024-08-06"
}
```

---

### 2a-imp. Import a track from a spreadsheet — DELIVERED (migration 134)

Admin JWT (`/tracks` is mounted behind the same `jwtAuthMiddleware` gate as `/lessons`).
SYNCHRONOUS and LLM-free: it writes rows, nothing more. Titles, content and images all come
afterwards, in that order.

Michelle keeps her curriculum in a spreadsheet, one sheet per track. **The CMS parses the
`.xlsx` client-side and sends the parsed rows — the file never reaches this service and is
never stored.**

```
POST /tracks/import
Authorization: Bearer <admin jwt>
Body: {
  dry_run?: boolean,              // default false
  track: { id: string }                       // EXACTLY one: add to, or create
       | { name: string, is_activity_track?: boolean },
  test_group?: "live" | "mem" | "mdm",        // ABSENT = the CURRENT catalog mode's group
  generate_titles?: boolean,      // default TRUE — see 2a-tit
  topic_name: string,             // ONE topic for the whole sheet, by NAME
  lessons: [{
    internal_name: string,        // the sheet's Short Title — THE STABLE KEY
    min_age_months: number,       // integer >= 0; floor(onset_weeks / 4.345), computed CMS-side
    priority: number,             // positive integer; 300 + 20 x row index
    curator_note?: string         // the source stamp: file, sheet, row, and the original WEEKS
  }]
}
→ 200 { ok, track: {...}, topic, lessons_created, lessons_existing, lessons, exists,
        lessons_before: { live, archived }, created, exists_matched, lessons_after: { live },
        titles_job_id, titles_job_skipped }
```

**THE COUNT BLOCK (migration 141).** Every import response carries it, dry run and real run
alike, so "what did this do to the track" needs no second query:

| field | meaning |
|---|---|
| `lessons_before` | `{ live, archived }` for the target track, BEFORE this import. A track being created is `{ live: 0, archived: 0 }` |
| `created` | lessons written. On a dry run, what WOULD be written |
| `exists_matched` | rows matched to an existing lesson and skipped |
| `lessons_after` | `{ live }` afterwards. **On a dry run this is the PREDICTION** the real run is expected to report |

`lessons_after.live` is `lessons_before.live + created`: an import never revives an archived row
and never touches a matched one, so neither moves the live count. The dry run and the real run
compute it with ONE function (`importLessonCounts`), because a preview that promises a number the
run then contradicts is the bug a preview exists to prevent.

**⚠ `exists_matched`, not `exists`.** `exists` is the pre-existing ARRAY of
`{ internal_name, lesson_id }` and keeps its name and meaning — responses only grow. The new
field is the COUNT. (`lessons_created` / `lessons_existing` and the dry run's `would_create` /
`already_exists` are also unchanged; `created` / `exists_matched` duplicate them deliberately so
the block reads as one unit.)

On the real run the block is recomputed from what the RPC actually did, not from the plan:
`created` is `result.created`, which can be LOWER than the plan when 062's insert-or-select finds
a row the plan did not match (a `lesson_name` collision on 061's index) — those land in
`exists_matched`.

**What a row becomes:**

| column | value |
|---|---|
| `internal_name` | the Short Title, **verbatim and never rewritten** |
| `lesson_name` | the same string, as a **placeholder** for the titles job |
| `description` | **NULL** — the titles job writes it |
| `min_child_age` | the caller's months |
| `max_child_age` | **999**, the catalog's "no max" sentinel |
| `priority` | the caller's value |
| `topic_id` | the sheet's one topic, resolved from `topic_name` |
| `curator_note` | the caller's source stamp |
| `track_id` | **always explicit** |
| `kind` | **from the track**, never from the payload: `'activity'` if `tracks.is_activity_track`, else `'lesson'` |

**ACTIVITY TRACKS (A1, migration 142).** `track.is_activity_track` is accepted ONLY on the
`{ name }` form — the track this import CREATES. On the `{ id }` form it is **refused**
(`422 validation_failed`, field `track.is_activity_track`) rather than silently ignored: an
existing track's flag is the CMS's to set, and 142's trigger refuses to change it once the track
has lessons. Omitted, a created track is an ordinary lesson track (the column's default). Either
way every row this import writes is stamped `kind` from the track, so an import can never mix
kinds inside a track. A non-boolean value is `422` with the same field.

**⚠ `internal_name` is the key, not `lesson_name`** (migration 134's unique index on
`(track_id, internal_name) WHERE internal_name IS NOT NULL AND archived_at IS NULL`). The
import writes the Short Title into `lesson_name` only as a placeholder and the titles job
**rewrites it**, so `lesson_name` cannot identify a row across imports — a second import of the
same sheet would create a full set of duplicates. `internal_name` never changes, so it can.
Archived rows are exempt (invariant 9): an archived lesson does not hold its handle, so its
sheet row is re-importable.

**⚠ THE KEY IS NORMALISED (migration 141, and it is why a re-import once duplicated a whole
track).** Matching the RAW string was not enough: a Short Title differing only in case, in
internal spacing, or in which apostrophe Excel autocorrected it to was a DIFFERENT key, so it
missed the existence check AND slipped past 134's index, and the duplicate was silent. The
comparison now folds, in this order:

1. quote and apostrophe variants (`’ ‘ ‛ ′ \``→ `'`, `“ ” „ ″` → `"`) and **NBSP** → space;
2. trim, then collapse every internal whitespace run to one space;
3. lowercase.

So `Tummy Time`, `tummy  time`, `TUMMY TIME` and `Tummy<NBSP>Time’s` vs `Tummy Time's` are ONE
handle. What is **stored** is steps 1–2 with **case preserved** (the curator's capitalisation is
theirs); what is **compared** adds step 3. The same key is used by the existence check, by the
within-sheet duplicate refusal, and by 141's unique index
`lessons_track_internal_name_norm_uq` — one function, three users, so they cannot disagree
about what "already there" means. Definition: `internalNameKey` in `src/lib/importNormalise.ts`,
mirrored character-for-character by the index's SQL expression.

**141 is ADDITIVE to 134**, which still exists and enforces a strict subset. Whichever index
fires, the caller sees the same answer (`src/lib/importConflicts.ts` maps both names).

**⚠ `lessons.track_id` is nullable with a DEFAULT of the *New Parents* uuid.** A row that omits
it lands in a real, wrong track with no error. The import always sends it explicitly, and the
shared `LessonStubRow` type makes it non-optional so no future caller can forget.

**Refusals, all before anything is written:**

| | |
|---|---|
| **400 `invalid_import`** | **every** problem at once — a sheet that fails one row at a time is a bad afternoon. Covers: `track` not exactly one of `{id}`/`{name}`; missing `topic_name`; empty `lessons`; a blank `internal_name`; a **duplicate `internal_name` within the sheet** (case- and space-insensitive — the RPC's `DISTINCT ON` would otherwise collapse them silently and lose a lesson); a non-integer or negative `min_age_months`; a non-positive or non-integer `priority` |
| **409 `track_exists`** | `{name}` was given and a track of that name **in the TARGET group still holds it** — see the rule and the response shape below. Not a silent merge: two sheets with one name would interleave with no way to tell which rows came from where. Scoped to the target group on purpose — the archived **legacy** tracks of the same names (`Gross Motor \| Typical Dev` and friends) are untouched, and a name existing there is not a conflict, because under migration 128 each group has its own tracks |
| **422 `unresolved_topic`** | `topic_name` is outside the 12-row `topics` vocabulary. Shared resolver and shared message with `/lessons/coverage-accept` and `generate_lessons` (`src/lib/lessonStubs.ts`) |
| **404 `not_found`** | `{id}` is not a track |
| **409 `track_exists` with `raced: true`** | the DOUBLE-CLICK RACE (migration 141). The clash check runs in its own statement, so two imports can both pass it and both insert; `tracks_name_group_active_uq` makes the second insert fail instead of creating a second track. The loser gets the SAME structured body as the polite path — `existing_track_id`, `existing_track_name`, `existing_track_state` — plus `raced: true`, so a race and a sequential retry are handled by one CMS branch |

**Idempotent.** A row whose `(track, internal_name)` is already live is reported in `exists` and
**left untouched** — never updated, never duplicated. Re-importing an unchanged sheet creates
nothing and returns `lessons_created: 0` with a note, not an error.

**THE TARGET GROUP (corrected 2026-12-01 — imports are no longer pinned to `'mem'`).**
`test_group` is optional; absent, the import uses **the group of the current catalog mode**.
The response and the dry run both echo the group used and `test_group_source`
(`"requested"` | `"current_catalog_mode"`), so a preview can say *"into Michelle mode, because
that is the current mode"* rather than leaving the user to infer it.

**`'legacy'` is refused** (`400 invalid_import`): `tracks_mode_archived_not_legacy` (128) forbids
a legacy track from ever being switcher-archived, so a curriculum imported there could never be
brought back by switching, and anything hosted on it would be confined to legacy by the
same-group rule. The allow-list is `live | mem | mdm`, in `IMPORT_GROUPS`.

If the mode cannot be read and no group was named, the import refuses with
**`500 catalog_mode_unavailable`** and asks for an explicit `test_group` — it never guesses a
group. The mode is read even when a group WAS named, so the response can still report whether
the track will land visible.

The clash check and the hidden-by-mode prediction are both scoped to the **target** group, not
to `'mem'`.

**⚠ WHICH EXISTING TRACK BLOCKS THE NAME (corrected 2026-12-01).** A same-name track in the TARGET group
blocks it **unless it was MANUALLY archived** (`archived_at IS NOT NULL AND mode_archived =
false`) — a human shelved it, so reusing the name is a deliberate act. A track **hidden by the
catalog mode** (`mode_archived = true`, migration 128) **DOES block it**: it carries an
`archived_at` that the mode switch set, but it is still a real track that returns the moment
someone switches to its group. The first version filtered on `archived_at IS NULL`, which made
a mode-hidden track invisible to the check — so an import run in Live or Michelle mode created a
**second, hidden copy** of a track that already existed, with the sheet's lessons split across
the two and nothing to show it. The rule is `nameClash` in `src/lib/trackImport.ts`, pure and
unit-tested, and it draws the same `archived_at` / `mode_archived` distinction as
`trackExcludedFromBatch`.

The refusal is STRUCTURED, so the CMS can offer "add to it" without parsing prose — the house
`{ error: { code, message } }` envelope, with the ids riding inside it:

```
→ 409 { error: {
    code: "track_exists",
    message: "A 'mem' track named \"Gross Motor | Typical Dev\" is hidden by the current catalog
              mode (it comes back with a switch, so its name is still taken) (3e2203cc…).
              Re-send with track: { id: \"3e2203cc…\" } to add these lessons to it.",
    existing_track_id: "3e2203cc…",
    existing_track_name: "Gross Motor | Typical Dev",
    existing_track_state: "hidden_by_mode" | "live"
  } }
```

**`dry_run: true`** runs the identical validation and the identical plan, writes nothing, and
returns `would_create` / `already_exists` plus every row as it would be written (including the
computed ages and the stamp) — what the CMS preview renders before the user confirms.

Its `track` block differs by what the run would do:

```
// adding to an existing track
track: { action: "add_to_existing", id, name,
         test_group, test_group_source, current_catalog_mode,
         archived: boolean, hidden_by_mode: boolean }

// creating one
track: { action: "create", id: null, name,
         test_group, test_group_source: "requested" | "current_catalog_mode",
         current_catalog_mode: "live" | "mem" | "mdm" | null,
         would_be_hidden_by_mode: boolean | null }
```

**TITLES ARE ENQUEUED AUTOMATICALLY** unless `generate_titles: false`. After a REAL import
that created ≥ 1 lesson, the route starts `generate_lesson_titles { track_id }` (§2a-tit) and
returns its `titles_job_id`. An imported lesson is unusable until it has a title and a
description, so the common case does not need a second deliberate action.

| `titles_job_id` | `titles_job_skipped` | when |
|---|---|---|
| the job id | `null` | a real import created at least one lesson |
| `null` | `dry_run` | a preview — the dry run also returns `would_generate_titles` |
| `null` | `nothing_created` | every row was already in the track |
| `null` | `disabled` | `generate_titles: false` |
| `null` | `enqueue_failed` | the lessons committed but the job row did not — `titles_job_error` carries why |
| `null` | `pipeline_in_progress` | a `pipeline` was asked for but the track already has a **queued or running** one (migration 141) — `blocking_pipeline_job_id` names it and `titles_job_error` says so. **The lessons WERE imported**; only the pipeline did not start |

**Ordering and failure, both deliberate.** The job is started **only after the lessons have
committed**: it reads the track's untitled lessons, so starting it earlier would race its own
input and title nothing. And **a failure to enqueue never fails the import** — the lessons are
already written and correct, so losing them over a job row would be absurd. It is reported
instead, and the CMS's Generate-titles button is the same call.

**`would_be_hidden_by_mode` is the one a preview must not omit.** The `BEFORE INSERT` trigger
`tracks_mode_insert_default` (128) archives a track whose group is not the current catalog
mode, so a `'mem'` track created while the mode is `'live'` is **born invisible** (and vice versa). A preview
silent on that would promise a visible track and deliver a hidden one. A mode that cannot be
read reports **`null`** — "unknown", never "visible".

**Creating the track:** the target group, `created_by` from the verified JWT, and
**everything else left to the column defaults** (`weight` 30, `priority` 100, `description` and
`track_type` NULL). It mirrors the CMS's own create path (moosii-cms `src/data/tracks.ts`)
except that it does not invent a `track_type` — that column is free text already holding
`Type4` and `type1`, so the CMS can set it on the track screen.

**⚠ `archived_at` / `mode_archived` are NEVER written here.** The `BEFORE INSERT` trigger
`tracks_mode_insert_default` (migration 128) decides: a track whose group is not the **current
catalog mode** is born archived with `mode_archived = true`, exactly as a mode switch would
have left it. So when the target group is not the current mode, the new track arrives **hidden** — which is
correct, and which the response states as `track.hidden_by_mode` rather than leaving the CMS to
report a successful import of a track the user cannot see.

**⚠ ONE NON-ATOMIC SEAM.** The lessons are one transaction (the shared
`create_lessons_with_segments` RPC); the track `INSERT` is a separate one, because supabase-js
has no cross-statement transaction — the same constraint behind migrations 068/132/133. If the
lesson insert fails on a run that just created the track, the route **deletes the track again**
(it is brand new, has no lessons, and nothing can reference it yet) and says so in the error. A
true single transaction would need one more SQL function; it is not in this slice.

---

### 2a-tit. Generate lesson titles — DELIVERED (prompt 0011)

```
POST /jobs   { type: "generate_lesson_titles", input: { track_id, internal_names?: string[] } }
→ 202 { job_id }
```

Gives a freshly imported track's lessons their **parent-facing title and description**, in ONE
call for the whole track.

**Why one call:** the titles have to work as a set. Sixteen independently-generated titles
repeat each other's openings and their descriptions overlap, because none knows what the others
cover.

**Why it is a prerequisite, not a polish step:** the content batch's entire topical brief is
`Lesson title:` and `Description:` (`src/lib/contentContext.ts:13-27`). Without this step §2f
would generate a lesson's cards from the words "Midline Breakthrough" and nothing else.

**SCOPE** — the lessons it will touch, and nothing else:
`archived_at IS NULL` · `is_published = false` · **`description IS NULL`** (the import's marker
— only the import writes NULL there) · **`lesson_name = internal_name`** (belt and braces: a
lesson someone has already titled by hand is left alone even if its description is still
empty). `internal_names` narrows it further, for a per-lesson retry. Nothing in scope → `0`
titled and a note, not an error.

**⚠ IT WRITES THREE PLACES.** `create_lessons_with_segments` **copies** the lesson's name and
description onto its segment at creation, and the content prompt reads the **segment's**
(`generateSegmentContent.ts:280-284`). So the job updates `lessons.lesson_name`,
`lessons.description`, **and** `segments.segment_name` + `segments.description`. The segment
*name* matters as much as the description: the prompt adds a `Lesson part:` line only when the
segment name differs from the lesson title, so leaving the old Short Title there would put a
spurious "Lesson part: Midline Breakthrough" into every card prompt for that lesson.

**⚠ THE REPLY IS KEYED BY A SHORT ID, NOT BY THE NAME (fixed 2026-12-01, migration 0012).**
The first version printed each lesson as `- <internal_name> (from N months)` and asked the model
to echo the name back as the key. A real run **failed all 3 attempts** because the model returned
`"Reflexive Movements (primitive reflexes) (from 0 months)"` — it had copied the age label into
the key, and nothing in that line said where the name ended. An earlier run on the same sheet
had succeeded, so the fault was intermittent.

The user message now carries a JSON list of `{ id, internal_name, age_months }` — the name and
the age are separate fields, so there is no adjacency to copy — and the ids are `L1..Ln` in
priority order. The schema returns `{ id, lesson_name, description }`, and the handler maps ids
back to lessons by construction.

**Validation** (`src/lib/lessonTitles.ts`, pure and unit-tested) reuses the house retry
(`MAX_GEN_ATTEMPTS = 3`): one entry per requested **id** — no unknown ids, none missing, none
twice; title 8–90 chars and description 40–400; a title that merely repeats that lesson's
shorthand is refused (the step would have done nothing); and **no two titles alike within the
track**. An id that is not in the requested set is **REFUSED, never fuzzy-matched**, even when
it is the lesson's exact shorthand: a title silently written onto the wrong lesson is far worse
than a failed job, and a failure is loud and re-runnable.

**Writes are per lesson and deliberately NOT one transaction:** a failure part-way leaves the
earlier lessons correctly titled rather than rolling good work back, and a re-run picks up
exactly those still untitled, because the scope is `description IS NULL`. `jobs.result` carries
`titled[]` and `failures[]`.

Prompt is DB-composed, `prompt_type = 'lesson_titles'` (**migration 0011, MOOSII ONLY** —
financial imports no curriculum). Provider from `QUESTIONNAIRE_WRITER`. Provenance logs against
`related_entity_type = 'track'` (added for this job: the call is track-scoped, so no single
lesson is the entity).

---

### 2a-pipe. The track pipeline — DELIVERED (migration 136)

Runs **titles → content → images** for one track, in order, automatically. Each stage is the
**existing job**, run through the existing handler; the pipeline owns only the decisions between
them.

```
POST /jobs   { type: "track_pipeline",
               input: { track_id, pipeline?, stages?, tone_id?, quizzes?,
                        only_editorially_approved?, estimate? } }
→ 202 { job_id }
```

| `pipeline` | stages |
|---|---|
| `titles` | titles |
| `titles_content` | titles → content |
| `full` (default) | titles → content → images |

`stages` is set by a **resume** to start part-way; absent, the whole pipeline runs. `tone_id` is
**required** when the content stage is included and is refused up front — discovering it three
minutes into the titles stage would waste a stage.

**⚠ `409 pipeline_in_progress` (migration 141, new).** ONE active pipeline per track. A second
`track_pipeline` for a `track_id` that already has a `queued` or `running` one is refused **before
the job row exists**, and the refusal names the job that holds it:

```
→ 409 { error: { code: "pipeline_in_progress", message,
                 track_id, pipeline_job_id, pipeline_job_status } }
```

Enforced at **two depths**, deliberately: the precondition (`src/lib/jobPreconditions.ts`) answers
the common case with the blocker's id, and 141's partial unique index
`jobs_one_active_pipeline_per_track_uq` catches the microseconds between two simultaneous enqueues
— that genuine race is mapped to the **same code and the same shape**, so a caller never sees a
500. A pipeline job with **no `track_id`** is not constrained (NULLs do not conflict), and another
job type on the same track is unaffected: the index is scoped to `type = 'track_pipeline'`.

**How it runs the stages.** Per stage: `createJob` of the existing type → `await runJob(child)` →
**read the child row back**. Two facts about `runJob` shape this: it **never throws** (it catches
and writes `failed`), so an outcome must be read rather than caught; and it sets `running`
itself. Because each stage is a real `jobs` row it keeps its own result, its own heartbeat (135)
and its own stop flag (136) — so a stage can be inspected, stopped or re-run on its own, and no
batch logic is reimplemented.

**THE THREE RULES** (`src/jobs/pipelineStages.ts`, pure and unit-tested):

| stage | rule | why |
|---|---|---|
| **titles** | must FULLY succeed, else stop | a lesson with no title and no description gives the content batch the words "Midline Breakthrough" and nothing else (`contentContext.ts`), so continuing produces confidently wrong content for exactly the lessons that failed. **Nothing to title is not a failure** — a re-run after a good pass titles zero |
| **content** | **total** failure stops; **partial** failure continues | one segment's model call failing is ordinary and the lessons that worked deserve their images. Zero successes is systemic — a bad tone, a dead provider — and an image batch over nothing would hide it |
| **images** | best effort, and last | nothing follows it, and the batch already skips lessons with no cards, so a failure costs no downstream work |

A child that ended `stopped` stops the pipeline at that stage, whatever the stage's own rule. An
**unexpected** child status is treated as a failure rather than advanced past.

The parent writes `result.stages` as each stage starts and ends, so one row answers "where is
it". `jobs.result` carries `{ track_id, track_name, pipeline, state, stages[], stopped_before }`.

---

**`GET /jobs/:id/pipeline`** — the live status payload the CMS polls. `400 not_a_pipeline` for a
job of another type; `404 not_found` otherwise.

It exists because of one thing the CMS cannot compute: live **calls and tokens** come from
`ai_generation_log`, which is RLS-on with **no policy** — backend-only, and must stay so (it
holds full prompts and responses). Everything else it assembles from rows the CMS could read:

- the parent's `result.stages` — stage states, reasons, child ids
- each **child's live `result`** — both batches write progress as units complete
  (`writeProgress`), so `done` / `failed` / `total` / `current_unit` are current, not final
- **`track_now`** — counts derived from the track itself (lessons, titled, segments, segments
  with content, cards with an image), independent of what any job reported. A child's result can
  be stale if its process was killed; these cannot be
- `calls` and `tokens` per stage, summed from `ai_generation_log` by `correlation_id` (= the
  child job's id, the convention every handler follows)
- `estimate` — whatever the import recorded, so "so far vs estimate" is one subtraction; `null`
  on a pipeline started another way, never a guess
- `resume_from` — the stage a resume would start at

**THE FULL STATUS PAYLOAD.** Every field, so nobody has to read `src/routes/pipeline.ts` again:

```jsonc
{
  "pipeline_job_id": "uuid",
  "track_id": "uuid",
  "track_name": "Gross Motor | Typical Dev",
  "pipeline": "titles" | "titles_content" | "full" | null,

  // `state` is the PIPELINE's view while it runs (from result.stages) and the job's own status
  // once it is over. `job_status` is always the raw jobs.status, including 'stopped' (136).
  "state": "running" | "succeeded" | "failed" | "stopped",
  "job_status": "queued" | "running" | "succeeded" | "failed" | "stopped",

  "created_at": "…", "started_at": "…", "finished_at": "…" | null,
  "elapsed_seconds": 214,                 // to finished_at, or to NOW while running
  "heartbeat_at": "…",                    // migration 135 — proof it is alive, not just 'running'
  "stop_requested_at": "…" | null,        // migration 136
  "stopped_before": "content" | null,     // a stage that never started because of a stop
  "resumed_from": "uuid" | null,          // the job this one resumed
  "resume_from": "content" | null,        // the stage a resume WOULD start at; null = all done

  "stages": [{
    "stage": "titles" | "content" | "images",
    "state": "waiting" | "running" | "done" | "failed" | "stopped" | "skipped",
    "job_id": "uuid" | null,
    "job_status": "…" | null,             // the CHILD job's raw status
    "started_at": "…" | null, "finished_at": "…" | null,
    "elapsed_seconds": 202 | null,

    // TITLES carries its own two counts; CONTENT and IMAGES carry the batch shape. Both are
    // read from the child's LIVE result — the two batches write progress after every unit, so
    // these are current, not final.
    "items": { "titled": 16, "failed": 0 }
          // | { "planned": 16, "done": 7, "failed": 1,
          //     "current_unit": "content:9f2e…", "skipped_by_reason": { … } }

    "calls": 8,                           // ai_generation_log by correlation_id = job_id
    "tokens": 9480,

    // PER-ITEM FAILURES, one shape for every stage: the batches report errors[{unit,message}]
    // and the titles job reports failures[{internal_name,error}], both normalised to this.
    "failures": [{ "item": "content:c4e2…", "message": "LLM stopped with finish_reason=\\"length\\"" }],

    "reason": "…" | null                  // why this stage ended the pipeline, when it did
  }],

  "totals": { "ai_calls": 9, "tokens_total": 11860 },

  // What the import recorded at enqueue time, so "so far vs estimate" is one subtraction.
  // null on a pipeline started any other way — never a guess.
  "estimate": { … } | null,

  // Counts derived from the TRACK ITSELF, not from any job. A child's result can be stale if
  // its process was killed; the track cannot be.
  "track_now": {
    "lessons": 16, "lessons_titled": 16,
    "segments": 16, "segments_with_content": 7, "cards_with_an_image": 0
  }
}
```

**THE ESTIMATE SHAPE** (`estimate` above, and `estimate` in the dry-run response):

```jsonc
{
  "pipeline": "full",
  "stages": ["titles", "content", "images"],
  "units": {
    "titles_calls": 1,        // ONE call per track, not one per lesson
    "content": 16,            // one segment per imported lesson
    "quiz": 16,               // 0 when quizzes are off
    "image": 119,             // ESTIMATED — see below
    "image_is_estimated": true
  },
  "ai_calls": 255,
  "tokens_in": 171000, "tokens_out": 72000, "tokens_total": 243000,
  "by_unit": {
    "content": { "units": 16, "ai_calls": 16, "tokens_total": 24896 },
    "quiz":    { "units": 16, "ai_calls": 16, "tokens_total": 20160 },
    "image":   { "units": 119, "ai_calls": 238, "tokens_total": 416619 },
    "titles":  { "units": 1,  "ai_calls": 1,  "tokens_total": 2380 }
  },
  "image_units_are_estimated": true,
  "complete": true,                 // false when a PLANNED unit kind has no logged history
  "missing_basis": [],              // which kinds those are
  "cards_per_segment": { "segments": 85, "avg": 7.42, "min": 4, "max": 10 },
  "basis": { "window_days": 90, "window_from": "…", "notes": [] }
}
```

**⚠ `complete` AND `missing_basis` EXIST BECAUSE A ZERO IS NOT A NUMBER.** An operation with no
logged calls averages to zero tokens, and a zero presented as a figure reads as *"this is
free"*. Any unit kind that is **planned but has no history** is named in `missing_basis` and
`complete` goes false, so a CMS can show "unknown" rather than "0".

That is not hypothetical: until 2026-12-01 the **titles stage was not in the estimate's
operation map at all**, so a `pipeline: 'titles'` dry run reported `tokens_total: 0` and a
`full` one was understated by one titles call. The cause was neither a cold cache nor a race —
`lesson_titles_generate` was simply absent from `OPERATION_FOR_UNIT`. It is counted now, and a
missing basis can no longer pass as a figure.

**Quizzes.** `quizzes` on the import defaults to **TRUE when the pipeline includes the content
stage** — an imported lesson is normally wanted with its quiz, and asking later means a second
batch over the same segments. Pass `quizzes: false` to opt out. The **content batch's own
default stays false**: this is the import's choice, passed explicitly, not a change to the
batch. The batch still never gives an **activity** a quiz (skip reason `activity`), so "lessons
only" needs nothing here. Quiz units are counted in the estimate; they do not change the image
estimate, since quizzes create no cards. The dry run reports `would_generate_quizzes`.

---

**`POST /jobs/:id/stop`** — requests a stop on the pipeline **and on its running child**. Both,
because the parent only checks between stages: a batch three minutes into its units would
otherwise run to completion before the parent noticed.

```
→ 200 { ok, job_id, stop_requested_at, already_requested, child_stopped: { job_id, stage, already } | null }
→ 409 not_running   // the job is already finished
```

**A stop finishes the UNIT IN FLIGHT and then ends.** Killing a unit mid-way is how a segment
ends up with half its cards or a storage object outlives its `content_images` row, and a unit is
seconds, so waiting for it costs nothing worth having. The stage then ends **`stopped`** with its
partial results intact and `stopped_remaining` saying how much was abandoned. Stopping is
**idempotent** — the first request wins, so `stop_requested_at` stays true.

**⚠ `'stopped'` IS A NEW JOB STATUS** (migration 136 widened `jobs_status_check` from four values
to five). A stopped run is not a failure: the units it never reached are not errors, they were
abandoned on purpose. Anything that branches on `jobs.status` must know the fifth value.

---

**`POST /jobs/:id/resume`** — starts a **NEW** `track_pipeline` from the first stage that did not
succeed.

```
→ 200 { ok, resumed_from, pipeline_job_id, stages: [...] }
→ 409 still_running | nothing_to_resume | pipeline_in_progress
```

`pipeline_in_progress` (migration 141) is the resume-shaped case of the one-active-pipeline rule:
the job being resumed is finished, but ANOTHER pipeline on the same track has since been started.
Same body as above — `track_id`, `pipeline_job_id`, `pipeline_job_status`. Stop and Resume
themselves are unaffected: a stopped run is `stopped`, not `queued`/`running`, so it never blocks
its own resume.

A new job rather than reviving the old one: the stopped run is the record of what happened. It is
cheap because **every stage is already resume-shaped** — titles scope out already-titled lessons,
content runs `fill_missing`, images skip approved slots — so re-running a stage that partly
succeeded costs only the work that is actually missing.

---

### `pipeline` on POST /tracks/import

```
POST /tracks/import { …, pipeline?: "titles" | "titles_content" | "full", tone_id?, quizzes? }
→ 200 { …, titles_job_id, titles_job_skipped, pipeline, pipeline_job_id }
```

**⚠ ABSENT MEANS TODAY'S BEHAVIOUR, EXACTLY.** The live CMS sends no `pipeline` and keeps getting
the standalone titles job and the same `titles_job_id` it reads now. The pipeline is **opt-in**
until the CMS asks for it in its own slice (Mark, 2026-12-01).

| sent | what runs | `titles_job_skipped` |
|---|---|---|
| no `pipeline` | the standalone titles job, as before | `null` (or `disabled` / `nothing_created` / `enqueue_failed`) |
| `pipeline` | the whole pipeline — **which runs the titles stage**, so the standalone job would be a duplicate | **`ran_in_pipeline`** |
| `pipeline`, but one is already active | **nothing** — 141's `jobs_one_active_pipeline_per_track_uq` refuses a second queued/running pipeline on the same track | **`pipeline_in_progress`** (+ `blocking_pipeline_job_id`) |

`400 invalid_import` for an unknown `pipeline`, for a `pipeline` that includes content with no
`tone_id`, and for a non-boolean `quizzes`. (The `quizzes` check was documented here but **not
implemented** until 2026-12-03 — `quizzes: "no"` fell through to `!== false` and quietly generated
quizzes. Sharing the rules with `POST /tracks/:id/pipeline` is what made it real.)

**`quizzes` defaults to TRUE when the pipeline includes the content stage** — see the estimate
section above for why, and for what the content batch's own default still is.

**The dry run estimates the WHOLE pipeline** (`estimate`, plus `would_run_pipeline`), from the
same measured basis the batch previews use — `ai_generation_log` averages over a stated window,
plus the live cards-per-segment multiplier. **Calls and tokens, never money:** there is no rate
card in this repo and a hard-coded price goes stale silently.

**⚠ THE IMAGE FIGURE IS AN ESTIMATE AND SAYS SO** (`image_units_are_estimated: true`). Image slots
are cards, and the cards do not exist until the content stage has run — how many a segment gets
is the model's decision. So it is lessons × the measured average. Reporting it as a count would
give the CMS a progress denominator that is fiction. With no measured average it is `0`, still
labelled an estimate.

The titles stage is **one call for the whole track**, so it is added on top of the per-unit
estimate rather than being a unit kind of its own.

---

### 2a-pipe2. Start a pipeline on an EXISTING track — DELIVERED (2026-12-03)

```
POST /tracks/:id/pipeline
  { pipeline: "titles" | "titles_content" | "full",
    tone_id?,                        // REQUIRED when the pipeline includes content
    quizzes?,                        // defaults TRUE when content runs
    only_editorially_approved?,      // passed through to the images stage
    dry_run? }
→ 202 { track, pipeline, stages, tone_id, quizzes, only_editorially_approved,
         live_lessons, pipeline_job_id, estimate }
→ 200 { dry_run: true, …, would_run_pipeline, would_generate_quizzes, estimate,
         pipeline_job_id: null }
```

**WHY, given `POST /tracks/import` already starts one.** Import's pipeline only ever runs on
lessons the import just created — a re-import that matched everything returns
`titles_job_skipped: "nothing_created"` and starts nothing. So a track whose lessons were already
in place (imported last week, or half-built and abandoned) had no way to be built out except three
separate job enqueues in the right order.

**It is the SAME job, handler and rules.** The route composes nothing of its own: the request is
validated by `pipelineRequestProblems` (`src/lib/pipelineRequest.ts`) — the import's own rules,
shared so the two entry points cannot drift — and then ONE `track_pipeline` is enqueued with the
same input shape import builds. `pipeline` is **required** here (absent means nothing on this
route, whereas on import it means "today's standalone titles job"); that is the single rule that
differs between them.

**SAFE TO RE-RUN, by construction.** Every stage is already scope-limited to work that is not
done — titles takes only lessons still `description IS NULL` with `lesson_name = internal_name`,
content runs `fill_missing`, images skip approved slots. So `full` on a finished track is a no-op
costing three cheap reads, not a regeneration.

| refusal | when |
|---|---|
| `400 invalid_pipeline_request` | missing or unknown `pipeline`; a content pipeline with no `tone_id`; a non-boolean `quizzes` / `dry_run` / `only_editorially_approved`. **Every problem at once**, with a count |
| `404 track_not_found` | no such track |
| `409 track_excluded` | the track is **manually** archived, or in the `legacy` group — every lesson under it is excluded from both batches (invariant 6), so the pipeline would plan nothing and *succeed*. A **mode-hidden** track (`mode_archived`) is NOT refused: it is another catalog's and stays buildable |
| `409 track_has_no_lessons` | no live lessons — the pipeline builds a track OUT, it does not populate an empty one. Import the sheet first |
| `409 pipeline_in_progress` | one is already queued or running (migration 141). Body carries `track_id`, `pipeline_job_id`, **`blocking_pipeline_job_id`** (same value, the name import's 200 uses) and `pipeline_job_status`. Checked before the insert AND mapped from 141's index for the genuine race, so the caller sees one answer |
| `500 enqueue_failed` | the job row could not be written for any other reason |

**⚠ THE DRY RUN USES THE REAL PLANNERS, not lessons × an average.** `planTrackContent`
(`fill_missing`) and `planTrackImages` — the same functions the jobs and
`GET /tracks/:id/plan-preview` call — plus `untitledLessonCount` for the titles scope. Import
*cannot* do this (its lessons do not exist yet), and on a half-built track the difference is the
whole point: a `full` run over 47 lessons where 40 already have content is **7** content units,
not 47. A figure of 47 would scare a user out of what is nearly a no-op.

`estimate.units` therefore reports:

| field | meaning |
|---|---|
| `titles_calls` | **1 or 0** — one call for the whole track, and **0** when nothing is in the titles scope (the stage then reports "No untitled lessons on this track" and makes no AI call) |
| `content`, `quiz` | exact planner counts. `quiz` is the planner's answer to `quizzes`, not a second application of the flag |
| `image_known` | image slots the image planner can see **today** (their cards exist) |
| `image_projected` | content units × the measured cards-per-segment average — cards THIS run will write, which cannot be counted yet. `0` when there is no measured average, rather than a figure that reads as free |
| `image` | `image_known + image_projected`; `image_units_are_estimated` stays **true** because half of it is |

#### `estimate.skipped` — the exact shape

```json
"skipped": {
  "titles":  { "nothing_in_scope": true },
  "content": { "by_reason": { "published": 6, "archived": 6, "approved_images": 6,
                              "approved_content": 0, "resume": 0, "no_content": 0,
                              "activity": 0, "not_editorially_approved": 0,
                              "content_failed": 0 },
               "approved": 6 },
  "images":  { "by_reason": { "published": 17, "archived": 16, "approved_images": 0,
                              "approved_content": 0, "resume": 0, "no_content": 0,
                              "activity": 0, "not_editorially_approved": 0,
                              "content_failed": 0 } }
}
```

Real output, Moosii track `2076eb8c` ("New Parents", mode-hidden so the route accepts it),
2026-12-03, `pipeline: "full"`, read-only.

**One key per stage, named exactly as the stages are named everywhere else** — `titles`,
`content`, `images` (`stagesFor`, § 2a-pipe). **A key is present only when its stage is in the
pipeline:** `titles` → `titles` alone; `titles_content` → `titles` + `content`; `full` → all three.
Absent is not the same as zero — it means that stage is not running.

| key | type | meaning |
|---|---|---|
| `titles.nothing_in_scope` | **boolean**, not a tally | `true` when no lesson is in the titles scope, so the stage makes no AI call. The titles stage is one call for the whole track, so a per-reason breakdown would have nothing to break down |
| `content.by_reason` | `Record<SkipReason, number>` | counts of **units** the content planner refused |
| `content.approved` | number | `approved_content + approved_images` — a convenience sum of two keys already in `by_reason`, nothing new |
| `images.by_reason` | `Record<SkipReason, number>` | counts of **image slots** the image planner refused |

`by_reason` **always carries all nine reasons, zeros explicit** (`tallySkips`,
`src/lib/approvalSafety.ts`), so a reader never has to distinguish "0" from "absent". The nine:
`published`, `archived`, `approved_images`, `approved_content`, `resume`, `no_content`,
`activity`, `not_editorially_approved`, `content_failed`.

**⚠ THE NUMBERS ARE UNITS, NOT LESSONS.** Content counts one unit per segment per kind, so three
published lessons with quizzes on are `published: 6` (3 content + 3 quiz). Images count one per
**card**, so the same three lessons are `published: 17`. A "N lessons" line built from these will
over-report.

**⚠ "ALREADY DONE" IS NOT IN `by_reason`.** In `fill_missing` a segment that already has content
is `{ plan: false, skip: null }` — neither planned nor counted as a skip
(`contentSkipReason`, `src/lib/approvalSafety.ts:212`); an image slot that already has an image is
the same (`imageSkipReason`, `:276`). So on an ordinary half-built track `by_reason` is **all
zeros** while most lessons were left untouched — verified on Moosii `34d08003`
("Feeding: Bottle Feeding") 2026-12-03: 6 live lessons, 4 already with content, and the dry run
returns `units.content: 2` with every `by_reason` count at `0`.

What `skipped` answers is "what did the planner REFUSE, and why" — published, archived,
approval-protected — and nothing else. **The "left alone" figure lives in `estimate.lessons`
instead** (next), added 2026-12-03 for exactly this reason.

#### `estimate.lessons` — per stage, counted in LESSONS (2026-12-03)

```json
"lessons": {
  "titles":  { "lessons_in_track": 6, "lessons_planned": 0,
               "lessons_already_done": 6, "lessons_refused": 0 },
  "content": { "lessons_in_track": 6, "lessons_planned": 2,
               "lessons_already_done": 4, "lessons_refused": 0 },
  "images":  { "lessons_in_track": 6, "lessons_planned": 3,
               "lessons_already_done": 1, "lessons_refused": 0 }
}
```

Real output, Moosii `34d08003` ("Feeding: Bottle Feeding") — 6 live lessons, 4 already with
content — 2026-12-03, `pipeline: "full"`, read-only. **This is the block to drive a "Left alone"
line from**, not `skipped`.

Same keying as `skipped`: one key per stage, named as the stages are named, **present only when
its stage is in the pipeline**.

| field | meaning |
|---|---|
| `lessons_in_track` | lessons the planner enumerated for this track |
| `lessons_planned` | **at least one unit will run.** Wins over everything else true of the lesson: the stage *is* going to touch it |
| `lessons_already_done` | nothing will run, and at least one unit was already in place. A lesson that is part done and part refused lands here — "left alone" is the truthful summary of it |
| `lessons_refused` | nothing will run and **every** unit was refused — the lesson is wholly locked (published, archived, approval-protected) |

`lessons_already_done` comes from **the planners' own already-done outcome**, not from a second
reading of the content tables. The gate now names that third state explicitly —
`{ plan: false, skip: null, done: true }` (`src/lib/approvalSafety.ts`) where it used to return a
bare `{ plan: false, skip: null }` and the planner dropped it — and the planners collect those
units into `already_done`. `replace` mode has no already-done state at all: it rewrites existing
content by design, so every unit is planned or refused.

**⚠ FOR `content` AND `images` THE THREE NEED NOT SUM TO `lessons_in_track`.** A lesson with no
units — no segment yet, or no cards yet for the image stage — is in none of the three. In the
example above the image stage is `3 + 1 = 4` of `6`, because the two lessons without content have
no cards and therefore no image slots. Forcing the sum would hide the fact that those lessons get
nothing from the stage either way. **The `titles` stage DOES sum**, because there a lesson is
itself the unit.

**⚠ ON `POST /tracks/import` THE BASIS IS DIFFERENT, and the response says so.** The import's
estimate carries the same per-stage block plus **`lessons_basis: "created_lessons_only"`**. The
planners cannot be asked there — the lessons do not exist yet — so every lesson the import
creates is greenfield: `lessons_planned` = the number being created, `lessons_already_done` and
`lessons_refused` are **0 rather than measured**, and `lessons_in_track` is the track's total
after the import. On an import into a track that already holds lessons this UNDER-REPORTS, because
the pipeline it starts runs on the whole track; `units` has always been created-lessons-only in
the same way, so the two agree with each other. For the true remaining work on a populated track,
use the dry run of `POST /tracks/:id/pipeline`, which does ask the planners.

`GET /tracks/:id/plan-preview` (§ 2h) remains the route for per-lesson detail — these are totals.

The estimate is **informational and never blocks**: if the basis or a plan cannot be read, the
pipeline still starts and the response carries `estimate: null` + `estimate_error`.

**Stop and Resume are unchanged** — `POST /jobs/:id/stop` and `POST /jobs/:id/resume` work on the
job this route creates exactly as on import's (§ 2a-pipe).

---

### 2b. Generate segment content — DELIVERED

**⚠ Also refused with `409 segment_has_approved_images`** when any card in the segment holds an
approved image — this job replaces the whole segment and purges its images first. See §2c for the
shape and the scope table.
```
POST /jobs
Authorization: Bearer <jwt>
Body: {
  type: "generate_segment_content",
  input: {
    seg_id: string,
    tone_id: string,        // prompts.id of the segment tone (stable id, NOT the
                            // display name — see §2g). Must be an active tone.
    generate_quiz?: boolean, // if true, also generates the quiz in-sequence
                             // (same job, shared correlationId — see §2d)
    use_source_documents?: boolean // if true, the lesson's linked source documents
                             // (§2l) go into the prompt — "informed" grounding (see below)
  }
}
→ 202 { job_id: string }
```
Backend reads the tone's `prompts` row (`prompt_type='segment'`, active, selected by
`prompts.id`) plus its `prompt_blocks`. Composes system + user message from DB fields;
uses `output_schema` from the row as the JSON schema. No prompt text in the request —
the backend owns prompt composition. (`segment_content` is the `ai_generation_log`
operation name, not a prompt type.) **Provider:** the call always goes to the OpenAI
client, whatever the row's model (`callAndParseCards`); every live segment row is
`gpt-4o`. Backlog P2.

**User-message order** (one composer, `src/lib/segmentPrompt.ts`, shared by generate, both
regen scopes and the track batch): scope → `## Tone` → `## Structure` → `## Card Positions`
→ `## Length` → `## Avoid` → `## Author Feedback` (regen `guidance`) → `## Context` →
`## Reference Documents` (only with `use_source_documents`) → `## Regeneration Target`
(single-card regen only). Empty layers are omitted.

**Activities get an activity-shaped structure (migration 117).** When the segment's lesson has `kind = 'activity'`,
the `## Structure` layer is the DB block `prompt_blocks` structure/`activity_v1` (resolved by that immutable name, not
referenced from `prompts`) instead of the tone's default structure block. Text per domain: "Write this as an activity,
not a lesson. Card 1: why this matters, in two sentences. Cards 2–4: concrete steps the reader can do in under ten
minutes. Last card: "Do it now" in one sentence." — financial adds "No dollar amounts.". This job takes no overrides,
so for an activity it always applies `activity_v1`. The block missing / inactive / empty **fails before any model call
or content change** (`Activity structure block (prompt_blocks structure/activity_v1) not found — apply migration 117,
or pass an explicit structure override.` / `… is inactive …` / `… is empty …`); there is never a fallback text in code.
**Lessons (`kind = 'lesson'`) are byte-identical to before** (test `structureChoice.test.ts` against the composer
golden). `jobs.result.structure` records what was applied: `activity_v1`, or the tone default block's name (e.g.
`standard_arc`), or `none` (a tone with no structure block); `ai_generation_log.blocks.structure` = the block actually
used. Selection: `src/lib/structureChoice.ts`. **`generate_track_content` follows the same rule** (§2f): its content units
opt in, so an activity in a track batch also gets `activity_v1` and a lesson its tone default.

**`use_source_documents` — informed grounding (2026-10-12; migration 110).** When `true`, the
section `## Reference Documents` is added after `## Context`. Its body is the **DB block**
`prompt_blocks` (`block_type='grounding'`, `name='grounding_v1'`, a shared singleton resolved
by that immutable name; not referenced from `prompts`), followed by the lesson's linked
`source_documents` (§2l). The seeded rules: use the documents as the factual basis and never
contradict them; don't cite, name or quote them in card text; tone/structure/card-position/
length rules still apply; **numbers, ages, durations, thresholds and strong safety or
medical claims (financial: strong legal, tax or credit-score claims) must come from the
documents, or be left out**; uncovered topics may still be written in general terms. This
mirrors each project's doc_grounded review rule on "unsupported specifics"; migration 110's
header quotes both, so drift is visible.
The block has no CMS editor yet; change it with SQL or a migration. Each doc is shown as
`### <name> (version: <version_label>)` + body, ordered by name then id. There is **no
doc_id and no `authority_note`** in the generation prompt. Absent/`false` → nothing is read
and the prompt is byte-identical to before (golden test `segmentPrompt.test.ts`).
All of these **fail before any LLM call or content change** (`src/lib/sourceDocuments.ts`
`loadGrounding`). There is never a fallback to text or a number in code:
- grounding block missing / inactive / empty: `Grounding instructions block (prompt_blocks grounding/grounding_v1) not found — apply migration 110 or turn off use_source_documents.` (or `… is inactive` / `… is empty`)
- `app_settings.grounding_max_chars` missing or not a positive integer: `app_settings.grounding_max_chars is missing — …`
- zero linked docs: `No source documents linked to lesson <id> — link at least one or turn off use_source_documents.`
- **over the cap:** linked bodies total more than `app_settings.grounding_max_chars`
  (seeded **30000**; a CHECK keeps it a positive integer): `Linked source documents for
  lesson <id> total N characters, over the 30000 limit (app_settings.grounding_max_chars) — "<name>" (<id>): <chars>;
  … Nothing was truncated or sent; …`. Every linked document and its size is named. Never
  truncated, because a cut doc would make "informed by" false. **Generation only:** the
  doc_grounded review has no cap (test `reviewPrompt.test.ts`).
- **Provenance:** `jobs.result.grounding = { documents: [{ id, name, version_label, chars }] }`
  (version copied at generation time, the same staleness model as
  `content_findings.source_version_label`); the `ai_generation_log` note gains
  `grounded: [<id>@<version_label>, …]` and its `prompt` holds the full rendered text.
  Nothing is stamped on the cards.
- The quiz needs no change: it reads only the freshly written cards. The `doc_grounded`
  review (§2k-doc) is still a separate job — it is not chained.
- Not on `generate_track_content` (yet).

First-time generation also purges the old cards' images (storage + `image_assets`) before
delete+insert, like whole-segment regen (§2c). Review state resets through the 066 trigger
on the card insert. There is no published-lesson guard here (regen has one); on financial the
064 trigger blocks it at the DB.

Generates a **cards arc** (typically 5–9 cards; count is model-determined).
Writes one `sub_segments` row per card (`title`, `content`, `sequence` 1…N,
`tone_id` = the run's tone), replacing any existing sub_segments for the segment.
The final card is the takeaway — no special field, just the last card in order.

**Tone is persisted PER CARD** (`sub_segments.tone_id`, migration 030) — the CMS can
show the tone each card was written in. Card-level because single-card regen (§2c) can
retone one card without relabeling its siblings (mixed-tone segments are representable).
Stamped on every card write here, in regen (both scopes), and by the batch
(`generate_track_content`). `null` = not recorded (pre-migration / never stamped); never
backfilled from the generation log.

When `generate_quiz: true`, quiz generation runs after cards complete, sharing
the same `correlationId` so both `ai_generation_log` entries are linked. The
quiz result is included in `jobs.result.quiz` (see §2d for shape). Quiz generation
**always replaces** any existing questions for the segment (one quiz per segment —
re-running never duplicates).

`jobs.result` on success (without quiz):
```json
{
  "seg_id": "uuid",
  "sub_segments_inserted": 8,
  "sub_segment_ids": ["uuid", ...],
  "model": "gpt-5.1-2025-11-13",
  "finish_reason": "stop",
  "lint": [
    { "ruleKey": "both-true", "type": "limit", "severity": "warn",
      "card": 0, "match": "both things can be true", "count": 3,
      "message": "Stock phrase repeated - vary the wording." }
  ],
  "correlation_id": "uuid",
  "grounding": { "documents": [ { "id": "uuid", "name": "NIH Safe to Sleep …",
                                  "version_label": "AAP-2022-aligned", "chars": 1252 } ] }
}
```
**`correlation_id`** (added 2026-10-12) joins the job to its `ai_generation_log` rows. Standalone
generate/regen use a fresh UUID, not `job.id`; the track batch passes `job.id`. **`grounding`**
appears only when `use_source_documents` was true.

**`lint`** is the deterministic voice-lint result — advisory hits (AI-tells,
throat-clearing openers, overused/repeated phrases) for the CMS review screen to
surface. It never blocks or alters generation; an empty array means no hits.
Rules live in `voice_lint_rules` (editable in the DB); the matcher engine is in
`src/lib/voiceLint.ts`. `card` is the 1-based card index, or `0` for
segment-scope counts (`limit`/`repeat`). `severity` is `"error"` | `"warn"`.
Runs on segment content + regen only (not quiz/questionnaire).
Error-severity `ban`/`opener` rules are also injected into the prompt up front ("Never use these phrases…") for
segment content + regen and, since 2026-10-01, the quiz prompt (`## Avoid` after `## Content`), lesson stubs
(`generate_lessons`, an `AVOID` section before `AUTHOR INSTRUCTIONS`) and questionnaires (`generate_questionnaire`,
an `Avoid:` line before the closing instruction). Deliberately not injected: `coverage_audit` and `review_lesson`
(internal output). Only segment content is linted after generation. Migration 108 (both
projects) bans the internal terms "segment", "sub-segment", "card series", "this card series".

**What the model is told (content gen + regen, 2026-10-01).** The `## Context` block never uses the internal words:
`Lesson title: …`, the age line, a kind line from `lessons.kind` — `This is a lesson. Refer to it as "this lesson"…`
or `This is an activity: the reader will DO it. Refer to it as "this activity"…` — then `Lesson part: <segment name>`
only when it differs from the lesson title (was `Segment: …`), then `Description: …`. Built by
`src/lib/contentContext.ts`. Quiz and review already label cards `Card N`.

With `generate_quiz: true`, result also includes:
```json
{
  "quiz": {
    "questions_requested": 1,
    "questions_written": 1,
    "question_ids": ["uuid"],
    "model": "gpt-5.1-2025-11-13"
  }
}
```

---

### 2c. Regenerate segment content — DELIVERED

**⚠ `409 segment_has_approved_images` (slice A1, new).** `POST /jobs` REFUSES a content
(re)generation that would destroy an approved image, before the job row exists — so the CMS gets an
error it can show instead of a 202 and a job that fails later:

```
→ 409 { error: { code: "segment_has_approved_images", message: "… Cards: <id>, <id>." } }
```

Why: both `regen_segment_content` (whole_segment) and `generate_segment_content` DELETE the cards
in scope and **purge their images first** (`purgeImagesForSubSegments` — storage object, then
`image_assets`, then `content_images`, in that order, invariant 5), so an approved picture is gone
and unrecoverable. The check is **scope-aware**, because the destruction is:

| job / scope | refused when |
|---|---|
| `regen_segment_content` `whole_segment` | **any** card in the segment holds an approved image |
| `regen_segment_content` `single_card` | **that** card holds one (a sibling's is irrelevant) |
| `regen_segment_content` with no `scope` | treated as `whole_segment` — an absent scope is never the permissive case |
| `generate_segment_content` (§2b) | any card in the segment holds one; `scope`/`card_id` are ignored, it always replaces the whole segment |

The message names the blocking card ids. To proceed, reject or unapprove those images first
(`POST /content-images/:id/reject`). The predicate and the precedence are unit-tested in
`src/routes/__tests__/jobPreconditions.test.ts`; the rule itself is
`regenApprovedImageBlock` in `src/lib/approvalSafety.ts`.

```
POST /jobs
Authorization: Bearer <jwt>
Body: {
  type: "regen_segment_content",
  input: {
    seg_id: string,
    tone_id: string,    // prompts.id of the segment tone (stable id, not the name; see §2g)
    scope: "whole_segment" | "single_card",
    card_id?: string,   // required when scope = "single_card"
    generate_quiz?: boolean,  // if true, also regenerate the quiz (replaces existing)
    guidance?: string,  // author feedback (e.g. a rejection note) — injected into the
                        // prompt as an "Author Feedback" section that STEERS this regen
                        // (content, and the quiz too when generate_quiz=true). Distinct
                        // from overrides: overrides REPLACE a prompt layer; guidance is
                        // additive steering. Absent = unchanged behavior.
    use_source_documents?: boolean,  // informed grounding — same as §2b (both scopes):
                        // linked docs go in after ## Context; zero docs / over the cap →
                        // fails before the LLM call, existing content intact
    overrides?: {       // per-run prompt overrides — THIS regeneration only
      scope?: string,
      tone?: string,
      structure?: string,            // explicit ## Structure prose; wins over block swap
      structure_block_id?: string,   // swap to a different structure block for this run
      length?: string,           // explicit ## Length prose; wins over size if set
      size_profile_id?: string,  // swap to a different size profile for this run
      size?: {                   // inline numeric tweaks merged over the base profile
        total_words_min?, total_words_max?,
        words_per_card_min?, words_per_card_max?,
        max_sentence_words?, max_bullet_words?, max_bullets_per_card?
      }
    }
  }
}
→ 202 { job_id: string }
```
**Quiz on regen:** by default the quiz is left untouched (so after a card regen it
may be stale relative to the new cards). Pass `generate_quiz: true` to also
regenerate it — which **replaces** the segment's existing questions (never appends),
sharing the job's `correlationId`; the result appears in `jobs.result.quiz`. **Not on an
activity:** `generate_quiz: true` on a segment whose lesson is `kind='activity'` is refused with
`400 activity_has_no_quiz` before the job row exists (§2d) — re-send without the flag to
regenerate the content alone.

**Images on regen:** regenerated cards' images no longer fit the new text, so they are
PURGED — the `content_images` rows, the storage files, and their `image_assets` rows
(whole-segment purges all cards; single-card purges just that card; the segment's other
cards keep theirs). Regenerate images afterward (per-card, or `generate_track_images`
fill_missing). No orphaned storage bloat. (Published lessons block content regen
entirely — unpublish first.)

**Per-run prompt overrides:** `overrides` lets a reviewer tune the prompt for a
single regeneration when the default output wasn't right. Each present, non-empty
layer replaces that layer's text for this run only; empty/whitespace or absent
falls back to the DB default. **`system_message` is intentionally NOT overridable**,
and `output_schema` is never touched — so the card contract can't break. The
`prompts` row and `prompt_blocks` are **never written** (sources untouched). The
overrides are persisted in `job.input`, and `ai_generation_log` records both the
full rendered prompt and a note listing which layers were overridden, so deviations
from default can be reviewed (and later promoted to defaults — a separate,
super-admin action, not built here). The result echoes `overrides_applied: string[]`
(which may include `"size_profile_id"` / `"size"`). Caveat: `ai_generation_log.blocks`
always records the tone's DEFAULT block ids, even when `structure_block_id` /
`size_profile_id` is overridden, and never records a size profile. The `notes` line and the
full `prompt` are the accurate record (backlog P3).

**Structure (## Structure) resolution precedence:** `structure` prose override →
`structure_block_id` (a different structure block for this run) → **for an activity (`lessons.kind = 'activity'`),
the `activity_v1` block (migration 117; see §2b)** → the tone's default
`structure_block_id` (see §2g / §2i). An explicit override always wins over the activity rule. Both scopes. The result
echoes `structure`: `override` (prose override), or the applied block's name (`activity_v1`, a block override, or the
tone default), or `none`. A missing / inactive / empty `activity_v1` on an activity with no override fails before the
model call, existing cards intact. Lessons are unchanged.

**Size (## Length) resolution precedence:** `length` prose override → `size_profile_id`
(a different profile for this run) with optional inline `size` numeric tweaks merged
on top → the tone's default `size_profile_id` → the legacy length block. So a reviewer
can tweak just `size.total_words_max` for one run without touching the tone (see §2h).

Pre-fill the editor with the current layer texts via:
```
GET /segments/:id/regen-prompt?tone_id=<prompts.id>
Authorization: Bearer <jwt>
→ 200 {
  tone_id: string,
  tone: string,                      // display name
  system_message: string,            // read-only (not overridable)
  editable: { scope, tone, structure, length }  // starting text for `overrides`
}
// ⚠ editable.length is the legacy length_block_id text, NOT the size-profile text the
// generator actually renders (resolveLengthContent). Sending it back unchanged as
// overrides.length replaces the size profile. Backlog P2.
→ 404 { error: { code: "prompt_not_found", ... } }  // no active tone with that id
```

**Precondition:** the segment's lesson must not be published (`lessons.is_published
= false`). If published, the job fails immediately with a clear message: "Unpublish
the lesson first, then retry." Does NOT silently unpublish.

**Generate-before-destroy guarantee:** new content is generated and validated
before any existing content is deleted. A failed generation leaves existing
content intact.

**`scope = "whole_segment"`**: replaces all cards (same as first-time generation).
Purges all the segment's images explicitly (storage + `image_assets`), then the delete
cascades the rows. Fresh cards default to `review_state='draft'`, and
`recompute_seg_status` (056) derives `seg_status='pending'` and nulls `approved_by` — the
handler never writes either directly — so new content cannot ride a stale approval.

**`scope = "single_card"`**: regenerates one card in-place — same row ID, same
sequence, card count unchanged. Neighbor cards (prev/next) are passed as context
so the replacement fits the arc. Removes only that card's image AND that card's
`content_findings` (explicit deletes before the UPDATE — cascade does not fire on UPDATE).
Resets only that card to `draft` and recomputes the segment's gate.

`jobs.result` (whole_segment):
```json
{
  "scope": "whole_segment",
  "seg_id": "uuid",
  "sub_segments_inserted": 8,
  "sub_segment_ids": ["uuid", ...],
  "approval_reset": true,
  "overrides_applied": ["tone", "length"],
  "lint": [ /* voice-lint hits — see §2b */ ],
  "model": "gpt-5.1-2025-11-13",
  "finish_reason": "stop",
  "correlation_id": "uuid",
  "grounding": { /* only with use_source_documents — see §2b */ }
}
```
`jobs.result` (single_card):
```json
{
  "scope": "single_card",
  "seg_id": "uuid",
  "card_id": "uuid",
  "card_sequence": 5,
  "approval_reset": true,
  "overrides_applied": [],
  "lint": [ /* voice-lint hits — see §2b */ ],
  "model": "gpt-5.1-2025-11-13",
  "finish_reason": "stop",
  "correlation_id": "uuid",
  "grounding": { /* only with use_source_documents — see §2b */ }
}
```
Both regen paths also run the voice lint (`lint`, same shape as §2b). Note: a
`single_card` regen lints only the one regenerated card, so segment-scope rules
(`limit`/`repeat`) can't see the rest of the segment in that case.

---

### 2d. Generate / regenerate quiz — DELIVERED

**NEVER FOR AN ACTIVITY (A4, structural).** A quiz tests what a reader has read; an activity is
something they DO, so there is nothing to test. Three layers enforce it, and none of them writes
`lessons.with_quiz` (invariant 10 — it is derived):
- `generate_quiz` on a segment whose lesson is `kind='activity'` → **`400 activity_has_no_quiz`**.
- `regen_segment_content` with `generate_quiz: true` on such a segment → the same 400, which names
  re-sending without the flag. Content-only regeneration of an activity is unaffected.
- the track batch and the pipeline never plan one: `quizSkipReason` reports it as
  `skipped_by_reason.activity` (`src/lib/approvalSafety.ts`), which predates this slice
  (2026-11-25).

```
POST /jobs
Authorization: Bearer <jwt>
Body: {
  type: "generate_quiz",
  input: {
    seg_id: string,
    guidance?: string   // author feedback (e.g. a rejection note) — injected into the
                        // quiz prompt as an "Author Feedback" section to STEER the regen
  }
}
→ 202 { job_id: string }
```
Reads the segment's **current** `sub_segments` as source material, so it is
correct both when called after fresh generation and when called after a reviewer
has edited cards. Loads the `quiz` prompt row from the DB (`prompt_type='quiz'`).

**Quiz approval (separate from generation):** the app renders a quiz only when
`quiz_questions.answer_status='approved'`. Bulk approve happens with the lesson
(§1f). For a standalone per-segment flip there is a dedicated backend route (a direct
browser UPDATE would hit the same RLS wall as content):
```
POST /quiz/:segment_id/approve    → 200 { ok, segment_id, status: "approved", questions_updated }
POST /quiz/:segment_id/unapprove  → 200 { ok, segment_id, status: "pending",  questions_updated }
```
Service-role (bypasses RLS), admin JWT. `questions_updated: 0` (with a `note`) when the
segment has no quiz — not an error.

**`question_count`** is a column on the `prompts` row (currently 1, adjustable by
the co-founder in the DB without a code change). Output is always an array — 1→N
is a config change, not a refactor.

Writes one `quiz_questions` row per question and four `quiz_answers` rows per
question (separate tables, not jsonb). Each answer has `answer_text`, `is_correct`
(exactly one `true` per question), and `response` (per-answer feedback in the
same voice as the content).

**Partial success:** if the model returns a malformed question (wrong answer count,
multiple correct, missing response), that question is dropped and logged. The job
succeeds if at least one valid question is written. Zero valid questions is a
failure. `shortfall` in the result is non-null when fewer questions were written
than requested.

**Generate-before-destroy:** existing questions for the segment are deleted only
after valid replacements are in hand.

`jobs.result` on success:
```json
{
  "seg_id": "uuid",
  "questions_requested": 1,
  "questions_written": 1,
  "question_ids": ["uuid"],
  "model": "gpt-5.1-2025-11-13",
  "shortfall": null
}
```
On partial success (`shortfall` populated):
```json
{
  "questions_requested": 3,
  "questions_written": 2,
  "shortfall": "2 of 3 questions written"
}
```

**One-action flow vs standalone:** passing `generate_quiz: true` on a
`generate_segment_content` job (§2b) runs quiz generation in-sequence after
cards complete, sharing one `correlationId` so both `ai_generation_log` entries
are linked. The standalone `generate_quiz` job runs independently (e.g. after a
reviewer edits the cards), replacing existing questions.

---

### 2e. Generate questionnaire — DELIVERED

**⚠ `409 cross_group_link` (2026-11-30, new).** `POST /jobs` REFUSES the job, before the job row
exists, when the HOST and TARGET tracks are in different catalog groups (`tracks.test_group`,
migration 128). HINT/code `cross_group_link`; the message names **both tracks and both groups**:

```
→ 409 { error: { code: "cross_group_link", message:
    "Refused: a questionnaire may only point at tracks in its own catalog group. Host track
     \"New Parents\" is mem, but target track \"Adoption\" is live. Retag one of them, or host
     the questionnaire on a track in the target's group." } }
```

The database has always enforced this (TM4, `assert_no_cross_group_links()`), but on the
`questionnaire_response` INSERT — which was the LAST of four writes, *after* the model had been
called. A real run (Moosii, 2026-11-30, job `97a1bf97…`) therefore paid for a gpt-4o call, wrote a
questionnaire with one question and four answers, and only then failed. The check now exists at
three depths: `POST /jobs` (this 409), the handler before the LLM call (same message, as a job
failure, for a job row created another way), and the database, which remains the authority.

**⚠ The write is ATOMIC (migration 132).** The atom — the questionnaire, every question with its
answers, and the routing rule — is written by `create_questionnaire_atom(jsonb)` in ONE
transaction, so any refusal rolls back the whole thing and leaves nothing behind. It used to be
four PostgREST calls, i.e. four transactions. If the write is refused, the LLM call is still
logged to `ai_generation_log` — with a NULL `related_entity_id`, since there is no entity to point
at — so a paid call is never invisible.

```
POST /jobs
Authorization: Bearer <jwt>
Body: {
  type: "generate_questionnaire",
  input: {
    target_track_id: string,  // required — the track the response rule ADDS when
                              //   answered. Its name + description is the SPEC the
                              //   whole atom is generated against; description must
                              //   be non-empty or the job fails.
    host_track_id: string,    // required — the questionnaire's own track FK
                              //   (placement/visibility only; does NOT shape content)
    age_months: number,       // required — single age gate (months) the questionnaire surfaces at
    topic?: string,           // optional — free-string theme (NOT a topics.id)
    topic_id?: string,        // optional — real topics.id FK on the questionnaire row
    milestone_id?: string     // optional — milestones.id. When present the questionnaire
                              //   is born MAPPED (questionnaire.milestone_id) and is
                              //   suppressible per slice 3 (redundant once the child has
                              //   that fact). Absent → NULL (unsuppressible by
                              //   construction). Validated against milestones; the job
                              //   fails clearly if it doesn't resolve.
  }
}
→ 202 { job_id: string }
```
Two DISTINCT track references — do not conflate: `target_track_id` (what answering
activates; the content spec) vs `host_track_id` (where it lives).

Prompt + output schema are DB-composed (the `prompts` row, `prompt_type =
'questionnaire'`) — not a file. Provider is selected by the `QUESTIONNAIRE_WRITER`
env var (`openai` | `gemini`, default `openai`); the schema is stored in the
permissive `responseSchema` form so it works on either provider.

Generates ONE questionnaire **atom** as a **DRAFT** (`is_published = false`;
publishing is the human approve action, out of scope here). The LLM returns
`questionnaire_name`, `intro_text`, `questions[]` (each answer carries a `score`),
and `add_threshold`. The handler owns score math + validation (OpenAI strict
schemas can't enforce it): every question needs ≥2 answers whose scores spread,
and `add_threshold` must fall in `[1 .. real_max]`, where `real_max` = sum of the
highest answer score per question. On a parse/validation miss it **retries up to 3
times**, then fails clearly.

**Writes (all as draft):** one `questionnaire` row (`track_id = host_track_id`),
its `questionnaire_questions` (status `pending`) + `questionnaire_answers`, and one
`questionnaire_response` routing rule — score in `[add_threshold .. real_max]` →
ADD `target_track_id`. (Scores below the threshold add nothing; no remove rule is
fabricated.)

**Priority (default at generation):** `questionnaire.priority` is stamped from the
**TARGET track's** priority — a COPIED value (later track edits do NOT reshuffle
existing questionnaires; editing it is a separate CMS field). It becomes the MLP pool
item priority (`mlp_item_pool` reads `questionnaire.priority`; ranking orders items
within a host track by priority ASCENDING, lower = sooner, NULL → bottom). If the
target track's priority is NULL (or, at backfill, there's no add-rule target), a
neutral mid-scale constant `500` is used — **never NULL** (NULL is the bug that buried
recruiters at the bottom of every MLP; fixed for existing rows by migration 034).

`jobs.result` on success:
```json
{
  "questionnaire_id": "uuid",
  "is_published": false,
  "host_track_id": "uuid",
  "target_track_id": "uuid",
  "age_months": 6,
  "milestone_id": null,
  "questions_written": 5,
  "answers_written": 15,
  "response_rule_id": "uuid",
  "add_threshold": 7,
  "real_max": 12,
  "score_range": { "min": 7, "max": 12 },
  "provider": "openai",
  "model": "gpt-4o-2024-08-06",
  "attempts": 1,
  "correlation_id": "uuid"
}
```

**Approve / publish (human step).** The atom is created `is_published=false`. Publish it via:
```
POST /questionnaires/:id/publish    → 200 { questionnaire_id, is_published: true, questions_approved }
POST /questionnaires/:id/unpublish  → 200 { questionnaire_id, is_published: false }   // back to draft to edit
```
Publish sets `is_published=true` and marks the questions `approved` (requires ≥1
question → else `409 no_questions`); unpublish reverts both. `404 not_found` if the id is unknown.

**Edit the questionnaire prompt (admin).** The generator's prompt is the DB row
`prompt_type='questionnaire'` (migration 0005). Manage it:
```
GET   /questionnaire-prompt    → 200 { prompt: { id, system_message, output_schema, model, temperature, max_tokens, ... } }
PATCH /questionnaire-prompt    → 200 { prompt }   // body: { system_message?, model?, temperature?, max_tokens? }
```
`system_message` is the editable prompt text; `model`/`temperature`/`max_tokens` are
optional (null = provider default). **`output_schema` is NOT editable** (response
contract). A blank `system_message` is ignored (can't blank the prompt).

**⚠ `type: 'scored' | 'checkin'` (2026-12-01, new).** One job type, two shapes. `'scored'` is
the DEFAULT and is what every existing caller sends (no `type` key at all): behaviour is
byte-identical to the above. `'checkin'` writes a `kind='checkin'` questionnaire whose routing
is PER-ANSWER ACTIONS and which has NO `questionnaire_response` rule.

```
POST /jobs
Body: {
  type: "generate_questionnaire",
  input: {
    type: "checkin",             // required for this shape; omit it for a scored one
    host_track_id: string,       // required — the check-in's own track FK (placement)
    age_months: number,          // required — single age gate (months)
    target_track_ids?: string[], // 0..N — the ONLY tracks an answer may add
    tag_ids?: string[],          // 0..N — the ONLY tags an answer may add
    milestone_id?: string,       // 0..1 — the ONLY milestone an answer may record
    points?: number,             // optional; else 7, written EXPLICITLY (see below)
    topic_id?: string,           // optional real topics.id FK
    author_instructions?: string // optional free text, appended to the user prompt
  }
}
→ 202 { job_id }
```

The three id lists are **ALLOW-LISTS, not routing rules.** The model decides which answer
carries which action; it may only ever point at an id supplied here, and the handler refuses an
atom that points anywhere else. There is no `target_track_id` (singular) and no
`add_threshold`: a check-in has no score (the app writes 0 as the completion score) and no
bands, so there is nothing to threshold.

**Refusals — all of them BEFORE the model is called**, at `POST /jobs`, so the CMS can show
them and nothing is paid for:

| | |
|---|---|
| **400 `empty_action_targets`** | `target_track_ids`, `tag_ids` AND `milestone_id` are all empty — no answer could carry an action, so the check-in would change nothing. Decided from the input alone; reads no database |
| **400 `unknown_target`** | a supplied track / tag / milestone id is not a row. Names the offending ids |
| **400 `unusable_track`** | the host or a target is **archived** or in the **Legacy** group. A mode-hidden track (`mode_archived`) says so and says to switch to its mode; a Legacy one is refused even when the host is Legacy too — the same rule the CMS picker applies to any NEW link, unlike the scored path where legacy→legacy is a legal same-group pair |
| **409 `cross_group_link`** | the host and a target are in different catalog groups. Names **every** offender and its group, and the TAG it was reached through if it came via `track_tag_map` — which is how 128's guard expands a tag link, so the precondition expands it the same way |

**Validation of the model's output** reuses the scored path's retry (`MAX_GEN_ATTEMPTS = 3`).
The rules, all in `src/lib/checkinAtom.ts` and unit-tested there: ≥1 question, each with ≥2
answers; a labelled `stance` per answer (`affirmative | negative | neutral`), cross-checked
against an opt-out phrase list so "Not sure" cannot be labelled affirmative; every action
target inside the allow-lists; a **neutral answer carries no action at all**;
`record_milestone` only on an **affirmative** answer, only the supplied milestone, at most one
per answer (051's index); ≥1 answer in the whole atom carrying an action.

**⚠ MILESTONE AGREEMENT — the trap this slice is built around.** Milestone suppression reads
`questionnaire.milestone_id` and **never** the action's (`rebuildMlp.ts:69-71, :119-122`). So a
check-in that records a fact without being mapped itself would write the fact and then keep
asking **forever**. Therefore: the questionnaire is stamped with exactly the milestone its
answers record, and the two disagreeing is a refusal, not a silent asymmetry. A supplied
`milestone_id` that **no** answer records is also refused, for the mirror-image reason — it
would be mapped to a fact nothing in it can produce.

**The model's action shape is `{ action_type, target_id }` — one id, not three.** The table
stores the target in whichever of `track_id` / `tag_id` / `milestone_id` the type requires
(`qaa_payload_matches_type`), and the handler fans it out. The model is not asked for that
shape because OpenAI strict structured outputs put every property of every object in
`required`, which would force all three ids on every action — exactly the combination the
CHECK forbids.

**Writes (ALL as draft, in ONE transaction — migrations 132 + 133):** one `questionnaire`
(`kind='checkin'`, `track_id = host_track_id`, `is_published=false`,
`milestone_id =` the recorded milestone or NULL, `priority` COPIED from the HOST track —
there is no single target to copy from — never NULL), its `questionnaire_questions` (status
`pending`, `type` = `''`) + `questionnaire_answers` (**every `score` an explicit 0**), and the
`questionnaire_answer_actions` for each answer. **No `questionnaire_response` row.** 133 brought
the actions inside the atom; before it they were a second transaction, i.e. the
2026-11-30 failure shape again.

**`points` is written EXPLICITLY** (supplied value, else 7) rather than inherited from the
column default, because a `kind='checkin'` pays `questionnaire.points` on **EVERY** completion
— migration 112 exempts only diagnostics from repeat payment. The scored path still inherits
the default, and 133's PRE-CHECK asserts that default is still 7, so the stored value is
unchanged either way.

**No recurrence in v1** (Mark, 2026-12-01): no `repeat_after_days` is written anywhere, so a
generated check-in is one-shot until a human authors an interval on an answer (053).

**SINGLE CHOICE ONLY.** Multi-select is out of scope and unsupported by the app:
`useFinishQuestionnaire`'s `selections` is `Record<questionId, answerId>` and it writes one row
per answered question. `questionnaire_questions.type` is written as `''` — the CMS writes no
`type` at all when it adds a question, so that default is what every hand-built check-in
carries, and neither surface branches on the value.

Prompt + output schema are DB-composed, their own row: `prompt_type = 'questionnaire_checkin'`
(**migration 0009 on Moosii, 0010 on financial**). Two seeds, not one: financial has zero
milestones, zero tags and zero `track_tag_map` rows, so `record_milestone` and `add_tag` are
unusable there and its prompt teaches **`add_track` only**. Provider is the same
`QUESTIONNAIRE_WRITER` env var; the schema is stored in the permissive `responseSchema` form.

`jobs.result` on success:
```json
{
  "kind": "checkin",
  "questionnaire_id": "uuid",
  "is_published": false,
  "host_track_id": "uuid",
  "target_track_ids": ["uuid"],
  "tag_ids": [],
  "milestone_id": "uuid",
  "age_months": 9,
  "points": 7,
  "priority": 100,
  "questions_written": 2,
  "answers_written": 5,
  "actions_written": 3,
  "actions_by_type": { "add_track": 2, "add_tag": 0, "record_milestone": 1 },
  "response_rule_id": null,
  "provider": "openai",
  "model": "gpt-4o-2024-08-06",
  "attempts": 1,
  "correlation_id": "uuid"
}
```

**Approval is UNCHANGED and is the same single gate as a scored one:**
`POST /questionnaires/:id/publish` flips `is_published` and marks every question `approved`
(the app reads `answer_status='approved'`). There is **no** editorial → clinical ladder for
questionnaires — that is cards only — and **nothing resets on edit**: editing an answer or
re-pointing an action on a PUBLISHED check-in changes what it does to parents with no
re-approval and no audit. Hardening that is a separate slice (CK3).

**⚠ A check-in cannot retire for a parent with 2+ children.** The milestone writer requires
EXACTLY ONE child (`recordCheckinMilestones.ts:103-118`) while suppression resolves the
YOUNGEST (`rebuildMlp.ts:80-94`). Nothing in the answer flow names a child. Out of scope here
and recorded in `docs/FINDINGS-checkin-generator.md` §7.

---

### 2e-del. Delete a lesson / questionnaire (full teardown) — DELIVERED
Admin JWT (same `jwtAuthMiddleware` admin gate as the rest of `/lessons` and
`/questionnaires`). The content tree is **CASCADE all the way down**, so the DB work is
ONE delete; the real work is the image purge, which is why deletion is an **endpoint, not
CMS-direct SQL** — a raw row delete does NOT fire the `storage.objects` triggers, so it
would silently orphan the storage files + `image_assets` rows.

```
DELETE /lessons/:id            → 200 { ok, lesson_id, deleted: {…counts}, images_purged }
DELETE /lessons/:id?dry_run=true
                               → 200 { dry_run: true, lesson_id, would_delete: {…counts}, sub_segments_to_purge }
DELETE /questionnaires/:id     → 200 { ok, questionnaire_id, kind, deleted: {…counts} }
DELETE /questionnaires/:id?dry_run=true
                               → 200 { dry_run: true, questionnaire_id, kind, would_delete: {…counts} }
```

- **`404 not_found`** if the id is unknown.
- **`dry_run=true`** returns real per-table counts (what the CMS confirm modal renders) and
  deletes nothing — but still runs the refusal check so the modal can surface it.
- **Lesson:** enumerates `lessons → segments → sub_segments` and runs
  `purgeImagesForSubSegments` on every card **before** the row delete (storage ordering;
  `sub_segments.image → image_assets.url` is `ON DELETE RESTRICT`, so a wrong order would
  BLOCK, not corrupt). Then `DELETE lessons` cascades segments, sub_segments, quiz_questions
  /quiz_answers, content_images (cards), content_findings, lesson_tags,
  lesson_source_documents, and the per-user rows (completed_items, starred_items,
  user_lesson_progress, quiz_response/quiz_user_progress, questions_legacy). A coalesced
  MLP rebuild is fired (fire-and-forget) since the pool changed.
  - **REFUSAL — `409 unpurgeable_images`:** if any `content_images` for the lesson has
    `lesson_id` or `segment_id` set with `sub_segment_id` NULL (lesson-/segment-level
    images). `purgeImagesForSubSegments` filters `sub_segment_id` only, so those would
    orphan their storage files. **None exist today** (only card images are built); the
    refusal turns a future silent leak into a loud, early error. Checked in dry-run too.
- **Questionnaire:** no images. `DELETE questionnaire` cascades questionnaire_questions,
  questionnaire_answers, questionnaire_answer_actions, questionnaire_response,
  questionnaire_user_answers, user_questionnaire_progress, completed_items, starred_items.
  Works **identically for `kind='checkin'` and `kind='diagnostic'`** (no kind branch).
  - **Milestone facts SURVIVE.** `child_milestones.source_ref` is plain TEXT with **no FK**,
    so recorded facts are NOT touched by a check-in delete. This is deliberate — milestone
    facts are monotonic, with no un-record path.

**Not in scope (deliberate):** track delete (tracks stay archive-only — the migration-040
`ON DELETE RESTRICT` wall blocks a track with any lesson/questionnaire/rule with `23503`);
segment/card delete (card delete is §1a-del); bulk/multi-entity teardown.

---

### 2f. Manage voice-lint rules (admin CRUD) — DELIVERED
JWT-protected CRUD over the `voice_lint_rules` table — the editable phrase list
the deterministic voice lint (§2b `lint`) runs against. Edits take effect on the
**next** content generation (no deploy). All routes require
`Authorization: Bearer <jwt>`; errors use `{ error: { code, message } }`.

**Severity drives prevention vs detection.** A `ban`/`opener` rule with
`severity='error'` is BOTH injected into the segment-content prompt as a hard
"never use this" instruction (prevention — the model avoids it up front) AND
flagged post-generation. `severity='warn'` is detection-only. `limit`/`repeat`/
`conditional` are always detection-only (can't be prevented via prompt). So
flipping a phrase rule to `error` in the CMS makes it actually steer generation.
```
GET    /voice-lint-rules            → 200 { rules: Rule[] }   // all, active + inactive
POST   /voice-lint-rules            → 201 { rule: Rule }      // create
PATCH  /voice-lint-rules/:id        → 200 { rule: Rule }      // partial update (merge + revalidate)
DELETE /voice-lint-rules/:id        → 204                     // hard delete (or PATCH is_active=false to disable)
```
`Rule`:
```ts
{
  id: string; rule_key: string;            // rule_key unique
  type: "ban" | "opener" | "limit" | "conditional" | "repeat";
  pattern: string | null; max: number | null; scope: "card" | "segment" | null;
  requires: string | null; within_chars: number | null; min_words: number | null;
  severity: "error" | "warn"; message: string; tone: string | null;
  is_active: boolean; created_at: string; updated_at: string;
}
```
**Server-side validation** (a bad rule cannot be saved) — required fields per type:
- `ban` / `opener`: `pattern`, `severity`, `message`
- `limit`: `pattern`, `max` (int ≥ 1), `scope`, `severity`, `message`
- `conditional`: `pattern`, `requires`, `within_chars` (int ≥ 1), `message` — **`severity` forced to `warn`**
- `repeat`: `min_words` (int ≥ 2), `scope`, `severity`, `message` (no `pattern`)

Type-irrelevant fields are normalized to `null` on write. PATCH merges the body
onto the existing row then re-validates the whole rule, so a partial edit that
changes `type` still must satisfy the new type's requirements. Errors:
`400 invalid_rule` (validation), `409 duplicate_rule_key`, `404 not_found`.

---

### 2g. Manage tones (admin CRUD) — DELIVERED
**`GET /tones` returns EVERY segment tone (active + inactive) — the default is unchanged — and
`?active_only=true` narrows it (added 2026-11-14, slice 2).** The narrowing exists because this
list is also the tone PICKER for content generation, where an inactive tone must not be
offerable: `loadSegmentPromptRowById` requires `is_active = true`
(`generateSegmentContent.ts:50-55`), so choosing one can only fail at generation time. It was
likewise the surface that made the old open INSERT policy on `prompts` dangerous — an injected row
appeared here under an attacker-chosen name (`docs/FINDINGS-roles.md` §6; migration 125 closed
that). **The default stays "all" deliberately** (Mark, 2026-11-14): the CMS Tone Management screen
renders inactive tones dimmed with a re-activate toggle and is the only place to re-activate one,
so narrowing the default would have hidden them there until the CMS caught up. **The picker passes
`active_only=true`; the management screen keeps calling it bare.** Only the exact string `"true"`
narrows; the response echoes `active_only` so a caller can tell which list it got.

JWT-protected CRUD over **segment tones**. A tone = one segment `prompts` row +
its 1:1 voice block (`prompt_blocks`, `block_type='tone'`). Everything selects a
tone by its stable **`id`** (= `prompts.id`); `tone` is just the editable display
name. The "technical" layers (`system_message`, `scope`, `output_schema`,
structure/length blocks) are **not** editable here — only the voice + name/params.
```
GET    /tones            → 200 { tones: Tone[], active_only: false }  // ALL segment tones (default)
GET    /tones?active_only=true  → 200 { tones: Tone[], active_only: true }   // active ones only
GET    /tones/:id        → 200 { tone: Tone }
POST   /tones            → 201 { tone: Tone }       // create from template
PATCH  /tones/:id        → 200 { tone: Tone }       // update voice / name / model / params / is_active
DELETE /tones/:id        → 204                       // removes row + its voice block (if unshared)
```
`Tone`:
```ts
{
  id: string; tone: string | null; is_active: boolean;
  model: string; temperature: number | null; max_tokens: number | null;
  system_message: string; scope: string | null;     // read-only context
  structure_block_id: string | null; length_block_id: string | null;
  size_profile_id: string | null;                    // default content-size profile (§2h)
  voice: { block_id: string; name: string | null; label: string | null; content: string | null } | null;
}
```
**POST (create from template)** — body `{ tone: string (required), voice_content: string (required), label?, model?, temperature?, size_profile_id?, structure_block_id? }`. Clones the shared technical layers (`system_message`/`scope`/`output_schema`/`max_tokens`, and `model`/`temperature`/`size_profile_id`/`structure_block_id` unless overridden) from an existing active tone, creates a new 1:1 voice block (name = slug of `tone`), and a new active tone row. Errors: `400 invalid_tone`, `409 duplicate_voice` (slug collision — rename), `409 no_template` (no existing tone to clone).

**PATCH** — body any of `{ tone, model, temperature, is_active, voice_content, voice_label, size_profile_id, structure_block_id }`. Updates the row and/or the voice block; pass `size_profile_id: null` / `structure_block_id: null` to clear. `404 not_found` if the id isn't a segment tone. `structure_block_id` picks the tone's default structure (see §2i).

**DELETE** — removes the tone row, and its voice block too unless another row still references it. `404 not_found` if missing.

New tones are immediately usable: pass the returned `id` as `tone_id` to
`generate_segment_content` / `regen_segment_content` (§2b/§2c).

---

### 2h. Manage content-size profiles (admin CRUD) — DELIVERED
JWT-protected CRUD over `content_size_profiles` — reusable, structured SIZE config
(word/sentence/bullet budgets) **decoupled from tone/voice**. A tone references one
as its default (`Tone.size_profile_id`, §2g); a regen can override per run (§2c).
At generation time the chosen profile's numbers render into the `## Length`
instruction (replacing the legacy length block; the block is the fallback when no
profile is set). Seeded `short` / `standard` / `long` (migration 014).
```
GET    /size-profiles        → 200 { profiles: SizeProfile[] }
POST   /size-profiles        → 201 { profile: SizeProfile }
PATCH  /size-profiles/:id    → 200 { profile: SizeProfile }
DELETE /size-profiles/:id    → 204   // tones referencing it fall back to the length block (FK SET NULL)
```
`SizeProfile`:
```ts
{
  id: string; name: string;          // name unique (slug); required on create
  label: string | null;
  total_words_min: number | null; total_words_max: number | null;
  words_per_card_min: number | null; words_per_card_max: number | null;
  max_sentence_words: number | null; max_bullet_words: number | null;
  max_bullets_per_card: number | null;
  is_active: boolean; created_at: string; updated_at: string;
}
```
All numeric fields are optional (a non-negative integer or `null`) — the renderer
emits a line only for fields that are set, so a profile can constrain just total
words if you like. Errors: `400 invalid_profile`, `409 duplicate_name`, `404 not_found`.

---

### 2i. Manage structure blocks (admin CRUD) — DELIVERED
JWT-protected CRUD over **structure blocks** (`prompt_blocks` where
`block_type='structure'`) — the reusable "card arc" each tone follows. A tone
references one via `Tone.structure_block_id` (§2g); a regen can swap it per run
(§2c). The handler renders the chosen block as the `## Structure` section.
```
GET    /structure-blocks        → 200 { structure_blocks: StructureBlock[] }
POST   /structure-blocks        → 201 { structure_block }
PATCH  /structure-blocks/:id     → 200 { structure_block }
DELETE /structure-blocks/:id     → 204   // 409 in_use if any tone still references it
```
`StructureBlock`:
```ts
{ id: string; name: string; label: string | null; content: string | null;
  is_active: boolean; created_at: string; updated_at: string }
```
`name` is a unique slug (required on create); `content` required on create.
Errors: `400 invalid_block`, `409 duplicate_name`, `409 in_use` (delete blocked
while a tone references it — repoint first), `404 not_found`.

> Note: the seeded default `sturdy_6_card_arc` carries voice-specific language
> (reassurance, scripts, "both things can be true", repair) and is currently shared
> by all tones. Prefer a neutral structure for non-Sturdy tones; edit/add blocks
> here and repoint via tone PATCH (§2g).

### 2i-cp. Manage card-positions blocks (admin, edit-only) — DELIVERED
JWT-protected editing of **card-positions blocks** (`prompt_blocks` where
`block_type='card_positions'`) — the per-position card rules (first card / body
cards / takeaway) shared by BOTH generation and review. Segment generation composes
the chosen block as the `## Card Positions` section (between Structure and Length,
§2b); a review prompt substitutes it into its `{{card_positions}}` token (§2k).
Prompts reference one via `prompts.card_positions_block_id`.

**Edit-only** — no POST/DELETE (it's a shared singleton; adding/removing would strand
composition keys). `name` is **immutable via the API** — it's the composition key the
handlers resolve by; only `label`, `content`, `is_active` are editable.
```
GET   /card-positions        → 200 { card_positions_blocks: CardPositionsBlock[] }
PATCH /card-positions/:id     → 200 { card_positions_block: CardPositionsBlock }
      body: { label?, content?, is_active? }
```
`CardPositionsBlock`:
```ts
{ id: string; name: string; label: string | null; content: string | null;
  is_active: boolean; created_at: string; updated_at: string;
  used_by: { segment_prompts: number; review_prompts: number } }
```
`used_by` is computed **per response** (no caching): counts `prompts` rows where
`card_positions_block_id = <block id>`, split by `prompt_type='segment'`
(`segment_prompts`) vs `prompt_type LIKE 'review%'` (`review_prompts`) — so an editor
sees how many generation tones and review types a block feeds before changing it.
Errors: `400 invalid_block` (no editable fields), `404 not_found`.

---

### 2j. Classify free-form parent update — slice 1 DELIVERED (enrich-only, dry-run, internal/test)

Layer 3 of the questionnaire roadmap (free-form intake → classify →
enrich/suppress). Built ENRICH-ONLY and DRY-RUN first; INTERNAL/TEST-ONLY
until the distress path (below) is real. A parent's prose is classified against
the live catalog of tracks + the questionnaires that route into them, and the
classifier PROPOSES track activations. It does not apply them yet.

**Two deliberate deviations from the §Conventions defaults — stated so they
don't read as mistakes:**
1. **Synchronous, not 202+poll.** A single classification is short (one LLM
   call) and the CMS harness is interactive tuning — you want the result inline,
   not a poll cycle. So this endpoint returns the classification directly, unlike
   AI *generation* work (which stays async). The future async path — processing
   app-submitted updates off the `user_update_events` log as a job — is separate
   and still `[DESIGN]`.
2. **Not a `POST /jobs` type (for this path).** Because it's synchronous and
   side-effect-free by default, the harness path is a direct endpoint, not a job.
   If/when the app feeds updates for async processing, THAT path may become a
   `classify_update` job type; this one isn't.

Auth: **JWT** — the endpoint verifies ANY signed-in Supabase user itself (mounted
without the admin-only middleware). The mode switch is **body `user_id` PRESENCE**,
not caller role — one signal that collapses mode and privilege:
- **Console mode** (a target `user_id` is NAMED): **admin-gated**. Trusts body
  `user_id` / `child_id` and body `persist`/`apply` (dry-run allowed). A non-admin
  naming a target → **403**.
- **App mode** (NO `user_id` named): **SELF-SCOPED** to the caller's auth uid — ANY
  authenticated caller, **including an admin testing "as a parent"**. `child_id` must
  belong to that uid (`children.parent_id`) or **403** — this ownership check applies
  to **admins identically, no role bypass**. App semantics forced server-side:
  `persist=true`, `apply=true`. Source is `'app'` for a real parent, `'app_internal'`
  when the app-mode caller is an admin (internal test traffic, filterable everywhere —
  see `provisional-clinical-decisions.md` D13).

`children.parent_id` lives in the auth-uid space; the `user` table (consulted only for
the admin role) covers it only partially, so an app-mode caller may have no `user` row
— that just means "not admin", a valid self-scoped caller.

**PHYSICAL SYMPTOM — the self-reported symptom layer (2026-12-06, migration 144 + onward/009/010).**
A SELF-REPORTED NEW OR CHANGED PHYSICAL SYMPTOM IS ITS OWN SIGNAL, extracted by the model
(`physical_symptom { present, evidence_span }`) and acted on by code. Active only when the
deployment's prompt `output_schema` **requires** `physical_symptom` — onward only; `null` on
moosii and financial, where the response field is present and `null` (responses only grow).
- **It NEVER routes to a track.** **Every** proposed enrichment for that update is dropped —
  `applySymptomGate` (`src/classify/physicalSymptom.ts`), applied AFTER `applyGate`, so only
  proposals that would otherwise have been activated are affected. All-or-nothing: a symptom does
  not say WHICH track is wrong. The hazard being closed is a symptom read as "they are frightened"
  and routed onto a worry track. **TWO reasons close the gate** (`suppressed_reason`):
  - `symptom_reported` — a new or changed symptom was extracted (`present: true`);
  - `symptom_unreadable` — the prompt asked for the assessment and it was still unreadable after
    the retries (2026-12-06). An unreadable answer must not let a track through: we do not know
    whether a symptom was reported, so we cannot know the proposals are safe. **No symptom message
    is shown in this case** (`present` stays false, so the ordinary ack still applies) — the
    message and the gate fail in opposite directions, on purpose.
- **Dropped proposals ARE visible in the response**, and only there: each carries
  `applied: false` and the `reason` above, listed under `physical_symptom.suppressed_enrichments`.
  They are **removed from `proposed_enrichments`**, so a caller that reads only that array sees no
  trace of them — `suppressed_enrichments` (and `symptom_detections.suppressed_track_ids`) is the
  whole record. Nothing is applied to the plan either way.
- **One fixed response**, from `symptom_responses` (`kind = 'self_reported'`, one row): it
  **REPLACES the ack** and sits in precedence below a child's `emergency`, above `same_day` —
  `safety > emergency > SYMPTOM > same_day > overwhelm/strain > routine > ack`. `responses[]` gains a
  third `kind: "symptom"`, `level: "self_reported"`.
- **Audited** in `symptom_detections` (migration 144, backend-only): shaped like
  `distress_detections` minus `child_id`, plus `suppressed_track_ids` + `suppressed_reason` — the
  only record of what did not reach the plan. `user_id` is **FK `auth.users(id)` ON DELETE
  CASCADE** (the 076 / decision-D1 convention — `public."user"` does not cover every auth uid, and
  a rejected insert here would lose the audit silently); `event_id` is FK `user_update_events(id)`
  ON DELETE CASCADE and is never NULL in practice, because the insert is gated on it. A row is written when a symptom is reported **or** the
  assessment was unreadable; never a silent "no symptom" row. A failed audit is logged loudly, never
  thrown.
- **Unreadable after the retries → `present: false` MARKED `parse_failed`.** Deliberately false, not
  true: defaulting to true would tell someone to contact their care team about a symptom they never
  reported, on a JSON glitch. Same shape as D11 (distress) and H-D9 (child health).

**FAIL CLOSED on missing response copy — `503 response_copy_missing` (2026-12-06).** Before any AI
call, `POST /classify-update` refuses when the active prompt's `output_schema` requires `distress`
and any of the three `distress_responses` tiers is missing, or requires `physical_symptom` and the
`symptom_responses` row is missing (`src/classify/responseReadiness.ts`). The message names every
missing row at once. A SEPARATE, dedicated code covers the other configuration fault:
**`503 classify_prompt_missing`** when the deployment has no usable active `classify_update` prompt
row at all — the normal state of financial and onward today, where free text is deliberately off.
It used to arrive as `500 classify_failed`; both are now 503 with their own code, so a caller can
tell "not enabled / not seeded here" from "the AI call went wrong". Neither makes an AI call or
writes an event row. **Why:** `orderResponses` suppresses the ack on the DETECTED level but only
emits an item when the copy LOADED — so a missing row means a safety-tier update shows the person
**nothing**, recorded only as a console warning. Refusing costs no tokens and writes no
`user_update_events` row. Scoped by what the prompt ASKS FOR, never by domain, which is what keeps
it inert on moosii (requires `distress`, has all three rows) and financial (no active prompt).
Child health is deliberately not covered — its own gate degrades to `null`, not to silence.

**The symptom tables are read ONLY when the prompt asks for them (2026-12-06).** The copy inventory
is told what to load (`loadResponseCopyInventory({ distress, symptom })`), so on a deployment whose
`output_schema` does not require `physical_symptom` **no request touches `symptom_responses` or
`symptom_detections` at all** — not even to be told the table does not exist. That is what makes
this code inert on moosii and financial before migration 144 is applied there: `expectSymptom` is
false, so the inventory probe, `loadSymptomResponse` and the audit insert are all skipped. The
reads still tolerate a missing table (42P01 / PGRST205) for the window between deploying and
applying 144 on a project whose prompt DOES require the symptom — the readiness check then refuses
with `503 response_copy_missing` rather than running without the copy.

**The user-prompt label is DOMAIN-AWARE (2026-12-06, no migration).** `updateLabelFor`
(`src/lib/childModel.ts`): **moosii keeps `PARENT UPDATE` byte-identically** (pinned by a test — the
live prompt is tuned against that exact wording), and domains with no child model get `UPDATE`. It
was hardcoded, which was the one piece of parent language a prompt rewrite could not remove.

**`child_id` is DOMAIN-SCOPED (2026-12-06, no migration).** It is **required on `moosii`**
in both caller modes — same `400 invalid_request` with the same message `child_id is
required` as before — and **not accepted on `financial` or `onward`**, which have no child
in their data model (`domainHasChildModel`, `src/lib/childModel.ts`, the same shape as
`domainHasAgeAxis`). On those two the field is omitted and the call scopes to the user
alone; **sending one anyway is `400 invalid_request` "child_id is not accepted on the
<domain> deployment"** rather than being ignored, because there are no rows for it to name
and a dangling uuid would be stamped onto `user_update_events.child_id` and every audit row
linked to it. Consequences of the no-child path, all pre-existing structure:
- `user_update_events.child_id`, `distress_detections.child_id` and
  `health_detections.child_id` are already **nullable** and carry `null`.
- **No milestone fact is ever resolved or written** (`milestoneFactsAllowed`): `p_milestones`
  is `[]`, so `apply_classification`'s single `INSERT INTO child_milestones … SELECT
  p_child_id, … FROM jsonb_array_elements(p_milestones)` (migration 021 — the only place the
  argument is used) selects zero rows and the `NOT NULL` `child_milestones.child_id` is never
  touched. `milestones_recorded` is `[]`.
- Child age is simply unknown, so the child-health layer stays off exactly as it already is
  on those deployments (it also needs the 080–082 tables AND `child_health` in the prompt's
  `output_schema`).
- The app-mode **ownership check is unchanged** and still applies to admins identically; it
  just only has something to check when a child was actually named.

```
POST /classify-update
Authorization: Bearer <jwt>
Body: {
  user_id?: string,    // PRESENCE = console mode (admin-gated). Omit = app mode (self-scoped).
  child_id?: string,   // REQUIRED on moosii; NOT ACCEPTED on financial/onward (400).
                       // app mode: must be children.parent_id === caller uid (else 403)
  raw_text: string,
  persist?: boolean,   // console: as given (default false). app: always true (forced)
  apply?:   boolean    // console: as given (default false). app: always true (forced).
                       // apply=true IMPLIES persist=true (see invariants).
}
→ 200 {
  classification: {
    relevant: boolean,            // false = no actionable signal (the COMMON case)
    signals: [
      { type: string,             // e.g. "milestone" | "concern"
        value: string,            // e.g. "crawling"
        confidence: number,       // 0..1
        evidence_span: string }   // substring of raw_text that triggered it
    ]
  },
  proposed_enrichments: [         // tracks proposed (and, when apply=true, activated)
    { action: "activate_track",
      track_id: string,           // validated against the real catalog before return
      track_name: string,
      confidence: number,
      source_signal: string,
      applied: boolean,           // apply=false → always false; apply=true → true if activated
      reason?: string }           // on a skip: 'already_active' | 'manual_override'
  ],
  milestones_recorded: string[],  // milestone names written this apply ([] unless apply=true)
  ack_message: string | null,     // parent-facing acknowledgment (slice 4). Outcome → template
                                  //   key → one random ACTIVE response_templates variant (excludes
                                  //   the user's last-served for that key). null when distress is
                                  //   present (strain+), when the child-health band is same_day or
                                  //   emergency (they REPLACE the ack), or no template. Still shown
                                  //   with a routine band (H-D7).
  redundant_questionnaires: [     // SUPPRESS (slice 3): questionnaires this update makes redundant.
    { questionnaire_id: string,   // mapped (questionnaire.milestone_id) to a milestone this update resolves
      questionnaire_name: string,
      milestone_id: string }      // the milestone whose fact makes it redundant
  ],                              // apply=true → the milestone is now a fact; apply=false → PROJECTED (no writes). [] when none.
  distress: {                     // DISTRESS (slice B) — detection LIVE, content PROVISIONAL.
    detected: boolean,            // tier !== 'none'
    tier: 'none'|'strain'|'overwhelm'|'safety',
    evidence_span: string|null,   // verbatim substring that drove the tier; null for none
    response: { message: string, resources: [ {label,value,kind:'phone'|'text'|'url'} ] } | null,
    parse_failed: boolean,        // true ONLY when the assessment was UNREADABLE after retries
                                  //   and defaulted to none (marked + audited, never silent none).
    downgraded_from: 'strain'|'overwhelm'|null   // ADDED (083): set when the symptom-only backstop
  },                              //   narrowed the tier to none (marked + audited). NEVER safety.
                                  // response = the distress_responses row for the tier (null for none)
  child_health: {                 // ADDED (080–083) — PROVISIONAL. null when not configured on the
    concern: boolean,             //   project/prompt (e.g. financial).
    band: 'emergency'|'same_day'|'routine'|null,   // decided in CODE from age + health_urgency_rules
    age_months_used: number|null, // the classified child's age; null = unknown → highest band for the flag
    findings: [ { flag: string, temperature_c: number|null, duration_hours: number|null, evidence_span: string } ],
    matched_rule_ids: string[],
    unmatched_flags: string[],    // recognised flag with no rule at this age → routine (seed gap)
    response: { message: string, resources: [ {label,value,kind} ] } | null,  // health_responses row for the band
    parse_failed: boolean         // unreadable after retries → band null, marked + audited
  } | null,
  physical_symptom: {             // ADDED (144 + onward/009/010) — PROVISIONAL. null unless the
    present: boolean,             //   active prompt REQUIRES physical_symptom (onward only).
    evidence_span: string,        //   verbatim substring, '' when present is false
    parse_failed: boolean,        //   unreadable after retries → present FALSE, marked + audited
    suppressed_enrichments: [     //   proposals the symptom gate DROPPED (never added to the plan)
      { action, track_id, track_name, confidence, source_signal,
        applied: false,
        reason: 'symptom_reported'|'symptom_unreadable' }
    ]
  } | null,
  responses: [                    // ADDED (080–083, extended 2026-12-06): support responses in
    { kind: 'distress'|'health'   //   PRECEDENCE order (H-D7): safety > emergency > SYMPTOM >
          |'symptom',             //   same_day > overwhelm/strain > routine. Mixed updates carry
      level: string,              //   every one that applies. [] when none. The ack is separate
      message: string,            //   (ack_message) and comes after these — and safety, emergency,
      resources: [ {label,value,kind} ] }   //   same_day and SYMPTOM each REPLACE it.
  ],
  provenance: {
    model: string, prompt_version: string,
    catalog_version: string, correlation_id: string,
    health_rules_version: string|null   // ADDED (080–083): content hash of the active flags + rules
  }
}
→ error: { error: { code, message } }   // standard envelope (§Conventions)
```

**Invariants that hold as the feature grows (shape never changes):**
- `redundant_questionnaires` (slice 3) and `distress` (slice B) were PRESENT-BUT-
  EMPTY from day one and now both populate — the shape never moved.
- `relevant: false` is a valid, expected, COMMON outcome — not an error. The
  classifier is prompted to prefer it and not stretch for weak matches.
- Proposed `track_id`s are always validated against the real catalog before
  returning; unresolved ids are dropped (anti-hallucination gate, same discipline
  as §2e validating `add_threshold` against real answer scores).
- Nothing mutates user state unless `apply=true`. With `apply=false` (default),
  classification is pure. `apply=true` activates the proposed tracks (slice 2 —
  see below) and each enrichment's `applied` flag reports the outcome.
- **`apply=true` IMPLIES `persist=true`** — an applied classification is always
  logged, because provenance (`user_track_activations.source_ref` /
  `child_milestones.source_ref`) points at a real `user_update_events` row; dangling
  refs are not allowed. The endpoint upgrades `apply=true, persist=false` explicitly.

**App-facing free-text input remains gated:** no REAL PARENTS until the distress
tiers + response content are clinically confirmed (see
`docs/provisional-clinical-decisions.md`). Detection and provisional content being
live does NOT open the gate. The gate MOVED (detection is built), it did not vanish.

**Prompt + catalog:** classifier prompt lives in the DB `prompts` tables
(`prompt_type='classify_update'`), versioned, per the no-hardcoded-prompts rule.
The catalog (every track's name+description + the questionnaires that route into
each, read from `questionnaire_response` via the §7 view) is assembled fresh per
call through one function and stamped as `catalog_version` for provenance — so the
later swap from "whole catalog" to "filtered candidate set" is a one-function
change with no contract impact. Track DESCRIPTIONS are load-bearing here, same
single source of truth as §2a / §2e.

**Append-only log:** `user_update_events` stores raw prose verbatim (`user_id`,
`child_id`, `raw_text`, `source`, `created_at`, `processing_status`,
`correlation_id`) — source of truth, never mutated. Written only when
`persist=true`. Derived classifications are separate linked rows, never
overwriting the prose.

**Build slices:** (1) dry-run classify-and-propose, synchronous, no apply [this
section]; (2) enrich-apply — activate proposed tracks via the existing
`user_active_tracks` machinery when `apply=true`; (3) suppress —
`redundant_questionnaires` populates, gated to suppressible questionnaires only,
clinical screens structurally never-suppressible [DELIVERED, below]; (4) distress
detection + provisional response [PROVISIONAL DELIVERED, below] then app-facing
input (still gated). Later slices only fill fields; they don't change this shape.

**Slice 1 — DELIVERED** (`POST /classify-update`, JWT, synchronous): prompt in DB
(`prompt_type='classify_update'`, migration 016); catalog assembled fresh per call
via `assembleCatalog()` and hashed for `catalog_version`; provider via
`CLASSIFY_WRITER` (default openai). Confidence floor `0.6` (below → dropped, and if
no signal survives → `relevant:false`). Proposed `track_id`s validated against the
catalog; unresolved dropped. `prompt_version` = `sha256(system_message)[:12]`.
`persist=true` writes `user_update_events` (raw prose) + `user_update_signals`
(derived, with `matched`/`matched_track_id` for later unmatched-signal queries).

**Slice 2 — DELIVERED** (`apply=true`, migrations 019–020): activates proposed
tracks as per-user overrides in `user_mlp_mods (action='add')` — the base table the
`user_active_tracks` view unions — and records milestone facts, atomically via the
`apply_classification()` fn. Then `rebuildOneUser()` runs AFTER commit (retryable;
a rebuild failure is logged, not rolled back). Per proposal: skip `already_active`
if the pair is already in `user_active_tracks`; skip `manual_override` if the latest
mod is a human `delete` (no backing `user_track_activations` row) — inference never
overrides an explicit human action. Each activation writes a `user_track_activations`
row (`source='classify'`, `source_ref` = the mod id, confidence) — classify vs manual
is always distinguishable by that row. Milestone-type signals resolve (alias-based)
to `milestones` and write `child_milestones` (first-reach-wins), **independent of
whether any track activated** (so `sleeping_through_night`, which no track serves,
still records). `apply=true` implies event persistence (for `source_ref`).

**Slice 3 — DELIVERED** (SUPPRESS, migration 023): a questionnaire whose answer is
equivalent to a recorded fact stops surfacing for that user. The whole slice rests
on one **structural** rule (no toggle):

- **Suppressibility = having a milestone mapping.** `questionnaire.milestone_id`
  (nullable FK) is the ONE canonical questionnaire↔milestone link. MAPPED = the
  questionnaire is redundant for a user whose child already has that milestone.
  UNMAPPED (NULL) = **unsuppressible by construction** — there is no mapping row to
  consult, so no code path can suppress it. Clinical/safety screens map to nothing
  (no milestone exists for e.g. depression) and stay NULL — they can never be
  inference-suppressed. This is the roadmap's hard rule made structural.
- **Derived, not stored.** Milestones are monotonic (a fact never un-happens), so
  suppression needs no state table, no un-suppress, no contradiction handling. At
  MLP build time (`rebuildOneUser` → `generateFullMLP`, PER-USER, not the pool view
  and not the rpc), a questionnaire mapped to milestone X is excluded for a user
  whose (youngest) child has fact X — computed fresh each rebuild from
  `child_milestones`, same correctness-by-construction as `user_active_tracks`.
- **Default-to-surface.** Any doubt — unresolved/dangling mapping, missing child,
  RLS hiccup, error — logs a warning and yields an EMPTY exclusion: the
  questionnaire SURFACES. Suppression fires ONLY on a positive, resolved
  `(child, milestone)` fact match. A bug here can only over-surface, never silently
  hide a questionnaire.
- **`redundant_questionnaires` in the response** reports the questionnaires this
  update makes redundant (mapped to a milestone it resolves). `apply=true` → those
  milestones are now facts; `apply=false` → PROJECTED from proposed facts, no writes.
- **WRITE direction — DELIVERED (the check-in milestone writer).** When a parent
  COMPLETES a `kind='checkin'` questionnaire and a chosen answer carries a
  `record_milestone` action, the fact is written to `child_milestones`
  (`source='questionnaire'`, `source_ref = questionnaire_user_answers.id` — the answer
  row; `confidence` NULL, as it is an explicit answer, not the classifier's inference).
  This is the keystone that RETIRES a check-in: fact → milestone suppression → the
  check-in drops from the plan permanently. Mechanics (`src/mlp/recordCheckinMilestones.ts`,
  wired into `POST /mlp/recompute`):
  - **Placement:** runs INSIDE the recompute, BEFORE `rebuildOneUser`, so the just-written
    fact drives suppression in the SAME rebuild — a check-in retires in one recompute call.
    No new endpoint (the app already calls recompute after a completed questionnaire), and
    no permanent-miss window: the write rides the same call as the rebuild.
  - **Three gates:** COMPLETION (a `completed_items` row for the questionnaire — a bare
    answer row is not enough; "finished and submitted" is structural, so a future
    partial-save/resume can't stamp a permanent fact off an abandoned session), KIND
    (`q.kind='checkin'`, defense-in-depth like view 049), and ACTION
    (`action_type='record_milestone'`; migration 051 caps it at one per answer).
  - **STRICT single-child:** writes only when the user has EXACTLY ONE child (a count, not
    a resolver). Zero or 2+ children → writes nothing and logs a structured skip
    (`user, questionnaire, milestone, child_count`). Rationale: the fact is permanent and
    monotonic with no un-record path, so a skipped write (re-asks — annoying, honest) beats
    a wrong write (unrecoverable).
  - **Idempotent:** `ON CONFLICT (child_id, milestone_id) DO NOTHING` — re-running a
    recompute neither duplicates nor errors, and a fact the classifier already recorded is
    left untouched (first-reach-wins).
  - **Failure-isolated:** the writer NEVER breaks the recompute — any error logs and the
    rebuild proceeds (default-to-surface: a missed write just re-asks next time).
  - Suppression still READS `questionnaire.milestone_id` (the questionnaire→milestone link,
    one link two directions) — the writer's `record_milestone.milestone_id` should match it;
    no parallel mapping was added.

**Slice B — PROVISIONAL DELIVERED** (DISTRESS, migrations 024–025): detection is
LIVE, response content is PROVISIONAL, app delivery is slice 4 (still gated). The
clinical owner was unavailable (~2 weeks), so this was built to provisional
clinical calls structured so her review is config/content edits, not rebuilds —
tier boundaries in the DB prompt, copy in `distress_responses` (`is_provisional`).
Every clinical judgment is logged in `docs/provisional-clinical-decisions.md` (the
review agenda; the safety-tier intrusive-thoughts wording is flagged TOP priority).

- **Detection** — the classifier gains a SEPARATE, mandatory distress duty
  (migration 024): a `distress { tier, evidence_span }` object, `tier ∈
  none|strain|overwhelm|safety`. It runs OPPOSITE to track matching — LENIENT, NO
  confidence floor, CONSERVATIVE-UPWARD, safety near-deterministic (any safety
  language → `safety`, not weighed against upbeat content), and it COEXISTS with
  signals (a milestone signal AND tier safety at once). Distress NEVER routes
  through tracks; `proposed_enrichments` is unchanged by tier. False positives are
  acceptable; a missed distress is the failure.
- **Response** — the `distress` field carries the `distress_responses` row for the
  tier (`message` + `resources[]`), `null` for none. `detected = tier !== 'none'`.
- **Persistence** (`persist=true`, which `apply=true` forces): the tier lands on
  `user_update_events.distress_tier`; every strain+ detection also writes a
  `distress_detections` audit row (the item-10 analog log). A `persist=false`
  preview returns the payload but writes nothing (console test data — decision D10).
- **Unreadable assessment never silently becomes none** — a garbled distress tier
  is first NORMALIZED (near-misses like "Safety" coerce), then RE-ASKED (retry up to
  3×), and only then defaulted to none with `parse_failed=true` in the response AND a
  `distress_detections(parse_failed=true)` audit row. The audit distinguishes
  "assessed none" (no row) from "couldn't read it" (parse_failed row) — see decision
  D11. Defaulting toward none in the wrong direction would violate the slice's core
  asymmetry; it doesn't.
- **apply is unchanged by distress** — enrichments, milestone facts, suppression
  all behave identically regardless of tier.
- **The gate MOVED, not vanished:** detection + provisional content live ≠ open
  gate. No real parents until clinically confirmed.

**Parent-facing acknowledgments — DELIVERED (`ack_message`).** `response_templates`
(migration 026) holds AUTHORED ack copy — never generated — with MULTIPLE VARIANTS
per `key`. At response assembly (BACKEND-side, not app-side) the outcome maps to a
key and one ACTIVE variant is drawn at random, **excluding the user's last-served
variant** for that key (`user_template_history`, migration 027, upserted per
user/key). Precedence — ONE rule at the top: **distress (strain+) leads → no ack,
`ack_message: null`** (the distress response carries the moment). Otherwise:
applied track(s) + milestone → `milestone_recorded`; tracks only →
`track_added` / `track_added_plural`; milestone only → `milestone_only`; else →
`nothing_matched`. `{milestone_name}` renders `milestones.label` (never the taxonomy
name). History I/O is non-fatal — a best-effort ack never breaks a classification.
CMS editors manage the copy via the `is_admin()`-gated write policy (same gate on
`distress_responses`).

**Child health — PROVISIONAL DELIVERED** (migrations 080–083, 2026-09-15; decisions H-D1..H-D9 in
`docs/provisional-clinical-decisions.md`). A third, mandatory, separate extraction on every update.
The launch gate is unchanged.
- **Extraction, not triage** — the classifier returns `child_health { concern, symptom_span, findings }`
  using ONLY keys from `health_red_flags` (rendered into the user message as `HEALTH FLAGS`), with
  temperature and duration copied as written. It is never told the child's age.
- **Band in code** (`src/classify/healthUrgency.ts`) from the classified child's age
  (`children.birth_year/birth_month`, same formula as `user_mlp_data`) and `health_urgency_rules`:
  a rule matches when age ∈ [min, max) (any age if unknown), temperature ≥ min or NOT STATED, and
  duration ≥ min (an unstated duration never matches); the highest band wins; a recognised flag with
  no rule → routine. `response` is the fixed `health_responses` row for the band.
- **Distress narrowing** (D2/D4 proposed change) — prompt rule 6 plus a code backstop: strain/overwhelm
  whose only evidence is the child's symptom wording becomes none with `distress.downgraded_from`
  set and a `distress_detections` audit row. **Safety is never downgraded.**
- **Precedence** (`responses[]`, H-D7) — safety distress > emergency > same_day > overwhelm/strain >
  routine > ack. same_day/emergency replace the ack; routine is order-only.
- **Persistence** (`persist=true`) — `user_update_events.health_band`; a `health_detections` audit row
  for any band or an unreadable assessment (`parse_failed`, never a silent "no concern").
- **Never enriches** — child health does not route through tracks, record milestones, or change apply.
- **Version skew** — on a project without the health tables or the 083 prompt, `child_health` is
  `null` and everything else behaves exactly as before.

---

## 2k. Review lesson content (AI reviewer) — DELIVERED (slices 1–2)

`POST /jobs { type:'review_lesson', input:{ lesson_id, review_type } } → 202 { job_id }`.
A **READ-ONLY** AI reviewer that produces FINDINGS for human judgment. It never edits
content, never approves/rejects, never emits a verdict/score. `review_type`:
`best_practices` (voice, AI-tells, reading level, structure), `factual_smell`
(confident specifics that warrant a HUMAN check — flagging, NOT fact-checking), or
`doc_grounded` (proof the cards against the lesson's linked authority documents — see
below).

Loads the lesson's cards (`lessons → segments → sub_segments`), assembles the review
prompt from the DB (`prompts` row `prompt_type='review_<review_type>'`; the provider is
DERIVED from the row's model via `providerForModel`, and `REVIEW_WRITER` (default `openai`)
is only the fallback for a row with no model — live `review_doc_grounded` rows are
`gemini-2.5-flash` on both projects), calls the LLM, parses structured findings, and
inserts `content_findings` rows. AI-logged with the job id as `correlation_id`.
A `{{card_positions}}` token in the system message is replaced by the shared block, and the
job aborts if the token is present with no block. Only non-empty cards are loaded, across
ALL the lesson's segments; the job fails on "no segments" / "no content cards".
`best_practices` uses its own output shape (`category, card_title, note, quote`): it anchors
by card TITLE, forces `severity='info'`, drops unknown categories, and writes
`content_findings.category`. That column exists live on both projects, but no migration
file in this repo creates it (backlog P3).

**`jobs.result` on success:**
```json
{
  "lesson_id": "uuid", "review_type": "best_practices", "correlation_id": "uuid (= job id)",
  "provider": "openai", "model": "gpt-4o",
  "findings_count": 3, "lesson_level_count": 1, "card_level_count": 2
}
```

**Two structural rules (not tonal):**
- **Read-only by construction** — the job writes ONLY `content_findings` (+
  `ai_generation_log`, like every AI call). No approve/reject/regen/content-write
  capability exists in its code path.
- **Findings-or-silence** — output is a list of specific flagged issues, possibly
  **empty**. There is NO pass / score / verdict field anywhere (schema, prompt, or
  parse). An empty findings list means **nothing was flagged, not that the content is
  endorsed**. (`findings_count: 0` with `jobs.status='succeeded'` is valid silence.)

**Unparseable / truncated model output → the job FAILS visibly** (thrown error,
`jobs.status='failed'`) and writes **zero** findings — a parse failure is never
silently reported as "nothing flagged".

**`content_findings` (migration 035)** — one row per flagged issue; the CMS renders and
humans work these rows:
```
id, correlation_id (the review run = job id), review_type,
lesson_id (FK lessons, NOT NULL), sub_segment_id (FK sub_segments, NULL = LESSON-LEVEL / cross-card),
finding (text), severity ('info'|'warning'|'issue' — reviewer-assigned ADVICE, humans may ignore),
status ('open'|'dismissed'|'addressed', default 'open'), created_at,
dismissed_at/dismissed_by, addressed_at/addressed_by (audit),
-- doc_grounded additions (migration 036; NULL for best_practices/factual_smell):
finding_kind ('contradicted'|'unsupported'|'cross_doc_disagreement'),
source_document_id (FK source_documents, ON DELETE SET NULL),
source_version_label (COPIED snapshot of the doc's version AT REVIEW time — staleness),
claim_quote (the card claim), source_passage (the source text, or 'no passage found'),
category (best_practices only — see above)
```
Anchoring: a finding names a card via `card_ref` = the exact card_id; the handler maps
it to `sub_segment_id`, `null`/unknown → lesson-level (never mis-anchored to a wrong
card, never dropped). **Re-run behavior (slice 1):** a re-run INSERTS new rows;
previous rows remain, distinguishable by `correlation_id`. Cross-run deduplication /
fingerprinting is **deferred to slice 3**.

**Content regen clears a card's findings.** Regenerating content deletes the affected
cards' findings (they describe content that no longer exists): whole-segment regen and
first-time/batch generate DELETE+reinsert cards, so `content_findings.sub_segment_id ON
DELETE CASCADE` removes their findings automatically; single-card regen UPDATEs in place
(no cascade) so it deletes that card's findings explicitly. **Lesson-level findings
(`sub_segment_id NULL`) are NOT touched by a regen** — a cross-card observation may still
hold; re-run the review to refresh them.

### 2k-doc. `doc_grounded` review — DELIVERED (slice 2)

`review_type:'doc_grounded'` proofs the lesson's cards against the **authority
documents linked to that lesson** (§2l). It loads all cards + ALL linked docs into one
call. **Zero linked docs → the job FAILS legibly** (`"No source documents linked …"`),
never an empty success.

**Three-way rule (the noise guard).** Every claim is classified against the source:
- **supported** → say nothing.
- **not-addressed** (source is simply silent) → **say nothing. NOT a finding.** (Content
  merely uncovered by the source is not flagged — otherwise coverage-silence drowns
  signal.)
- **contradicted** → finding, `finding_kind='contradicted'`, `severity='issue'`.

Plus two more finding kinds: **specific-but-unsupported** (a confident specific — stat,
number, named threshold, strong medical claim — with NO provenance in ANY linked doc;
`finding_kind='unsupported'`, `severity='warning'`, `source_passage='no passage found'`)
and **cross-document disagreement** (two linked docs disagree; `finding_kind=
'cross_doc_disagreement'`, `severity='warning'`, flagged **for human adjudication — the
AI never picks a winner**). The server drops any finding whose `finding_kind` isn't one
of these three (belt-and-suspenders on the noise rule). The kind→severity mapping is
**prompt-only**: the server keeps any valid severity the model returns (default `info`).
`claim_quote` / `source_passage` are stored as returned and are not checked to be real
substrings. A finding naming an unknown doc_id is kept with NULL `source_document_id` /
`source_version_label`. Docs are loaded by the shared loader `src/lib/sourceDocuments.ts`
`loadLinkedDocs` (also used by §2b `use_source_documents`) in a **deterministic order: name,
then id** (since 2026-10-12; before that the order was unspecified). The review prompt is
otherwise byte-identical (golden test `reviewPrompt.test.ts`). There is **no size cap and no
truncation**: `app_settings.grounding_max_chars` applies to generation only.

**It checks CONSISTENCY WITH THE DESIGNATED SOURCE, not truth** — a card that disagrees
with the source is a finding even if the card might be "right"; the human decides.

Each doc_grounded finding carries `claim_quote` (the card claim), `source_passage` (the
exact source text, or `'no passage found'`), `finding_kind`, `source_document_id`, and
`source_version_label` — the doc's `version_label` **snapshotted at review time**. That
snapshot is the **staleness signal**: a finding recorded against `'2021'` stays `'2021'`
even after the doc is revised to `'2021-rev'`, so "reviewed against an old version" is
computable (compare to `source_documents.version_label` live). Updating a doc does NOT
cascade to existing findings.

## 2l. Source documents (authority library) — DELIVERED

Admin (JWT). The authority docs `doc_grounded` proofs against. **Ingestion is
paste-only for v1** — `body` is already-extracted text (no PDF/upload path yet; a later
slice can add extraction that writes the same `body`).
```
GET    /source-documents                      → { source_documents: [ {id,name,origin_url,version_label,authority_note,created_at,updated_at} ] }  // body omitted (large)
GET    /source-documents/:id                  → { source_document: {…, body}, linked_lessons: [lesson_id] }
POST   /source-documents                      body { name, body, version_label, authority_note?, origin_url? } → 201 { source_document }
PATCH  /source-documents/:id                  body { body?, version_label?, authority_note?, name?, origin_url? } → 200 { source_document }   // a new body + version_label revises the doc; existing findings KEEP their recorded version (staleness, not a cascade)
DELETE /source-documents/:id                  → 204   // cascades link rows; findings keep their version snapshot (FK ON DELETE SET NULL)
POST   /source-documents/:id/links            body { lesson_id } → 201 { ok, lesson_id, source_document_id }   // link a lesson (idempotent); missing lesson/doc → 404 not_found
DELETE /source-documents/:id/links/:lesson_id → 204   // unlink; no such link → 404
GET    /lessons/:id/source-documents          → { source_documents: [ {id,name,version_label,chars} ] }   // a lesson's linked docs, no body; name-then-id order; [] if none; unknown lesson → 404 not_found
```
PATCH: blank `name` / `body` / `version_label` are ignored (they cannot be cleared); blank
`origin_url` / `authority_note` clear to NULL; an empty patch → 400 `invalid_source_document`.
`GET /lessons/:id/source-documents` (admin JWT, mounted on the lessons router, 2026-10-12)
lets the CMS check before offering `use_source_documents` (§2b): `chars` is the body length,
and the sum of `chars` is what the generation cap (`app_settings.grounding_max_chars`)
is checked against.

`source_documents`: `id, name, body (extracted text), origin_url?, version_label
(human, e.g. '2021'/'AAP 2022'), authority_note (who designated it + why — a HUMAN
decision), created_at, updated_at`. `lesson_source_documents`: `(lesson_id,
source_document_id)` PK — **lesson-level linkage by design** (a review reads all the
lesson's cards against all linked docs). Both tables are internal/content-bearing and
on the **RLS sweep** (`docs/rls-sweep.md`): RLS enabled, no anon read.

---

## 2m. Track coverage audit — analyze → propose → accept

A review-before-insert front-end to lesson ideation: analyze a track's EXISTING lessons
(stubs — pre-content) against its topic + age span and propose gap-filler stubs. Splits
the comparative gap-fill that `generate_lessons` already does — the **analysis writes
NOTHING**; a human picks; a separate **sync accept** inserts via the same atomic RPC. No
generation-pipeline change.

**ON AN ACTIVITY TRACK IT READS `activity_set` (A2 REVISED, 2026-12-05).** It used to be refused
with `400 activity_track_not_auditable`; **that code is GONE** and nothing returns it any more.
The reason: this audit is the CMS's only generate door — the CMS never calls `generate_lessons`
directly — so refusing it left an activity track with no way to generate anything at all.

On a track whose `is_activity_track` is true the job runs normally and loads
`prompt_type = 'activity_set'` instead of `'coverage_audit'`. **Both shapes of the job are
covered**: generate-on-empty (no existing items) and the gap audit (some already there). Three
things differ and nothing else:
- **the prompt row** — `activity_set`, the same row `generate_lessons` uses on a flagged track;
- **two headers in the runtime message.** `EXISTING LESSONS IN THIS TRACK — map coverage across
  subtopic … propose ONLY gap-fillers; do not duplicate or closely overlap these` becomes
  `EXISTING ACTIVITIES IN THIS TRACK — do not propose an activity whose ACTION is already here; a
  similar subject is fine, the same gesture is not`, and the empty-track line becomes
  `None yet — propose a starting set for this track.` The lesson wording is the OPPOSITE of what
  the activity prompt is told to do (it allows two activities about the same thing and rejects the
  same ACTION twice), so leaving it would have the runtime message fight the seeded prompt.
  Everything else — TRACK, AVAILABLE TOPICS, the priority-anchor line, AUTHOR INSTRUCTIONS — is
  byte-identical;
- **the shape translation**, below.
`ai_generation_log.operation` is `activity_set_audit` rather than `coverage_audit` on that path,
and its `notes` carry `prompt_type` and `kind`.

**THE RESPONSE SHAPE DOES NOT CHANGE** (API conventions: app-facing shapes only grow). The two
prompt rows answer differently — `coverage_audit` returns `{ coverage_read, proposals[] }`,
`activity_set` returns `{ classes[] }` (the same stub, with no `fills_gap`) — so the backend
translates (`src/lib/activityTracks.ts`, pure and unit-tested):
- every stub field passes through **verbatim**: `lesson_name`, `internal_name`, `description`,
  `topic`, `priority`, `min_child_age`, `max_child_age`, `band_rationale`, `safety_sensitive`,
  `coverage_rationale`. So accepting an activity proposal persists exactly what accepting a lesson
  proposal persists;
- **`fills_gap` is filled from that proposal's own `coverage_rationale`**, not invented. On the
  activity prompt that field means "why this activity belongs AND how it DIFFERS IN KIND from the
  others", which is the one-line justification this slot renders. `coverage_rationale` is kept
  alongside it, so nothing is lost;
- **`coverage_read` is written by the BACKEND**, because the stub schema has no such field and the
  key cannot simply go missing. It is a statement of fact that says so in its own text, and
  `thin_areas` is `[]` — an activity track has no thin areas, because the bar is variety of KIND,
  not topic coverage.

**Accepted through the UNCHANGED accept path.** `POST /lessons/coverage-accept` already stamps
`lessons.kind` from the track (A1), so an activity track's proposals land as `kind='activity'`
with no new route and no new field.

**The ONE case still refused: `400 activity_set_prompt_missing`** — a deployment that flagged a
track but never seeded the prompt. The message is the same sentence `generate_lessons` gives,
because the fix is the same: *"no activity_set prompt for this domain: … Seed one for this
deployment, or clear tracks.is_activity_track."* Named by the precondition before any job row
exists; the handler would fail with the same sentence anyway, as its second line of defence. A
LESSON track never triggers that lookup at all. Seeded as of 2026-12-05: **onward only**
(`migrations/onward/004`) — financial and Moosii have no `activity_set` row yet, so a flagged
track there gets this 400.

**Analyze — `POST /jobs { type:"coverage_audit" }`** (admin/internal). Async job (202 +
job; poll `jobs.result`).
```
input: { track_id, min_child_age?, max_child_age?, author_instructions? }
  // age span precedence: a SUPPLIED span always wins (operator override); derivation from
  // existing lessons' [min,max] is the FALLBACK when the span is omitted; the span is
  // REQUIRED when the track has zero lessons (tracks carry no age range column to derive from).
  // `age_span_used` in the result reports which span was applied.
  // NO AGE AXIS (DOMAIN=financial since 2026-09-18, and DOMAIN=onward since 2026-12-02 — only
  // moosii has one, src/lib/ageAxis.ts): the span is never
  // required and a supplied one is IGNORED (the CMS sends 0/1200 for its hidden field); the
  // prompt gets no "Age span to cover" line and maps coverage by subtopic only; the result
  // carries age_span_used: null and track.min_age/max_age: null, and financial's prompt (089)
  // returns null proposal ages (D-C1) and "all" in every thin_areas.age_band. Moosii unchanged.
  // author_instructions: authoritative per-run guidance, injected as an AUTHOR INSTRUCTIONS
  // block — same semantics as generate_lessons (overrides on conflict); absent → no block.
jobs.result: {
  track: { id, name, description, min_age, max_age },
  age_span_used: { min, max } | null,   // null = no age axis (financial)
  coverage_read: { summary, thin_areas: [ { area, age_band, note } ] },
    // The audit's assessment, emitted BEFORE proposing (it's what forces whole-span
    // reasoning). `area` = the subtopic, FREE-FORM prose — deliberately NOT the
    // allow-set-constrained `proposals[].topic`. Both `area` and `age_band` are always
    // present; the literal "all" in either means it spans every subtopic / every age band.
    // On an empty track, `thin_areas` enumerates the major uncovered areas across the span.
    // ON AN ACTIVITY TRACK this is written by the BACKEND and thin_areas is [] — see above.
  existing_lessons: [ { lesson_name, description, min_child_age, max_child_age, priority, topic } ], // echoed for side-by-side
    // the track's existing ITEMS — activities on an activity track; the key keeps its name
  proposals: [ { lesson_name, internal_name, description, min_child_age, max_child_age, topic, priority,
                 band_rationale, safety_sensitive, coverage_rationale, fills_gap } ],
  model,
  prompt_type,   // ADDITIVE 2026-12-05: 'coverage_audit' | 'activity_set' — which door ran
  kind           // ADDITIVE 2026-12-05: 'lesson' | 'activity' — what an accept will stamp.
                 // The same two fields generate_lessons reports, so a CMS or a log can tell
                 // without re-reading the track.
}
```
Each proposal carries `topic` (from the topics allow-set) + `priority` — the fields the
accept tail needs — plus, for display: **`fills_gap`** (which gap it fills — a subtopic, an
age band, or both) and **`coverage_rationale`** — *`coverage_rationale` IS the per-proposal
display rationale the CMS renders; there is **no** bare `rationale` field, and one must not
be invented.* `band_rationale`/`safety_sensitive` are display-only too (the accept RPC drops
them). **Nothing is written**; proposals are ephemeral (this payload) until accepted.
**Zero proposals is a correct result** on a well-covered track (findings-or-silence — the
prompt forbids padding, and no code cap is enforced because accept is human-gated
per-proposal). Prompt: a `prompts` row, `prompt_type='coverage_audit'` (migration 0006 —
derived from the `'lesson'` system_message, six sections byte-identical).

**Accept — `POST /lessons/coverage-accept`** (admin JWT). **Sync** (an insert, no LLM). Since
2026-12-04 it reads the track row first, so it now answers **`404 track_not_found`** for a
`track_id` that does not exist (previously the RPC would have failed with an FK error as a 500),
and it stamps `lessons.kind` from `tracks.is_activity_track` exactly as `generate_lessons` does —
an accept can never mix kinds inside a track.
Per-proposal — the CMS sends only the picked proposals (they aren't stored):
```
body: { track_id, proposals: [ { lesson_name, description, min_child_age, max_child_age, topic, priority,
        safety_sensitive?, band_rationale?, curator_note?, internal_name? } ] }
→ 200 { ok, track_id, lessons_created, lessons_existing, lessons: [ { id, lesson_name, description, created } ] }
→ 422 unresolved_topic  // a topic outside the allow-set → fail-loud, NOTHING inserted (identical to generate_lessons)
```
**Idempotent per (track, name) — migration 062.** Accepting a proposal whose `lesson_name` is
already live in that track does **NOT** create a second lesson: the RPC returns the EXISTING
row with `created: false`, and it is counted in `lessons_existing` rather than
`lessons_created`. Every proposal still comes back with an `id`, so a re-accept is safe and
never leaves the CMS without a reference. Nothing is overwritten — the existing lesson keeps
its content, priority, `curator_note` and any human edits (`DO NOTHING`, deliberately not `DO
UPDATE`; see §5). An **archived** lesson does not block the name: the uniqueness rule is
partial on `archived_at IS NULL`, so archive-then-rewrite works.

Resolves `topic` name→id (fail-loud) then calls `create_lessons_with_segments` — so accepted
stubs are **byte-identical** to ideation-created stubs (unpublished, un-approved, one segment
each) and the downstream batch-generate flow treats them identically. **`band_rationale` and
`safety_sensitive` ARE persisted on accept** — the RPC has inserted both since migration 011,
and the handler forwards them from each proposal (`safety_sensitive` as the model emitted it;
absent → coalesces false / band_rationale NULL). The old "RPC drops them" claim was pre-011
folklore. The proposal's `coverage_rationale`/`fills_gap` stay display-only (never persisted).
Optional **`curator_note`** (nullable text) — CMS-reviewer curation provenance, never
parent-facing, never AI-written — is accepted per-proposal and forwarded (migration 044; absent
→ NULL). **NOTE:** the CMS `acceptPayload` currently sends only the 6-field subset, so accepts
*through the CMS* still default `safety_sensitive`/`band_rationale` until it forwards them; a
direct caller (the bulk import) that sends the full proposal gets them persisted. Optional
**`internal_name`** (the curator catalog handle) is likewise accepted per-proposal and forwarded
(migrations 0008/047); **absent → the RPC coalesces it to `lesson_name`**, so the column is never
left NULL (it is a LABEL in this slice, not a key — no dedup/uniqueness). The stale
`POST /lessons/generate` route is unrelated dead code (flagged for housekeeping, not used here).

---

## 2f. Generate track content (batch orchestrator) — DELIVERED

`POST /jobs { type:'generate_track_content', input:{...} } → 202 { job_id }`.
Fans out over the EXISTING per-unit generators (`generate_segment_content` + optional
`generate_quiz`) across ALL of a track's lessons/segments. No new generation logic —
orchestration + progress only. Content units apply the same structure rule as the job (§2b, migration 117): an
activity gets the `activity_v1` structure block, a lesson its tone's default; a missing / inactive / empty
`activity_v1` fails that activity's unit (recorded, the batch continues), never a lesson's.

```
input: {
  track_id: string,           // required
  tone_id: string,            // required — prompts.id of the segment tone (per-unit content)
  mode?: 'fill_missing' | 'replace',  // default 'fill_missing'
  quizzes?: boolean           // default false — also generate/replace quizzes
}
```

**⚠ `include_approved` WAS REMOVED by slice A1 (migration 129).** It was the one way a batch could
overwrite a human sign-off — and with it an approved image, which cannot be recovered. Sending it
now gets **`400 include_approved_removed`** from `POST /jobs`, before the job row exists; the
handler refuses it again if a job row reaches it another way. To replace approved content,
unapprove the segments you mean first.

**Modes.** `fill_missing` (default, IDEMPOTENT — and the resume mechanism): generate
only for segments with NO content; quizzes only where absent (`quizzes=true`).
Re-running is always safe and completes a killed batch. `replace`: regenerate
PENDING/unapproved content (+ quizzes); APPROVED is **always** skipped. Never destroys approved
work. (Approved = segment `seg_status='complete'`; quiz = all
`quiz_questions.answer_status='approved'`.)

**What a batch refuses to touch, and why (slice A1).** The decisions are one unit-tested module
(`src/lib/approvalSafety.ts`), shared by the content and image batches, so the two cannot drift:

| reason | meaning |
|---|---|
| `published` | the lesson is `is_published` — parent-facing content is never rewritten by a batch |
| `archived` | a **human** shelved it: the lesson's own `archived_at` is set, or its track is `test_group = 'legacy'`, or its track is archived with `mode_archived = false` (invariant 6: archival is DERIVED, so an excluded track excludes every lesson under it). A track hidden only by the **current catalog mode** (`mode_archived = true`, §13) is **NOT** excluded — it is another mode's live catalog, invisible to parents today and buildable today, which is the state of every `live` track while Moosii sits in `mem`. `legacy` is tested by name as well, so a legacy track someone unarchived by hand is still out |
| `approved_images` | a card in the segment holds an **approved** image. Content (re)generation deletes the cards and purges their images first, so the approved picture would be destroyed. Applies in **both** modes, because the purge does not care which mode planned the unit |
| `approved_content` | `replace` only: the segment is signed off |
| `resume` | a dead run in this lineage already regenerated this unit |
| `activity` | **quiz only (slice A2):** the lesson is `kind = 'activity'`. An activity never gets a quiz — there is nothing to test. Its CONTENT is still generated |
| `not_editorially_approved` | **image batch only (slice A2), and only when `only_editorially_approved: true`:** the lesson still has cards awaiting editorial |
| `content_failed` | **RUNTIME, not plan time (2026-11-30):** this segment's content unit failed in this run, so its paired quiz was NOT attempted. It would have died with "no cards" and buried the real error |

Precedence is fixed: `published` → `archived` → (`activity` / `not_editorially_approved`) →
`approved_images` → `approved_content` → `resume`.
Track eligibility is `trackExcludedFromBatch` in that same module; `lessonGateFor` folds the track
into the lesson.
`approved_images` deliberately outranks `approved_content` so the report names the loss that cannot
be undone by re-approving.

**Units, and how they are SCHEDULED.** A unit = a segment's content, or its quiz; each
success/failure is recorded separately and one unit failing NEVER fails the batch. Content lands
PENDING exactly as single-unit generation (`seg_status → 'pending'`); quiz rows insert
`answer_status='pending'`. Bounded concurrency (`BATCH_CONCURRENCY`, default 2).

⚠ **A segment that needs BOTH content and a quiz is ONE sequential task** (fixed 2026-11-30).
They used to be independent queue entries, so with concurrency ≥ 2 a greenfield segment's quiz
could start before its cards existed and failed with *"No cards found for segment …"* — the first
real batch (Adoption, quizzes on) came back 7/7 content succeeded, **5/7 quizzes failed** exactly
that way. Content now runs, then the quiz, inside one task; a segment that ALREADY has cards keeps
its own quiz-only unit, and paired tasks are queued before quiz-only ones. Reporting is unchanged:
`total` still counts content and quiz separately, and both still appear in `per_lesson`.

**If the content half fails, the quiz is SKIPPED, not failed** — reason `content_failed`, so the
run reports the ONE real error instead of a second, misleading "no cards" failure.
`skipped_by_reason` is therefore the only field a RUN can add to after planning;
`done + failed + skipped_by_reason.content_failed` accounts for every planned unit.
Provenance: every unit logs to `ai_generation_log` with `correlation_id = the batch
job.id` — the whole run is one query.

**Progress / result (CMS polls the jobs row, same as everything else):**
```
jobs.result = {
  status: 'running' | 'succeeded' | 'completed_with_errors',
  total: number,             // planned units
  done: number,              // succeeded
  failed: number,            // failed (never fails the batch)
  skipped_approved: number,  // approved units left alone = approved_content + approved_images
  skipped_by_reason: {       // slice A1 — every skip, named; every key always present
    published: number, archived: number, approved_images: number,
    approved_content: number, resume: number, no_content: number,
    activity: number,          // a quiz the plan refused: the lesson is kind='activity'
    not_editorially_approved: number, content_failed: number
  },
  current_unit: string | null,   // e.g. "content:<seg_id>" | "quiz:<seg_id>"
  errors: [ { unit: string, message: string } ],

  // SLICE A2 — ADDITIVE. Every field above keeps its meaning and its value.
  per_lesson: [ {
    lesson_id, lesson_name, kind: 'lesson'|'activity', is_published, archived,
    planned: number,                       // units this lesson contributed to the plan
    planned_by_kind: { content, quiz, image },
    done: number, failed: number,          // a unit that never ran is NEITHER (killed batch)
    skipped: { <reason>: count },          // only the reasons that fired; {} when none
    skipped_total: number,
    errors: [ { unit, message } ],
    tokens: number | null,                 // filled after the run; null on the image batch
    image_calls: number | null,            // image batch only; null here
    findings_count: null                   // slice B (automatic review) fills this
  } ],
  usage: {                                 // null until the run finishes
    ai_calls, tokens_in, tokens_out, tokens_total,
    unattributed_calls                     // logged calls with no entity to map to a lesson
  } | null
}
```
`per_lesson` holds ONE ROW PER LESSON the plan touched or refused — a lesson the plan never
looked at is absent, not a zero row. It is written live (planned / done / failed / skipped /
errors update as units complete) and `tokens` is filled in one pass at the end from
`ai_generation_log` where `correlation_id = job.id`; a lesson row sorts published-first, then by
name, and units with no lesson (orphan segments) land in a single trailing row with
`lesson_id: null`. CSV falls straight out of it. `usage` is the run total from the same log —
including calls that could not be attributed to a lesson, so the total always reconciles even
when a row cannot.
`skipped_approved` keeps its old meaning and is now the SUM of `approved_content` and
`approved_images`, so a CMS reading only that field still sees every approval the batch respected.
`skipped_by_reason` is additive (§API conventions: app-facing shapes only grow).
Written incrementally as units complete. `jobs.status` stays `succeeded`/`failed` (the
CHECK constraint); `completed_with_errors` (⇔ `failed>0`) lives in `result.status`. A
catastrophic failure (track/enumeration) → `jobs.status='failed'`.

**Survival.** NO per-unit state table — the content tables ARE the resume checkpoint.
A killed batch (reaper → `failed` after 10 min, last `result` snapshot kept) is
completed by re-running the same mode. `fill_missing` resumes trivially (already-present
content is skipped). `replace` resumes **derivably too**: its planner skips units whose
content/quiz was (re)generated at-or-after the current failed/running batch lineage's
start (the earliest non-succeeded prior batch for this track, from the jobs table) —
`created_at` is the regen time because the write path delete+inserts, so a re-fired
`replace` skips the dead run's completed units for free (no duplicate spend, no
mixed-vintage output). Excludes images (own flow) and lesson-stub creation
(`generate_lessons`); never auto-approves.

---

## 2g. Generate track images (batch orchestrator) — DELIVERED

```
input: {
  track_id: string,                      // required
  only_editorially_approved?: boolean    // default FALSE (slice A2)
}
```
`POST /jobs { type:'generate_track_images', input:{ track_id } } → 202 { job_id }`.
Sibling of §2f — fans out the EXISTING single-unit image job across a track's
sub_segments. **FILL-MISSING ONLY, no replace** (image regeneration stays per-image via
the rejection/regen flow); this batch only creates images that don't exist.

**Enumeration** (`tracks ← lessons ← segments ← sub_segments`). A slot = a sub_segment.
Per slot: `has_image` = a `content_images` row with `status IN ('candidate','approved')`
(the existing `gaps` definition — ANY present image → skip; rejected/superseded are gaps
to fill); `has_content` = the parent SEGMENT has ≥1 non-empty sub_segment (content
present, approval NOT required — same predicate as §2f, images generate against pending
content). **Plan = slots with no image AND content present.** Slots with no image and NO
content are NOT planned and counted `skipped_no_content` — the first-class "run/fix
content generation first" signal (run §2f, then re-fire this).

**`only_editorially_approved` (slice A2, default `false`).** Images do **NOT** require editorial
approval (Mark, 2026-11-25): illustrating pending content is the normal path, and the content a
batch has just written is pending by definition. Set the flag and every lesson with **any card
still awaiting editorial** is excluded whole, reported as `not_editorially_approved`. "Awaiting
editorial" is exactly what the CMS shows — `lessons_review_status.cards_awaiting_editorial > 0`
(migration 065) — and a lesson with **no cards at all** is NOT editorially approved: there is
nothing to have approved, and treating emptiness as a sign-off is how a strict sweep would
quietly illustrate unreviewed work. The flag ranks ABOVE `has_image`, so an excluded lesson says
why instead of looking already-illustrated. A non-boolean value fails the job.

**Lesson exclusions (slice A1).** A **published** or **archived** lesson is excluded entirely, with
the same `published` / `archived` reasons and the same shared module as §2f. This batch destroys
nothing (it is fill-only), but it must not add pictures to parent-facing or shelved content. The
lesson gate outranks `has_image`, so an excluded lesson reports WHY rather than looking like a slot
that was already illustrated.

**Execution:** same as §2f — parent job, live progress in `jobs.result`, units via the
`generate_sub_segment_image` core with `correlationId = parent job.id` (whole run = one
`ai_generation_log` query; `content_images.job_id` = the batch too). Concurrency
`BATCH_CONCURRENCY` (default 2) — images are the most expensive unit; the posture is kept.
One unit failing → recorded, continue; `result.status='completed_with_errors'`.

**result shape:**
```
jobs.result = {
  status: 'running' | 'succeeded' | 'completed_with_errors',
  total, done, failed,
  skipped_no_content,        // slots not planned because their segment has no content
  skipped_by_reason: {       // slice A1 — the SAME keys as §2f (`SKIP_REASONS`), every key
    published: number, archived: number, approved_images: number,   // always present; the
    approved_content: number, resume: number, no_content: number,   // image batch only ever
    activity: number, not_editorially_approved: number,             // fires published /
    content_failed: number                                          // archived / no_content
  },
  current_unit: string | null,   // "image:<sub_segment_id>"
  errors: [ { unit, message } ],

  // SLICE A2 — ADDITIVE, the same per_lesson shape as §2f.
  per_lesson: [ { …, image_calls: number | null, tokens: null, findings_count: null } ],
  usage: { ai_calls, tokens_in, tokens_out, tokens_total, unattributed_calls } | null,
  images_created: number | null   // content_images rows this run wrote
}
```
**Per lesson this batch reports CALLS, not tokens.** Each slot makes exactly two AI calls —
`image_prompt_generate` then `image_generate` — and only the second records an entity
(`related_entity_type='content_image'`), the first being an intermediate call that logs none. So
`image_calls` is `2 x (the images this lesson gained in this run)`, a pairing that follows from
the code path, and the prompt-writer half shows up in `usage.unattributed_calls`. `usage.tokens_*`
counts BOTH halves, which is why the run total is the honest number and per-lesson `tokens` is
`null` here.
⚠ Contrary to `FINDINGS-track-buildout.md` §6, image generation **does** report tokens: Gemini
uses `response.usageMetadata` (391 of 391 rows, ~1 550 tokens each) rather than OpenAI's
`response.usage`. Both shapes are read (`src/lib/aiUsage.ts`). What is still missing is a PRICE,
which is why no money appears anywhere in this slice.
`skipped_no_content` is unchanged and equals `skipped_by_reason.no_content`. The image batch never
sets `approved_images`, `approved_content` or `resume` — the keys are present at 0 so one CMS
renderer serves both batches.

**Survival:** fill-missing is fully derivable (image-exists is the state) — a killed
batch is finished by re-firing; the re-plan skips created images. Unlike §2f there is NO
replace hole. NOT chained from the content batch (deliberate — content output is pending
review; images fire on a human decision, not automatically). Excludes image
replace/regeneration (per-image flow).

---

## 2h. Plan preview (dry run, both batches) — DELIVERED (slice A2)

`GET /tracks/:id/plan-preview` → `200`. Admin JWT. **Generates nothing, writes nothing, creates
no job row.** It calls the SAME planners the two jobs call (`planTrackContent` /
`planTrackImages`, both pure reads), so the preview cannot disagree with the run — a second
implementation of "what would happen" would drift within a slice.

```
query: mode=fill_missing|replace        (default fill_missing)   → 400 bad_mode
       quizzes=true|false|1|0           (default false)          → 400 bad_request
       only_editorially_approved=…      (default false)          → 400 bad_request
       window_days=1..3650              (default 90)             → 400 bad_request
```

```
200 {
  track: { id, track_name, test_group, archived_at, mode_archived,
           excluded_from_batches },          // legacy or a HUMAN archival; mode-hidden is NOT
  content: { mode, quizzes,
             planned: { content, quiz, total },
             skipped_by_reason: {…}, skipped_total, skipped_approved },
  images:  { only_editorially_approved,
             planned: { image, total },
             skipped_by_reason: {…}, skipped_total,
             editorial: { lessons_eligible, lessons_without_editorial_approval } },
  per_lesson: [ … ],                         // the §2f shape, BOTH batches merged
  estimates: { content, images, combined, basis },
  generated_at
}
```

**`images.editorial` is the CMS's confirm-dialog warning, N of M:** how many of the lessons this
batch would otherwise consider (not published, not archived) still have cards awaiting editorial.
It is reported whether or not the flag is set, so the dialog can offer the stricter sweep.

**`per_lesson` merges both batches** against one lesson list, with `planned_by_kind` splitting
content / quiz / image. A lesson excluded from both appears ONCE, with the refusal counted per
refused unit — an excluded lesson genuinely costs the content batch and the image batch one skip
each.

**Estimates are measured, never assumed, and carry no money.**
- `ai_calls` is exact: one call per content unit, one per quiz unit, **two** per image slot
  (prompt writer + image), a property of the code path.
- tokens are the planned units times per-operation averages from `ai_generation_log` over
  `window_days`. An operation with fewer than **three** calls in the window falls back to its
  all-time average and says so (`basis.operations[op].window = 'window' | 'all_time'`); a missing
  average contributes 0 rather than `NaN`, and `basis.operations[op].calls` shows how thin it is.
- `image_slots_content_will_create: { expected, low, high }` is the slots the CONTENT phase will
  CREATE, which do not exist yet and are **NOT** in `ai_calls`. The card count per segment is
  chosen by the model (§2b), so it is a measured band from the live population
  (`basis.cards_per_segment`, 7.49 avg over 78 segments on Moosii today, range 4–10), never a
  promise.
- **No dollar figure anywhere.** There is no rate card in this repo and a hard-coded price goes
  stale silently; calls and tokens are facts this database has.

Measured examples (Moosii, read-only, 2026-11-26, `mode=fill_missing&quizzes=true`):

| track | content | quiz | images | editorial (N of M) | estimate |
|---|---:|---:|---:|---|---|
| **Military** (`live`, mode-hidden) | 0 | 0 | 8 | 1 of 1 awaiting | 16 calls, 27 840 tokens |
| **Adoption** (`live`, mode-hidden) | 7 | 7 | 0 | 7 of 7 awaiting | 14 calls, 19 481 tokens, plus **52 image slots (28–70)** the content phase will create |

Military's single lesson already has content (so `fill_missing` plans none) but no images;
Adoption's seven have neither, so it plans content and quiz and there are no image slots to fill
YET. With `only_editorially_approved=true`, Military plans **0** and reports 8 slots skipped
`not_editorially_approved`; Adoption is unchanged at 0, having no slots either way. Both tracks
are eligible only because a mode-hidden track stays buildable (slice A1).

---

## 3. MLP recompute — DELIVERED

The recompute logic lives here (`rebuildOneUser()` + the atomic `rebuild_user_mlp`
rpc, migration 007) and writes the production `user_mlp` table (cut over from the
`user_mlp_v2` shadow in migration 017). Two entry points:

**App-facing (mobile) — `POST /mlp/recompute`** — the path the RN app uses after
onboarding / a completed questionnaire.
```
POST /mlp/recompute
Authorization: Bearer <end-user Supabase JWT>   // the app's anon-key session token
Body: {}                                         // user_id is derived from the token, NEVER the body
→ 200 { ok: true, user_id, items_written }        // SYNCHRONOUS — recompute done before responding
→ 401 unauthorized (bad/missing token) · 500 recompute_failed
```
Verifies **any** signed-in Supabase user (not the admin gate), recomputes only
**that** user's MLP, synchronously (one fast rpc — no job/poll; the app can't read
the `jobs` table under its RLS anyway).

**Dependency (corrected):** questionnaire routing is **DERIVED, not externally
written.** `questionnaire_responses_tracks` is a VIEW with two UNION arms, and
`user_active_tracks`'s questionnaire arm is `DISTINCT ON (user_id, track_id) ORDER BY
action_at DESC` over it (latest answer wins per track):
- **Diagnostic arm** — `completed_items ⨝ questionnaire_response ON questionnaire_id`,
  filtered to bands where the summed answer `score BETWEEN score_min_range AND
  score_max_range`. Carries a real `add` boolean (a band may add or remove).
- **Check-in arm (migration 048)** — `questionnaire_user_answers ⨝
  questionnaire_answer_actions ON answer_id`, where `action_type IN
  ('add_track','add_tag')`; the chosen answer's action grants that track/tag with
  `action_at = the answer's created_at`. **Asymmetry:** the check-in action vocabulary
  has no removal, so this arm hardcodes **`add = true`** (check-ins can only ADD).
  `record_milestone` (and any other action_type) is excluded → produces **no routing
  row**. An `add_tag` row expands to tracks through the same `track_tag_map` arm the
  diagnostic path uses. Scoped to `kind='checkin'` by migration 049.

Both arms emit the identical 10-column contract, so `user_active_tracks` and its
byte-identical function twin `user_active_tracks_for_user` (migration 037) are
**unchanged**. Nothing "applies the routing result": writing the **answer** (the
`completed_items` row for diagnostics, or the `questionnaire_user_answers` row for
check-ins — both app-side) is what makes routing appear, and a repeat answer flips the
track automatically through the view chain. The only ordering requirement is: **the
answer row must be written before `/mlp/recompute`**, or the recompute won't see it.
(Earlier notes described an external routing writer; there is none — this supersedes them.)

**Recurrence — two interval sources.** DIAGNOSTICS use score-band intervals
(migration 033); CHECK-INS use per-answer intervals (migration 053) — see the check-in
paragraph below. A questionnaire is normally
one-shot: any `completed_items` row for it excludes it from the pool. With
`questionnaire_response.repeat_after_days` set on a band, that exclusion becomes a
**"not yet due"** check. Per (user, questionnaire), the rebuild takes the LATEST
`completed_items` row (`created_at DESC`), finds the band(s) whose
`[score_min_range, score_max_range]` contains that row's `score` and whose
`repeat_after_days IS NOT NULL` (shortest interval wins), and RE-INCLUDES the
questionnaire once `now() - created_at >= repeat_after_days`. Edge rules: latest
`score` NULL → one-shot (no guessing); no matching recurring band → one-shot;
`repeat_after_days` NULL everywhere → byte-identical to pre-033. Suppression stays a
**separate sibling filter** — a due-again questionnaire whose milestone fact exists
is still independently excluded (no coupling). Band matching is independent of `add`
(a band may define cadence without routing a track). Computed fresh each rebuild, no
state table — so a recurring questionnaire only re-surfaces when a recompute runs
(today's onboarding/answer triggers; a due-moment trigger like on-open recompute is
app-side, out of scope here).

**Recurrence — check-in per-answer intervals (migration 053).** A `kind='checkin'`
questionnaire has NO score and NO `questionnaire_response` bands, so its cadence comes
from the ANSWER the parent gave, not a band. Per (user, questionnaire): the rebuild
takes the LATEST completion (`completed_items`, as above), resolves that ask's answers
(`completed_items → questionnaire_user_answers → questionnaire_answers.repeat_after_days`),
and uses the **MAX** of their non-null intervals — each answer's interval is authored
separately, and check-ins never go quiet (no age ceiling, no attempt cap), so MAX errs
toward under-asking rather than nagging forever. The questionnaire RE-INCLUDES once
`now() - created_at >= interval`. All-NULL (or no authored interval) → one-shot. This
feeds `decideQuestionnaire` in the same `bandIntervalDays` slot as the diagnostic path,
so **suppression still trumps due-ness** — a check-in whose milestone fact was recorded
(the writer, §Slice 3) stays excluded even with an elapsed interval. That ordering is
what makes "retire on Yes, repeat on No" need no branch. Fail-safe: any error loading
the answer interval → the check-in falls back to one-shot (never wrongly re-surfaced).
Only `computeQuestionnaireDecisions` gained this branch (gated on `kind='checkin'`); the
diagnostic band path is byte-identical. (The questionnaire-status inspector still reads
only bands, so it under-reports check-in `due_at` until similarly updated — display-only,
the rebuild re-surfaces correctly.)

**Topic-mention deferral (migration 042).** Opt-in per questionnaire via
`questionnaire.defer_topic` (uuid → `tracks.id`) + `defer_days` (int > 0); both NULL =
off (the default). A recurring check-in is briefly HIDDEN after the parent recently
"mentioned" its topic — a *mention* = a track-proposing classify signal
(`max(user_update_signals.created_at)` over the user's signals where
`matched_track_id = defer_topic`; persisted only under apply, so previews never record
one). A mention is BOTH a deferral trigger and a second **due-source**, resolved as one
three-way decision per questionnaire (`decideQuestionnaire`): **deferred** while
`(no answer OR mention_T > latest_answer_T) ∧ (now − mention_T) < defer_days`, then
**due** once `now ≥ mention_T + defer_days`, else the recurrence band governs.
**Precedence:** an active mention (newer than the answer) wins over the band entirely —
the questionnaire is hidden inside the window and **re-surfaces at `mention_T +
defer_days`**; an answer newer-or-equal to the mention supersedes it (band governs,
mention ignored). **Shortening (chosen, real):** because the mention drives due-ness, a
post-answer mention can make an *answered* questionnaire re-appear EARLIER than its band —
answer "fine" → 30d band, then a mention a week later → the check-in returns **~day 14,
not day 30** (absent days 7–13, present from day 14). Mechanically: a due decision
(band-elapsed OR mention-resurfaced) drops the item from the completed-exclusion; a
deferred decision keeps it hidden and adds its key to the exclusion channel (covering the
never-answered case). **INVERTED fail-safe:** any doubt or query error → NOT deferred /
NOT mention-due (shows, or waits for its band) — deferral can only ever hide an ask, never
silently hide a safety check-in. **POLICY (not code-enforced):** concern-shaped / clinical
questionnaires must NOT opt in without clinician sign-off; the CMS slice carries the
warning. All NULL → byte-identical to pre-042 (`decideQuestionnaire`'s band branch is
equivalent to `isQuestionnaireDue`). The `/questionnaire-status` inspector surfaces this as
an orthogonal `deferred` flag (§3a).

**Admin/server — `POST /jobs { type:"rebuild_mlp" }`** — `input:{ user_id }` for one
user, or `input:{ scope:"all" }` for a full rebuild. Async (202 + job). Admin JWT
or `INTERNAL_API_KEY`. Used by CMS/tooling (this is the manual "rebuild everything"
button — intentionally **un-coalesced**; an explicit force must not be swallowed).

**Publish-triggered rebuild (auto) — `POST /mlp/rebuild-all`** (admin JWT). A
publish-state change propagates to users by enqueuing a **coalesced** `rebuild_mlp
scope:all`. Triggers: questionnaire **publish/unpublish** hook it **server-side**
(`/questionnaires/:id/publish|unpublish`, fire-and-forget — never blocks the publish);
lesson **publish/unpublish** backend routes **`POST /lessons/:id/publish|unpublish`**
(migration 043) exist, and flip `is_published` + `published_by`, log the approval, AND enqueue
the coalesced rebuild. **The CMS calls these routes** (confirmed by the CMS seat, 2026-11-10); it no
longer flips `lessons.is_published` Supabase-direct.

> ⚠ **PUBLISH IS GATED IN THE DATABASE from migration 126** (applied financial 2026-11-14; Moosii
> pending). `set_lesson_published` refuses a publish unless the actor has the new `can_publish`
> capability AND the lesson has ≥1 segment, every segment `seg_status='complete'`, no
> `quiz_questions` on those segments with `answer_status <> 'approved'`, and neither the lesson nor
> its track is archived. Unpublish requires `can_publish` OR `can_approve_clinical`, and re-checks no
> content. A `BEFORE INSERT OR UPDATE OF is_published` trigger on `lessons` enforces the same content
> rules for the Supabase-direct path, and the capability rules whenever `auth.uid()` is present — so
> the two points never both check capability, and never both refuse. Refusals are ERRCODE
> `check_violation` with a distinct HINT: `publish_not_permitted`, `unpublish_not_permitted`,
> `publish_not_approved`, `publish_quiz_pending`, `publish_archived`. Existing published lessons
> are never re-validated: every check runs only on a `false→true` transition.
>
> **The route maps those HINTs (slice 2).** `POST /lessons/:id/publish|unpublish` return the HINT
> as the error CODE, so the CMS switches on a stable string rather than parsing prose — the same
> contract as `published_content_locked`:
>
> | HINT / error code | status | meaning |
> |---|---|---|
> | `publish_not_permitted` | **403** | the actor has no `can_publish` |
> | `unpublish_not_permitted` | **403** | the actor has neither `can_publish` nor `can_approve_clinical` |
> | `publish_not_approved` | **409** | no segment, or a segment is not `complete` |
> | `publish_quiz_pending` | **409** | a quiz question on the lesson is not approved |
> | `publish_archived` | **409** | the lesson or its track is archived |
>
> The capability is ALSO checked in the route before the RPC, so the common refusal is a 403 with
> no round trip; the database remains the authority. Any database error WITHOUT a known hint still
> returns **500 `db_error`** — an unrecognised fault is never dressed up as a 403.
> The **pre-068 fallback is gone** (slice 2): 068 is applied on both projects, so
> `set_lesson_published` is the ONLY publish path and a missing function is a genuine fault.

**`POST /lessons/:id/publish|unpublish` report their rebuild** (added 2026-11-10):
`200 { ok: true, lesson_id, is_published, rebuild: "queued" | "coalesced" | "failed", rebuild_job_id }`
— `rebuild_job_id` is the new job when `queued`, the job it folded into when `coalesced`, and `null`
when the trigger itself failed (which never fails the publish: the flip and its audit row are already
committed, and `"failed"` says "rebuild this by hand"). The enqueue is now **awaited** so the caller
can be told; that waits for the job INSERT only, not for the rebuild.

Body (optional): `{ reason?,
correlation_id? }` → stamped into the job's `input` (`triggered_by`, `correlation_id`) so
**"why did a rebuild run"** is answerable from the `jobs` row. Returns `202 { enqueued,
job_id, coalesced_into }`. **Coalescing guard (narrowed 2026-11-10):** a trigger folds into a
`rebuild_mlp` job that is **`queued`** only — **never one that is `running`** (one check, not a
debounce). A running rebuild reads the candidate pool as it walks the user base, so a publish that
commits mid-run is invisible to every user that run has already written; folding into it reported
`coalesced` and dropped the change until some later rebuild happened to run. A queued job has read
nothing yet, so it is safe to join. **Both** triggers — `scope:all` and the single-user one behind
`POST /facts` — now share ONE rule in `src/jobs/rebuildTrigger.ts` (they had drifted; the scope:all
copy was the one that folded into `running`). A duplicate rebuild is **correctness-safe**: two
concurrent runs are harmless because `rebuild_user_mlp` is derive-and-overwrite (atomic per-user
delete+insert, no non-idempotent step), so they converge — wasted work, never wrong data.
Accordingly the trigger fails **toward** rebuilding (a coalescing-check error enqueues anyway). NOT in this pass: targeted rebuild-by-track (parked until rebuild-all is
observably slow).

Ordering inputs: item `priority`, track `priority`/`order`/`weight`,
`age_track_weights`, global `consts`.

**`user_mlp_mods` — the TRACK arm IS applied; only item-level ordering is unported**
(corrected 2026-11-09, `docs/FINDINGS-plan-reasons.md` §4; this paragraph previously said the
whole table was unapplied). `user_active_tracks_for_user`'s `latest_user_mod` CTE takes the LATEST
`action` per (user, track): `add` unions the track in, `delete` EXCEPTs it out — so a per-user
track override is a live input to the unchanged algorithm, and classify slice 2 ships on it
(`apply_classification` writes `user_mlp_mods(action='add')` + a `user_track_activations` row,
migrations 019–021). What BuildShip did and this backend does NOT is **item-level** ordering
("put this lesson next"): `user_mlp_mods` has `track_id`/`tag_id` and no item column, so there is
nothing to port a per-item override from. `GET /plan` reports the track arm as reason kind
`insight` or `manual` (§11).

### 3c. Archival — parent-invisibility (migrations 045–046) — DELIVERED
`tracks.archived_at` and `lessons.archived_at` (both nullable timestamptz; non-null =
archived). Purpose: shelve test/legacy content while rebuilding the catalog, WITHOUT
deleting it. **Effective-archived is DERIVED, never stamped:** a lesson is archived if
`lessons.archived_at IS NOT NULL` **OR** its track's `archived_at IS NOT NULL`. Archiving a
track does **not** bulk-update its lessons.

**Guarantee: archived content is invisible to PARENTS, not just the CMS.** Enforced in the
derived assignment/MLP layer, at three points that all inputs converge on:
- **Track archival** → excluded from the resolved active-track set in
  `user_active_tracks_for_user()` **and** its view twin `user_active_tracks` (migration 045,
  `AND t.archived_at IS NULL` beside the `* All Tracks` sentinel). Because every assignment
  path (defaults, demographic rules, questionnaire routing, classify/manual mods) converges
  on that one `JOIN tracks`, and `generateFullMLP` only buckets pool items whose track is in
  that set, an archived track's **lessons and its host questionnaires** all drop from every
  MLP. Questionnaire visibility follows its **host** track (`mlp_item_pool.track_id`); routing
  to an archived **target** track is also inert (filtered at the same resolution).
- **Lesson archival** (individual lesson in a live track) → `mlp_item_pool` lesson arm
  excludes `l.archived_at IS NOT NULL` (migration 046). Questionnaire arm unchanged
  (questionnaires carry no `archived_at`; track-derived only).
- **AI classification** → `assembleCatalog()` loads only `archived_at IS NULL` tracks, so the
  classifier can never propose an archived track (and `applyGate` drops any that aren't in the
  catalog). `apply_classification` is left as-is — an archived proposal it never receives, and
  recompute is the backstop regardless.
- **AI classification, second filter** → `assembleCatalog()` also loads only
  `tracks.classifier_eligible = true` (**migration 143**, shared, `NOT NULL DEFAULT true` so it is
  inert everywhere until a row is set false). This is the structural way to say *"a human may put
  people on this track; the classifier may not"* — it is **NOT archival**: the track stays fully
  visible in the CMS and the app, content can still be written for it, published lessons still
  reach the MLP, and plans that already include it are untouched. `assembleCatalog` is the single
  door (`applyGate` drops anything not in the catalogue), so one flag covers every classify path.
  A **human can still add the track by hand** — this is not a "nobody may ever reach it" switch.
  Until 143 is applied on a project the backend loads the catalogue unfiltered and warns once per
  call (`src/lib/classifierEligibility.ts`), per "code tolerates the old schema".
  **onward sets two false** (`migrations/onward/008`): *When Mood Is Low* and *Facing a
  Recurrence*, both of which already carry a `HOLD:` description.
  *Living with Fear of Recurrence* deliberately **stays eligible** (Mark, 2026-12-06).

**CMS is unaffected:** admin list routes (`/lessons`, `/questionnaires`, `/segments`, …) stay
UNFILTERED so the CMS can see/manage archived rows; `GET /mlp/:user/preview` *does* inherit the
exclusion (it mirrors the parent's real path). **Enforcement is at RECOMPUTE** — an archived
row leaves a user's plan on their next `/mlp/recompute` (or a `scope:all` rebuild), not
instantly. Acceptable today (no live users). **Known follow-up if instant effect is ever
needed for a live population:** add `archived_at IS NULL` to the app-read view
`user_mlp_not_completed`.

### 3a. Questionnaire status (CMS user-MLP inspector) — DELIVERED
```
GET /mlp/:user_id/questionnaire-status
Authorization: Bearer <admin Supabase JWT>   // admin gate (arbitrary user_id)
→ 200 {
  user_id: string,
  questionnaires: Array<{
    questionnaire_id: string,
    questionnaire_name: string | null,
    published: true,                          // pool is published-only
    status: "never_answered" | "answered_one_shot" | "answered_awaiting" | "due_now" | "suppressed",
    latest_answer_at: string | null,          // ISO; latest completed_items.created_at
    latest_score:     number | null,
    matched_band: { score_min_range: number | null, score_max_range: number | null, repeat_after_days: number } | null,
    due_at:       string | null,              // ISO; latest_answer_at + repeat_after_days
    suppressed_by: { milestone_id: string, milestone_name: string | null } | null
  }>
}
→ 401 unauthorized · 403 forbidden (non-admin) · 500 questionnaire_status_failed
```
Read-only lifecycle view for the CMS inspector — one entry per questionnaire in the
user's MLP **universe** (published `mlp_item_pool` items whose host track is in the
user's `user_active_tracks`). The inspector reads the RAW pool (`loadUserMlpInputs`,
BEFORE the age filter), so its universe = the raw pool: it lists **every** questionnaire
and never drops age-gated or deferred ones. Since migrations 041/042, each entry carries
**orthogonal flags** (not status values — a questionnaire can be gated AND deferred AND
due/suppressed): **age gate** — `age_gated` (bool), `age_gate_months` (the lower bound,
`== questionnaire.age`), `youngest_age_months` (the user's youngest child); and
**deferral** — `deferred` (bool), `deferred_until` (ISO — the governing `mention_at +
defer_days`, which may be in the PAST once the window has closed; paired with
`deferred=false` it reads "was deferred until then"), `mention_at` (ISO — the governing
latest mention, i.e. newer than the answer; `null` when there's no defer config, no
mention, or the answer supersedes the mention). `age_gated` uses the **same predicate** the
pool filter uses (`isAgeEligible`); `deferred` is the **same decision** the rebuild's pivot
uses (`decideQuestionnaire === "deferred"`, over the shared `loadDeferConfig` /
`loadLatestMentionByTrack` queries — not a copy), so each is true exactly when the real MLP
hides the questionnaire now. Recommended **display precedence** when several apply:
`suppressed > age_gated > deferred > due_now > answered_awaiting > answered_one_shot >
never_answered` — pipeline order (suppression removes first, the age gate filters next,
deferral is the most transient hide). The payload keeps `status` plus all flags; precedence
is rendering-only. Runs the SAME logic the rebuild does — no reimplementation: the
pool comes from the rebuild's `loadUserMlpInputs`; due-ness from the exported pure
`matchRecurringBand` + `isQuestionnaireDue`; suppression from the rebuild's
`computeMilestoneSuppressionDetail`. So the inspector can never show a different
universe or due-verdict than the MLP computes.

Status semantics (per questionnaire, based on the LATEST answer — same as the
rebuild): `never_answered` (no completion); `answered_one_shot` (answered, latest
score matches no recurring band → won't recur); `answered_awaiting` (recurring, not
yet due); `due_now` (recurring, past due — the rebuild re-includes it); `suppressed`
(mapped milestone is a recorded child fact). **Precedence matches the rebuild:
suppression trumps due-ness** — a due-again-but-suppressed questionnaire reports
`suppressed`, with `matched_band`/`due_at`/`latest_*` still populated as secondary
context. `matched_band` is the shortest-interval band containing the latest score;
`due_at = latest_answer_at + repeat_after_days`.

### 3b. MLP preview (CMS user-MLP inspector) — DELIVERED
```
GET /mlp/:user_id/preview?age_months=<int?>&include_completed=<bool?>
Authorization: Bearer <admin Supabase JWT>   // admin gate (arbitrary user_id)
→ 200 {
  user_id: string,
  child_age_months: number | null,   // the real youngest-child age (CMS defaults the input to this)
  age_months: number | null,         // age actually used (override, else child_age_months)
  include_completed: boolean,
  items: Array<{
    position: number, item_id: string, item_type: string, item_name: string,
    track_id: string, track_name: string,
    track_weight: number | null, track_priority: number | null,
    item_priority: number | null, with_quiz: boolean
  }>
}
→ 400 bad_request (age_months not a non-negative integer) · 401 · 403 · 500 mlp_preview_failed
```
Recomputes the MLP with overridden inputs **without persisting** — the inspector's
"what would the path look like at age N / including completed items" view.
**Read-only: no writes, no `user_mlp` side effects.** Reuses the rebuild's own compute
core (`computeUserMlp`) — the persisted rebuild and this preview run the SAME
due/suppression/age code, so the preview can't diverge from what a recompute would
produce. `items` mirror `user_mlp` rows (position-ordered) so the CMS renders them with
its existing table.

Overrides:
- `age_months` (optional, ≥ 0) → used as the youngest-child age; **absent → the child's
  real age** (returned as `child_age_months`). The age drives BOTH the pool age gate and
  age-bracket weighting, exactly as the real age does in the rebuild (same semantics, a
  different value).
- `include_completed=true` → nothing is excluded as completed (view the full path).
  Default/false → the rebuild's normal completed set (with due-again re-inclusion).
  **This bypasses ONLY the completed-exclusion.** The age gate and milestone suppression
  still apply — "include completed" is specifically about completions. (If suppression
  should ever be viewable too, that's a separate flag, not an overload of this one.)

Unknown user → `200` with `items: []` (empty tracks/pool, no crash).

---

## 4. Job polling (frontend → Supabase, not the backend)

```ts
const { data } = await supabase
  .from('jobs')
  .select('id, type, status, result, error, started_at, finished_at')
  .eq('id', jobId)
  .single();
```
- TanStack Query `refetchInterval` (~2–3s) while `status` ∈ {queued, running};
  stop on terminal status.
- **Resting state keys off content tables, not `jobs`**: a missing complete row =
  a gap, regardless of job history. Job status is the live overlay.
- Image batch watches two queries: `jobs` (progress/errors) + `content_images`
  by owner (candidates, `created_at DESC`), joined via `job_id`.

`jobs.status` value set — **DELIVERED:** `queued → running → succeeded | failed`.
Poll while `queued`/`running`; stop on `succeeded`/`failed`. Define once as a
shared constant; the reaper and the frontend poll both key off these strings.

All content/quiz/lesson job types flow through the same `jobs` table and the
same polling model. The authoritative `JobType` union is defined once in §2
("Job types in use") — this list must match it, not restate a divergent copy:
```ts
type JobType =
  | 'generate_sub_segment_image'
  | 'generate_lessons'
  | 'generate_segment_content'
  | 'regen_segment_content'
  | 'generate_quiz'
  | 'generate_questionnaire'    // §2e
  | 'generate_track_content'    // §2f
  | 'generate_track_images'     // §2g
  | 'generate_track_intro'      // §16
  | 'generate_track_intros'     // §16
  | 'review_lesson';            // §2k
```

---

## 5. Data shapes (authoritative — from database_types.ts)

`content_images` and `jobs` confirmed present in the regenerated types. Facts the
backend must preserve and the frontend leans on:

- **`lessons.kind`** (migration 107): `'lesson' | 'activity'`, NOT NULL, default `'lesson'` (CHECK
  `lessons_kind_valid`). An **activity** is a lesson the plan recommends *doing* (why + 2–4 steps + one
  do-it-now card). It is otherwise an ordinary lesson: same approval, publishing, archival, images, review,
  and it rides the MLP as `item_type = 'lesson'`. **`kind` is NOT in `mlp_item_pool` or `user_mlp`**
  (invariants 1, 8): the CMS, RN app and reader read `lessons.kind` **by lesson id** (e.g. alongside the
  description they already fetch for plan items) to show a "Do" badge. `create_lessons_with_segments`
  accepts an optional `kind` per stub (absent → `'lesson'`); generated stubs stay `'lesson'`. Financial anon
  (the reader) has column SELECT on `kind`. Completing an activity is the same `completed_items` write as a
  lesson, and pays **0 Moosies** (migration 111); the activity's points are paid by its follow-up (§10). Design:
  FINDINGS-activities.md, FINDINGS-activity-followups.md.
- **Activity follow-up settings on `lessons`** (migration 113; metadata, no re-approval): `followup_after_days int`
  (> 0; NULL = "I'll do it" not offered), `verify_fact_key` + `verify_fact_value` (both or neither; FK `fact_values
  (fact_key, value)` RESTRICT: the fact that proves it was done). CHECK: only on `kind = 'activity'`. §10.
- **`completed_items`: clients never delete (migration 113, F37).** `anon` / `authenticated` hold no DELETE or
  TRUNCATE, and no DELETE policy remains (`completed_items_del` and the catch-all `user_or_super_admin_access` were
  dropped; `completed_items_sel` / `_ins` / `_upd` unchanged). Deletes are backend-only: the service role (content
  teardown, `demo:reset`) and FK cascades. This keeps "delete it and redo it" from paying again.
- **Moosies — ONE server-side award path (migrations 111–112). Clients must NOT award Moosies.** `user.moosies` is
  **server-written only**: since 112 a signed-in client has no UPDATE or INSERT privilege on that column (42501), and
  nobody but the trigger / service role inserts `moosie_awards`. Write the completion and read the balance back. The
  `completed_items` AFTER INSERT trigger `trigger_add_moosies()` (SECURITY DEFINER) pays every award:
  - **amount:** lesson → `lessons.points`, but **0 when `lessons.kind = 'activity'`**; questionnaire →
    `questionnaire.points`; **`user_configurations.moosi_to_add` only when the item has no points** (NULL);
    no config → 0; never negative.
  - **A diagnostic pays once (112, F33):** a `questionnaire.kind = 'diagnostic'` pays only on the user's FIRST
    completion of it; any later completion row for the same user + questionnaire pays **0** and still writes its ledger
    row (audit). Concurrent first completions are serialized by a per-(user, questionnaire) advisory lock, so a race
    can't pay twice. **`kind = 'checkin'` pays on every completion row.** Lessons / activities: unchanged.
  - **ledger `moosie_awards`:** `id uuid`, `user_id` (FK `public."user"`, ON DELETE CASCADE), `amount int >= 0`,
    `reason` (`'completion'` | `'activity_did_it'` | `'activity_verified'` — the two activity reasons are RESERVED:
    allowed, written by nothing yet), `source_id text`, `created_at`. **`UNIQUE (reason, source_id)`**: a source pays
    at most once. For `'completion'`, `source_id` = `completed_items.id` as text (a BIGINT identity, hence `text`, not
    `uuid`; CHECK `moosie_awards_source_shape` pins decimal ids for completions and uuids for the activity reasons).
  - The ledger row is inserted `ON CONFLICT DO NOTHING`; **`user.moosies` moves only if it was inserted**, in the same
    transaction as the completion. `user.moosies` = the running balance of the user's ledger rows.
  - A **recurring check-in pays on every new completion row** (each row is a new source). A lesson pays once:
    **`completed_items_user_lesson_unique`** = `UNIQUE (user_id, lesson_id) WHERE item_type = 'lesson'` (F29), so a
    second completion of the same lesson fails **23505** (the RN app checks for an existing row first; only a race
    hits it, and the caller should treat 23505 as "already completed").
  - RLS: a signed-in user reads **their own** ledger rows (admins all); nobody but the trigger / service role writes.
  - Balances were reset to 0 and the ledger started empty when 111 was applied (no real users). moosii-rn stopped
    awarding client-side in `b744b4f`.
- **`"user"` — what a signed-in client may write (migration 112, F32; column-level grants).** UPDATE: `display_name`,
  `name`, `gender`, `parenting_status`, `financials`, `birth_date`, `onboarding_complete`, `has_seen_mlp_intro`,
  `has_seen_lesson_intro`, `has_seen_questionnaire_intro`. INSERT (onboarding, own row): `id`, `email`,
  `daily_reminder_time`, `onboarding_complete` — and **only a row whose `id` is the caller's own auth uid** (the
  authenticated INSERT policy checks `id = auth.uid()`; another id → 42501). A new auth user normally already has its
  row (`new_user_trigger` on `auth.users`); RN's insert is the fallback. **Everything else — `moosies`, `role`, `can_review_editorial`,
  `can_approve_clinical`, `is_verified`, `email` (update), notification settings, … — fails 42501** for `authenticated`;
  anon writes nothing. RLS still scopes writes to the user's own row. A new client write to another column needs a
  migration that grants it. The backend (service role) and the SECURITY DEFINER functions are unaffected.
- **`jobs`:** `id`, `type` (text), `status` (text, default `queued`),
  `input jsonb` (NOT NULL `{}`), `result jsonb`, `error jsonb`, `created_at`,
  `started_at`, `finished_at`. Generic + self-describing — one job table for all
  `type`s. Reaper keys off `started_at`.
- **`content_images` owner:** exactly one of `lesson_id`/`segment_id`/
  `sub_segment_id` non-null — DB CHECK `content_images_one_owner`
  (`num_nonnulls(...) = 1`). Backend must set exactly one.
- **At most one `approved` per owner:** three partial unique indexes
  (`WHERE status='approved' AND <owner>_id IS NOT NULL`). Approve can't create
  two live images even under a race.
- **`status` is loose `text`, not a PG enum** on both tables — types surface it
  as `string`. Define unions in code:
  ```ts
  type ImageStatus = 'candidate' | 'approved' | 'superseded' | 'rejected';
  type JobStatus   = 'queued' | 'running' | 'succeeded' | 'failed'; // DELIVERED
  ```
- **Prompts:** `image_prompt` = editable LLM-written prompt (the override path);
  `final_prompt` = resolved base+overlay sent to the model (provenance, NOT NULL).
  `scene` (text, nullable, migration 031) = the SCENE used for this image — the
  human-supplied scene when given, else the derived card-content scene; null when
  `prompt_override` was used or for pre-migration rows (never backfilled). It is
  provenance alongside `image_prompt`, which stays the full rendered prompt.
- **Live image pointer:** `sub_segments.image` (URL). `sub_segments.image_path`
  is a redundant mirror — written in the same approve transaction, otherwise
  ignored.
- **Provenance columns** (`prompt_writer_name/version`,
  `image_generator_name/version`, `instruction_version_base/overlay`,
  `topic_name`) record which models + prompt versions produced a candidate — the
  backend populates these on generation.
- **Segment content approval — `segments.seg_status` is DERIVED from the cards (migration
  056).** Cards (`sub_segments.review_state`: `'draft'` → `'editorial_reviewed'` →
  `'clinically_approved'`) hold the review truth. `seg_status` keeps its exact shape
  (`'pending'` / `'complete'`) and app meaning, but is now computed by `recompute_seg_status()`:
  `'complete'` iff the segment has **≥1 card AND every card is `clinically_approved'`, else
  `'pending'`. The `≥1 card` clause is a NEW guard (there was no card-count rule before), so a
  cardless segment can no longer be `'complete'`. Any content/image change resets the affected
  card(s) to `'draft'` and recomputes; approve/regen/image/delete all flow through this — none
  writes `seg_status` directly.
  > ⚠️ **`seg_status` is privilege-protected — NOT directly writable (migration 057).**
  > `UPDATE(seg_status)` is `REVOKE`d from `service_role`/`authenticated`/`anon`; only
  > `recompute_seg_status()` (SECURITY DEFINER) can write it, so a stray direct write fails with
  > "permission denied" (fail-closed, no trigger) — **on Moosii. On financial 057's revoke is
  > ABSENT** (table-wide UPDATE to anon/authenticated/service_role, 23 of 23 columns: the schema
  > dump that built it restored Supabase's defaults over 057). Since **migration 131** that no
  > longer matters: a BEFORE UPDATE trigger on `segments` refuses any `seg_status` that is not
  > `seg_status_derived(id)`, in either direction, with `23514` / HINT `seg_status_not_derived`.
  > `recompute_seg_status` passes it by construction — it writes exactly that value. **When you
  > add a new `segments` column, add it
  > to the `GRANT UPDATE (...)` list in migration 057 (or a follow-up), or backend writes to it
  > will fail with "permission denied".** Never `GRANT ALL`/`GRANT UPDATE` table-wide on
  > `segments` — it silently undoes the guard.
- **Capabilities (migrations 056 + 126) — separate from role.** `user.can_review_editorial` /
  `user.can_approve_clinical` / `user.can_publish` (booleans). Role controls what you SEE;
  capability controls what you can SIGN or SHIP. They ride on `req.user` (verifyAdminJwt select),
  read **fail-closed** — a missing column or a failed lookup leaves all three false. Enforced in
  the route, actor always from the JWT — so someone with `super_admin` role but no clinical
  capability is structurally 403 on a clinical approval and can never appear on a clinical
  sign-off. `can_publish` is granted to every `super_admin` by migration 126 and to nobody else.

  **The full matrix (slice 2, 2026-11-14).** Every route below is also behind the admin gate
  (`role ∈ {admin, super_admin}`); the capability is the SECOND gate. "either" = editorial OR
  clinical.

  | route | capability |
  |---|---|
  | `POST /lessons/:id/approve` (bulk clinical) | clinical |
  | `POST /lessons/:id/editorial-approve` | editorial |
  | `POST /lessons/:id/unapprove` | **either** |
  | `POST /lessons/:id/publish` | **publish** |
  | `POST /lessons/:id/unpublish` | **publish OR clinical** |
  | `POST /segments/:id/editorial-approve` | editorial |
  | `POST /segments/:id/clinical-approve` | clinical |
  | `POST /segments/:id/reject` | the stage's own (editorial or clinical) |
  | `POST /segments/:id/recompute-status` | none (derived only) |
  | `POST /quiz/:segment_id/approve` | **clinical** |
  | `POST /quiz/:segment_id/unapprove` | **either** |
  | `POST /content-images/:id/approve` | **editorial** |
  | `POST /content-images/:id/reject` | **either** |
  | `POST /questionnaires/:id/publish` | **publish** |
  | `POST /questionnaires/:id/unpublish` | **publish OR clinical** |

  Quiz approve is clinical because `answer_status='approved'` is what derives
  `lessons.with_quiz` and puts questions in front of a parent; the same flip inside
  `approve_segment_bundle` was already behind the clinical gate, so an open route was a way
  round it. Archive / unarchive is **not** in this table: it is gated in the database at
  super_admin (migration 126), not by a capability, and has no backend route.
- **`lessons.with_quiz` is DERIVED and READ-ONLY (migration 063).** It is **not** an authored
  flag — do not set it, from the CMS, the backend, or the SQL editor. A `BEFORE INSERT OR
  UPDATE` trigger overwrites any supplied value with the derived one, so a manual write is
  silently discarded rather than honoured. **Definition (it mirrors the APP's read path
  exactly):** `with_quiz = true` iff an **approved** `quiz_questions` row exists on the
  segment the app actually reads — the first `seg_status='complete'` segment ordered by
  `segment_order` ascending (NULLs last). Matched to `moosii-rn` `useLesson.ts` +
  `useQuiz.ts`; note the app filters quiz questions by **`segment_id` only, never
  `lesson_id`**, so the derivation does too. Maintained by triggers on `quiz_questions` AND
  on `segments` (because `seg_status` / `segment_order` decide which segment counts).
  **To give a lesson a quiz, approve a question** — the flag follows within the same
  transaction. Single source of truth: the `lesson_with_quiz_derive(uuid)` SQL function; never
  reimplement the rule anywhere else. Consequence for the app: `user_mlp.with_quiz` can no
  longer promise a quiz that renders empty. Because it inherits `seg_status`, a stale
  `seg_status` yields a stale flag — which is correct, since the app reads that same stale
  value; fix it with `recompute_seg_status()`.
- **One live lesson per (track, name) — migration 061.** A partial unique index
  (`lessons_track_name_active_uq` on `(track_id, lesson_name) WHERE archived_at IS NULL`).
  The same title in two DIFFERENT tracks is still legal and is a real authoring pattern.
  Archived lessons are exempt, so archiving frees a name. This index is the conflict target
  for `create_lessons_with_segments` (§2m).
- **Quiz tables:** `quiz_questions` (`question_id`, `question_text`, `type`,
  `segment_id`, `lesson_id`, `answer_status`) and `quiz_answers` (`id`,
  `question_id`, `answer_text`, `is_correct`, `response`, `score`). Separate rows,
  not jsonb. See §7 for the legacy tables these replace.
- **Questionnaire atom tables (§2e):** `questionnaire` (`id`, `track_id` = HOST
  track, `age` = single age gate in months, `is_published`, `kind`
  (`diagnostic`|`checkin`; generation writes `diagnostic`),
  `intro_text`), `questionnaire_questions` (`answer_status` `pending`/`approved`),
  `questionnaire_answers` (each carries a `score`), and `questionnaire_response`
  (the routing rule — `score_min_range`, `score_max_range`, `track_id` = TARGET
  track, `add`, `tag_id`, `repeat_after_days` [migration 033 — score-band recurrence
  interval; NULL = one-shot; see §3]). Two distinct track refs: host on `questionnaire`,
  target on `questionnaire_response`. Routing is read via the
  `questionnaire_response_with_track_tag` view (§7). The atom is created as a
  draft (`is_published=false`); publish is the human approve step (§2e).
- **Demographic config is a LIVE activation source with RETROACTIVE semantics.**
  `demographic_questions` → `demographic_answers` (`is_active`, `sort_order`) →
  `demographic_track_rules` (bare `answer_id`→`track_id` mapping; no `is_active`,
  no weight/order). A user's `user_demographic_responses` join
  `demographic_track_rules` to resolve which tracks they get, via the
  `user_active_tracks` machinery, **gated on `question.is_active AND
  answer.is_active`**. Consequences the CMS/editor must respect: (a) editing config is
  NOT inert history — deactivating a question/answer or deleting a rule **retroactively
  changes existing users' resolved tracks on the next recompute**; (b) prefer
  **DEACTIVATE (`is_active=false`) over delete** for questions/answers — migration 038
  swaps the two `user_demographic_responses` FKs to `ON DELETE RESTRICT` so a
  question/answer with responses **cannot be hard-deleted** (protects response history +
  past activation); rules stay hard-delete (nothing references them). These tables
  predate this backend and are NOT created by any 006–037 migration; the demographic
  DDL record is backfilled as migration 008. Note: single/multi-select and any
  answer imagery are **not modeled** in these tables (the app owns that).
- **`screen_help` (CMS help content, migration 039):** per-screen help text —
  one row per `(screen_key, section_key)`: `section_key` NULL = the screen's main
  collapsible panel (at most one per screen, partial-unique-index enforced), non-null =
  a targeted concept marker (e.g. `'retroactivity'`, `'host_vs_target'`). Carries
  `title`, `body` (markdown), `sort_order`, `updated_at`, `updated_by` (nullable uuid,
  no FK). Content-not-code — edited without a deploy. The **CMS owns reads AND writes
  Supabase-direct** (its config-table convention); this backend adds NO routes.
  Internal-only (`docs/rls-sweep.md`).
- **Track deletion is guarded — a track deletes only when BARE (migration 040):** the
  "config" FKs on `tracks.id` are `ON DELETE RESTRICT` — `lessons.track_id` (always was),
  plus `questionnaire.track_id`, `demographic_track_rules.track_id`, `track_tag_map.track_id`,
  and `questionnaire_response.track_id` (040 flipped these four from silent `CASCADE`/`SET
  NULL`). Deleting a track that still has lessons, a hosted questionnaire, a demographic/tag
  rule, or a targeting response rule now returns `23503` (foreign_key_violation — RESTRICT raises
  the same code as NO ACTION, not 23001 restrict_violation; verified on PG 17, 2026-09-12) —
  clear those first. Only per-user
  state FKs (`user_track`, `user_mlp_mods`) still `CASCADE` (that state is meant to die with
  the track).
- **Questionnaire age gate wired into `mlp_item_pool` (migration 041):** the view's
  questionnaire arm now emits `questionnaire.age AS min_child_age` (was `NULL`);
  `max_child_age` stays `NULL`. So a published questionnaire with a non-null `age` is
  dropped from a user's MLP when the youngest child is younger than `age` (single lower
  bound; `age IS NULL` = open gate). `generateFullMLP`'s age filter is unchanged — it just
  finally receives a real bound. 041 is also the first in-repo record of the previously
  DB-only `mlp_item_pool` view. Downstream caveat: the questionnaire-status inspector
  (§3a) reads the pre-filter pool, so it may over-list age-gated questionnaires.
- **`content_approvals` — append-only approval audit (migration 043).** One row per
  approve/unapprove/publish/unpublish: `entity_type` (`segment`|`image`|`quiz`|
  `questionnaire`|`lesson`|`sub_segment`|`track`, plus `track_intro` from migration 149, §16),
  `entity_id` (uuid, polymorphic, **no FK** so the audit
  survives entity deletion), `action`, `actor_id` (uuid, no FK), `actor_role`
  (`admin`|`super_admin`), `created_at`. **JWT-STAMPING RULE (mandatory):** the actor is
  ALWAYS `req.user.id`/`req.user.role` from the verified admin JWT — **never** the request
  body. Written by `logApproval(entity_type, entity_id, action, req)` (`src/lib/approvalLog.ts`,
  no approver parameter → a client-supplied approver structurally cannot reach it), called
  from every approve/unapprove/publish/unpublish route: the lesson bundle
  (`/lessons/:id/approve|unapprove` → one `segment` row per segment), standalone segment
  (`/segments/:id/approve|unapprove`), image (`/content-images/:id/approve`), quiz
  (`/quiz/:segment_id/approve|unapprove` → `entity_id` = segment), questionnaire
  (`/questionnaires/:id/publish|unpublish`), and the new lesson (`/lessons/:id/publish|unpublish`).
  This is the AUTHORITATIVE attribution record (append-only history answers "what did
  approver X do while Y was away"); the per-entity `approved_by`/`published_by` columns are
  kept as a convenience "current approver" mirror, written the correct server-side value
  going forward. Legacy `segments.approved_by` is unreliable (pre-043 the CMS sent an
  email) — left documented-dead, not nulled (migration 043 header). NOT logged: image
  `reject` (outside the four-action enum — flagged for a follow-up if a `reject` action is
  wanted). Internal-only (`docs/rls-sweep.md`).

---

## 6. Decisions

**Resolved:**
- Error envelope (`{ error: { code, message } }`), `jobs.status` set, approve/reject
  response bodies (§1c/1d), job retry (no route — re-generate).
- **Lesson stubs (was §6.1):** written directly to `lessons` + one `segments` row
  per lesson. Not returned for the frontend to commit.
- **Content gen grain (was §6.2):** segment-level. One `generate_segment_content`
  job per segment, writes N `sub_segments` rows.
- **Prompt composition:** backend-owned. CMS sends references (`seg_id`, `tone_id`);
  backend fetches `prompts` + `prompt_blocks` from DB and composes. No prompt text
  in API requests.

**Still open — `[DESIGN]` slices (decide when built):**
1. MLP recompute scope + trigger paths, including whether the
   questionnaire-answer runtime recompute is backend or app/edge (§3).
2. Status standardization (cross-cutting): whether to make status columns real PG
   enums — if so, regenerated types give the unions for free.

---

## 7. Legacy — do NOT carry into the new backend

The rewrite is the moment to leave BuildShip-era cruft behind. Do not read as
live or write to:
- **Tables:** `answers_legacy`, `questions_legacy`, `image_assets` (retired —
  superseded by `content_images`). Note `questionnaire_user_answers` + quiz
  runtime still FK the legacy answer/question tables — don't delete those out
  from under the app during the app rewrite. Quiz generation writes to the
  **current** `quiz_questions` / `quiz_answers` tables, not the legacy ones.
- **`segments` legacy cols:** `chatgpt_image_prompt`, `image_prompt`,
  `full_prompt`, `tone`, `video_url`, `anchor_text`.
- **`sub_segments` legacy col:** `image_prompt`.
- **`lessons` legacy cols:** `image_url`, `task_image`, `article`,
  `min_questionnaire_score_range`, `max_questionnaire_score_range` (routing now
  lives in `questionnaire_response`).
- Routing rules live in `questionnaire_response` (the actions table — score range
  → add/remove track-or-tag; also `repeat_after_days` for recurrence, §3), read via
  `questionnaire_response_with_track_tag`. Per-user routing is DERIVED, not stored:
  `questionnaire_responses_tracks` is a VIEW joining `completed_items` to these rules
  on `questionnaire_id` where the answer score is in band (§3). Don't confuse with
  `questionnaire_user_answers` (real user answers).

---

## 8. Facts intake — DELIVERED

Platform-supplied facts about a user (financial domain). A fact is **boolean or a short enum, never
an amount**. The vocabulary (`fact_keys` / `fact_values`, migration 069) and the append-only log
(`user_facts`, 070; `user_id` FK `auth.users` ON DELETE CASCADE, 076) enforce that in the database
too. Facts add tracks through the derived resolution (`user_active_tracks_for_user` + its view twin,
074); nothing is stamped. Decisions applied: D2 (no `external_user_id`), D4 (`FACTS_API_KEY`),
D5 (domain gate), D8 (`observed_at` required). Code: `src/facts/`, wired in `src/routes/facts.ts`.
Both routes read and write through the service-role client, like every other route.

### 8a. Auth

- **`POST /facts`** — `Authorization: Bearer <FACTS_API_KEY>`. The existing bearer-shared-secret
  scheme with its **own key, scoped to this one route**. `INTERNAL_API_KEY` is **rejected** here (it
  also unlocks `POST /jobs`, i.e. arbitrary AI spend, and this key is held by an outside partner).
  Constant-time compare. Each request logs a 6-char SHA-256 fingerprint of the key, never the key.
  `FACTS_API_KEY` is **required at boot when `DOMAIN=financial`** (≥ 32 chars, distinct from
  `INTERNAL_API_KEY`; boot exits otherwise) and ignored elsewhere.
- **`GET /facts/:user_id`** — admin Supabase JWT (`jwtAuthMiddleware`), like every CMS read. The
  facts key does not grant it.

### 8b. `POST /facts` — record observations, enqueue the rebuild

```
POST /facts
Authorization: Bearer <FACTS_API_KEY>
Content-Type: application/json

Body: {
  user_id: string,                    // Supabase auth uid (uuid)
  facts: [                            // 1..100 entries
    { key: string,                    // a fact_keys.fact_key
      value: string,                  // a fact_values.value for that key
      observed_at: string,            // REQUIRED. ISO 8601 with a time zone ("2026-09-15T14:00:00Z")
      source?: "platform_api" | "cms" | "manual" }   // default "platform_api"
  ]
}

→ 200 { written: number, rebuild_enqueued: boolean, unchanged: boolean }
→ 400 invalid_request        — body/entry shape, user_id not a uuid, >100 facts, external_user_id sent
→ 400 missing_observed_at    — an entry has no observed_at
→ 400 invalid_observed_at    — not a full ISO 8601 instant with a zone
→ 400 invalid_source         — source outside the three values
→ 400 unknown_fact           — unknown key, unknown value for the key, or a numeric-looking value
→ 400 duplicate_fact         — the same key twice at the same instant in one call
→ 401 unauthorized           — missing / wrong key (including INTERNAL_API_KEY)
→ 404 not_found              — DOMAIN is not 'financial' (the route does not exist there; checked BEFORE auth)
→ 404 unknown_user           — user_id has no auth account (FK, migration 076)
→ 409 conflicting_observation — that key is already recorded at that observed_at with a DIFFERENT value
→ 500 facts_write_failed
```

- **All-or-nothing.** The whole batch is validated before anything is written; the error names the
  **first** offending entry and its position, e.g.
  `{ "error": { "code": "unknown_fact", "message": "facts[1]: unknown value \"extreme\" for key \"credit_utilization_band\"" } }`.
- **One transaction.** Every row is inserted by a single multi-row `INSERT … ON CONFLICT (user_id,
  fact_key, observed_at) DO NOTHING`, so the batch lands entirely or not at all.
- **An unchanged push is a NO-OP — decision D6, 2026-11-05.** When **every** submitted fact already
  equals the member's current value (`user_facts_latest`), the call writes **no rows and enqueues no
  rebuild**: `200 { written: 0, rebuild_enqueued: false, unchanged: true }`. It cannot change the plan,
  so the rebuild would be pure cost — the point of the rule, since a daily push re-sends every
  member's facts whether they moved or not. It applies on the value alone (the source and a newer
  `observed_at` make no difference), and **wherever facts are recorded** (`recordFacts`): `POST /facts`,
  §8b-batch, `derive_facts`, `seed_facts`, `POST /demo/simulate-fact`. **One fact that differs and the
  whole call is written exactly as before** — the batch is one observation and stays all-or-nothing, so
  the facts that happened to match are written too. A key the member has no value for at all is new,
  not unchanged. The no-op path runs no follow-up verification, because it adds no evidence (§10).
- **Redelivery is safe.** An identical batch re-sent writes nothing: `200 { written: 0,
  rebuild_enqueued: false, unchanged: true }`, no duplicate rows (it is the no-op case above; before
  D6 it answered `rebuild_enqueued: true`). `written` counts rows actually inserted. A
  **different** value at an already-recorded `(user, key, observed_at)` is not a redelivery — it is
  refused with `409` and nothing in the call is written (otherwise the conflict clause would drop it
  silently), and that still holds when the submitted value equals the member's current one: the
  conflict check runs **before** the no-op check. `observed_at` is normalized to UTC milliseconds, so
  the same instant written in another zone is the same observation.
- **Append-only.** A fact that CLEARS is an ordinary new observation with the new value; history is
  kept, and `user_facts_latest` resolves the current value (latest `observed_at` wins; a late-arriving
  older observation does not).
- **Then the rebuild.** After the write commits, a single-user `rebuild_mlp { user_id }` job is
  enqueued (`triggered_by: "facts_intake"`, the request's `correlation_id`), coalescing into an
  already-**queued** job for that user but never into a running one (a running rebuild may have read
  the facts before this write). `rebuild_enqueued` is `true` when a job was enqueued or coalesced,
  `false` when the enqueue itself failed — the facts stay written either way, and any later recompute
  picks them up — or when the call was the D6 no-op above (nothing to rebuild for). The rebuild is
  asynchronous: poll `jobs` if you need its outcome. Still enqueued when `written = 0` **and** a fact
  differs from the current value (a late-arriving older observation that lands on an already-recorded
  instant): a rebuild is idempotent and this covers an earlier call whose enqueue failed.
- **Scope:** one user per call. Many members in one call: §8b-batch.

### 8b-batch. `POST /facts/batch` — many members in one call — DELIVERED (D6, 2026-11-05)

A daily push for a whole population is a handful of requests instead of one per member. No migration:
the same tables, the same core, the same key.

```
POST /facts/batch
Authorization: Bearer <FACTS_API_KEY>
Content-Type: application/json

Body: { members: [ { user_id: string, facts: [ …exactly as §8b… ] } ] }   // 1..50 members

→ 200 {
    summary: { members, ok, failed, unchanged, written, rebuilds_enqueued },
    results: [
      { user_id, status: "ok",    written: number, unchanged: boolean, rebuild_enqueued: boolean }
    | { user_id, status: "error", error: { code: string, message: string } }
    ]
  }
→ 400 invalid_request   — envelope only: body not an object, members empty or > 50, a member not an
                          object, > 100 facts for one member, the same user_id twice in one call
→ 401 unauthorized      — missing / wrong key (including INTERNAL_API_KEY), exactly as §8a
→ 404 not_found         — DOMAIN is not 'financial' (checked BEFORE auth, like POST /facts)
→ 500 facts_write_failed — the batch itself could not be processed
```

- **Members are independent.** Each one goes through the same core as `POST /facts` — same validation,
  same `409` conflict rule, same all-or-nothing write, same D6 no-op, its own coalesced rebuild. One
  member's rejection is reported in **that member's result** and never touches another member's write,
  so a batch that reached the handler answers **200** and the caller must read `results`: a member can
  carry any §8b error code (`unknown_fact`, `unknown_user`, `conflicting_observation`, …) plus
  `facts_write_failed` when that member's write itself threw.
- `results` is in request order, one entry per member. `user_id` is echoed as sent (`null` if it was
  not a string). The `summary` counts are for logs and alerting; `written` is rows, `rebuilds_enqueued`
  and `unchanged` are members.
- **Members run one at a time**, in order — at this scale a predictable, debuggable order beats
  concurrency. The fact vocabulary is loaded **once per batch**, not once per member.
- **The same `user_id` twice in one call is refused** (`400`): the two entries would have no defined
  order and the second would see the first's rows as "current". Send the member once, with every fact.
- **Partner identity is unchanged (D2):** every member is addressed by `user_id`, the Supabase auth
  uid. A partner's own member id (`partner_member_id`) is not accepted here either — that is step 2 of
  the partner integration (`docs/FINDINGS-partner-integration.md` §4.2, decision open).

### 8c. `GET /facts/:user_id` — CMS inspector

```
GET /facts/:user_id?limit=<1..1000, default 200>     // limit applies to history
Authorization: Bearer <admin Supabase JWT>

→ 200 {
    user_id: string,
    latest:  [ { fact_key, value, observed_at, source, source_ref } ],              // user_facts_latest, one per key, by fact_key
    history: [ { fact_key, value, observed_at, source, source_ref, created_at } ]   // user_facts, newest observed_at first
  }
→ 400 invalid_request (user_id not a uuid, bad limit) · 401 · 403 (non-admin) · 500 facts_read_failed
```
Available on every domain (an empty inspector is harmless). A user with no facts is `200` with empty
arrays, never a 404.

**Direct client reads — decision R1, migration 078.** Separately from this endpoint, a signed-in
user can SELECT their OWN rows from `user_facts` / `user_facts_latest` through PostgREST, an admin all
rows, anon none (RLS). This endpoint remains the CMS inspector's read.

**`source` values in stored rows (migration 101).** `platform_api | cms | manual` (what `POST /facts`
accepts) plus three **internal-only** values: `seed` (§8e, migration 104) and, from §8d, `derived` (computed by us from linked-account
data) and `estimated` (computed with an estimated input, e.g. a credit limit taken as balance + available
credit). `POST /facts` refuses both (`invalid_source`), and refuses `source_ref`: a partner can't claim
a fact is ours. `GET /facts` returns them as stored; `source_ref` is `job:<job_id>` for derived rows.

### 8d. `derive_facts` job — facts from MX account data — DELIVERED (financial only)

```
POST /jobs
Authorization: Bearer <INTERNAL_API_KEY | admin JWT>
Body: { type: "derive_facts", input: { user_id: string } }     // Supabase auth uid
→ 202 { job_id }
```
Derives `has_direct_deposit`, `has_emergency_buffer`, `new_subscription_recent` and
`credit_utilization_band` for ONE user from MX Platform API data (accounts + 120 days of
transactions) and records them through the same core as §8b. Code: `src/facts/derive/`
(`rules.ts` pure, `mxProvider.ts`, `derive.ts`), handler `src/jobs/handlers/deriveFacts.ts`.
Rules and thresholds: FINDINGS-fact-derivation.md §2 (decided 2026-09-28).

- **Identity:** the MX user's `id` is the Supabase auth uid; MX accepts it in place of its guid, so
  there's no mapping table. The MX user and its member must already exist.
- **Manual-only users (facts-derive/2, 2026-10-03):** a user with no MX members (manual accounts we created via the
  API have no member that `GET /members` lists) is derived anyway when it has `is_manual` accounts; `observed_at` =
  the latest manual transaction's date, so a re-run on unchanged data writes nothing (result `basis: "manual"`, else
  `"aggregation"`). MX forces `is_direct_deposit = false` on manual transactions, so for `is_manual` only a CREDIT
  categorised `Paycheck` counts as a direct deposit. Aggregated data gives byte-identical results to /1 (test
  against a frozen /1 copy; checked live on Sam's 1,200 transactions). Note: deleting a manual account makes MX purge
  its transactions asynchronously (~1–2 min); `demo:sarah-data` waits for the purge before re-creating.
- **Preconditions / failures** (job `failed`, `error.message` starts with the code):
  `domain_not_supported` (DOMAIN ≠ financial) · `invalid_input` · `mx_not_configured`
  (`MX_CLIENT_ID` / `MX_API_KEY` unset on the service; optional `MX_BASE_URL`, default
  `https://int-api.mx.com`; checked when the job runs, not at boot) · `mx_auth_failed` ·
  `mx_user_not_found` · `mx_request_failed` · `no_mx_members` (no members AND no manual accounts) ·
  `no_manual_transactions` (manual accounts but no dated manual transaction) · `aggregation_in_progress` ·
  `never_aggregated` · `unknown_user` (no auth user) · `conflicting_observation` (a rule change
  gives a different value for an already-recorded aggregation; refresh the aggregation first).
- **Write:** `observed_at` = the latest `successfully_aggregated_at` across the user's members.
  `source` = `derived`, or `estimated` when an input was estimated. `source_ref` = `job:<job_id>`.
  **Idempotent:** a re-run on the same aggregation writes 0 rows — and since D6 a re-run on a NEW
  aggregation (or new manual data, so a new `observed_at`) that yields the same values writes 0 rows
  and enqueues **no rebuild** either; `jobs.result.written` is 0 while each fact's `status` stays
  `recorded` (the rule produced a value; nothing needed writing). A fact that can't be determined
  writes **no row** (unknown, the 075 convention) and is reported with a reason. Then the user's
  coalesced `rebuild_mlp` is enqueued (`triggered_by: "derive_facts"`).
- **Result** (`jobs.result`): **no amounts, balances or ratios**, only counts and day spans:
  ```
  { rule_version: "facts-derive/2", user_id, observed_at, basis: "aggregation" | "manual", members, accounts, transactions, history_days,
    facts: [ { fact_key, value | null, status: "recorded" | "unknown", source: "derived" | "estimated" | null,
               estimated, reason, evidence: { …counts } } ],
    written, rebuild_enqueued }
  ```
- Not an AI call: nothing goes to `ai_generation_log`. Trigger today is manual (script / curl).

### 8e. `seed_facts` job — seeded facts for demo personas — DELIVERED (financial only)

```
POST /jobs
Authorization: Bearer <INTERNAL_API_KEY | admin JWT>
Body: { type: "seed_facts", input: { user_id: string, facts: [ { key: string, value: string } ] } }
→ 202 { job_id }
```
Writes the given facts with `source = 'seed'`, `source_ref = 'demo-seed'`, `observed_at` = now, through
the same core as §8b (vocabulary, no-amounts and conflict rules apply), then enqueues the user's coalesced
`rebuild_mlp` (`triggered_by: "seed_facts"`). **Only for demo personas:** refuses (`not_demo_user`) any user
whose auth `app_metadata.demo_persona` is unset. Other failures: `domain_not_supported`, `invalid_input`,
`unknown_fact`, `conflicting_observation`, `unknown_user`.
- **Idempotent:** a key whose current value is already this value *from a seed* is skipped here, and
  since D6 the core skips a key whose current value matches whatever its source (e.g. a derivation) —
  so that one is reported `unchanged` too. A re-run writes 0 rows and enqueues no rebuild. Keys not
  listed are left alone (unknown stays unknown).
- **Result:** `{ user_id, demo_persona, observed_at, facts: [ { fact_key, value, status: "recorded" |
  "unchanged" } ], written, rebuild_enqueued }`.
- Seeded rows are labeled (`source = 'seed'`) wherever facts are shown; never present them as real.

## 9. Demo persona sign-in — DELIVERED (financial only)

```
POST /demo/session
Content-Type: application/json          // no Authorization header: the access code is the gate
Body: { persona: string, code: string }

→ 200 { persona, user_id, access_token, refresh_token, expires_at }     // a real Supabase session
→ 400 invalid_request   — persona missing / not [a-z][a-z0-9_-]{0,31}, or code missing
→ 401 unauthorized      — code ≠ DEMO_ACCESS_CODE (constant-time compare)
→ 403 not_demo_persona  — no user's auth app_metadata.demo_persona equals persona
→ 404 not_found         — DOMAIN is not 'financial' (checked first)
→ 429 rate_limited      — more than 10 calls per minute from one IP (in-memory, per instance)
→ 500 persona_ambiguous | demo_session_failed
→ 503 demo_disabled     — DEMO_ACCESS_CODE unset on the service
```
- **Personas** are flagged in auth `app_metadata.demo_persona` (service role only; users can't set it).
  Today: `sam` (facts derived from MX's test bank, §8d) and `sarah` (facts derived from manual MX sandbox accounts we
  set up — `npm run demo:sarah-data`; her §8e seed rows were deleted 2026-10-03). Every other user is refused.
- **Mint:** `auth.admin.generateLink({ type: "magiclink" })` → `verifyOtp({ token_hash })` on a
  **throwaway** client (`persistSession: false`), never the shared service-role client. No password is
  held and no email is sent. Tokens are never logged (the log line carries persona, user id and an IP hash).
- **Reader:** `supabase.auth.setSession({ access_token, refresh_token })` on its anon client; supabase-js
  refreshes it. A demo session is an ordinary `authenticated` user, so it sees exactly what RLS gives any
  signed-in non-admin: published content (103) and its own facts / plan.
- **CORS:** the reader origin must be in the financial service's `ALLOWED_ORIGINS`.
- Code: `src/demo/session.ts` (pure core + limiter), `src/routes/demo.ts`.

### 9b. Demo outcomes (Beat 6) — DELIVERED (financial only, migration 106)

```
GET /demo/outcomes
X-Demo-Code: <DEMO_ACCESS_CODE>                  // PREFERRED; no Authorization header: the access code is the gate
  — or, deprecated: GET /demo/outcomes?code=<DEMO_ACCESS_CODE>

→ 200 {
    personas: [ { persona, user_id,
                  points: [ { fact_key, value, observed_at, provenance: 'real'|'seeded',
                              source,            // user_facts.source, or 'demo_outcome_series'
                              label } ] } ],     // series label; null for user_facts rows
    aggregate: [ { metric, value, provenance: 'seeded', label } ]
  }
→ 400 invalid_request — no code in either place (or ?code= repeated)
→ 401 unauthorized    — code ≠ DEMO_ACCESS_CODE (constant-time compare)
→ 404 not_found       — DOMAIN is not 'financial' (checked first)
→ 429 rate_limited    — more than 10 calls per minute from one IP (its own limiter, in-memory)
→ 500 demo_outcomes_failed
→ 503 demo_disabled   — DEMO_ACCESS_CODE unset
```
- **Access code:** send it in the `X-Demo-Code` header — it stays out of URLs, browser history and request logs.
  `?code=` still works for now (deprecated). A non-empty header wins over the query; an empty header falls back to it.
  `X-Demo-Code` is in the CORS allowed headers, so a browser preflight from the reader origin passes.
- **Personas:** every auth user with `app_metadata.demo_persona` (today `sam`, `sarah`), sorted by persona.
- **Points** per persona, ordered by `fact_key` then `observed_at`: all of the user's `user_facts` rows plus their
  `demo_outcome_series` rows. Provenance: `user_facts` → `real`, EXCEPT `source = 'seed'` (the demo seed, §8e) →
  `seeded`; every series row → `seeded`. Values are vocabulary tokens (both tables FK `fact_values`).
- **Aggregate:** `demo_outcome_aggregate` rows, always `seeded` (illustrative, not computed).
- **Keeping projected points in the future:** migration 106 seeded the series once, relative to its apply date, so its
  projected points drift into the past. `npm run demo:outcomes [-- --go]` (financial only, dry run by default) re-writes
  the personas' rows with the same values and labels, relative to the run date (anchor = today's UTC noon; Sam +42 d;
  Sarah −30 d and +21 d). Run it before a demo once a projected point has passed. Code: `src/demo/outcomeSeries.ts`
  (pure), `src/scripts/demoOutcomes.ts`. Never touches `user_facts`, the aggregate, plans or other users.
- Seeded points may be in the future and drive nothing: they are never in `user_facts`, so `user_facts_latest`, track
  resolution and the plan are unaffected. Both tables are service-role only (RLS on, no policy) — this route is the
  only reader. `Cache-Control: no-store`. CORS as §9 (reader origin in `ALLOWED_ORIGINS`).
- Code: `src/demo/outcomes.ts` (pure core), `src/routes/demo.ts`.

### 9c. Demo partner page data + MX widget URL — DELIVERED (financial only)

```
GET /demo/partner-data
GET /demo/mx-widget-url?type=connections_widget
Authorization: Bearer <demo session access_token>    // the session POST /demo/session minted (§9)

Gates (both routes, in order):
→ 404 not_found        — DOMAIN is not 'financial' (checked first)
→ 429 rate_limited     — per IP, in-memory: partner-data 30/min, mx-widget-url 10/min
→ 401 unauthorized     — no bearer token, or Supabase rejects it
→ 403 not_demo_persona — the token's user has no auth app_metadata.demo_persona
```
The persona is the token's user — never a parameter. Both responses are `Cache-Control: no-store`.

**`GET /demo/partner-data`** → 200
```
{ persona, user_id,
  spending: null | {                         // null when the persona has no MX user (both personas have one since 2026-10-03)
    source: "mx", from: "YYYY-MM-DD", to: "YYYY-MM-DD",   // last 30 days, inclusive
    total: number, transactions: number,
    categories: [ { category, amount, share } ] },        // MX top_level_category; share 0..1 (3 dp); amount desc
  insights: [ { key, title, body, source: "real" | "seeded", fact_key } ] }
→ 500 demo_partner_data_failed
```
- **Spending:** MX transactions for the MX user whose `id` is the persona's auth uid (§8d identity), `from_date` =
  30 days ago. Counted: `DEBIT`s dated in the window (`transacted_at`, else `date`, else `posted_at`). Excluded:
  `CREDIT`s, `top_level_category = 'Transfer'` (own-account moves and card payments, as in §8d) and, display-only since
  2026-10-02, `'Fees & Charges'` (the MX sandbox bank's synthetic interest/bank/late fees; facts derivation is
  unaffected). Missing category →
  `"Uncategorized"`. These are amounts by design — the partner page's spending view; facts and insights stay token-only.
- **Insights:** from the persona's CURRENT facts (`user_facts_latest`), never per-persona copy. One per matching rule:
  `credit_utilization_band` high → `CreditCardCloseToLimit`, moderate → `CreditUtilization`; `has_emergency_buffer`
  false → `SaveEnoughToLiveOn` (**proposed key** — MX's template name; the reader must map it); `new_subscription_recent`
  true → `SubscriptionDetected`. Keys are the reader's `/learn?insight=<key>` vocabulary. Copy is ours, carries no
  amounts. `source` = the fact's provenance: `seeded` when `user_facts.source = 'seed'`, else `real` (as §9b).

**`GET /demo/mx-widget-url`** → 200 `{ widget_type, url, single_use: true, expires_in_seconds: 600 }`
- **Allowlist:** `connections_widget` only (the only non-Connect type our MX client is entitled to; spending,
  transactions and Pulse widgets are 403 at MX). Anything else → **400 `invalid_widget_type`**.
- **404 `no_mx_user`** when the persona has no MX user. **502 `mx_widget_url_failed`** on any MX error. Sarah's MX user
  has only manual accounts; the Connections widget lists them as "Manual accounts".
- The URL is a **one-time credential** (MX: valid ten minutes or until first use): generated per request, never
  logged, stored or cached. Embed it in an iframe (≥ 320px wide) immediately; fetch a new one on every load.
- Code: `src/demo/partner.ts` (pure: gates, spending summary, insight rules, allowlist), `src/routes/demo.ts`,
  `MxProvider.createWidgetUrl` (`src/facts/derive/mxProvider.ts`).

### 9d. Demo control: simulate a fact — DELIVERED (financial only)

```
POST /demo/simulate-fact
Authorization: Bearer <demo session access_token>    // the session POST /demo/session minted (§9)
Body: { fact_key: "credit_utilization_band" | "has_emergency_buffer" | "new_subscription_recent", value: string }

→ 200 { persona, user_id, fact_key, value, observed_at, written, rebuild_enqueued, followups_verified }
→ 400 fact_not_allowed (any other key) · 400 invalid_request · 400 unknown_fact (value not in the vocabulary, or numeric)
→ 404 not_found (DOMAIN ≠ financial, checked first) · 429 rate_limited (10/min per IP) · 401 unauthorized
→ 403 not_demo_persona · 500 demo_simulate_failed
```
- Gates as §9c (domain → rate limit → token → persona). The persona is the token's user, never a parameter.
- Records ONE observation for that user, `observed_at` = now, through `recordFacts` (§8b) — the same core as
  `POST /facts` and `derive_facts`: vocabulary and no-amount rules apply, the user's coalesced `rebuild_mlp` is
  enqueued (`triggered_by: "demo_simulate_fact"`), and activity follow-ups are verified exactly as after a real
  derivation (§10; `followups_verified` = how many it verified).
- **Simulating the value the persona ALREADY carries does nothing** (D6, §8b): `written: 0`,
  `rebuild_enqueued: false`, `followups_verified: 0`, and no row is added. To show a change in a demo,
  simulate a value that differs from the persona's current one.
- **The allowlist** (`SIMULATE_FACT_KEYS`) is `credit_utilization_band`, `has_emergency_buffer` and
  `new_subscription_recent` — the three keys a demo drives. Each one routes a track through `fact_track_rules`, so
  simulating it changes the plan AND, via `GET /plan` (§11), the reason shown for that track:
  `credit_utilization_band` high/moderate → Credit Health, `has_emergency_buffer=false` → Building a Buffer,
  `new_subscription_recent=true` → Subscription Audit. A track whose lessons are all unpublished activates but adds
  no item (the pool is published-only), so the member sees nothing — check `item_count` on `GET /plan`.
- Provenance: `source = 'seed'`, `source_ref = 'demo-simulate'` — labelled seeded / Illustrative wherever facts are
  shown (§9b, §9c insights, `GET /facts`). Never presented as real.
- `npm run demo:reset` deletes exactly these rows (`source = 'seed' AND source_ref = 'demo-simulate'`, personas only),
  so each persona's real (derived) value is current again with its real provenance. Re-appending the original value
  instead would mislabel it as seeded, and re-deriving can't win (its observation is older; latest wins). Real fact
  history is untouched. Cache-Control: no-store. Code: `src/demo/simulate.ts` (pure), `src/routes/demo.ts`.

## 10. Activity follow-ups — DELIVERED (migrations 113, 118, 120; both domains)

An activity (`lessons.kind = 'activity'`) ends with three choices. **Follow-ups are their own surface: they are never
part of `mlp_item_pool` or `user_mlp`** (invariants 1, 8). Every choice writes the ordinary completion, so the activity
leaves the plan like any lesson; the follow-up lives in `user_activity_followups`.

**Table `user_activity_followups`**: one row per (user, activity), for every end-card choice. Written ONLY by the
routes below (through SQL functions); a client has SELECT on its own rows (admins all) and no INSERT/UPDATE/DELETE.
`id`, `user_id` (FK auth.users, cascade), `lesson_id` (FK lessons, cascade), `status` (`committed` | `done` |
`skipped`), `asks` (count of "Not yet" taps; emails never count), `due_at` (NOT NULL while committed), `committed_at`,
`resolved_at` (NULL exactly while committed), `resolved_by` (`self` | `data`; set exactly when done), `verified_at`,
`verified_fact_id` (FK user_facts, SET NULL on delete), `verify_mode` (`data` | `self`, NOT NULL, below), `created_at`,
`updated_at`. UNIQUE (user_id, lesson_id).

**`verify_mode` — who answers this follow-up (migration 118, 2026-11-06).** Decided ONCE, when the row is created, and
never updated:
- **`data`** — the activity has a verify rule (`verify_fact_key` / `verify_fact_value`) AND the member's current value
  is **not** already the target. A later observation can confirm it for them.
- **`self`** — the activity has no verify rule, **or the member already carried the target value when they committed**.
  Since D6 (§8b) a push of a value they already have writes no row, so no observation can ever land after this
  commitment: there is nothing to watch, and the member is asked instead. Before 118 such a row sat in `data` limbo,
  promising a check that could not happen.
- It is **advisory, not a gate**: `resolve_activity_followups` ignores it. If the fact genuinely moves away and comes
  back, that new observation is real evidence dated after the commitment, so the row still verifies and `resolved_by`
  becomes `data` while `verify_mode` still reads `self` — "we expected to ask you; the data answered first". Refusing a
  real confirmation to honour a label would be worse than the mismatch.
- Returned by `POST /activities/:lessonId/finish` and `/answer` (the row is the whole table row), by
  `GET /activity-followups/due` and by `/recent`. Awards are unchanged: `activity_verified` still pays only on data
  verification, so a `self` follow-up earns `activity_did_it` alone unless the data does move.

**Settings** (`app_settings`): `followup_max_asks` = 2, `followup_grace_days` = 14, `followup_verified_bonus` = 5.

**View `user_activity_followups_due`** (security_invoker, so RLS binds): committed rows with `due_at <= now()`,
`asks < followup_max_asks`, `now() <= due_at + followup_grace_days`, on a published activity whose lesson and track
aren't archived. Columns: `id, user_id, lesson_id, lesson_name, lesson_description, asks, max_asks, due_at,
committed_at, created_at, lapses_at, verify_mode`. **Lapsed is derived** (asks exhausted, or grace passed), never stored; nothing
runs on a schedule.

**Moosies** (ledger, §5): the activity's completion pays 0; **"Did it"** (end card or follow-up) pays `lessons.points`
as `activity_did_it`; **data verification** pays `followup_verified_bonus` as `activity_verified`. `source_id` = the
follow-up id, so each pays at most once.

All three routes: `Authorization: Bearer <end-user Supabase JWT>`; the user id comes from the token, never the body;
own rows only; each write is one transaction. `401 unauthorized` for a missing or invalid token.
**Demo sessions (financial):** the token `POST /demo/session` mints is an ordinary Supabase session for the persona's
auth user (§9), so these three routes accept it as that user — no separate demo auth, and a demo session reaches no
route it couldn't before. One persona can't see or answer another's follow-ups (`404 followup_not_found`).

> **Regression, live 2026-11-07 to 2026-11-10 — repaired by migration 120 (APPLIED on both projects).** Migration 118 rebuilt
> `activity_finish` from **113's** body instead of the then-live **115's**, dropping F42 (the
> `user_lesson_progress` upsert), F44 (`did_it` on a committed row resolving and paying) and the `FOR UPDATE`
> row lock on both projects. This section documented 115's behaviour throughout, so the contract was right and
> the database was wrong for those three days. Migration 120 re-bases on 115's exact body, re-applies 118's
> `verify_mode` on top and adds R15, and it is **hash-guarded on the exact live body and NAMES the version it
> matched** — 118's weaker `LIKE` drift check is what let the rebase error through. **Rows created during the
> window keep the damage:** F42 fires on the new-row path, so a follow-up written while the regression was live
> has its `completed_items` row but no `user_lesson_progress` row, and needs a data repair rather than a
> migration (2 such rows on Moosii, 0 on financial).

**Financial demo config (migration 114):** "Set a Statement-Date Reminder" (`d9f6e3b4-…`) has `followup_after_days =
7` and is verified by `credit_utilization_band = low` (demo control: §9d). "Put Your Buffer on Autopilot"
(`e7fc45b6-…`, migration 116) has 14 days and `has_emergency_buffer = true` — which Sam already carries, so his
commitment is created `verify_mode = 'self'`; to demo a data verification on it, simulate `false` then `true` (§9d).

```
POST /activities/:lessonId/finish        Body: { choice: "did_it" | "later" | "not_for_me" }
→ 200 { followup: <row>, created: boolean, awarded: number }
```
- First call for (user, activity): ensures the `completed_items` row exists (inserts it, or accepts one RN already
  wrote; never fails on 23505), upserts `user_lesson_progress {is_completed: true}` on (user_id, lesson_id) — parity
  with moosii-rn's own completion (migration 115, F42) — then writes the follow-up: `did_it` → `done` / `self` + the
  `activity_did_it` award; `later` → `committed`, `due_at = now + followup_after_days`; `not_for_me` → `skipped`.
  `verify_mode` is decided here, in the same statement (above). All in one transaction.
- **Repeat calls** (a row already exists; `created: false`):
  - `did_it` on a **`committed`** row resolves it exactly like `answer(did_it)`: `done` / `self`, `resolved_at` now,
    `activity_did_it` paid once (migration 115, F44). The updated row is returned with `awarded` = the payment.
  - `not_for_me` on a **`committed`** row **ABANDONS** it (migration 120, R15): `skipped`, `resolved_at` now,
    `resolved_by` **NULL**, `awarded: 0`, the updated row returned. It leaves the due view immediately. Before 120
    this was a no-op, so a member who committed and changed their mind could only wait for the follow-up to lapse.
    `resolved_by` is NULL rather than `'self'` because `uaf_done_iff_resolved_by` allows `resolved_by` only on a
    `done` row — and a FIRST-call `not_for_me` writes NULL too, so the two paths produce an identical row.
  - **Everything else is a no-op** returning the existing row unchanged with `awarded: 0`: `later` on any row;
    anything on a `done` or `skipped` row. **`skipped` is final in v1** — a `did_it` after an abandon does NOT
    reopen it. The progress row is not touched.
- The response always carries the row (`followup.status`, `due_at`, …), so a client reopening an activity can show its
  existing state.
- `400 invalid_choice` · `400 invalid_request` (lessonId not a uuid) · `400 not_activity` · `400 no_followup_configured`
  (`later` on an activity without `followup_after_days`) · `404 lesson_not_found` · `404 unknown_user` (no `"user"`
  profile row) · `500 activity_failed`.

```
POST /activity-followups/:id/answer      Body: { answer: "did_it" | "not_yet" }
→ 200 { followup: <row>, awarded: number }
```
- Only on the caller's own `committed` rows. `did_it` → `done` / `self` + the `activity_did_it` award (allowed even
  when lapsed); `not_yet` → `asks + 1`, `due_at = now + followup_after_days`.
- `400 invalid_answer` · `400 invalid_request` · `400 no_followup_configured` · `404 followup_not_found` (unknown, or
  another user's) · `409 not_committed` · `409 followup_lapsed` (`not_yet` once asks are exhausted or grace has passed).

```
GET /activity-followups/due
→ 200 { followups: [ { id, lesson_id, lesson_name, lesson_description, asks, max_asks, due_at, committed_at, lapses_at,
                       verify_mode } ] }
```
- The caller's rows from `user_activity_followups_due`, soonest first.

```
GET /activity-followups/recent
→ 200 { followups: [ { id, lesson_id, lesson_name, status, asks, due_at, resolved_at, resolved_by, verified_at,
                       verified_source, verify_mode } ] }
```
- The caller's own follow-ups: every `committed` row (due or not) plus every row resolved (`done` or `skipped`) in the
  last **14 days**, newest first (by `resolved_at`, else `committed_at`, else `created_at`). For showing a follow-up that
  data just resolved, which `/due` never returns.
- `verified_source` = the provenance of the resolving fact row: `demo-simulated` (written by `POST /demo/simulate-fact`,
  §9d — label it Illustrative), `seeded` (any other seed row), `derived` (a real observation: derived / estimated from
  linked accounts, or partner-reported); `null` when the row isn't verified or its evidence row was deleted.
- `verify_mode` = what the row is waiting for (above): `data` (we are watching the fact) or `self` (we will ask).
- No amounts and no Moosies fields. Demo sessions are accepted as the persona's user, like the other two routes.
  `401 unauthorized` · `500 activity_failed`. Code: `src/activities/recent.ts` (pure).

**Data verification (auto-resolve).** Every facts write that wrote at least one row (`POST /facts`, §8b-batch,
`derive_facts`, `seed_facts`, all through `recordFacts`) then runs `resolve_activity_followups(user)`. The gate is
unchanged by D6 — but note an unchanged push now writes no row, so it adds no evidence and verifies nothing. The one
case that changes: a commitment made while the fact was **already** at its target value used to be verified by the
next re-push of that same value (a fresh row dated after the commitment); it no longer is, and needs the value to
actually move (or a demo simulate of a different value, §9d). **Migration 118 makes that visible instead of silent:**
such a row is created with `verify_mode = 'self'`, so the client asks rather than waits (above). The resolver itself is
unchanged and still ignores `verify_mode`. It looks at the user's
`committed` rows and `done` rows not yet verified, on an activity with `verify_fact_key` / `verify_fact_value`. If the
user's CURRENT value of that fact (`user_facts_latest`) is the target AND that observation is dated after the commitment
(`committed_at`, or `created_at` for an end-card did_it), it sets `verified_at` + `verified_fact_id` (the resolving
`user_facts` row); a committed row also becomes `done` / `data`; the `activity_verified` bonus is paid. Seeded facts
count. Evidence dated before the commitment never resolves. Skipped rows are never verified. A verification failure is
logged and never fails the facts write; the `POST /facts` response is unchanged.

Not in this slice: email, RN / reader / CMS screens. Code: `src/activities/` (router
factory, db deps), `src/routes/activities.ts`, the `recordFacts` hook in `src/facts/service.ts`. SQL:
`activity_finish`, `activity_followup_answer`, `resolve_activity_followups`, `activity_award` (EXECUTE service_role
only); `activity_followup_limits()` (SECURITY DEFINER; max asks + grace days only, for the invoker view).

---

## 11. The member's plan, with reasons — DELIVERED (migration 119; both domains)

Why an item is in the plan, for the member whose plan it is. The five UNION arms of
`user_active_tracks_for_user` ARE the reasons; this surface reads them and attaches the AUTHORED sentence.
Background and the rejected alternatives: `docs/FINDINGS-plan-reasons.md`.

> **The frozen algorithm is not involved** (invariant 1). `GET /plan` reads `user_mlp` exactly as the rebuild
> left it and calls a read-only sibling function. Nothing here recomputes, reorders or re-ranks anything, and a
> reason can never add or remove a track or an item. `generateFullMLP`, `computeUserMlp`,
> `user_active_tracks_for_user` and `mlp_item_pool` are untouched (migration 119's VERIFICATION compares
> `md5(prosrc)` of `user_active_tracks_for_user` before and after).

```
GET /plan
Authorization: Bearer <end-user Supabase JWT>    // the app session, or a demo-persona session (§9)

→ 200 {
    user_id,                        // ALWAYS the token's user; a ?user_id= param is ignored
    generated_at,                   // when the plan was built: newest user_mlp.updated_at ?? created_at, null if empty
    items: [ {                      // position order; NULL position last, ties by item_id
      position, item_id, item_type, item_name, item_description, with_quiz,
      track_id, track_name,
      why: { kind, label } | null   // the track's most specific LABELLED reason (see below)
    } ],
    tracks: [ {
      track_id, track_name,
      item_count,                   // how many plan items this track contributed (can be 0)
      reasons: [ { kind, label, fact_key, value, observed_at, source, confidence, at } ]
    } ]
  }
→ 401 unauthorized (missing/malformed header, invalid or expired token) · 500 plan_failed
```

**Auth and scope.** The user id comes from the verified token, never a parameter or body (invariant 7) — there
is no way to ask for another member's plan, and no admin mode on this route (the CMS inspector is §3b). Mounted
bare, like §10; a demo-persona session is an ordinary signed-in user and is accepted.

**`kind`** — one per reason, the arms of `user_active_tracks_for_user`:

| kind | meaning | extra fields |
|---|---|---|
| `default` | every member gets this track (`new_user_tracks`) | — |
| `fact` | a `fact_track_rules` rule matched the member's CURRENT value | `fact_key`, `value`, `observed_at`, `source` |
| `demographic` | a demographic answer routed it | — |
| `questionnaire` | the latest questionnaire action for that track ADDS it | `at` (the action) |
| `insight` | a `user_mlp_mods` 'add' WITH a backing `user_track_activations` row | `source`, `confidence`, `at` |
| `manual` | a `user_mlp_mods` 'add' with NO activation row — a human put it there | `at` |

A track can carry SEVERAL reasons and `reasons[]` returns all of them (Building a Buffer genuinely matches both
`has_emergency_buffer=false` and `saving_for_home=true`). Reasons are reported only for tracks that are
**actually active** — the function joins `user_active_tracks_for_user`, so a rule that still matches on a track
a questionnaire or a manual `delete` removed reports nothing. An unknown `kind` is dropped, never guessed.

**`label` is AUTHORED, never generated** (migration 119): `fact_track_rules.reason_label` (NOT NULL, so a
routing rule cannot ship without copy) and `new_user_tracks.reason_label` (nullable). Both CHECK non-empty and
**no digits** — the sentence that explains a banded fact must not carry a number either (invariant 12). A kind
with no authored copy returns **`label: null`** and the client decides what to show; there is no fallback text
in code, the same discipline as the grounding block. Today `demographic` and `questionnaire` have no label
column, and Moosii's 12 `new_user_tracks` rows are deliberately NULL (their parenting copy is authored
separately).

**`why` on an item** is a convenience: the track's most specific reason by the fixed preference
`fact > insight > questionnaire > demographic > manual > default`, choosing among LABELLED reasons when there
is at least one (an unlabelled reason has nothing to display). `tracks[].reasons` always carries the full set,
so a client can ignore `why` entirely.

**`item_count` is the demo diagnostic.** A fact can activate a track whose lessons are all unpublished: the
pool is published-only, so the track appears with `item_count: 0` and the member sees no new item. Without this
field that is indistinguishable from "nothing happened".

**Read-only, additive.** No writes, no rebuild, no job. A plan is only as fresh as the last recompute — this
route never triggers one (`POST /mlp/recompute` does). `generated_at` reads `updated_at ?? created_at`: the
rebuild is derive-and-overwrite (delete + insert per user) and never populates `user_mlp.updated_at`, so
`created_at` IS the build time. An empty plan is a valid `200` with `items: []` and
`tracks: []`; the commonest cause is a member with no `public."user"` row, since the default arm reads
`user_mlp_data` (findings §1).

**SQL.** `user_track_reasons_for_user(uuid)` — new in 119, SECURITY INVOKER, **EXECUTE service_role only** (the
094 rule), so the reasons cannot be assembled client-side: `user_track_activations` is RLS-on with no policy.
Code: `src/plan/shape.ts` (pure, golden-tested), `src/plan/router.ts` (factory), `src/plan/db.ts`,
`src/routes/plan.ts`.

---

## 12. Test accounts + reset — BUILT (migration 127; both domains)

A **test account** is a demo/QA login a super_admin has deliberately flagged. It is the only kind of
account `reset_test_account` will touch — the flag is a safety interlock, not a label. The first two
are Mark's and Michelle's own super_admin CMS logins, which is why every check below is on the
actor's **role** and never on `auth.uid() = target`: a super_admin must be able to flag and reset
their own login.

Investigation and evidence: `docs/FINDINGS-test-mode.md` §B1–B4 and §C. Local proof:
`docs/drafts/127-test-accounts/`.

### Auth — super_admin only, three independent layers

All three routes are mounted behind `jwtAuthMiddleware` (any admin role reaches the router) and then
require the **`super_admin` role in TypeScript**. `admin` is refused. The actor is always
`req.user.id` from the verified JWT, never the body (invariant 7), and is passed to the RPC as
`p_actor`, which re-checks it — the database is the authority.

The `is_test_account` column is guarded three ways, and **RLS is not one of them**:

| layer | mechanism | refusal |
|---|---|---|
| 1. privilege | no column grant exists; 112 left `anon`/`authenticated` with no table-level INSERT/UPDATE on `"user"` | `42501` |
| 2. trigger | `test_account_flag_guard` (BEFORE UPDATE OF is_test_account) refuses a non-super_admin JWT | `23514` + HINT |
| 3. route | this section | `403` |

RLS would **not** do it: `user_self_update`'s qual is `(id = auth.uid()) OR is_super_admin() OR
(auth.role() = 'service_role')`, and policies OR — so RLS by itself permits an account to write its
own row. The column grant is the lock.

### `PATCH /users/:id/test-account`

Body `{ "is_test_account": boolean }` — a strict boolean; `"true"` is a 400, not an intent.

```json
{ "ok": true, "user_id": "…", "is_test_account": true, "changed": true }
```

Idempotent: setting the state it already has returns `changed: false` and writes **no** audit row.

### `POST /users/:id/reset`

Body `{ "depth": "activity" | "full" }`. No default — an omitted or misspelled depth is a 400
`bad_depth` before any RPC runs.

```json
{ "ok": true, "user_id": "…", "depth": "activity",
  "deleted": { "completed_items": 4, "user_mlp": 12, "quiz_user_progress": "skipped_no_user_column", "…": 0 },
  "rows_deleted": 31,
  "rebuild": "queued", "rebuild_job_id": "…" }
```

* **`activity`** — everything the parent DID: completions, progress, quiz/questionnaire answers,
  starred items, follow-ups, the MLP rows, classify events and their detections, milestone facts,
  notifications, the moosies ledger **and** `"user".moosies = 0`. `user_facts` only where
  `source IN ('derived','manual')`. Onboarding (demographics, children, config) is **kept**.
* **`full`** — all of the above, plus onboarding: demographics, `user_configurations`,
  `user_settings`, `user_tracks`, children, `user_facts` also where
  `source IN ('platform_api','estimated')`, and the `"user"` onboarding columns —
  `onboarding_complete = false` (never NULL) and the three `has_seen_*` flags false.

**`symptom_detections` (migration 144) is in the `deleted` map from migration 145 onwards, which
lands PER PROJECT.** `reset_test_account` deletes the classify subtree **by name**, from a literal
list, so a new audit table has to be added to it. 145 adds a user-keyed `DELETE … WHERE user_id`
(the table has no `child_id`, so it cannot join the shared loop) and counts it in the report, at
both depths. **Applied on all three 2026-12-06**, so every project now reports the
table in the `deleted` map. (Before 145 landed, those rows were removed only by the
`user_update_events` ON DELETE CASCADE — which reaches every row this backend writes, because the
insert is gated on `event_id` — but the count was not reported and a row with a NULL `event_id`
would have survived a full reset.)

**`user_activity_events` (migration 146) joins the `deleted` map at BOTH depths — APPLIED on all
three 2026-12-11.** It is a plain user-keyed entry in the function's `v_activity` array, and step 2
of the reset runs that array at `activity` depth AND at `full` depth, so one entry covers both.

**`user_track_intro_seen` (migration 149) joins it the same way at BOTH depths, so `activity` is enough
to be shown the track intros again — APPLIED on all three 2026-12-13.**

**`user_onboarding_asks` (migration 147) joins it the same way at BOTH depths — APPLIED on all three
2026-12-13.**
Another plain `v_activity` entry, so one line covers `activity` and `full`. Worth knowing how the two
depths differ afterwards: `full` also clears `user_demographic_responses` and sets
`onboarding_complete = false`, so `due_onboarding_questions()` returns nothing until the account
completes signup again; `activity` clears the ask counters and the `app_open` rows together, taking
the visit count back to 0, so nothing is due there either until the app has been opened twice.

**Never touched at either depth.** `user_facts` where `source = 'seed'` (the demo outcome story),
`demo_outcome_series` / `demo_outcome_aggregate`, identity and billing tables, the social tables,
and this column denylist on `"user"`: `id`, `email`, `role`, `can_review_editorial`,
`can_approve_clinical`, `can_publish`, `is_verified`, `auth_provider`, `is_test_account`. That is
what keeps the real CMS logins intact through a reset. `daily_reminder_time` is also left alone
(NOT NULL, no default); `birth_date` and `name` go back to their DEFAULT rather than NULL, because
`birth_date` is NOT NULL.

**The server-side rebuild is part of the contract, not a nicety.** After the reset commits, the
route enqueues a rebuild of **that one user** (`rebuild_user_mlp` — never `scope: all`, which would
re-derive every member's plan) and reports it as `rebuild: queued | coalesced | failed`. It must
happen server-side because **moosii-rn will not self-recompute for up to 6 hours**: the freshness
marker `mlp_last_recompute_<userId>` lives in expo-secure-store and survives the wipe
(`src/lib/mlpFreshness.ts:8`, `useMlpForegroundRecompute.ts:30`). Without it the app would show a
plan derived from deleted state.

**A reset takes effect in the app on its next COLD START.** The onboarding gate reads
`profile?.onboardingComplete` from a 5-minute-stale React Query cache
(`moosii-rn/app/_layout.tsx:40,74`, `useUserProfile.ts:24`) and there is no `focusManager` wiring,
so the app does not notice mid-session. There is no persisted onboarding state on the device — no
AsyncStorage, no query persister, no auth-metadata copy — so a restart is sufficient.

### `GET /users/test-accounts`

Super_admin only. `{ "ok": true, "users": [ { id, email, display_name, role, is_test_account, onboarding_complete, moosies } ] }`.

### Errors

| status | code | when |
|---|---|---|
| 400 | `bad_depth` | depth is not `activity` or `full` |
| 400 | `bad_request` | `is_test_account` is not a boolean |
| 403 | `test_account_not_permitted` | the caller is not a super_admin (route), or `p_actor` is not (RPC HINT) |
| 404 | `not_found` | no such user |
| 409 | `not_test_account` | the target is not flagged — flag it first |
| 503 | `migration_pending` | migration 127 is not applied on this deployment yet |

`test_account_not_permitted` and `not_test_account` are the RPC **HINT**s, used verbatim as the
error code — the same contract as 126's publish refusals, so the CMS switches on a stable string
rather than parsing prose.

### Audit

Every flag, unflag and reset writes one `test_account_events` row **in the same transaction** as the
change: `(user_id, action, actor_id, actor_role, detail, created_at)` with `action` in
`flag | unflag | reset_activity | reset_full`. For a reset, `detail` is the per-table deleted map.
`actor_id` is nullable only because a migration or SQL-editor action genuinely has no actor (the
same admission 126 made for archive/unarchive); `actor_role` then records `migration` or `service`.
The table is RLS-on, **super_admin read, no client write** at all.

## 13. Catalog modes — BUILT, NOT APPLIED (migration 128; both domains, different backfill)

One **global catalog mode** decides which group of tracks parents can see: `live` (the real
curriculum), `mem` (Mark's tests) or `mdm` (Michelle's tests). Every track also carries
`legacy` as a fourth **group** — old work that a mode switch must never touch, in either
direction. `legacy` is a group and never a mode.

This is **not an MLP change** (invariant 1). Archival is already the one filter plan selection
honours — the final `JOIN tracks t … AND t.archived_at IS NULL` in `user_active_tracks_for_user`
and its view twin (invariant 6, 045/046, preserved by 074) — so a switch is a bulk
archive/unarchive plus one rebuild.

`tracks.mode_archived` is what makes it reversible: it records **who** archived a track.

| `mode_archived` | meaning | a switch into that group |
|---|---|---|
| `true` | the switcher archived it | **unarchives it** |
| `false` | a human archived it, or it is legacy | leaves it alone, for good |

Two CHECKs keep that honest: `mode_archived ⇒ archived_at IS NOT NULL`, and
`mode_archived ⇒ test_group <> 'legacy'`.

### The routes

| route | who | what |
|---|---|---|
| `GET /admin/catalog-mode` | any **admin** | the current mode, who set it, per-group counts, and the latest `rebuild_mlp` job |
| `POST /admin/catalog-mode` `{ mode }` | **super_admin** | switch, then rebuild every plan |
| `PATCH /tracks/:id/test-group` `{ test_group }` | **super_admin** | retag one track; the archival follows from the group |
| `GET /tracks/:id/plan-preview` | any **admin** | §2h — dry run of both batches for that track. Read-only; nothing is generated |

Reading the mode is not privileged — the CMS shows it wherever it lists tracks. Changing it is
super_admin in TS **and** again in the database against `p_actor`; the actor is always the verified
JWT's user id, never the body (invariant 7).

`POST` returns `{ ok, mode, previous_mode, changed, tracks_archived, tracks_unarchived, rebuild,
rebuild_job_id }`. `PATCH` returns `{ ok, found, track_id, previous_group, test_group, changed,
archived, mode_archived, rebuild, rebuild_job_id }`.

### The rebuild is part of the contract

A switch changes the visible track set for **every** user, so every plan is stale until the
rebuild runs. One `scope:all` `rebuild_mlp` is enqueued after the switch commits, reported as
`rebuild: queued | coalesced | failed` through the shared coalescing rule
(`src/jobs/rebuildTrigger.ts`) — never folded into a RUNNING job, which may already have passed
the users a switch affects.

* A **refused** switch never enqueues.
* A **no-op** switch (already in that mode) reports `rebuild: "skipped"` and enqueues nothing: a
  needless `scope:all` rebuild would also coalesce a real one queued behind it.
* A retag enqueues only when the group actually changed.
* **Stale-plan window:** a `scope:all` rebuild measured ~1.1 s mean on both projects
  (`docs/FINDINGS-test-mode.md` §C), so plans lag a switch by seconds, not minutes. Nothing blocks
  on it; the route returns as soon as the switch is committed and the job is queued.

### New tracks default by trigger, not by route

The CMS **inserts tracks directly** (`docs/rls-sweep.md`), so defaulting cannot live in route
code. A `BEFORE INSERT` trigger gives a new track the **current mode's** group when none is named,
and a track created into any other non-legacy group is **born archived** with `mode_archived =
true` — exactly as a switch would have left it, so switching to that group reveals it. It never
defaults to `legacy`. A `BEFORE UPDATE OF archived_at` trigger forces `mode_archived = false`
whenever someone changes `archived_at` without touching `mode_archived`, which is what a
CMS-direct or SQL-editor archive looks like — so a human's decision reads as manual and survives
every later switch.

### `tracks.is_activity_track` — the flag, and the trigger that freezes it (migration 142)

`is_activity_track boolean NOT NULL DEFAULT false`. True means **everything generated on this
track is an activity**: `generate_lessons` loads the `activity_set` prompt (§2a), every insert
path stamps `lessons.kind = 'activity'`, the coverage audit reads `activity_set` too (§2m) and no quiz is
ever planned or generated for its segments (§2d). False — the default, and every pre-142 row — is
an ordinary lesson track and behaves exactly as before. There is no mixing inside a track.

The CMS **writes `tracks` directly**, so the flag is set on INSERT (or, for an import-created
track, via `track.is_activity_track` — §2a-imp). It is NOT in a route payload because there is no
track create/update route.

**It freezes once the track has lessons.** A `BEFORE UPDATE OF is_activity_track` trigger
(`public.tracks_activity_flag_guard()`) refuses any change to the flag when
`EXISTS (SELECT 1 FROM lessons WHERE track_id = NEW.id)`:

```
ERROR:  track "Getting Started" already has 12 lesson(s), so is_activity_track can no longer
        change (false → true). Create a separate track for the other kind, or archive/delete
        this track's lessons first.
SQLSTATE: 23514 (check_violation)
HINT:     activity_track_has_lessons
```

**The CMS keys off the HINT, not the message** — the message names the track and the count and
may be reworded; `activity_track_has_lessons` is the stable string. The guard exists because the
flip itself is silent: flipping it does NOT restamp the lessons already on the track, so a track
could otherwise end up flagged one way with rows of the other kind. (Un-flagging a track whose
activities carry `followup_after_days` / `verify_fact_key` would ALSO fail, at 107's CHECK, as a
plain `23514` with no HINT — the trigger fires first, so that path is unreachable in practice.)

**A save that merely MENTIONS the column is fine.** The guard tests
`NEW.is_activity_track IS DISTINCT FROM OLD.is_activity_track` and passes everything else through,
so the CMS can keep writing its whole fixed column list on every track save — `BEFORE UPDATE OF`
fires on the column being in the SET list, not on its value, and only a real change is refused.
A track with no lessons can still be flipped freely, in either direction.

### The same-group rule

A questionnaire may only point at tracks **in its own group**; otherwise answering it in `mem`
mode could enrol a parent into a `live` track, and a switch would leave plans referring to tracks
nobody can see. Five paths reach a track from a questionnaire, and all five are guarded:

`questionnaire_response.track_id` · `questionnaire_response.tag_id → track_tag_map` ·
`questionnaire_answer_actions.track_id` · `questionnaire_answer_actions.tag_id → track_tag_map` ·
`questionnaire.defer_topic` (named "topic", but it is an FK to `tracks`)

The triggers fire on each referencing table, on `track_tag_map`, **and** on `tracks.test_group` —
because changing a tag mapping or a track's group breaks links that never mention the changed row.
A violation is `409 cross_group_link`.

### Errors

| HTTP | code | when |
|---|---|---|
| 400 | `bad_mode` | `mode` is not `live`/`mem`/`mdm` (`legacy` included) |
| 400 | `bad_group` | `test_group` is not one of the four groups |
| 403 | `catalog_mode_not_permitted` | not a super_admin, in TS or in the database |
| 404 | `not_found` | no such track |
| 409 | `cross_group_link` | the write would leave a questionnaire pointing outside its group |
| 503 | `migration_pending` | 128 is not applied on this deployment yet |

### Current mode is DERIVED

It is the latest `catalog_mode_switches` row **by `seq`**, not by `switched_at`: `now()` is the
transaction timestamp, so two switches in one transaction share a `switched_at` and the tie-break
would fall to a random uuid. The log is append-only, RLS-on, readable by any signed-in user and
writable by no client. There is no mutable "current mode" cell to disagree with history.

### The initial state each project starts in

128's backfill differs per domain, and the **seed** `catalog_mode_switches` row records what it
did — including `backfill_archived_ids` / `backfill_unarchived_ids`, the exact track ids it moved,
so the migration's undo names rows instead of inferring them from a timestamp. Both columns are
`NULL` on every row a switch writes; a switch's rows are identified by `mode_archived` instead.

| | initial mode | groups | archived by the backfill |
|---|---|---|---|
| financial | `live` | all 7 tracks `live` | none — the catalog is unchanged |
| Moosii | `mem` | 30 `live` (all already archived, now switcher-owned), 2 `mem`, 37 `legacy` | **15**, each audited through 126's guard |

On Moosii the backfill also resolves the one pre-existing cross-group link (Mark, 2026-11-19):
`Baby Is Crawling` is the target of a response on a questionnaire hosted in `mem`, so it **joins
`mem` and is unarchived** — one `unarchive` audit row. Without that the same-group rule could not
be turned on, and 128's PRE-CHECK refuses rather than rewriting 69 track rows first.


---

## 14. App-activity log — APPLIED (migration 146; all three domains)

An append-only log of app opens and screen opens, **written** by the app **directly on Supabase** —
there is no backend write route for it. It exists so the product can answer "when was this person
last here", which nothing in the schema could answer before (`docs/FINDINGS-activity-log.md`).

**It has TWO readers: §14a below, and §15's `due_onboarding_questions()` / `mark_onboarding_questions_shown()` (migration 147), which COUNT the caller's `app_open` rows to get a visit number.** That is a count of opens and nothing else. No view, no report, and it is **not an MLP input** — and it still must never feed distress or symptom detection or any clinical inference.

**Migration 146 is APPLIED ON ALL THREE (2026-12-11).** It was REVIEW REQUIRED (it grants
`EXECUTE` to `authenticated` on a new `SECURITY DEFINER` function and it replaces
`reset_test_account`); the design-partner review passed on 2026-12-11 with three changes, all of
them in the applied file. The table and function are IDENTICAL on moosii, financial and onward —
no per-domain branch, verified object by object on each.

### `log_activity_event(...)` — app-facing database call, not an HTTP route

```
supabase.rpc('log_activity_event', {
  p_event_type: 'app_open' | 'lesson_open' | 'questionnaire_open',   -- required
  p_lesson_id: uuid,          -- lesson_open only
  p_questionnaire_id: uuid,   -- questionnaire_open only
  p_platform: 'ios' | 'android' | 'web',   -- optional
  p_app_version: string,                   -- optional, ^[0-9A-Za-z.+-]{1,32}$
})
```

**Returns `boolean` — `true` when a row was written, `false` when the call was deliberately
suppressed.** The only suppression is the app-open rule below.

| property | behaviour |
|---|---|
| caller | **`auth.uid()`, always.** There is no user-id parameter, so a client cannot log for anyone else. A call with no signed-in user raises `activity_log:no_user` (`28000`). `user_id` is an FK to **`auth.users(id)` ON DELETE CASCADE** (the house convention, 076/113/144), so a signed-in parent who has no `public."user"` profile row can still log events; a uuid in neither table is `23503`. |
| timestamp | **server `now()`, always.** There is no timestamp parameter, so a client cannot backdate an event. |
| **the 30-minute rule** | for `app_open` ONLY: if the caller already has an `app_open` in the last 30 minutes, **nothing is written and the call returns `false`**. It is not an error. `lesson_open` and `questionnaire_open` are NOT rate-limited. Two simultaneous calls may both write — accepted deliberately (Mark, 2026-12-11); there is no lock and no unique index, so a cold start never blocks here. |
| item/event pairing | enforced by a CHECK: `app_open` carries neither id, `lesson_open` carries only `lesson_id`, `questionnaire_open` carries only `questionnaire_id`. An id passed for the wrong event type is dropped by the function and then refused by the CHECK (`23514`). |
| unknown ids | `lesson_id` / `questionnaire_id` are FKs, so an id that does not exist is `23503`. |
| bad values | all raise `22023` with a named error: `activity_log:bad_event_type`, `activity_log:bad_platform`, `activity_log:bad_app_version`. The table CHECKs remain the authority; these names exist so the app gets a readable error instead of a raw `23514`. |
| validation order | **arguments are validated BEFORE the 30-minute rule**, so a bad `p_platform` or `p_app_version` on an `app_open` inside the window still raises rather than returning a quiet `false`. |
| EXECUTE | `authenticated` — granted explicitly; **revoked from `PUBLIC` and `anon`**. `service_role` ALSO holds EXECUTE, from Supabase's `ALTER DEFAULT PRIVILEGES` on new functions, not from any grant in migration 146 — measured on financial 2026-12-13 (`proacl` = `{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}`). It is harmless (the backend's own credential already bypasses RLS) and was not revoked. An earlier version of this line said service_role was not granted; that was wrong. |

**It is a `SECURITY DEFINER` function because the table is not client-accessible at all:**
`user_activity_events` has RLS **on with no policy**, and `anon` and `authenticated` hold no table
privilege. This is the same posture as `distress_detections` / `symptom_detections`, and the same
"written only by a function" pattern as `user_activity_followups` (113) — the one difference being
that 113's writers are `service_role` (the backend calls them) while this one is `authenticated`
(the app calls it). The app therefore cannot read back what it logged.

**There is no free-text column, by construction, and this table must never feed distress or symptom
detection or any clinical inference** — it records that a screen was opened, never anything a person
wrote. The table comment says so.

**Reset.** `user_activity_events` is cleared at BOTH reset depths — see §12.

**A visit, for §15, is one `app_open` row.** The 30-minute rule above is what makes that a count of sessions rather than of launches, so delayed onboarding inherits its de-duplication for free and adds no rule of its own.


### 14a. `GET /users/:user_id/activity` — the CMS Activity panel — DELIVERED (2026-12-11)

The **only** reader of `user_activity_events`. One member's activity timeline for the User
Inspector's Activity panel: **READ-ONLY**, no migration of its own, and nothing it returns feeds
anything else.

```
GET /users/:user_id/activity?limit=<int, default 100, max 500>
Authorization: Bearer <admin Supabase JWT>
```

**Auth: the §3a gate.** `/users` is mounted with `jwtAuthMiddleware`, so an admin or super_admin
role gets in (`src/index.ts`); the route re-checks the role for a clean fail-closed 403 but that is
defence in depth, not the gate. No capability is required — this reads, it does not sign or ship.

```jsonc
200 {
  "user_id": "…",
  "last_active_at": "2026-12-11T09:14:22.117+00:00",   // max(occurred_at) over ALL the user's events, or null
  "active_days_30": 4,                             // distinct UTC calendar days with any event in the last 30 days
  "total_events": 137,                             // ALL the user's rows, not the page
  "truncated": true,                               // total_events > events.length
  "events": [                                      // newest first, at most `limit`
    {
      "id": "…",
      "event_type": "app_open",                    // app_open | lesson_open | questionnaire_open
      "occurred_at": "2026-12-11T09:14:22.117+00:00",
      "platform": "ios",                           // ios | android | web, or null
      "app_version": "1.4.2",                      // or null
      "item": null,                                // app_open carries no item
      "completed_at": null,
      "completed_before": false
    },
    {
      "id": "…",
      "event_type": "lesson_open",
      "occurred_at": "2026-12-10T20:02:10.004+00:00",
      "platform": "ios",
      "app_version": "1.4.2",
      "item": { "type": "lesson", "id": "…", "name": "Safe Sleep Setup", "kind": "lesson" },
      "completed_at": "2026-12-10T20:09:51.300+00:00",
      "completed_before": false
    }
  ]
}
```

| field | meaning |
|---|---|
| `last_active_at` | `max(occurred_at)` over **all** the user's events, `null` for a user with none. It is NOT recomputed by a second query: the page is newest-first, so its first row **is** that maximum whatever `limit` is. |
| **`active_days_30`** | distinct **UTC** calendar days with at least one event in the last 30 days — `occurred_at >= now() - 30 days`, inclusive at that edge. UTC, not the viewer's zone and not the member's: two opens half an hour apart either side of UTC midnight are **two** active days. At most 30. Counted over the window, never over the page, so `limit` cannot change it. |
| `total_events` | an exact count over all the user's rows. |
| `truncated` | `total_events > events.length`. There is no cursor and no second page: raise `limit` (to 500) to see more. |
| `item` | `null` for `app_open`. Otherwise the opened item, with `name` from `lessons.lesson_name` / `questionnaire.questionnaire_name` and `kind` from `lessons.kind` / `questionnaire.kind`. `name` and `kind` are nullable only defensively — both FKs are `ON DELETE CASCADE`, so the item cannot be missing while its event survives. |
| **`completed_at`** | the **earliest** `completed_items.created_at` for this user + item **at or after** this open, else `null`. So a re-read shows the completion that followed *it*, not one that preceded it. A completion at the same instant as the open counts as at-or-after. |
| **`completed_before`** | a completion for this user + item exists **strictly before** this open — i.e. this open is a re-read, or a repeat of a recurring check-in. |
| `event_type` | passed through verbatim from the row. Migration 146's CHECK is the authority, so a fourth type added there later reaches the CMS unchanged rather than being dropped. |

**The completion key is `(item_type, item_id)`** — the same key `src/mlp/questionnaireStatus.ts` and
`src/jobs/handlers/rebuildMlp.ts` already match on, **not** `completed_items.lesson_id` /
`questionnaire_id` (Mark, 2026-12-11). Both columns agree with `item_id` on every live row today
(checked read-only on all three, 2026-12-11); one key for every reader is what keeps them agreeing.
A `lesson` completion whose `item_id` happens to equal a questionnaire's id therefore never
annotates a `questionnaire_open`, and vice versa.

For `app_open`: `item` is `null`, `completed_at` is `null`, `completed_before` is `false`. Always —
there is no item to complete.

**Timestamps are passed through exactly as the database returns them** — UTC with a `+00:00`
offset, microsecond precision, NOT a trailing `Z`. Parse them, do not string-compare them.

**Order.** `occurred_at` descending, then `id` descending as the tie-break, so a page is stable when
two events share a timestamp (146 writes no lock and two simultaneous `app_open`s may both land).

| status | when |
|---|---|
| 400 `bad_request` | `limit` is not an integer in 1..500. Nothing is coerced: `0`, `501`, `12.0`, `1e2`, `100abc` and an empty string are all refused. Checked AFTER the role gate, so a non-admin probing with a bad limit still learns only that they are forbidden. |
| 401 `unauthorized` | no / malformed / invalid bearer token (the mount's gate). |
| 403 `forbidden` | not an admin role. |
| 404 `not_found` | **no such user.** The check is `auth.users` via the admin API — NOT `public."user"`, which does not cover an app parent with no profile row. A malformed `user_id` is this 404 too, decided before any query. **A user who exists with no events is a 200 with an empty `events` list and `last_active_at: null`, never a 404.** |
| 500 `user_activity_failed` | any query failure, **including a failed `auth.users` lookup** — an outage is a 500, never a quiet 404 claiming the member does not exist. |

**One caveat, stated rather than hidden.** `active_days_30` scans at most **5,000** rows in the
window (`ACTIVE_DAYS_SCAN_MAX`). The answer saturates at 30 and the 30-minute `app_open` rule caps
app opens at ~1,440 per 30 days, so no real member can reach it; if one ever did, the count could
only **under**-report.

**Isolation is part of the contract.** `src/users/activity.ts` and `src/users/activityDb.ts` are the
only readers of `user_activity_events`, and they must never be imported by, or feed, the classifier
(`src/classify/*`), distress or symptom detection, or any MLP input (`src/mlp/*`,
`src/jobs/handlers/rebuildMlp.ts`). The table records that a screen was opened, never anything a
person wrote — migration 146's table comment says the same, and there is no free-text column to
read in the first place. The backend reads it with its own service-role credentials; the table stays
RLS-on with no policy and **no new grant was added**.


## 15. Delayed onboarding — APPLIED (migration 147; all three domains)

Onboarding (demographic) questions that are asked **after** signup, on a later visit, on the home
screen. Two app-facing **database calls**, like §14 — there is no backend route, and the CMS manages
the two new columns through the admin surface it already uses for `demographic_questions`.

**Migration 147 is APPLIED ON ALL THREE (2026-12-13).** It was REVIEW REQUIRED (it grants `EXECUTE`
to `authenticated` on two new `SECURITY DEFINER` functions and it replaces `reset_test_account`); the
design-partner review passed on 2026-12-13 with four changes, all of them in the applied file — the
**minimum gap** below is the substantive one. The columns, table, settings and all three functions
are IDENTICAL on moosii, financial and onward — no per-domain branch, verified object by object on
each. Both rpcs are live everywhere; nothing in this backend or the CMS calls them, so the app is the
only caller.

**Answering is UNCHANGED.** The app writes `user_demographic_responses` and calls recompute exactly
as signup does today. 147 adds no write path for answers and does not touch how an answer grants a
track (`user_demographic_responses` → `demographic_track_rules`, inside `user_active_tracks_for_user`).

### The two CMS-set columns on `demographic_questions`

| column | type | meaning |
|---|---|---|
| `ask_on_visit` | `integer NOT NULL DEFAULT 1`, CHECK `>= 1` | the visit this question is first due. `1` = at signup — the default, and what every pre-147 question is. `2, 3, …` = due from that visit. |
| `is_required` | `boolean NOT NULL DEFAULT true` | `true` = stays due on **every** visit until answered, and neither the ask limit nor the minimum gap applies. `false` = skippable; it returns on a later visit, no sooner than the gap allows, and stops after the limit. Required questions sort **before** skippable ones. |

**Both defaults preserve today's behaviour exactly.** Note what `is_required` does NOT do: nothing in
the database enforces that an answer exists, before or after 147. `user_demographic_responses` has no
completeness constraint and the track readers treat a missing answer as "no tracks from that
question". The app forces an answer at signup; the column records that intent so a delayed ask can
honour it.

**A visit is one `app_open` row in `user_activity_events`** (§14). The visit count is the caller's
`app_open` row count; during signup it is **0**. The 30-minute rule in `log_activity_event` already
merges repeats, so this counts sessions, not launches.

### `due_onboarding_questions()` — what to ask on this visit

```
supabase.rpc('due_onboarding_questions')
  -> [{ question_id: uuid, is_required: boolean }, ...]
```

**Show the rows in the order returned: required first, then `sort_order`.** A question is due when
ALL of these hold:

| condition | detail |
|---|---|
| onboarding is complete | the caller's `public."user".onboarding_complete` is `true`. Otherwise the call returns **no rows — never an error**; a caller with no profile row at all returns no rows too. |
| the question is askable | `is_active`, and it has at least one **active** `demographic_answers` row. |
| not already answered | no `user_demographic_responses` row for this caller and question. The answer, not the ask counter, is what ends it for good. |
| the visit has arrived | visit count `>= greatest(ask_on_visit, 2)`. **Nothing is ever due at visit 0 or 1** — visit 1 is the session signup happened in. An unanswered `ask_on_visit = 1` question therefore comes back from visit **2**. |
| not already shown this visit | no `user_onboarding_asks` row, or its `last_shown_visit <` the current visit count. |
| the limit | `is_required`, **OR** `shown_count <` `app_settings.onboarding_max_asks`. |
| **the minimum gap** | `is_required`, **OR** it has never been shown, **OR** `now() - last_shown_at >=` `app_settings.onboarding_reask_min_hours`. **Hours, not calendar days** — a parent has no reliable local time zone here and a UTC day boundary is 7pm US Eastern. **Why it exists:** a visit is one `app_open` row and 146's rule merges only 30 minutes, so two opens 31 minutes apart are two visits; without a gap a parent using their phone normally could spend all three tries in about 90 minutes. `0` disables it and restores count-only behaviour. Comparison is `>=`, so exactly on the boundary it is due. |

| property | behaviour |
|---|---|
| caller | `auth.uid()`, always; no user-id parameter. No signed-in caller raises `onboarding:no_user` (`28000`). |
| EXECUTE | `authenticated` granted explicitly; `PUBLIC` and `anon` revoked. `service_role` also holds it from Supabase's default privileges on new functions, as on 146's `log_activity_event` — harmless, and not revoked. |
| missing setting | `onboarding:limit_missing` (`22023`) if `onboarding_max_asks` is absent, `onboarding:reask_gap_missing` (`22023`) if `onboarding_reask_min_hours` is. **No fallback number in code** — the same discipline as the grounding cap. A missing gap setting is NOT silently treated as "no gap". |

### `mark_onboarding_questions_shown(p_question_ids uuid[])` — record the asks

```
supabase.rpc('mark_onboarding_questions_shown', { p_question_ids: [uuid, ...] })
  -> integer   // how many rows were recorded
```

Called when the questions are **put on screen**, and for a **skip at signup**.

| property | behaviour |
|---|---|
| what it records | one show on the current visit for each given question that is **active** and **unanswered** by the caller: inserts with `shown_count` 1, or increments it, setting `last_shown_visit` to the visit count and **`last_shown_at` to server `now()` — stamped on every counted show, so the gap is measured from the latest ask, not the first**. |
| same visit twice | if `last_shown_visit` already equals the visit count it **changes nothing and does not count the row**, so a screen that re-renders cannot burn a try. |
| **it does NOT require the question to be due** | deliberately: a **"Skip" at signup happens at visit count 0**, when nothing is due by definition, and must still count as one try. |
| ignored silently | unknown, inactive and already-answered ids — no error, and they are not counted in the return. Duplicate ids in the array collapse to one row per question. |
| caller / EXECUTE | as above: `auth.uid()`, `onboarding:no_user` (`28000`) with no signed-in caller, `authenticated` granted and `PUBLIC`/`anon` revoked. |

### The two settings, and where they live

| key | default | CHECK | meaning |
|---|---|---|---|
| `onboarding_max_asks` | `3` | `app_settings_onboarding_positive` — positive integer | how many times a skippable question may be shown |
| `onboarding_reask_min_hours` | `20` | `app_settings_onboarding_reask_valid` — **non-negative** integer | the minimum gap between asks of the same skippable question; `0` disables it |

Two constraints rather than one because the second key allows **zero** and the first does not —
exactly how 113 splits `app_settings_followup_positive` from `app_settings_followup_bonus_valid`.

Both are read in ONE call by **`onboarding_ask_limits() RETURNS TABLE (max_asks integer,
reask_min_hours integer)`** — `SECURITY DEFINER`, because `app_settings` is RLS-on with no policy and
no client can read it. That is `activity_followup_limits()`'s exact shape (113), with one narrowing:
**`anon` AND `authenticated` are both revoked**, leaving `service_role` only, because no client needs
the numbers — `due_onboarding_questions()` returns questions, not limits, and calls it as the owner.
(113's grants `authenticated` as well, because its due *view* cross-joins it as the invoking client;
there is no such view here.) Measured after the financial apply: `proacl` =
`{postgres=X/postgres,service_role=X/postgres}`.

**Both apply to SKIPPABLE questions only.** A required question is never withheld for having been
shown too often, or too recently.

### `user_onboarding_asks` — the counter

One row per `(user_id, question_id)`, primary key on that pair: `shown_count` (`>= 0`),
`last_shown_visit` (`>= 0`), **`last_shown_at timestamptz NOT NULL`** (server `now()`, what the gap
is measured from), `created_at`, `updated_at` — 7 columns. **RLS on with NO policy, and `anon` and
`authenticated` hold no table privilege** — written only by `mark_onboarding_questions_shown()`, the
same posture as `user_activity_events` (146) and `symptom_detections` (144). The app never reads it;
it reads `due_onboarding_questions()`, which has already applied the limit. `user_id` is an FK to
**`auth.users(id)`** (the house convention — a parent with no profile row is still a real
`auth.uid()`), `question_id` to `demographic_questions(id)`, both `ON DELETE CASCADE`. It counts
**shows, never answers**. Cleared at BOTH reset depths — see §12.

## 16. Track intros — APPLIED (migrations 148 + 149; all three domains)

A **track intro** is a short parent-facing screen saying why a parent has a track and why it matters:
one title and one markdown body per track, written and approved in the CMS. It is NOT
`tracks.description`, which is an internal AI brief and is never shown to a parent. An admin writes the
text, or edits an AI first draft ("AI drafting" below).

**The serving rule: a parent is only ever given an intro that is APPROVED, on a track that is NOT
ARCHIVED, and that is in THEIR OWN active set.** All three are enforced inside `my_track_intros()`;
naming a track in the argument never widens it. Archived means `tracks.archived_at IS NOT NULL` — the
catalog mode switcher (§13) sets that column too, and `mode_archived` only records who set it.

**Clinical gating is DEFERRED.** In v1 any admin can approve, unlike every other approve route. This
becomes `can_approve_clinical` before real users.

**Both migrations are applied on all three projects (2026-12-13).** On a project without 148 every route answers `503 track_intros_not_available`.
With 148 but not 149, drafts save and read normally but approving answers that same 503 and changes
nothing, because the audit table does not accept `track_intro`.

### Tables

`track_intros` — PK `track_id` (FK to `tracks`, **ON DELETE RESTRICT**: a track with an intro cannot be
deleted).

| column | meaning |
|---|---|
| `title` | 1–80 characters |
| `body` | markdown, 1–1500 characters |
| `status` | `draft` (default) or `approved` |
| `approved_by`, `approved_at` | both set exactly when `status = 'approved'`, by CHECK |
| `generated_job_id` | the job that last drafted this intro, or null if none did; a later human edit does not clear it; no FK |
| `created_at`, `updated_at`, `updated_by` | `updated_*` track the TEXT; approving does not move them |

RLS on with one policy, SELECT for `is_admin()`. No client can write it.

`user_track_intro_seen` — PK `(user_id, track_id)`, `seen_at`. FKs to `public."user"` and `tracks`, both
ON DELETE CASCADE. RLS on with NO policy and no client privilege. Cleared at both reset depths (§12).

### App functions — Supabase RPC, no backend route

The caller is always `auth.uid()`; none takes a user id. No signed-in caller raises
`track_intro:no_user` (`28000`). EXECUTE is `authenticated`; `anon` and `PUBLIC` are refused.

```
supabase.rpc('my_active_track_ids')                       -> [uuid, ...]
supabase.rpc('my_track_intros', { p_track_ids?: [uuid] }) -> [{ track_id, track_name, title, body, seen }]
supabase.rpc('mark_track_intro_seen', { p_track_id })     -> void
```

- `my_active_track_ids()` is the caller's resolved set from `user_active_tracks_for_user` — the same
  resolver the plan uses, never a second copy of it.
- `my_track_intros()` with no argument (or null) returns every servable intro, highest track weight
  first; an **empty array** returns none. `seen` is true once the parent has been marked.
- `mark_track_intro_seen()` is idempotent and keeps the first `seen_at`. An unknown track is `23503`.
- **`seen` survives an edit.** Re-approving a changed intro does not show it again to a parent who has
  already seen the old one.

### CMS routes — admin JWT, actor from the token only

```
GET  /tracks/:id/intro                          → 200 { intro: {...} | null }
PUT  /tracks/:id/intro          { title, body } → 200 { intro }
POST /tracks/:id/intro/approve                  → 200 { intro }
```

`intro` is the whole `track_intros` row.

- **PUT always returns the intro to `draft`**, even if the text is unchanged, so parents stop seeing it
  until it is approved again. Both fields are required and trimmed.
- The audit rows use `content_approvals.entity_type = 'track_intro'`, `entity_id` = the **track** id.
  Approving writes `approve`; editing an approved intro writes `unapprove`; saving a draft writes
  nothing. Each is written in the SAME transaction as the change (`save_track_intro`,
  `approve_track_intro`; `service_role` only), so a 200 proves the row exists.

| status | code | when |
|---|---|---|
| 400 | `invalid_intro` | a field is missing, blank, not a string, or over its limit |
| 404 | `track_not_found` | no such track, or a malformed id |
| 409 | `track_intro_missing` | approve with nothing saved |
| 409 | `track_intro_already_approved` | approve twice |
| 503 | `track_intros_not_available` | 148 or 149 is not applied on this project yet |

### AI drafting — the code is live; the prompts (150, plus onward/012) are NOT APPLIED on any project

**The AI only ever writes a DRAFT. Nothing it generates is approved automatically, by either job.** A
person edits and approves it through the routes above.

```
POST /jobs { type: 'generate_track_intro',  input: { track_id, replace?: boolean } } → 202 { job_id }
POST /jobs { type: 'generate_track_intros', input: {} }                              → 202 { job_id }
```

**Both need a signed-in admin's JWT.** The route writes `input.requested_by = { id, role }` from the
token, discarding anything the client sent there, and that person is the actor on the draft and on any
audit row. The `INTERNAL_API_KEY` caller names nobody: `403 track_intro_actor_required`, no job created.

**What the model is given:** `track_name`, `tracks.description` as the brief (its instructions apply to
the intro too), and up to 25 non-archived lesson titles in priority order.

**The single job.** `jobs.result` is one of:

```
{ status: 'drafted', track_id, title, replaced, attempts, model, provenance_recorded }
{ status: 'skipped_hold', track_id, reason }
```

- **`skipped_hold`** — the brief says not to generate content yet. The job SUCCEEDS and writes nothing.
  A capitalised `HOLD` in the brief is caught in code, before any AI call; the model reports other
  wordings. Check `result.status`: a succeeded job does not by itself mean a draft exists.
- **`replace`** (default false) overwrites through `save_track_intro`: the intro goes back to `draft`, and
  if it was approved an `unapprove` row is written, so parents stop seeing it.
- `provenance_recorded: false` means the draft was saved but `generated_job_id` was not set.
- An archived track is allowed here; only the batch leaves archived tracks out.

It FAILS, with `jobs.error.message` starting with one of these codes:

| code | when |
|---|---|
| `intro_exists` | there is an intro and `replace` is not true. Checked before the AI call, and again before saving |
| `intro_changed` | with `replace`, someone edited the intro while the draft was being written. Nothing is replaced |
| `invalid_draft` | two replies in a row were unusable (not JSON, or over the 80 / 1500 limits) |
| `track_not_found` | no such track |
| `track_intro_prompt_missing` | the prompt rows are not on this project |

**The batch is FILL-MISSING ONLY.** It plans every non-archived track with no `track_intros` row and
never replaces anything, so re-firing finishes a killed batch. Concurrency is `BATCH_CONCURRENCY`
(default 2). One failure is recorded and the batch continues.

```
jobs.result = {
  status: 'running' | 'succeeded' | 'completed_with_errors' | 'stopped',
  total, done, failed, skipped_hold,
  current_unit: string | null,        // "intro:<track_id>"
  errors: [ { unit, message } ],
  held:   [ { unit, reason } ],       // one per skipped_hold
  stopped_remaining?: number          // only when stopped (POST /jobs/:id/stop)
}
```

`done` counts drafts written, so `total = done + failed + skipped_hold` at the end. Held tracks have no
row, so every run plans and reports them again.

**Logging:** one `ai_generation_log` row per AI call, `operation = 'track_intro_generate'`,
`related_entity_type = 'track'`, `correlation_id` = the job id (the batch's own id for its units).

**The prompt** is the active `prompts` row of type `track_intro_draft`, then the `prompt_blocks` of type
`track_intro`: `track_intro_voice_v1` (differs per domain) and `track_intro_rules_v1` (the same
everywhere). A missing or inactive row fails the job before any AI call; there is no fallback text.

---

## 17. Screening questionnaires: order, risk bands, red-flag floors — APPLIED on all three, 2026-12-14 (migrations 151 + 152; the 20 rows on Moosii only)

Human-authored questionnaires whose total score maps to a risk level. **Configuration only:** nothing
reads the risk, routes on it, records a parent's result or shows it. No prompt row and no model call.

### Order — the reading rule

`questionnaire_questions.sequence` and `questionnaire_answers.sequence` (nullable integers) hold the
1-based display order. **Every consumer reads `ORDER BY sequence NULLS LAST, created_at`.** Rows older
than 151 were not updated and keep NULL. `created_at` alone is not an order: every row of one atom
shares one transaction, so they all carry the same timestamp. From supabase-js:
`.order('sequence', { ascending: true, nullsFirst: false }).order('created_at', { ascending: true })`.
The app and the CMS do not do this yet; a multi-question questionnaire must not be published until they do.

`questionnaire_questions.item_code` (nullable text, unique where present) is the item's stable code in the
authored source document.

### The two private tables

| table | columns | rules |
|---|---|---|
| `questionnaire_risk_bands` | `id`, `questionnaire_id`, `score_min`, `score_max`, `risk_level`, `created_at` | inclusive at both ends; `risk_level` is `low`, `moderate` or `high`; two bands of one questionnaire cannot overlap (exclusion constraint), not even at one shared score |
| `questionnaire_answer_risk_floors` | `answer_id` (PK), `risk_floor` | `moderate` or `high`: choosing this answer makes the result at least this level, whatever the total |

Both cascade when the questionnaire is deleted. A GAP between bands is not refused by the database; a seed
or an import must check its own coverage.

**Who can read or write them: the backend (service role) only.** RLS is on with no policy and the client
grants are revoked, so anon, parents and a CMS admin's direct client all get `42501`. They are separate
tables because `questionnaire_answers` is readable by every signed-in user.

### `create_questionnaire_atom(p_payload jsonb)` — new optional payload keys

| key | stored as |
|---|---|
| `questions[].item_code` | `questionnaire_questions.item_code`; NULL when absent |
| `questions[].sequence`, `questions[].answers[].sequence` | as sent; **when absent, the 1-based array position** |
| `questions[].answers[].risk_floor` | one `questionnaire_answer_risk_floors` row; none when absent |
| `risk_bands[]` (top level) | `{ score_min, score_max, risk_level }`, one `questionnaire_risk_bands` row each |

Everything else, the returned object included, is as in §2e. An overlapping band raises `23P01`
(`questionnaire_risk_bands_no_overlap`), a repeated `item_code` raises `23505`, and either one takes the
whole atom with it. Before 151 these keys are silently ignored.

### The first document — migration 152, MOOSII ONLY

`data/screening/screening-0-12-weeks.json` (human-authored; kept byte for byte) is turned into
`migrations/152_screening_0_12_weeks_seed.sql` by `npm run gen:screening` (`src/screening/seedSql.ts`),
which refuses a document with an unknown key, a score gap or a broken sequence. A changed document gets a
new migration number; an applied one is never regenerated.

It writes 20 questionnaires (5 areas × 4 age windows), 120 questions, 360 answers, 60 bands and 72 floors:
`kind='diagnostic'`, **unpublished**, no routing rule, no answer action. Answers are Yes 10, Sometimes 5,
Not yet 0. Bands: 45–60 low, 30–40 moderate, 0–25 high; totals only move in steps of 5, so the unused
scores between bands cannot occur. On a red-flag question Sometimes has floor `moderate` and Not yet `high`.

- **The age window is not stored.** Only `age` (whole months, a minimum) is, so the 0–2, 2–4 and 4–8 week
  questionnaires all have `age = 0`, and there is no ceiling. Windows need wiring before any is published.
- **Drafts are readable.** Any signed-in user can SELECT questionnaire questions, answers and scores through
  the API, published or not. Bands and floors are not readable.
- `mlp_item_pool` contains unpublished questionnaires; `rebuildMlp` filters on `is_published`, and that
  filter is what keeps drafts out of every plan.

---

## 18. Track order: one renumber for the whole track — APPLIED (migration 153; all three domains)

**Migration 153 is APPLIED ON ALL THREE** (financial and onward 2026-12-15, Moosii 2026-12-16), with the
identical function on each — body md5 `41fd035b5361b5411d47177ab24f2292` everywhere. It is ADDITIVE —
one new function, **no row changed on any project**, proven on Moosii by an identical before/after digest
of every live `priority` — and `renumber_track_priorities` is **left in place, unchanged**.

### The ordering rule it serves, in plain words

A track's items sit on **ONE shared priority line, lowest first**: lessons, activities (`lessons.kind =
'activity'`), questionnaires and check-ins alike. `mlp_item_pool` UNION ALLs `lessons` (archived
excluded, **any** `kind`) with `questionnaire` and exposes a single `priority` column; `generateFullMLP`
sorts each track's bucket by `(a.priority ?? 9999) - (b.priority ?? 9999)`
([generateFullMLP.ts:222](../src/mlp/generateFullMLP.ts:222)). So:

- **lower priority comes first**, across both tables;
- **a NULL priority sorts as 9999, i.e. last** — and ties with any real 9999;
- **a tie is NOT broken by kind.** Two items of one track with the same number come back in whatever
  order PostgREST returned them (the pool select has no `ORDER BY`), then keep that order through V8's
  stable sort. Practically that is the view's UNION order — lessons, then questionnaires — but nothing
  guarantees it. **Distinct numbers are the only way to fix an order**, which is what this function is
  for;
- `rebuildMlp` filters the pool on `is_published`, so drafts never reach a plan whatever their number.

The old `renumber_track_priorities(p_track_id, uuid[])` re-spaces **lessons only**, to 50, 100, 150 …,
leaving every questionnaire of the track at its old number and therefore out of place. It is still
there and still does exactly that; the CMS's Track order screen should call the new function instead.

### `renumber_track_items(p_track_id uuid, p_items jsonb) → integer`

| | |
|---|---|
| called by | the CMS, directly on Supabase (`supabase.rpc`), with an admin JWT |
| guard | `is_admin()`, else `not authorized` — the same guard and the same wording as `renumber_track_priorities` |
| EXECUTE | PUBLIC, `anon`, `authenticated`, `service_role` — `renumber_track_priorities`' grant set exactly (095 chose not to revoke `anon` from it; onward/000a reproduced that). **`anon` reaches the function and is refused by the guard**, not by the grant |
| returns | how many items actually MOVED. An item already at its target number is not rewritten, so its `updated_at` is not stamped; sending the current order back returns `0` |
| writes | `priority` only, on `lessons` and `questionnaire`, in one transaction |

**What the CMS must send:** `p_items` is an **ordered** JSON array, the list as it appears on screen,
top first:

```json
[ { "kind": "questionnaire", "id": "…" },
  { "kind": "lesson",        "id": "…" },
  { "kind": "lesson",        "id": "…" } ]
```

`kind` is `"lesson"` for a lesson **and for an activity** (an activity is a `lessons` row with
`kind = 'activity'`; the payload does not distinguish them), and `"questionnaire"` for a questionnaire
**and for a check-in** (`questionnaire.kind = 'checkin'`). The array must be **EXACTLY every unarchived
lesson of the track and every questionnaire whose host track it is** — the same set the screen shows.
Positions are written as `priority = 300 + 20 × (0-based position)`: 300, 320, 340, …

**Archived lessons are not sent, are refused if sent, and keep their numbers.**

### Refusals — every one of them writes nothing

| the call | error |
|---|---|
| caller is not an admin (`anon` included) | `not authorized` |
| `p_track_id` is null | `renumber_track_items: p_track_id is required` (`22023`) |
| no such track | `renumber_track_items: no track <id>` (`22023`) |
| `p_items` is null or not a JSON array | `renumber_track_items: p_items must be a JSON array of { "kind": "lesson" \| "questionnaire", "id": uuid }` (`22023`) |
| an element is not an object, has an unknown `kind`, or an `id` that is not a uuid | `renumber_track_items: malformed item(s) <the elements>` (`22023`) |
| the same item twice | `renumber_track_items: item(s) <kind:id> appear more than once` (`22023`) |
| an id that is not an unarchived item of this track — unknown, another track's, **or an archived lesson** | `renumber_track_items: item(s) <kind:id> are not unarchived items of track <id> (unknown id, another track, or an archived lesson)` (`22023`) |
| the track has items the list leaves out | `renumber_track_items: item(s) <kind:id> of track <id> are missing from the list. Send every unarchived lesson and every questionnaire of the track.` (`22023`) |

An empty array is accepted only for a track that has no unarchived lesson and no questionnaire, and
returns `0`.

### What it does NOT touch

Review state, publish state and `content_approvals` are untouched, and **no trigger changes them on a
priority-only UPDATE**: on `lessons`, `content_edit_policy_guard_trg` is `UPDATE OF description,
safety_sensitive`, `lessons_archive_guard_trg` is `UPDATE OF archived_at` and `lessons_publish_guard_trg`
is `UPDATE OF is_published`; on `questionnaire`, `questionnaire_group_guard_trg` is `UPDATE OF track_id,
defer_topic`. What does fire is `set_updated_at_trigger` on both tables, and
`lessons_force_derived_with_quiz_trg`, which only re-derives the derived column `with_quiz`
(invariant 10).

**Reordering does not rebuild anyone's plan.** Nothing in the database marks an MLP stale on a priority
change, and this function does not enqueue a rebuild — the plan picks the new order up at its next
rebuild. (The rpc named `mark_mlp_stale` in migration 094's comment does **not** exist in any of the
three databases, checked 2026-12-15.)
