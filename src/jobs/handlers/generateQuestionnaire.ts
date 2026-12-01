import { randomUUID } from "crypto";
import { supabase } from "../../supabase";
import { getLLMClient } from "../../llm";
import { logAiCall, formatLlmPrompt } from "../../lib/aiLog";
import { crossGroupLink } from "../../lib/catalogModes";
import { checkJobPrecondition } from "../../lib/jobPreconditions";
import {
  validateCheckinAtom,
  buildCheckinAtomPayload,
  CHECKIN_DEFAULT_POINTS,
  type CheckinAllow,
  type CheckinAtomSummary,
  type CheckinGenAtom,
} from "../../lib/checkinAtom";
import { loadPromptBanInstruction } from "../../lib/voiceLint";
import type { Job } from "../registry";

// database.types.ts is stale: it predates the questionnaire `age` column and a
// few views. Untyped bridge for the questionnaire-atom writes (same pattern as
// the other content handlers). Regenerate types to remove this.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

// ---------------------------------------------------------------------------
// Input
// ---------------------------------------------------------------------------
//
// TWO DISTINCT track references — do not conflate:
//   target_track_id — the track the response rule ADDS (what answering activates).
//                     Its name + description is the SPEC the whole atom is built
//                     against; must exist with a substantive description.
//   host_track_id   — the questionnaire's own track FK. Placement/visibility only;
//                     does NOT shape content.
type Input = {
  target_track_id: string;
  host_track_id: string;
  age_months: number;   // single age gate (months) — when the questionnaire surfaces
  topic?: string;       // theme; free string for now (NOT a topics.id)
  topic_id?: string;    // optional real topics.id FK
  milestone_id?: string; // optional milestones.id — born mapped, suppressible per slice 3.
                         //   Absent → NULL (unsuppressible). Validated against milestones.
};

// A CHECK-IN has no single target and no score bands. `target_track_ids` / `tag_ids` /
// `milestone_id` are the ALLOW-LISTS the model may draw per-answer actions from — not routing
// rules. Any of the three may be empty, but not all three (checked in the precondition).
type CheckinInput = {
  type: "checkin";
  host_track_id: string;
  age_months: number;
  target_track_ids?: string[];
  tag_ids?: string[];
  milestone_id?: string;     // 0..1 — ONE milestone, because suppression reads the single
                             //   questionnaire.milestone_id (see the agreement note below)
  points?: number;           // optional; else CHECKIN_DEFAULT_POINTS, written EXPLICITLY
  topic_id?: string;         // optional real topics.id FK, as the scored path
  author_instructions?: string;   // optional free text from the editor
};

/** 'scored' (the default) is today's behaviour, byte-identical. */
type QuestionnaireType = "scored" | "checkin";

// ---------------------------------------------------------------------------
// The structured atom shape the LLM returns. The handler owns the score math and
// validation — OpenAI strict schemas can't enforce minItems / threshold ranges /
// score spread (same limitation as the quiz schema), so those are checked below.
// ---------------------------------------------------------------------------
type GenAnswer = { answer_text: string; score: number };
type GenQuestion = { question_text: string; answers: GenAnswer[] };
type GenAtom = {
  questionnaire_name: string;
  intro_text: string;
  questions: GenQuestion[];
  add_threshold: number;
};

// Prompt is DB-composed (migration 0005): prompt_type='questionnaire' row carries
// system_message + output_schema (+ optional model/params). Kept in the permissive
// responseSchema form so it works on either provider (openai|gemini).
type QuestionnairePromptRow = {
  id: string;
  system_message: string;
  output_schema: Record<string, unknown>;
  model: string | null;
  temperature: number | null;
  max_tokens: number | null;
};

