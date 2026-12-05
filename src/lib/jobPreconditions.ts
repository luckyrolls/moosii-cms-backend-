import { supabase } from "../supabase";
import { regenApprovedImageBlock } from "./approvalSafety";
import { crossGroupLink, crossGroupTargets, type TrackGroupRef } from "./catalogModes";
import {
  findActivePipelineJob,
  pipelineInProgressError,
  type ActivePipelineJob,
} from "./activePipeline";
import { ACTIVITY_PROMPT_TYPE, missingActivityPromptMessage } from "./activityTracks";

// ---------------------------------------------------------------------------
// Slice A1 — type-aware preconditions for POST /jobs.
//
// WHY HERE AND NOT IN THE HANDLER. A handler can only FAIL a job that already exists: the
// CMS gets a 202 and a job_id, then has to poll to discover its regenerate was refused. A
// precondition runs before `createJob`, so the refusal is the HTTP response — which is what
// the CMS can put in front of the editor. The handler keeps its own check as a second line of
// defence (a job row created any other way still refuses).
//
// Everything here is a READ. The pure decisions live in src/lib/approvalSafety.ts.
// ---------------------------------------------------------------------------

export type Precondition =
  | { ok: true }
  | {
      ok: false;
      status: number;
      code: string;
      message: string;
      /**
       * Extra fields to merge INTO the `error` object, for a refusal the CMS should act on
       * rather than just display. Added for `pipeline_in_progress`, which carries the id of the
       * job holding the track so the CMS can link to it — the same shape `track_exists` already
       * uses for `existing_track_id`. Absent on every other refusal, so the envelope is
       * unchanged for them.
       */
      details?: Record<string, unknown>;
    };

type RegenInput = {
  seg_id?: string;
  scope?: "whole_segment" | "single_card";
  card_id?: string;
};

/** Card ids in this segment that hold an `approved` content_images row. */
export async function approvedImageCardIds(segId: string): Promise<string[]> {
  const { data: cards, error: cErr } = await supabase
    .from("sub_segments").select("id").eq("seg_id", segId);
  if (cErr) throw new Error(`Failed to load cards for segment ${segId}: ${cErr.message}`);
  const ids = (cards ?? []).map((c) => c.id);
  if (ids.length === 0) return [];

  const { data: imgs, error: iErr } = await supabase
    .from("content_images").select("sub_segment_id")
    .in("sub_segment_id", ids).eq("status", "approved");
  if (iErr) throw new Error(`Failed to load approved images for segment ${segId}: ${iErr.message}`);
  return [...new Set((imgs ?? []).map((i) => i.sub_segment_id).filter((x): x is string => !!x))];
}

/** The tracks a questionnaire links, with their catalog group (128) and archival state. The
 *  scored branch reads only the group; the check-in branch also gates on archived/legacy. */
export async function trackGroupRefs(ids: string[]): Promise<Map<string, TrackGroupRef>> {
  const wanted = [...new Set(ids.filter(Boolean))];
  if (wanted.length === 0) return new Map();
  const { data, error } = await supabase
    .from("tracks").select("id, track_name, test_group, archived_at, mode_archived").in("id", wanted);
  if (error) throw new Error(`Failed to load tracks ${wanted.join(", ")}: ${error.message}`);
  return new Map((data ?? []).map((r) => [r.id, r as TrackGroupRef]));
}

/** Every track a supplied TAG expands to, carrying the tag it came from. 128's guard checks a
 *  tag link by expanding it through track_tag_map, so the precondition must expand it the same
 *  way or it would miss exactly the violations the database will raise on. A tag that maps to
 *  no track contributes nothing — and cannot violate anything. */
export async function tagTrackRefs(
  tagIds: string[]
): Promise<Array<TrackGroupRef & { via_tag: string }>> {
  const wanted = [...new Set(tagIds.filter(Boolean))];
  if (wanted.length === 0) return [];
  const { data, error } = await supabase
    .from("track_tag_map")
    .select("tag_id, track_id, tracks(id, track_name, test_group, archived_at, mode_archived)")
    .in("tag_id", wanted);
  if (error) throw new Error(`Failed to expand tags ${wanted.join(", ")}: ${error.message}`);
  const out: Array<TrackGroupRef & { via_tag: string }> = [];
  for (const row of (data ?? []) as Array<{ tag_id: string; tracks: TrackGroupRef | null }>) {
    if (row.tracks) out.push({ ...row.tracks, via_tag: row.tag_id });
  }
  return out;
}

