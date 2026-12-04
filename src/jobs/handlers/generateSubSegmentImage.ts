import { randomUUID } from "crypto";
import { supabase } from "../../supabase";
import { assembleImagePrompt } from "../../prompts/assemble";
import { getLLMClient } from "../../llm";
import { getImageGenerator, type ImageGeneratorName } from "../../imagegen";
import { uploadImage } from "../../storage/upload";
import { logAiCall, formatLlmPrompt } from "../../lib/aiLog";
import { applyCandidateArrival } from "../../lib/cardReview";
import type { Job } from "../registry";
import { DOMAIN } from "../../lib/domain";
import { describeDbError } from "../../lib/dbError";

type Input = {
  sub_segment_id: string;
  auto_approve?: boolean;
  prompt_override?: string;
  instructions_override?: string;
  // Optional hand-written SCENE (what THIS image depicts). Non-empty → used as the
  // scene, skipping derivation from card content; empty/absent → derived as before.
  // Same field on generate and (image-)regen; batch never sets it (always derives).
  scene?: string;
};

type LLMProvider = "gemini" | "openai" | "anthropic";

// The image prompt WRITER and the image GENERATOR are the only two generation providers with no
// `prompts` row behind them (the image instructions are files, not DB rows), so these env vars are
// the whole selection — there is no model column to override them. Both defaults therefore have to
// be what the live deployments actually run, and both values are validated with a named error the
// way REVIEW_WRITER / QUESTIONNAIRE_WRITER / CLASSIFY_WRITER are. Before 2026-12-04 neither was:
// IMAGE_GENERATOR defaulted to "imagen", whose model Google had withdrawn (every job 404d on a new
// deployment), and a typo in PROMPT_WRITER fell through getLLMClient's exhaustive switch to
// `undefined` and died on `.generate` with a TypeError instead of a message.

// Writer for the image PROMPT. Default "openai": Moosii and financial both run openai (gpt-4o),
// which wrote 1006 of the 1027 images across the two projects.
function resolvePromptWriter(): LLMProvider {
  const p = (process.env.PROMPT_WRITER || "openai").toLowerCase();
  if (p !== "openai" && p !== "gemini") {
    throw new Error(`Invalid PROMPT_WRITER="${p}" (expected "openai" or "gemini")`);
  }
  return p;
}

// Generator for the image BYTES. Default "gemini": gemini-3.1-flash-image produced every image on
// Moosii (929) and financial (98), and is the only implemented provider.
function resolveImageGenerator(): ImageGeneratorName {
  const p = (process.env.IMAGE_GENERATOR || "gemini").toLowerCase();
  if (p !== "gemini") {
    throw new Error(`Invalid IMAGE_GENERATOR="${p}" (expected "gemini" — the imagen provider was removed on 2026-12-04; Google no longer serves any imagen-* model)`);
  }
  return p;
}

// ---------------------------------------------------------------------------
// Context loader
// ---------------------------------------------------------------------------

async function loadContext(subSegmentId: string) {
  const { data: subSeg, error: ssErr } = await supabase
    .from("sub_segments")
    .select("id, title, content, seg_id, sequence")
    .eq("id", subSegmentId)
    .single();
  if (ssErr || !subSeg) throw new Error(`sub_segment not found: ${subSegmentId}`);

  if (!subSeg.seg_id) throw new Error(`sub_segment ${subSegmentId} has no seg_id`);

  const { data: segment, error: segErr } = await supabase
    .from("segments")
    .select("id, lesson_id")
    .eq("id", subSeg.seg_id)
    .single();
  if (segErr || !segment) throw new Error(`segment not found for sub_segment ${subSegmentId}`);

  if (!segment.lesson_id) throw new Error(`segment ${segment.id} has no lesson_id`);

  const { data: lesson, error: lessonErr } = await supabase
    .from("lessons")
    .select("id, lesson_name, description, track_id, topic_id")
    .eq("id", segment.lesson_id)
    .single();
  if (lessonErr || !lesson) throw new Error(`lesson not found for sub_segment ${subSegmentId}`);

  if (!lesson.track_id) throw new Error(`lesson ${lesson.id} has no track_id`);

  const [trackResult, topicResult] = await Promise.all([
    supabase.from("tracks").select("track_name, description").eq("id", lesson.track_id).single(),
    lesson.topic_id
      ? supabase.from("topics").select("name").eq("id", lesson.topic_id).single()
      : Promise.resolve({ data: null, error: null }),
  ]);
  if (trackResult.error || !trackResult.data) {
    throw new Error(`track not found for sub_segment ${subSegmentId}`);
  }

  return {
    subSeg,
    lesson,
    track: trackResult.data,
    topicName: (topicResult.data as { name: string } | null)?.name ?? "_generic",
  };
}

