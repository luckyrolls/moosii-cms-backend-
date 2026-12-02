# FINDINGS — did an import archive/retag a namesake track?

Read-only investigation, Moosii (`moosii`, sysid 7481590244898220655, PG 15.8), 2026-12-02 21:26 UTC.
Every query ran inside `BEGIN TRANSACTION READ ONLY; … ROLLBACK;`. Nothing was written.

**Verdict: no.** No pre-existing track was archived or retagged at or after an import. The
namesake was archived 11 days *before* the first import, by migration 128's own backfill. The two
tracks that really were archived that evening were created BY the imports earlier the same day and
were archived by a person in the CMS three hours later.

---

## 1. Track names held by more than one row

Only two names in the whole catalog have duplicates.

### `Gross Motor | Typical Dev` — 3 rows

| id | group | archived_at | mode_archived | created | created_by | updated | lessons |
|---|---|---|---|---|---|---|---|
| `3e2203cc` | legacy | 2026-11-20 12:14:40 | f | 2026-07-24 21:04 | (null) | 2026-11-20 12:14:40 | 0 |
| `31862920` | live | 2026-12-01 21:03:35 | f | 2026-12-01 17:10:30 | 5d5fc9d0 | 2026-12-01 21:03:35 | 16 |
| `b27a8728` | live | (null) | f | 2026-12-01 20:06:09 | 5d5fc9d0 | 2026-12-02 21:10:47 | 16 |

### `New Parents` — 2 rows

| id | group | archived_at | mode_archived | created | created_by | updated | lessons |
|---|---|---|---|---|---|---|---|
| `2076eb8c` | mem | 2026-12-02 21:10:47 | **t** | 2025-05-11 00:22 | legacy | 2026-12-02 21:10:47 | 33 |
| `dcb7be0d` | live | (null) | f | 2026-12-01 02:54 | markmun99@… | 2026-12-02 21:10:47 | 0 |

`mode_archived = t` on `2076eb8c` is the mode switcher's own flag: it is the mem catalog, hidden
while the mode is live, and it comes back on the next switch to mem. Not a human archive.

### Near-namesakes from the same evening's runs (not duplicates, same sheet)

| id | name | group | archived | mode_archived | created | lessons |
|---|---|---|---|---|---|---|
| `65987142` | Gross Motor Typical | mem | t | **t** | 12-01 20:04 | 0 |
| `c389d127` | Gross Motor Typical Dev Test 2 | live | t | f | 12-01 17:53 | 16 |

`65987142` was born archived: it went into `mem` while the mode was `live`, so
`tracks_mode_insert_default` (128) stamped it on the way in. That is the documented behaviour and
it only ever touches the row being inserted.

## 2. The audit trail

Two surfaces exist: `catalog_mode_switches` (37 rows) and `content_approvals`
(497 `track archive` + 510 `track unarchive` rows). **There is no audit of `test_group` changes** —
a retag is only visible when it comes with an archive/unarchive, or indirectly via `updated_at`.

- **`3e2203cc` (the legacy namesake) was archived exactly once, ever:**
  `archive | actor_role 'service' | 2026-11-20 12:14:40`. It is one of the 15 ids in
  `catalog_mode_switches` seq 1, whose `actor_role` is `migration` — **migration 128's own
  backfill**. The row has not been written since: `updated_at` is still 2026-11-20 12:14:40.
- **`31862920`:** archived 12-01 17:46:36 (`service_role`), unarchived 17:46:48, archived 20:03:49,
  unarchived 21:01:19, then **archived 21:03:35 by `authenticated`** ← its current state.
- **`c389d127`:** archived 20:03:49, unarchived 21:01:19, then **archived 21:03:42 by
  `authenticated`** — seven seconds after the row above.
- **`b27a8728`:** archived 21:01:07 (`service_role`), then six switch-driven flips; currently live
  and unarchived.
- **`2076eb8c` / `dcb7be0d` (New Parents):** ~30 rows between them, every single one landing
  exactly on a `catalog_mode_switches.switched_at`.

`actor_role` separates the paths cleanly: `service_role` = the backend's RPC, `authenticated` = the
CMS writing with a user's JWT, `migration`/`service` = 128's backfill.

**Every track archive/unarchive row sits on a mode-switch timestamp except four**, and those four
are single-track `set_track_group` calls (12-01 17:46:36 `31862920`, 12-01 21:01:07 `b27a8728`,
12-02 21:10:39 `9f15b0ff`, plus 11-24 on an unrelated test track) — each followed within 12
seconds by the mode switch that brought the track back.