/** A track's activity flag and name (A1, migration 142). */
export type ActivityTrackRef = { id: string; track_name: string | null; is_activity_track: boolean };

export async function activityTrackRef(trackId: string): Promise<ActivityTrackRef | null> {
  const { data, error } = await supabase
    .from("tracks").select("id, track_name, is_activity_track").eq("id", trackId).maybeSingle();
  if (error) throw new Error(`Failed to load track ${trackId}: ${error.message}`);
  if (!data) return null;
  return {
    id: data.id,
    track_name: data.track_name ?? null,
    is_activity_track: data.is_activity_track === true,
  };
}

/** Is there an ACTIVE `prompts` row of this type on this deployment? Used only to answer the
 *  coverage audit's one remaining activity refusal with a 400 instead of a job that fails on poll
 *  (A2 reversed, 2026-12-05). The loader in the handler is `.single()`, and a partial unique index
 *  (`prompts_one_active_per_type`) already makes a second active row impossible, so "exists" is
 *  the whole question. */
export async function hasActivePrompt(promptType: string): Promise<boolean> {
  const { data, error } = await supabase
    .from("prompts").select("id").eq("prompt_type", promptType).eq("is_active", true).maybeSingle();
  if (error) throw new Error(`Failed to look up the ${promptType} prompt row: ${error.message}`);
  return !!data;
}

/** `lessons.kind` for the lesson that owns this segment, or null when either row is missing. */
export async function segmentLessonKind(segId: string): Promise<"lesson" | "activity" | null> {
  const { data: seg, error: sErr } = await supabase
    .from("segments").select("lesson_id").eq("id", segId).maybeSingle();
  if (sErr) throw new Error(`Failed to load segment ${segId}: ${sErr.message}`);
  if (!seg?.lesson_id) return null;
  const { data: lesson, error: lErr } = await supabase
    .from("lessons").select("kind").eq("id", seg.lesson_id).maybeSingle();
  if (lErr) throw new Error(`Failed to load the lesson for segment ${segId}: ${lErr.message}`);
  if (!lesson) return null;
  return lesson.kind === "activity" ? "activity" : "lesson";
}

/** Which of these ids are real rows in `table` — for naming the ones that are NOT. */
export async function existingIds(table: "tags" | "milestones", ids: string[]): Promise<Set<string>> {
  const wanted = [...new Set(ids.filter(Boolean))];
  if (wanted.length === 0) return new Set();
  const { data, error } = await supabase.from(table).select("id").in("id", wanted);
  if (error) throw new Error(`Failed to load ${table} ${wanted.join(", ")}: ${error.message}`);
  return new Set((data ?? []).map((r) => r.id as string));
}

/** Injected so the refusal is unit-testable without a database (the route test's stub origin
 *  cannot answer a query, so a DB-reading branch would only ever produce a 500 there). */
export type PreconditionDeps = {
  approvedImageCardIds: (segId: string) => Promise<string[]>;
  trackGroupRefs: (ids: string[]) => Promise<Map<string, TrackGroupRef>>;
  tagTrackRefs: (tagIds: string[]) => Promise<Array<TrackGroupRef & { via_tag: string }>>;
  existingIds: (table: "tags" | "milestones", ids: string[]) => Promise<Set<string>>;
  /** The queued/running `track_pipeline` job on this track, or null. Migration 141's index is
   *  what actually prevents a second one; this is how the refusal names it. */
  activePipelineJob: (trackId: string) => Promise<ActivePipelineJob | null>;
  /** A1/A2: the track's activity flag — it decides which prompt the coverage audit reads. */
  activityTrackRef: (trackId: string) => Promise<ActivityTrackRef | null>;
  /** A2 reversed: whether this deployment has seeded the prompt an activity track needs. */
  hasActivePrompt: (promptType: string) => Promise<boolean>;
  /** A4: the kind of the lesson owning a segment, for the quiz refusals. */
  segmentLessonKind: (segId: string) => Promise<"lesson" | "activity" | null>;
};
const realDeps: PreconditionDeps = {
  approvedImageCardIds,
  trackGroupRefs,
  tagTrackRefs,
  existingIds,
  activePipelineJob: (trackId) => findActivePipelineJob(supabase, trackId),
  activityTrackRef,
  hasActivePrompt,
  segmentLessonKind,
};

