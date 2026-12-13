import { supabase } from "../../supabase";
import { getLLMClient, providerForModel, type GenerateArgs, type GenerateResult } from "../../llm";
import { formatLlmPrompt, logAiCall, type AiLogInput } from "../../lib/aiLog";
import { loadPromptBanInstruction } from "../../lib/voiceLint";
import { isUuid } from "../../facts/validate";
import {
  briefHoldReason,
  draftUserPrompt,
  parseDraftReply,
  readActor,
  LESSON_TITLE_CAP,
  MAX_ATTEMPTS,
  TRACK_INTRO_BLOCK_NAMES,
  TRACK_INTRO_BLOCK_TYPE,
  TRACK_INTRO_PROMPT_TYPE,
  type DraftInput,
  type JobActor,
} from "../../lib/trackIntroDraft";
import type { Job } from "../registry";

// ---------------------------------------------------------------------------
// generate_track_intro — an AI writes the FIRST DRAFT of one track's parent-facing intro.
//
// It never approves anything. The text goes in only through save_track_intro (148), which always
// leaves the intro a draft and writes the 'unapprove' audit row when it replaces an approved one.
// ---------------------------------------------------------------------------

export type IntroPrompt = {
  id: string;
  instructions: string;
  output_schema: object;
  model: string | null;
  temperature: number | null;
  max_tokens: number | null;
  blocks: Record<string, string>;
};

type ExistingIntro = { updated_at: string } | null;

/** Everything the core touches, injectable so tests run it with no database and no model. */
export type IntroDeps = {
  loadTrack(trackId: string): Promise<DraftInput | null>;
  loadIntro(trackId: string): Promise<ExistingIntro>;
  loadPrompt(): Promise<IntroPrompt>;
  loadAvoid(): Promise<string>;
  generate(model: string | null, args: GenerateArgs): Promise<GenerateResult>;
  save(trackId: string, title: string, body: string, actor: JobActor): Promise<{ updated_at: string }>;
  /** Returns false if the row changed since `updatedAt`, so a later human edit is never claimed. */
  stampJob(trackId: string, updatedAt: string, jobId: string): Promise<boolean>;
  log(entry: AiLogInput): Promise<void>;
};

export type IntroResult =
  | { status: "drafted"; track_id: string; title: string; replaced: boolean; attempts: number; model: string; provenance_recorded: boolean }
  | { status: "skipped_hold"; track_id: string; reason: string };

async function loadPrompt(): Promise<IntroPrompt> {
  const { data: row, error } = await supabase
    .from("prompts")
    .select("id, system_message, output_schema, model, temperature, max_tokens")
    .eq("prompt_type", TRACK_INTRO_PROMPT_TYPE).eq("is_active", true).maybeSingle();
  if (error) throw new Error(`Failed to load the ${TRACK_INTRO_PROMPT_TYPE} prompt: ${error.message}`);
  if (!row?.system_message || !row.output_schema) {
    throw new Error(
      `track_intro_prompt_missing: no usable active ${TRACK_INTRO_PROMPT_TYPE} prompt on this project ` +
      `(migration 150, plus onward/012 on onward)`
    );
  }
  const { data: blocks, error: bErr } = await supabase
    .from("prompt_blocks").select("id, name, content")
    .eq("block_type", TRACK_INTRO_BLOCK_TYPE).eq("is_active", true).in("name", [...TRACK_INTRO_BLOCK_NAMES]);
  if (bErr) throw new Error(`Failed to load the track-intro prompt blocks: ${bErr.message}`);
  const byName = new Map((blocks ?? []).map((b) => [b.name, b]));
  const parts = [row.system_message];
  const ids: Record<string, string> = {};
  for (const name of TRACK_INTRO_BLOCK_NAMES) {
    const b = byName.get(name);
    // The rules live in these blocks, so a missing one stops the job instead of thinning the prompt.
    if (!b?.content.trim()) throw new Error(`track_intro_prompt_missing: block ${name} is missing, empty or inactive`);
    parts.push(b.content);
    ids[name] = b.id;
  }
  return {
    id: row.id,
    instructions: parts.map((p) => p.trim()).join("\n\n"),
    output_schema: row.output_schema as object,
    model: row.model,
    temperature: row.temperature,
    max_tokens: row.max_tokens,
    blocks: ids,
  };
}

export const liveIntroDeps: IntroDeps = {
  async loadTrack(trackId) {
    const { data: track, error } = await supabase
      .from("tracks").select("track_name, description").eq("id", trackId).maybeSingle();
    if (error) throw new Error(`Failed to load track ${trackId}: ${error.message}`);
    if (!track) return null;
    const { data: lessons, error: lErr } = await supabase
      .from("lessons").select("lesson_name")
      .eq("track_id", trackId).is("archived_at", null)
      .order("priority", { ascending: true, nullsFirst: false }).order("lesson_name", { ascending: true })
      .limit(LESSON_TITLE_CAP);
    if (lErr) throw new Error(`Failed to load lessons for track ${trackId}: ${lErr.message}`);
    return {
      track_name: track.track_name ?? "",
      description: track.description ?? null,
      lesson_titles: (lessons ?? []).map((l) => l.lesson_name?.trim() ?? "").filter(Boolean),
    };
  },
  async loadIntro(trackId) {
    const { data, error } = await supabase
      .from("track_intros").select("updated_at").eq("track_id", trackId).maybeSingle();
    if (error) throw new Error(`Failed to read the intro of track ${trackId}: ${error.message}`);
    return data;
  },
  loadPrompt,
  loadAvoid: loadPromptBanInstruction,
  // The provider follows the row's model, never a separate choice.
  generate: (model, args) => getLLMClient(providerForModel(model, "openai")).generate(args),
  async save(trackId, title, body, actor) {
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const { data, error } = await (supabase as any).rpc("save_track_intro", {
      p_track_id: trackId, p_title: title, p_body: body, p_actor_id: actor.id, p_actor_role: actor.role,
    });
    if (error) throw new Error(`save_track_intro failed for track ${trackId}: ${error.message}`);
    return data as { updated_at: string };
  },
  async stampJob(trackId, updatedAt, jobId) {
    const { data, error } = await supabase
      .from("track_intros").update({ generated_job_id: jobId })
      .eq("track_id", trackId).eq("updated_at", updatedAt).select("track_id");
    if (error) throw new Error(error.message);
    return (data ?? []).length === 1;
  },
  log: logAiCall,
};