async function loadQuestionnairePromptRow(
  promptType: "questionnaire" | "questionnaire_checkin" = "questionnaire"
): Promise<QuestionnairePromptRow> {
  const { data, error } = await db
    .from("prompts")
    .select("id, system_message, output_schema, model, temperature, max_tokens")
    .eq("prompt_type", promptType)
    .eq("is_active", true)
    .single();
  if (error || !data) {
    throw new Error(`No active ${promptType} prompt row found: ${error?.message ?? "not found"}`);
  }
  const row = data as QuestionnairePromptRow;
  if (!row.system_message) throw new Error("Questionnaire prompt row has no system_message");
  if (!row.output_schema)  throw new Error("Questionnaire prompt row has no output_schema");
  return row;
}

const MAX_GEN_ATTEMPTS = 3;

// Existing questionnaire rows use this default placeholder image; reuse it so the
// draft renders coherently in the CMS before a human sets a real one.
const DEFAULT_ONBOARDING_IMAGE =
  "https://szhihepbqzbbmxybluql.supabase.co/storage/v1/object/public/questionnaire_and_quiz/questionnaire.jpg";

// Priority is stamped at generation from the TARGET track's priority (a COPIED value —
// later track edits must not reshuffle existing questionnaires). It becomes the pool
// item priority: the MLP orders items within a host track by priority ASCENDING
// (lower = sooner; NULL → 9999 = bottom). Track priorities span ~10–850 and lesson item
// priorities cluster ~100–220 on the same scale/direction, so a track priority sits
// sensibly among lessons. Fallback for a target track with NULL priority: a neutral
// mid-scale constant — NEVER write NULL (that's the deprioritization bug this fixes).
const QUESTIONNAIRE_DEFAULT_PRIORITY = 500;

function resolveProvider(): "openai" | "gemini" {
  const p = (process.env.QUESTIONNAIRE_WRITER || "openai").toLowerCase();
  if (p !== "openai" && p !== "gemini") {
    throw new Error(`Invalid QUESTIONNAIRE_WRITER="${p}" (expected "openai" or "gemini")`);
  }
  return p;
}

// Validate a generated atom and compute the real max achievable score
// (sum of the highest-value answer per question). Throws on any problem that
// would make the questionnaire fail to discriminate; the caller retries.
function validateAtom(atom: GenAtom): { realMax: number } {
  if (!atom || typeof atom !== "object") throw new Error("atom is not an object");
  if (!atom.questionnaire_name?.trim()) throw new Error("missing questionnaire_name");
  if (!atom.intro_text?.trim()) throw new Error("missing intro_text");
  if (!Array.isArray(atom.questions) || atom.questions.length === 0) {
    throw new Error("no questions");
  }

  let realMax = 0;
  atom.questions.forEach((q, i) => {
    if (!q.question_text?.trim()) throw new Error(`question ${i + 1}: empty question_text`);
    if (!Array.isArray(q.answers) || q.answers.length < 2) {
      throw new Error(`question ${i + 1}: needs >= 2 answers to discriminate`);
    }
    const scores = q.answers.map((a) => a.score);
    if (scores.some((s) => !Number.isInteger(s) || s < 0)) {
      throw new Error(`question ${i + 1}: every score must be a non-negative integer`);
    }
    const max = Math.max(...scores);
    const min = Math.min(...scores);
    if (max === min) {
      throw new Error(
        `question ${i + 1}: answers don't spread (all score ${max}) — can't discriminate`
      );
    }
    realMax += max;
  });

  if (realMax <= 0) throw new Error("real max achievable score is 0");

  const th = atom.add_threshold;
  if (!Number.isInteger(th) || th < 1 || th > realMax) {
    throw new Error(`add_threshold ${th} out of range [1 .. ${realMax}]`);
  }

  return { realMax };
}

type GenerationResult<A, V> = {
  atom: A;
  validated: V;
  model: string;
  version: string;
  raw: unknown;
  attempts: number;
};