The only two human archives in the whole set are 21:03:35 and 21:03:42 on 2026-12-01: the two
earlier attempts at this sheet, put away seven seconds apart.

## 3. Imports and pipeline jobs since 2026-11-30

`POST /tracks/import` is synchronous and writes **no `jobs` row**, so its footprint is the track it
creates plus the job it enqueues:

| when | import created | job it enqueued |
|---|---|---|
| 12-01 17:10:30 | `31862920` | titles run separately 17:13:18 — succeeded |
| 12-01 ~17:53 | `c389d127` | titles 17:55:43 / 17:59:59 / 18:33:48 failed, 18:34:55 succeeded |
| 12-01 20:04 | `65987142` | — (0 lessons) |
| 12-01 20:06:09 | `b27a8728` | `track_pipeline` ×4; succeeded 20:42:43 |

The 12-02 21:12:01 `track_pipeline` targets `9f15b0ff` **Fine Motor | Typical Dev**, created
2026-07-24 — not an import, a pipeline run on an existing track (still running at read time).

Every job's `input.track_id` equals its `result.track_id`. **No job names a second track.**

## 4. Why the verdict is "no"

1. **Zero tracks have an `updated_at` within ±120 s of any of the three import timestamps** —
   including the ones the imports created. No track row was UPDATEd anywhere near an import.
   (`updated_at` is trigger-maintained: `set_updated_at_trigger BEFORE UPDATE ON tracks`.)
2. The legacy namesake was archived on 2026-11-20, eleven days before the first import.
3. **Nothing has been retagged to `legacy` since that backfill.** All 37 legacy tracks' last write
   is 2026-11-20 12:14:40, bar one unrelated test track
   (`729926bd` "ZZ walk-through test (delete me)", 11-24 22:20:39).
4. The two tracks genuinely archived that evening were import *output*, archived by a human.

## 5. Code: can anything touch a track other than the one it creates or targets?

**Three functions in the entire live schema UPDATE `public.tracks`:**

| function | scope |
|---|---|
| `switch_catalog_mode` (`migrations/128_catalog_modes.sql:587`) | **bulk, by group** — the only thing that archives/retags many tracks at once |
| `set_track_group` (`128:648`) | every UPDATE carries `WHERE id = p_track`; one track, the one named |
| `renumber_track_priority_order` | sets `priority`, `updated_at`, `last_updated` only — never `archived_at`, `mode_archived` or `test_group` |

- **`POST /tracks/import`** (`src/routes/tracks.ts`) has three writes, total:
  `db.rpc("current_catalog_mode")` at :105 (read-only), the `.insert()` at :354, and the
  compensating `.delete().eq("id", resolvedTrackId)` at :395 — of the track it just created. The
  clash probes at :138 and :152 are SELECTs. It writes neither `archived_at` nor `mode_archived`
  (:342-344) and calls neither `set_track_group` nor `switch_catalog_mode`.
- **`tracks_mode_insert_default`** (`128:408`): `BEFORE INSERT … FOR EACH ROW`, assigns only to
  `NEW`, and its body contains no reference to the `tracks` table. It cannot reach another row.
- **The pipeline** (`trackPipeline.ts:74`, `generateLessonTitles.ts:139`,
  `generateTrackContent.ts:170`, `generateTrackImages.ts:115`): all SELECT.
  `create_lessons_with_segments` does not mention `tracks` at all.
- `set_track_group` is reached from exactly one place: `src/routes/catalogMode.ts:182`.

## 6. Where the impression most likely comes from

All three are visible in the data, and none is the import writing to a namesake:

1. **The namesake was already archived + legacy** before the import. The import is simply the first
   moment the two rows appear side by side in the list — one of them archived, in the legacy group.
2. **`set_track_group` archives the track you point at**, by design, whenever the group you choose
   is not the current catalog mode (`128:700-706`). It did exactly that three times
   (17:46:36, 21:01:07, 21:10:39), each time seconds before a mode switch brought the track back.
   If the CMS sets a group while preparing a track, the track you just touched is archived for
   those few seconds.
3. **Every mode switch archives the other group's ~30 tracks.** There have been 37 switches, 14 of
   them on 12-01 alone. Anything inspected between a switch and its partner looks archived.

## 7. Limitation of this investigation

`test_group` changes are not audited. "Retagged" is therefore inferred from `updated_at` plus the
archive/unarchive audit. For the `legacy` claim that is airtight — those rows have not been written
at all since the backfill. A hypothetical retag between two non-legacy groups that produced no
archive side-effect would leave no record beyond `updated_at`.