// ---------------------------------------------------------------------------
// Structured output schema — passed to the LLM client; NOT hardcoded there
// ---------------------------------------------------------------------------

const IMAGE_PROMPT_SCHEMA = {
  type: "object",
  properties: {
    prompt: { type: "string" },
    name:   { type: "string" },
    tags:   { type: "array", items: { type: "string" } },
  },
  required: ["prompt"],
};

// ---------------------------------------------------------------------------
// LLM response parser — structured output guarantees valid JSON, but we still
// fail loud if something unexpected slips through
// ---------------------------------------------------------------------------

function parseLLMResponse(raw: string): { prompt: string; name?: string; tags?: string[] } {
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw.trim());
  } catch {
    throw new Error(`LLM response was not valid JSON.\nRaw text:\n${raw}`);
  }

  if (
    typeof parsed !== "object" ||
    parsed === null ||
    typeof (parsed as Record<string, unknown>).prompt !== "string"
  ) {
    throw new Error(`LLM response JSON is missing a 'prompt' string.\nRaw text:\n${raw}`);
  }

  return parsed as { prompt: string; name?: string; tags?: string[] };
}

// ---------------------------------------------------------------------------
// Handler
// ---------------------------------------------------------------------------

// Thin job wrapper. Core is generateSubSegmentImage (below), exported so the track
// image batch can drive it with the BATCH's correlationId + job.id (one provenance
// thread, and content_images.job_id points at the batch for the CMS join).
export async function generateSubSegmentImageHandler(job: Job): Promise<unknown> {
  return generateSubSegmentImage(job.input as Input, { correlationId: randomUUID(), jobId: job.id });
}