// Call the LLM, parse and validate; retry up to MAX_GEN_ATTEMPTS on a parse/validation
// failure (the LLM occasionally returns a non-discriminating question). Fails
// clearly after exhausting attempts.
//
// `validate` is injected so the SCORED and CHECK-IN paths share ONE retry loop: the two
// disagree about what a valid atom is (score spread + threshold vs allow-listed per-answer
// actions) but not about how to handle a model that misses. Everything else here — the
// finish_reason handling, the JSON parse, the attempt logging, the final message — is the
// behaviour the scored path already had.
async function generateAtom<A, V>(opts: {
  instructions: string;
  userPrompt: string;
  provider: "openai" | "gemini";
  responseSchema: Record<string, unknown>;
  validate: (atom: A) => V;
  model?: string;
  temperature?: number;
  maxTokens?: number;
}): Promise<GenerationResult<A, V>> {
  const client = getLLMClient(opts.provider);
  let lastErr: Error | null = null;

  for (let attempt = 1; attempt <= MAX_GEN_ATTEMPTS; attempt++) {
    const result = await client.generate({
      instructions:   opts.instructions,
      userPrompt:     opts.userPrompt,
      responseSchema: opts.responseSchema,
      ...(opts.model && { model: opts.model }),
      ...(opts.temperature !== undefined && { temperature: opts.temperature }),
      ...(opts.maxTokens !== undefined && { maxTokens: opts.maxTokens }),
    });

    if (result.finishReason === "length" || result.finishReason === "content_filter") {
      lastErr = new Error(`LLM stopped with finish_reason="${result.finishReason}" — not parseable`);
      console.warn(`[generate_questionnaire] attempt ${attempt}: ${lastErr.message}`);
      continue;
    }

    let atom: A;
    try {
      atom = JSON.parse(result.text) as A;
    } catch (err) {
      lastErr = new Error(`response was not valid JSON: ${err}`);
      console.warn(`[generate_questionnaire] attempt ${attempt}: ${lastErr.message}`);
      continue;
    }

    try {
      const validated = opts.validate(atom);
      return { atom, validated, model: result.model, version: result.version, raw: result.raw, attempts: attempt };
    } catch (err) {
      lastErr = err instanceof Error ? err : new Error(String(err));
      console.warn(`[generate_questionnaire] attempt ${attempt}: validation failed — ${lastErr.message}`);
    }
  }

  throw new Error(
    `Questionnaire generation failed after ${MAX_GEN_ATTEMPTS} attempts. Last error: ${lastErr?.message}`
  );
}

// ---------------------------------------------------------------------------
// Handler — generate_questionnaire
//
// TWO shapes behind one job type, chosen by `input.type`:
//   'scored'  (the DEFAULT, and what every existing caller sends — no `type` at all) writes a
//             diagnostic: score bands and ONE questionnaire_response rule. Unchanged.
//   'checkin' writes a kind='checkin' with PER-ANSWER actions and no rule at all.
// The two share the prompt loader, the provider resolution, the retry loop and the atom
// writer; they share no validation, because they are validating different things.
// ---------------------------------------------------------------------------
export async function generateQuestionnaireHandler(job: Job): Promise<unknown> {
  const type = ((job.input as { type?: string }).type ?? "scored") as QuestionnaireType;
  if (type !== "scored" && type !== "checkin") {
    throw new Error(`input.type must be "scored" or "checkin" (got ${JSON.stringify(type)})`);
  }
  return type === "checkin" ? generateCheckinQuestionnaire(job) : generateScoredQuestionnaire(job);
}