const introExists = (trackId: string) =>
  new Error(`intro_exists: track ${trackId} already has an intro. Send replace: true to overwrite it.`);

/** One track. Shared by the single job and the batch; `jobId` is also the correlation id. */
export async function draftTrackIntro(
  req: { trackId: string; replace: boolean; actor: JobActor; jobId: string },
  deps: IntroDeps = liveIntroDeps
): Promise<IntroResult> {
  const { trackId, replace, actor, jobId } = req;

  const before = await deps.loadIntro(trackId);
  if (before && !replace) throw introExists(trackId);

  const track = await deps.loadTrack(trackId);
  if (!track) throw new Error(`track_not_found: no track ${trackId}`);

  const held = briefHoldReason(track.description);
  if (held) return { status: "skipped_hold", track_id: trackId, reason: held };

  const prompt = await deps.loadPrompt();
  const avoid = await deps.loadAvoid();

  let problem: string | null = null;
  for (let attempt = 1; attempt <= MAX_ATTEMPTS; attempt++) {
    const userPrompt = draftUserPrompt(track, avoid, problem);
    const started = Date.now();
    const log = (notes: string, r?: GenerateResult) =>
      deps.log({
        correlationId: jobId,
        operation: "track_intro_generate",
        prompt: formatLlmPrompt(prompt.instructions, userPrompt),
        response: r?.raw ?? null,
        model: r?.model ?? prompt.model ?? undefined,
        latencyMs: Date.now() - started,
        relatedEntityType: "track",
        relatedEntityId: trackId,
        notes: `attempt=${attempt}, prompt_id=${prompt.id}, ${notes}`,
        blocks: prompt.blocks,
      });

    let reply: GenerateResult;
    try {
      reply = await deps.generate(prompt.model, {
        instructions: prompt.instructions,
        userPrompt,
        responseSchema: prompt.output_schema,
        ...(prompt.model && { model: prompt.model }),
        ...(prompt.temperature !== null && { temperature: prompt.temperature }),
        ...(prompt.max_tokens !== null && { maxTokens: prompt.max_tokens }),
      });
    } catch (e) {
      // The provider client already retries transport failures; this retry is for bad replies only.
      await log(`FAILED: ${e instanceof Error ? e.message : String(e)}`);
      throw e;
    }

    let parsed;
    try {
      parsed = parseDraftReply(reply.text, reply.finishReason);
    } catch (e) {
      problem = e instanceof Error ? e.message : String(e);
      await log(`REJECTED: ${problem}`, reply);
      continue;
    }
    await log(parsed.kind === "hold" ? "held by the brief" : "ok", reply);
    if (parsed.kind === "hold") return { status: "skipped_hold", track_id: trackId, reason: parsed.reason };

    // The call takes seconds, and save_track_intro overwrites whatever is there. Look again, so text
    // a person saved in the meantime is not replaced by a draft nobody asked to put over it.
    const now = await deps.loadIntro(trackId);
    if (now && !replace) throw introExists(trackId);
    if (now?.updated_at !== before?.updated_at) {
      throw new Error(`intro_changed: the intro of track ${trackId} was edited while the draft was being written. Nothing was replaced.`);
    }

    const { title, body } = parsed.intro;
    const saved = await deps.save(trackId, title, body, actor);
    // Provenance only: the draft is already saved, so a failure here is reported, not thrown.
    let recorded = false;
    try {
      recorded = await deps.stampJob(trackId, saved.updated_at, jobId);
    } catch (e) {
      console.warn(`[track-intro] job ${jobId}: generated_job_id not recorded: ${e instanceof Error ? e.message : String(e)}`);
    }
    return {
      status: "drafted", track_id: trackId, title, replaced: before !== null,
      attempts: attempt, model: reply.model, provenance_recorded: recorded,
    };
  }
  throw new Error(`invalid_draft: no usable intro after ${MAX_ATTEMPTS} attempts. Last problem: ${problem}`);
}

export async function generateTrackIntroHandler(job: Job): Promise<unknown> {
  const { track_id, replace } = job.input as { track_id?: unknown; replace?: unknown };
  if (!isUuid(track_id)) throw new Error("input.track_id is required and must be a uuid");
  if (replace !== undefined && typeof replace !== "boolean") throw new Error("input.replace must be a boolean");
  return draftTrackIntro({
    trackId: track_id, replace: replace === true, actor: readActor(job.input), jobId: job.id,
  });
}
