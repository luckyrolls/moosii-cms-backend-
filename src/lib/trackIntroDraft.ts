// Pure pieces of the AI track-intro draft (api-contract.md §16, "AI drafting").
// The instructions themselves are DB rows (migrations 150 and onward/012), never text in this file.
import { parseIntroBody, type IntroInput } from "./trackIntros";

export const TRACK_INTRO_PROMPT_TYPE = "track_intro_draft";
export const TRACK_INTRO_BLOCK_TYPE = "track_intro";
/** Composition order. Names are immutable keys, like grounding_v1. */
export const TRACK_INTRO_BLOCK_NAMES = ["track_intro_voice_v1", "track_intro_rules_v1"] as const;

export const LESSON_TITLE_CAP = 25;
export const MAX_ATTEMPTS = 2; // the first try and one retry

export const ACTOR_JOB_TYPES = new Set(["generate_track_intro", "generate_track_intros"]);

export type JobActor = { id: string; role: string | null };

/**
 * The actor of a drafting job comes from the verified JWT and nowhere else (invariant 7): whatever
 * the client put in `requested_by` is discarded. A shared-secret caller has no user, so it returns
 * null and the route refuses; an intro must never be saved, or un-approved, by nobody.
 */
export function stampActor(
  input: Record<string, unknown>,
  user: { id: string; role: string | null } | undefined
): Record<string, unknown> | null {
  if (!user?.id) return null;
  const actor: JobActor = { id: user.id, role: user.role ?? null };
  return { ...input, requested_by: actor };
}

export function readActor(input: Record<string, unknown>): JobActor {
  const a = input.requested_by as Partial<JobActor> | undefined;
  if (!a || typeof a.id !== "string" || !a.id) {
    throw new Error("track_intro_actor_required: this job was created without a signed-in admin");
  }
  return { id: a.id, role: a.role ?? null };
}

// The written convention in the briefs is a capitalised HOLD. It is caught here, before any AI
// call, so a clinically held track never depends on a model noticing. Case-sensitive on purpose:
// "Hold your baby close" is an ordinary Moosii sentence. Other wordings are left to the model,
// which reports them in `hold_reason`.
export function briefHoldReason(description: string | null | undefined): string | null {
  const text = (description ?? "").trim();
  const held = /\bHOLD\b/.test(text) || /\bdo(?: not|n['’]t) generate (?:any )?content for this track\b/i.test(text);
  return held ? text.slice(0, 300) : null;
}

export type DraftInput = { track_name: string; description: string | null; lesson_titles: string[] };

export function draftUserPrompt(t: DraftInput, avoid: string, lastProblem: string | null): string {
  const data = JSON.stringify(
    { track_name: t.track_name, brief: t.description?.trim() ?? "", lesson_titles: t.lesson_titles.slice(0, LESSON_TITLE_CAP) },
    null,
    2
  );
  return (
    data +
    (avoid ? `\n\nAvoid: ${avoid}` : "") +
    (lastProblem ? `\n\nYour previous reply was rejected: ${lastProblem}. Reply again in the given schema.` : "")
  );
}

export type DraftReply = { kind: "hold"; reason: string } | { kind: "intro"; intro: IntroInput };

/** Throws with the reason when the reply is unusable. A hold outranks any text sent beside it. */
export function parseDraftReply(text: string, finishReason?: string): DraftReply {
  if (finishReason === "length" || finishReason === "content_filter") {
    throw new Error(`the model stopped with finish_reason="${finishReason}"`);
  }
  let raw: unknown;
  try {
    raw = JSON.parse(text);
  } catch {
    throw new Error("the reply was not valid JSON");
  }
  const hold = (raw as { hold_reason?: unknown } | null)?.hold_reason;
  if (typeof hold === "string" && hold.trim()) return { kind: "hold", reason: hold.trim().slice(0, 300) };
  const parsed = parseIntroBody(raw);
  if (!parsed.ok) throw new Error(parsed.message);
  return { kind: "intro", intro: parsed.value };
}