// ---------------------------------------------------------------------------
// SCORED (diagnostic) — the original path, behaviour unchanged.
// Writes ONE questionnaire atom (questionnaire + questions + answers + one
// response rule) as a DRAFT (is_published=false). Publishing is the human
// approve action and is out of scope here.
// ---------------------------------------------------------------------------
async function generateScoredQuestionnaire(job: Job): Promise<unknown> {
  const { target_track_id, host_track_id, age_months, topic, topic_id, milestone_id } = job.input as Input;
  if (!target_track_id) throw new Error("input.target_track_id is required");
  if (!host_track_id)   throw new Error("input.host_track_id is required");
  if (age_months === undefined || age_months === null) {
    throw new Error("input.age_months is required");
  }

  // Optional milestone mapping (slice 3): if provided, the questionnaire is born
  // MAPPED (suppressible when a child has the fact). Validate it resolves to a real
  // milestones row — a dangling map is unconstructable at the FK, but fail EARLY
  // and clearly here rather than surfacing a raw FK error at insert time.
  if (milestone_id) {
    const { data: ms, error: msErr } = await db
      .from("milestones")
      .select("id")
      .eq("id", milestone_id)
      .maybeSingle();
    if (msErr) throw new Error(`Failed to validate milestone_id: ${msErr.message}`);
    if (!ms) throw new Error(`input.milestone_id ${milestone_id} does not resolve to a real milestones row`);
  }

  const correlationId = randomUUID();
  const provider = resolveProvider();

  // 1. Resolve the TARGET track — its description is the spec for the whole atom, and
  //    its priority is COPIED onto the questionnaire (see QUESTIONNAIRE_DEFAULT_PRIORITY).
  const { data: target, error: tErr } = await db
    .from("tracks")
    .select("id, track_name, description, priority, test_group")
    .eq("id", target_track_id)
    .single();
  if (tErr || !target) {
    throw new Error(`Target track not found: ${target_track_id} (${tErr?.message ?? "no row"})`);
  }
  if (!target.description || !target.description.trim()) {
    throw new Error(
      `Target track ${target_track_id} ("${target.track_name}") has no description. ` +
      `The description is the spec the questionnaire is generated against — populate it first.`
    );
  }

  // 2. Resolve the HOST track exists (placement only).
  const { data: host, error: hErr } = await db
    .from("tracks")
    .select("id, track_name, test_group")
    .eq("id", host_track_id)
    .single();
  if (hErr || !host) {
    throw new Error(`Host track not found: ${host_track_id} (${hErr?.message ?? "no row"})`);
  }

  // 2b. THE SAME-GROUP RULE (TM4, migration 128) — checked HERE, before the model is called.
  // The database enforces it on the questionnaire_response INSERT, which used to be the last
  // of four writes: the run on 2026-11-30 paid for a gpt-4o call, wrote a questionnaire, a
  // question and four answers, and only then was refused. POST /jobs refuses this before the
  // job row exists (src/lib/jobPreconditions.ts); this is the second line of defence for a job
  // row created any other way, and it costs one comparison.
  const crossGroup = crossGroupLink(host, target);
  if (crossGroup) {
    throw new Error(
      `Refused before generating: a questionnaire may only point at tracks in its own catalog ` +
      `group. Host track "${host.track_name ?? host_track_id}" is ${crossGroup.host_group}, but ` +
      `target track "${target.track_name ?? target_track_id}" is ${crossGroup.target_group}. ` +
      `Retag one of them, or host the questionnaire on a track in the target's group.`
    );
  }

  // 3. Generate the atom from the target track's name + description (the spec).
  //    Prompt + output schema (+ optional params) come from the DB row.
  const promptRow = await loadQuestionnairePromptRow();
  const instructions = promptRow.system_message;
  const avoid = await loadPromptBanInstruction();   // error-severity voice-lint bans
  const userPrompt =
    `Target track name: ${target.track_name}\n` +
    `Target track description:\n${target.description}\n\n` +
    `Child age (months) this questionnaire surfaces at: ${age_months}\n` +
    (topic ? `Theme: ${topic}\n` : "") +
    (avoid ? `\nAvoid: ${avoid}\n` : "") +
    `\nWrite the questionnaire that screens for this track.`;

  const llmStart = Date.now();
  const {
    atom,
    validated: { realMax },
    model,
    raw,
    attempts,
  } = await generateAtom<GenAtom, { realMax: number }>({
    instructions,
    userPrompt,
    provider,
    responseSchema: promptRow.output_schema,
    validate:       validateAtom,
    model:          promptRow.model ?? undefined,
    temperature:    promptRow.temperature ?? undefined,
    maxTokens:      promptRow.max_tokens ?? undefined,
  });

  // 4–6. ONE TRANSACTION: the questionnaire root, every question with its answers, and the
  // routing rule. PostgREST runs one transaction PER REQUEST, so the old four-insert sequence
  // was four transactions and a failure at any point left the earlier rows behind — which is
  // exactly what happened on 2026-11-30 (a questionnaire + 1 question + 4 answers with no rule).
  // `create_questionnaire_atom` (migration 132) does the lot in one transaction, so the group
  // guard — or any other refusal — rolls the whole atom back. Same reasoning as
  // set_lesson_published (068): supabase-js has no cross-statement transaction, so one SQL
  // function is the only way.
  const atomPayload = {
    questionnaire: {
      questionnaire_name: atom.questionnaire_name,
      description:        atom.intro_text,
      track_id:          host_track_id,   // HOST track — placement/visibility
      priority:          target.priority ?? QUESTIONNAIRE_DEFAULT_PRIORITY, // COPIED from TARGET track; never NULL
      topic_id:          topic_id ?? null,
      kind:              "diagnostic",    // generation produces diagnostics only; check-in authoring is a later slice
      is_published:      false,           // draft; publishing is the human approve
      age:               age_months,      // single age gate (months)
      onboarding_text:   atom.intro_text,
      onboarding_image:  DEFAULT_ONBOARDING_IMAGE,
      with_quiz:         false,
      milestone_id:      milestone_id ?? null,  // born mapped (slice 3) or unsuppressible
    },
    questions: atom.questions.map((question) => ({
      question_text: question.question_text,
      type:          "Single Selection",
      answer_status: "pending",   // publish-time approval flips this to 'approved'
      answers: question.answers.map((a) => ({ answer_text: a.answer_text, score: a.score })),
    })),
    // The routing rule — total score in [threshold .. real_max] → ADD the TARGET track. Both
    // bounds are grounded in the actual generated answer values; no sentinel ceiling. A single
    // add band: scores below the threshold add no track (no rule), which is correct — we never
    // fabricate a remove rule.
    response: {
      track_id:        target_track_id,   // TARGET track — what answering activates
      tag_id:          null,
      add:             true,
      score_min_range: atom.add_threshold,
      score_max_range: realMax,
    },
  };

  const logNotes = `provider=${provider}, attempts=${attempts}, real_max=${realMax}, add_threshold=${atom.add_threshold}, target_track_id=${target_track_id}, age_months=${age_months}`;
  const { data: written, error: atomErr } = await db.rpc("create_questionnaire_atom", {
    p_payload: atomPayload as never,
  });
  if (atomErr || !written) {
    // The model was called and paid for, so the call is logged even though nothing was
    // written — with a NULL entity, per the logging rules (there is no entity to point at).
    await logAiCall({
      correlationId,
      operation:         "questionnaire_generate",
      prompt:            formatLlmPrompt(instructions, userPrompt),
      response:          raw,
      model,
      latencyMs:         Date.now() - llmStart,
      relatedEntityType: null,
      relatedEntityId:   null,
      notes:             `${logNotes}, WRITE REFUSED: ${atomErr?.message ?? "no result"}`,
    });
    throw new Error(`Failed to write the questionnaire atom: ${atomErr?.message ?? "no result"}`);
  }

  const result = written as {
    questionnaire_id: string;
    response_rule_id: string;
    questions_written: number;
    answers_written: number;
  };
  const questionnaireId = result.questionnaire_id;
  const questionsWritten = result.questions_written;
  const answersWritten = result.answers_written;

  // Provenance — real model now; logged after the rows exist so related_entity_id
  // can carry the questionnaire. Shared correlation_id across the atom.
  await logAiCall({
    correlationId,
    operation:         "questionnaire_generate",
    prompt:            formatLlmPrompt(instructions, userPrompt),
    response:          raw,
    model,
    latencyMs:         Date.now() - llmStart,
    relatedEntityType: "questionnaire",
    relatedEntityId:   questionnaireId,
    notes:             logNotes,
  });

  return {
    questionnaire_id:  questionnaireId,
    is_published:      false,
    host_track_id,
    target_track_id,
    priority:          target.priority ?? QUESTIONNAIRE_DEFAULT_PRIORITY,
    age_months,
    milestone_id:      milestone_id ?? null,
    questions_written: questionsWritten,
    answers_written:   answersWritten,
    response_rule_id:  result.response_rule_id,
    add_threshold:     atom.add_threshold,
    real_max:          realMax,
    score_range:       { min: atom.add_threshold, max: realMax },
    provider,
    model,
    attempts,
    correlation_id:    correlationId,
  };
}