export async function generateSubSegmentImage(
  input: Input,
  ctx: { correlationId: string; jobId: string }
): Promise<unknown> {
  const {
    sub_segment_id,
    auto_approve = false,
    prompt_override,
    instructions_override,
    scene,
  } = input;

  if (!sub_segment_id) throw new Error("input.sub_segment_id is required");

  // Normalize the optional scene: a non-empty string overrides derivation; blank/
  // whitespace/absent → undefined (derive as today).
  const sceneOverride =
    typeof scene === "string" && scene.trim() ? scene.trim() : undefined;

  const correlationId = ctx.correlationId;

  // Step 1 — load context
  const { subSeg, lesson, track, topicName } = await loadContext(sub_segment_id);

  // Step 2 — assemble prompt (always; gives us userPrompt + versions + overlayUsed)
  const metadata = {
    trackName: track.track_name ?? "",
    trackDescription: track.description ?? "",
    lessonTitle: lesson.lesson_name ?? "",
    lessonDescription: lesson.description ?? "",
    subSegmentHeading: subSeg.title ?? "",
    content: subSeg.content ?? "",
    position: subSeg.sequence ?? null,   // setting rotation (financial base v5); ignored by bases without one
  };
  const assembled = await assembleImagePrompt(
    topicName,
    metadata,
    instructions_override,
    sceneOverride,
    DOMAIN   // prompts/image/<domain>/ when present (financial); moosii resolves from the root as before
  );

  // The scene actually used for this image (given or derived) = the userPrompt sent
  // to the LLM. prompt_override skips the LLM entirely, so no scene is "used" → null.
  const sceneUsed = prompt_override ? null : assembled.userPrompt;

  // Step 3 — get the image prompt (LLM or override)
  let imagePrompt: string;
  let imageName: string | null = null;
  let imageTags: string[] = [];
  let promptWriterName: string | null = null;
  let promptWriterVersion: string | null = null;
  let instructionVersionBase = assembled.versions.base;
  let instructionVersionOverlay = assembled.versions.overlay;

  if (prompt_override) {
    imagePrompt = prompt_override;
    instructionVersionBase = "override";
    instructionVersionOverlay = "override";
  } else {
    const llmProvider = resolvePromptWriter();
    const llmClient = getLLMClient(llmProvider);
    const llmStart = Date.now();
    const llmResult = await llmClient.generate({
      instructions: assembled.instructions,
      userPrompt: assembled.userPrompt,
      responseSchema: IMAGE_PROMPT_SCHEMA,
    });
    await logAiCall({
      correlationId,
      operation: "image_prompt_generate",
      prompt: formatLlmPrompt(assembled.instructions, assembled.userPrompt),
      response: llmResult.raw,
      model: llmResult.model,
      latencyMs: Date.now() - llmStart,
      relatedEntityType: null,
      relatedEntityId: null,
      notes: `sub_segment_id: ${sub_segment_id}`,
    });
    const parsed = parseLLMResponse(llmResult.text);
    imagePrompt = parsed.prompt;
    imageName = parsed.name ?? null;
    imageTags = parsed.tags ?? [];
    promptWriterName = llmClient.name;
    promptWriterVersion = llmResult.version;
  }

  // Step 4 — generate the image
  const imageGenProvider = resolveImageGenerator();
  const imageGenerator = getImageGenerator(imageGenProvider);
  const imageStart = Date.now();
  const imageResult = await imageGenerator.generate(imagePrompt);

  // Step 5 — insert content_images row (storage_path placeholder; updated after upload)
  const { data: contentImage, error: insertErr } = await supabase
    .from("content_images")
    .insert({
      sub_segment_id,
      image_prompt: imagePrompt,
      final_prompt: imagePrompt,
      scene: sceneUsed,
      name: imageName,
      tags: imageTags,
      prompt_writer_name: promptWriterName,
      prompt_writer_version: promptWriterVersion,
      image_generator_name: imageResult.model,
      image_generator_version: imageResult.version,
      instruction_version_base: instructionVersionBase,
      instruction_version_overlay: instructionVersionOverlay,
      topic_name: topicName === "_generic" ? null : topicName,
      job_id: ctx.jobId,
      status: "candidate",
      storage_path: "pending",
    })
    .select("id")
    .single();

  if (insertErr || !contentImage) {
    throw new Error(`Failed to insert content_images row: ${describeDbError(insertErr)}`);
  }

  await logAiCall({
    correlationId,
    operation: "image_generate",
    prompt: imagePrompt,
    response: imageResult.raw,
    model: imageResult.model,
    latencyMs: Date.now() - imageStart,
    relatedEntityType: "content_image",
    relatedEntityId: contentImage.id,
  });

  // Step 6 — upload bytes; use content_images.id as the stable imageId
  const { path, publicUrl } = await uploadImage({
    bytes: imageResult.bytes,
    mimeType: imageResult.mimeType,
    subSegmentId: sub_segment_id,
    imageId: contentImage.id,
  });

  // Step 7 — write the real storage path back
  await supabase
    .from("content_images")
    .update({ storage_path: path })
    .eq("id", contentImage.id);

  // Step 8 — reconcile approval state.
  let finalStatus = "candidate";
  if (auto_approve) {
    // Supersede any existing approved image for this sub_segment
    await supabase
      .from("content_images")
      .update({ status: "superseded" })
      .eq("sub_segment_id", sub_segment_id)
      .eq("status", "approved")
      .neq("id", contentImage.id);

    await supabase
      .from("content_images")
      .update({ status: "approved", approved_at: new Date().toISOString() })
      .eq("id", contentImage.id);

    await supabase
      .from("sub_segments")
      .update({ image: publicUrl })
      .eq("id", sub_segment_id);

    finalStatus = "approved";
  } else {
    // SLICE A1. A new candidate NO LONGER sends the card to 'draft' (which also threw away
    // the editorial pass over text nobody had edited). It keeps the card's TEXT approval:
    // clinically_approved → editorial_reviewed when the card has no approved image to fall
    // back on, and NOTHING AT ALL when it does — a replacement candidate beside an approved
    // image leaves the live picture alone, so a published lesson stays reviewed. The segment's
    // gate is recomputed by migration 129's content_images trigger either way.
    // auto_approve is an explicit "approve this now" and still skips this entirely.
    await applyCandidateArrival(subSeg.seg_id!, sub_segment_id); // loadContext threw if seg_id was null
  }

  return {
    content_image_id: contentImage.id,
    path,
    publicUrl,
    status: finalStatus,
    overlayUsed: assembled.overlayUsed,
  };
}