/** `archived_at IS NOT NULL` with the REASON, because the two kinds need different advice:
 *  `mode_archived` means a mode switch hid it and switching brings it back (128), while a bare
 *  `archived_at` is a human shelving it. Null = fine. Matches the CMS's own picker rule
 *  (`inTrackPicker`: only a track the current mode shows, never Legacy). */
function unusableTrack(t: TrackGroupRef): string | null {
  if (t.test_group === "legacy") return "in the Legacy group, which a new link may never point at";
  if (t.archived_at) {
    return t.mode_archived
      ? "hidden by the current catalog mode — switch to its mode to build against it"
      : "archived";
  }
  return null;
}

function describeTrack(t: TrackGroupRef): string {
  return `"${t.track_name ?? t.id}"`;
}

export async function checkJobPrecondition(
  type: string,
  input: Record<string, unknown>,
  deps: PreconditionDeps = realDeps
): Promise<Precondition> {
  // --- one pipeline per track ---------------------------------------------------------
  // Migration 141's jobs_one_active_pipeline_per_track_uq is what makes a second one
  // IMPOSSIBLE; this check is what makes the refusal readable. Two pipelines on one track each
  // generate over the other's output — the second titles stage retitles lessons the first is
  // mid-way through writing content for.
  //
  // Checked BEFORE the insert, so the common case gets a clean 409 rather than a constraint
  // violation; POST /jobs still maps the 23505 for the genuine race that slips between the two.
  // A pipeline job with no `track_id` is not constrained and not checked (NULLs do not conflict).
  if (type === "track_pipeline") {
    const trackId = typeof input.track_id === "string" ? input.track_id : null;
    if (trackId) {
      const active = await deps.activePipelineJob(trackId);
      if (active) {
        // DESTRUCTURED from the shared body rather than rebuilt, so the precondition's 409 and
        // the index-race 409 can never carry different fields. `code` and `message` are named
        // separately by the Precondition type; everything else in `error` IS the detail set.
        const { code, message, ...details } = pipelineInProgressError(trackId, active).error;
        return { ok: false, status: 409, code, message, details };
      }
    }
  }

  // --- coverage audit on an activity track (A2 REVERSED, Mark 2026-12-05) -------------
  // It used to be refused outright (`activity_track_not_auditable`, now GONE). That was wrong in
  // one concrete way: this audit is the CMS's only generate door, so refusing it left an activity
  // track with no way to generate anything at all. It now RUNS, reading `activity_set` instead of
  // `coverage_audit`, and the proposals go through the unchanged coverage-accept path.
  // The ONE case still refused is a deployment that has flagged a track but never seeded that
  // prompt. The handler would fail with the same sentence anyway; answering it here turns a 202
  // and a job that dies on poll into a 400 the CMS can show, and the message names the fix.
  if (type === "coverage_audit") {
    const trackId = typeof input.track_id === "string" ? input.track_id : null;
    if (trackId) {
      const t = await deps.activityTrackRef(trackId);
      if (t?.is_activity_track && !(await deps.hasActivePrompt(ACTIVITY_PROMPT_TYPE))) {
        return {
          ok: false,
          status: 400,
          code: "activity_set_prompt_missing",
          message:
            `Track "${t.track_name ?? t.id}" is an activity track, and ` +
            missingActivityPromptMessage(),
        };
      }
    }
  }

  // --- quizzes are for lessons only (A4, structural) ----------------------------------
  // The track batch already skips an activity's quiz with reason "activity"
  // (quizSkipReason, src/lib/approvalSafety.ts). These are the two entry points that bypass the
  // planner entirely, so without this an activity could still be given a quiz — and an approved
  // question is what makes lessons.with_quiz true (migration 063, invariant 10).
  if (type === "generate_quiz" || (type === "regen_segment_content" && input.generate_quiz === true)) {
    const segId = typeof input.seg_id === "string" ? input.seg_id : null;
    if (segId) {
      const kind = await deps.segmentLessonKind(segId);
      if (kind === "activity") {
        return {
          ok: false,
          status: 400,
          code: "activity_has_no_quiz",
          message:
            `Segment ${segId} belongs to an ACTIVITY, and an activity never gets a quiz — it is ` +
            `something the reader does, so there is nothing to test. ` +
            (type === "generate_quiz"
              ? `Nothing to generate here.`
              : `Re-send without generate_quiz to regenerate the content alone.`),
        };
      }
    }
  }

  // --- the batch: include_approved is gone -------------------------------------------
  if (type === "generate_track_content" && input.include_approved) {
    return {
      ok: false,
      status: 400,
      code: "include_approved_removed",
      message:
        "include_approved was removed: a batch never overwrites approved content or approved " +
        "images. Unapprove the segments you really mean to replace, then re-run.",
    };
  }

  // --- single-segment content (re)generation: never destroy an approved image ---------
  // BOTH job types, because both delete every card in scope and purge its images first:
  // generate_segment_content at generateSegmentContent.ts:314-318 and regen_segment_content
  // (whole_segment) at regenSegmentContent.ts:220-242 / (single_card) at :276.
  if (type === "regen_segment_content" || type === "generate_segment_content") {
    const { seg_id, scope, card_id } = input as RegenInput;
    if (!seg_id) return { ok: true };   // the handler validates required input; not our job

    // generate_segment_content has no scope: it always replaces the whole segment.
    const effectiveScope = type === "generate_segment_content" ? "whole_segment" : (scope ?? "whole_segment");

    const block = regenApprovedImageBlock({
      scope: effectiveScope,
      card_id: card_id ?? null,
      approvedImageCardIds: await deps.approvedImageCardIds(seg_id),
    });
    if (block) {
      const which = effectiveScope === "single_card" ? "this card" : `${block.count} card(s) in this segment`;
      return {
        ok: false,
        status: 409,
        code: "segment_has_approved_images",
        message:
          `Refused: ${which} carry an approved image, and regenerating content deletes the ` +
          `cards and purges their images — the approved picture would be destroyed and cannot ` +
          `be recovered. Unapprove or reject those images first. Cards: ${block.card_ids.join(", ")}.`,
      };
    }
  }

  // --- questionnaire generation: the same-group rule, BEFORE the LLM call ------------
  // The database already refuses a cross-group link, but only on the questionnaire_response
  // INSERT — the LAST of four writes, after the model has been called. Checking here turns a
  // paid failure with orphan rows into an HTTP refusal that costs nothing.
  // --- check-in generation: allow-lists and the same-group rule, BEFORE the LLM call -----
  // A check-in has no score bands and no questionnaire_response rule — its routing is the
  // PER-ANSWER actions, drawn from the ids supplied here. Everything the model is allowed to
  // point at is therefore resolved and gated now, so a refusal costs nothing and names the
  // exact id at fault.
  if (type === "generate_questionnaire" && input.type === "checkin") {
    const host_track_id = input.host_track_id as string | undefined;
    if (!host_track_id) return { ok: true };   // the handler validates required input

    const targetIds = Array.isArray(input.target_track_ids) ? (input.target_track_ids as string[]) : [];
    const tagIds = Array.isArray(input.tag_ids) ? (input.tag_ids as string[]) : [];
    const milestoneId = (input.milestone_id as string | undefined) ?? null;

    // 1. SOMETHING to do. With all three empty there is no legal action, so the model could
    //    only produce an atom the validator must refuse — fail here instead of paying for it.
    if (targetIds.length === 0 && tagIds.length === 0 && !milestoneId) {
      return {
        ok: false,
        status: 400,
        code: "empty_action_targets",
        message:
          "A check-in needs something to do: supply at least one of target_track_ids, tag_ids " +
          "or milestone_id. With all three empty, no answer could carry an action and the " +
          "questionnaire would change nothing.",
      };
    }

    // 2. Every id must RESOLVE. A uuid that is not a row would otherwise surface as a raw FK
    //    error from inside the atom function, after the model had been called.
    const refs = await deps.trackGroupRefs([host_track_id, ...targetIds]);
    const host = refs.get(host_track_id);
    if (!host) return { ok: true };   // a missing host is the handler's error to name

    const missingTracks = targetIds.filter((id) => !refs.has(id));
    if (missingTracks.length > 0) {
      return {
        ok: false,
        status: 400,
        code: "unknown_target",
        message: `These target_track_ids are not tracks: ${missingTracks.join(", ")}.`,
      };
    }

    const [realTags, realMilestones] = await Promise.all([
      tagIds.length > 0 ? deps.existingIds("tags", tagIds) : Promise.resolve(new Set<string>()),
      milestoneId ? deps.existingIds("milestones", [milestoneId]) : Promise.resolve(new Set<string>()),
    ]);
    const missingTags = tagIds.filter((id) => !realTags.has(id));
    if (missingTags.length > 0) {
      return {
        ok: false,
        status: 400,
        code: "unknown_target",
        message: `These tag_ids are not tags: ${missingTags.join(", ")}.`,
      };
    }
    if (milestoneId && !realMilestones.has(milestoneId)) {
      return {
        ok: false,
        status: 400,
        code: "unknown_target",
        message:
          `milestone_id ${milestoneId} is not a milestone. A check-in records a PERMANENT fact, ` +
          `so the milestone must already exist in the catalog.`,
      };
    }

    // 3. Archived and Legacy are out — for the host and every target. Same rule the CMS's own
    //    picker applies to a new link, and the reason differs per kind, so say which.
    const tagTracks = await deps.tagTrackRefs(tagIds);
    for (const t of [host, ...targetIds.map((id) => refs.get(id)!), ...tagTracks]) {
      const why = unusableTrack(t);
      if (why) {
        const via = "via_tag" in t && t.via_tag ? ` (reached through tag ${t.via_tag})` : "";
        const role = t.id === host_track_id ? "Host track" : "Target track";
        return {
          ok: false,
          status: 400,
          code: "unusable_track",
          message: `${role} ${describeTrack(t)}${via} is ${why}.`,
        };
      }
    }

    // 4. THE SAME-GROUP RULE, across every target at once — including the tracks a tag expands
    //    to, which is how the database checks a tag link (128's assert_no_cross_group_links).
    const bad = crossGroupTargets(host, [...targetIds.map((id) => refs.get(id)!), ...tagTracks]);
    if (bad.length > 0) {
      const named = bad
        .map((b) => `"${b.target_name}" (${b.target_group}${b.via_tag ? `, via tag ${b.via_tag}` : ""})`)
        .join(", ");
      return {
        ok: false,
        status: 409,
        code: "cross_group_link",
        message:
          `Refused: a questionnaire may only point at tracks in its own catalog group. Host track ` +
          `${describeTrack(host)} is ${host.test_group ?? "(unknown)"}, but ${bad.length} target(s) ` +
          `are not: ${named}. Retag them, or host the check-in on a track in their group.`,
      };
    }

    return { ok: true };
  }

  if (type === "generate_questionnaire") {
    const host_track_id = input.host_track_id as string | undefined;
    const target_track_id = input.target_track_id as string | undefined;
    if (!host_track_id || !target_track_id) return { ok: true };   // the handler validates input

    const refs = await deps.trackGroupRefs([host_track_id, target_track_id]);
    const host = refs.get(host_track_id);
    const target = refs.get(target_track_id);
    // A missing track is the handler's error to report (it names which one); not ours.
    if (!host || !target) return { ok: true };

    const bad = crossGroupLink(host, target);
    if (bad) {
      return {
        ok: false,
        status: 409,
        code: "cross_group_link",
        message:
          `Refused: a questionnaire may only point at tracks in its own catalog group. ` +
          `Host track "${host.track_name ?? host_track_id}" is ${bad.host_group}, but target ` +
          `track "${target.track_name ?? target_track_id}" is ${bad.target_group}. ` +
          `Retag one of them, or host the questionnaire on a track in the target's group.`,
      };
    }
  }

  return { ok: true };
}