// ---------------------------------------------------------------------------
// CHECK-IN — kind='checkin', per-answer actions, NO response rule.
//
// WHAT IS DIFFERENT, and why each difference exists:
//   • NO questionnaire_response rule. A check-in has no score (the app writes 0) and no
//     bands; its routing is `questionnaire_answer_actions`, read by the check-in arm of
//     questionnaire_responses_tracks with `add = true` hardcoded (migrations 048/049).
//   • ALLOW-LISTS, not a spec track. The scored path generates against ONE target track's
//     description. A check-in may point at several tracks, tags and a milestone, so the
//     supplied ids (already resolved and group-checked) are handed to the model as the only
//     things it may act on, and the validator refuses anything else.
//   • MILESTONE AGREEMENT. Suppression reads `questionnaire.milestone_id` and NEVER the
//     action's (rebuildMlp.ts:69-71, :119-122). A check-in that records a fact without being
//     mapped itself writes the fact and then asks forever. So the questionnaire is stamped
//     with exactly the milestone its answers record, and the two disagreeing is a refusal
//     rather than a silent asymmetry.
//   • SCORES ARE EXPLICIT ZEROS and there is NO repeat_after_days anywhere: no recurrence in
//     v1 (Mark, 2026-12-01), so the check-in is one-shot until someone authors an interval.
//   • SINGLE CHOICE ONLY. questionnaire_questions.type is written as the existing check-in
//     convention — see CHECKIN_QUESTION_TYPE in src/lib/checkinAtom.ts.
// ---------------------------------------------------------------------------

type TrackSpec = { id: string; track_name: string | null; description: string | null };
type TagSpec = { id: string; tag_name: string | null; tag_description: string | null };
type MilestoneSpec = { id: string; name: string; label: string | null };

async function generateCheckinQuestionnaire(job: Job): Promise<unknown> {
  const input = job.input as CheckinInput;
  const { host_track_id, age_months, points, topic_id, author_instructions } = input;
  if (!host_track_id) throw new Error("input.host_track_id is required");
  if (age_months === undefined || age_months === null) throw new Error("input.age_months is required");

  const targetIds = [...new Set(input.target_track_ids ?? [])];
  const tagIds = [...new Set(input.tag_ids ?? [])];
  const milestoneId = input.milestone_id ?? null;

  // SECOND LINE OF DEFENCE — the same precondition POST /jobs ran, re-run here for a job row
  // created any other way. Calling the precondition itself rather than restating its rules is
  // deliberate: the two depths cannot drift apart, and the refusal text stays identical.
  const pre = await checkJobPrecondition("generate_questionnaire", job.input as Record<string, unknown>);
  if (!pre.ok) throw new Error(`Refused before generating: ${pre.message}`);

  const correlationId = randomUUID();
  const provider = resolveProvider();

  // 1. The host track (placement) and the allow-listed targets, with their descriptions —
  //    those descriptions are what lets the model attach the right track to the right answer.
  const { data: hostRow, error: hErr } = await db
    .from("tracks").select("id, track_name, test_group, priority").eq("id", host_track_id).single();
  if (hErr || !hostRow) {
    throw new Error(`Host track not found: ${host_track_id} (${hErr?.message ?? "no row"})`);
  }

  let targets: TrackSpec[] = [];
  if (targetIds.length > 0) {
    const { data, error } = await db
      .from("tracks").select("id, track_name, description").in("id", targetIds);
    if (error) throw new Error(`Failed to load target tracks: ${error.message}`);
    targets = (data ?? []) as TrackSpec[];
    const missing = targetIds.filter((id) => !targets.some((t) => t.id === id));
    if (missing.length > 0) throw new Error(`These target_track_ids are not tracks: ${missing.join(", ")}`);
  }

  let tags: TagSpec[] = [];
  if (tagIds.length > 0) {
    const { data, error } = await db
      .from("tags").select("id, tag_name, tag_description").in("id", tagIds);
    if (error) throw new Error(`Failed to load tags: ${error.message}`);
    tags = (data ?? []) as TagSpec[];
    const missing = tagIds.filter((id) => !tags.some((t) => t.id === id));
    if (missing.length > 0) throw new Error(`These tag_ids are not tags: ${missing.join(", ")}`);
  }

  let milestone: MilestoneSpec | null = null;
  if (milestoneId) {
    const { data, error } = await db
      .from("milestones").select("id, name, label").eq("id", milestoneId).maybeSingle();
    if (error) throw new Error(`Failed to validate milestone_id: ${error.message}`);
    if (!data) throw new Error(`input.milestone_id ${milestoneId} does not resolve to a real milestones row`);
    milestone = data as MilestoneSpec;
  }

  // 2. The prompt — DB-composed, its own row, same permissive responseSchema form so the
  //    writer can still be gemini.
  const promptRow = await loadQuestionnairePromptRow("questionnaire_checkin");
  const instructions = promptRow.system_message;
  const avoid = await loadPromptBanInstruction();

  // The allow-lists go in the prompt AS THE ONLY THINGS IT MAY ACT ON, with their ids, so the
  // model emits ids rather than names and the validator can check them literally.
  const trackLines = targets
    .map((t) => `  - track_id ${t.id} — "${t.track_name}": ${(t.description ?? "(no description)").trim()}`)
    .join("\n");
  const tagLines = tags
    .map((t) => `  - tag_id ${t.id} — "${t.tag_name}": ${(t.tag_description ?? "(no description)").trim()}`)
    .join("\n");

  const userPrompt =
    `Host track: "${hostRow.track_name}" (where this check-in appears)\n` +
    `Child age (months) this check-in surfaces at: ${age_months}\n\n` +
    (targets.length > 0
      ? `TRACKS you may add (add_track), and nothing else:\n${trackLines}\n\n`
      : "TRACKS you may add: none.\n\n") +
    (tags.length > 0 ? `TAGS you may add (add_tag), and nothing else:\n${tagLines}\n\n` : "TAGS you may add: none.\n\n") +
    (milestone
      ? `MILESTONE you may record (record_milestone), and nothing else:\n` +
        `  - milestone_id ${milestone.id} — "${milestone.label ?? milestone.name}"\n` +
        `  It may ONLY sit on an answer whose stance is "affirmative" (the parent is telling ` +
        `you the child has reached it). At least one answer MUST record it.\n\n`
      : "MILESTONE you may record: none. Do not emit record_milestone.\n\n") +
    (author_instructions?.trim() ? `Author instructions: ${author_instructions.trim()}\n\n` : "") +
    (avoid ? `Avoid: ${avoid}\n\n` : "") +
    `Write the check-in.`;

  const llmStart = Date.now();
  const allow: CheckinAllow = { track_ids: targetIds, tag_ids: tagIds, milestone_id: milestoneId };
  const {
    atom,
    validated: summary,
    model,
    raw,
    attempts,
  } = await generateAtom<CheckinGenAtom, CheckinAtomSummary>({
    instructions,
    userPrompt,
    provider,
    responseSchema: promptRow.output_schema,
    validate:       (a) => validateCheckinAtom(a, allow),
    model:          promptRow.model ?? undefined,
    temperature:    promptRow.temperature ?? undefined,
    maxTokens:      promptRow.max_tokens ?? undefined,
  });

  // MILESTONE AGREEMENT — the other half of the check in validateCheckinAtom. The validator
  // guarantees the recorded milestone IS the supplied one, so this can only fire on a bug in
  // this handler; it is cheap, and the failure it would catch (a mapped-to-nothing check-in,
  // or a fact-recording check-in that never retires) is silent and permanent.
  if (summary.milestone_recorded !== milestoneId) {
    throw new Error(
      `Refusing the atom: it records milestone ${summary.milestone_recorded ?? "(none)"} but the ` +
      `questionnaire would be mapped to ${milestoneId ?? "(none)"} — suppression reads the ` +
      `questionnaire's mapping, so the two must be the same milestone.`
    );
  }

  const atomPayload = buildCheckinAtomPayload(atom, summary, {
    host_track_id,
    priority:         hostRow.priority ?? QUESTIONNAIRE_DEFAULT_PRIORITY,
    age_months,
    points:           points ?? CHECKIN_DEFAULT_POINTS,
    topic_id:         topic_id ?? null,
    onboarding_image: DEFAULT_ONBOARDING_IMAGE,
  });

  const logNotes =
    `type=checkin, provider=${provider}, attempts=${attempts}, host_track_id=${host_track_id}, ` +
    `age_months=${age_months}, targets=${targetIds.length}, tags=${tagIds.length}, ` +
    `milestone_id=${milestoneId ?? "none"}, actions=${summary.actions}`;

  const { data: written, error: atomErr } = await db.rpc("create_questionnaire_atom", {
    p_payload: atomPayload as never,
  });
  if (atomErr || !written) {
    await logAiCall({
      correlationId,
      operation:         "questionnaire_generate",
      prompt:            formatLlmPrompt(instructions, userPrompt),
      response:          raw,
      model,
      latencyMs:         Date.now() - llmStart,
      relatedEntityType: null,
      relatedEntityId:   null,
      notes:             `${logNotes}, WRITE REFUSED: ${atomErr?.message ?? "no result"}`,
    });
    throw new Error(`Failed to write the check-in atom: ${atomErr?.message ?? "no result"}`);
  }

  const result = written as {
    questionnaire_id: string;
    response_rule_id: string | null;
    questions_written: number;
    answers_written: number;
    actions_written?: number;
  };

  await logAiCall({
    correlationId,
    operation:         "questionnaire_generate",
    prompt:            formatLlmPrompt(instructions, userPrompt),
    response:          raw,
    model,
    latencyMs:         Date.now() - llmStart,
    relatedEntityType: "questionnaire",
    relatedEntityId:   result.questionnaire_id,
    notes:             logNotes,
  });

  return {
    kind:              "checkin",
    questionnaire_id:  result.questionnaire_id,
    is_published:      false,
    host_track_id,
    target_track_ids:  targetIds,
    tag_ids:           tagIds,
    milestone_id:      summary.milestone_recorded,
    age_months,
    points:            points ?? CHECKIN_DEFAULT_POINTS,
    priority:          hostRow.priority ?? QUESTIONNAIRE_DEFAULT_PRIORITY,
    questions_written: result.questions_written,
    answers_written:   result.answers_written,
    actions_written:   result.actions_written ?? summary.actions,
    actions_by_type:   summary.actions_by_type,
    response_rule_id:  null,          // a check-in has no routing rule, by construction
    provider,
    model,
    attempts,
    correlation_id:    correlationId,
  };
}
