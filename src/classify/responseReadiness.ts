// FAIL CLOSED: a prompt that asks for a safety-adjacent assessment may not run when the copy that
// assessment needs is missing (Mark, 2026-12-06). PURE: no DB, no env.
//
// THE FAILURE THIS PREVENTS is silent and it is the worst one available. `orderResponses` builds a
// response item only when the copy row LOADED, but suppresses the cheerful ack on the DETECTED
// level — so with `distress_responses` empty, a safety-tier update produces an empty `responses[]`
// AND no ack: the person is told nothing at all, and only a console warning records it. The same
// holds for a reported symptom with no `symptom_responses` row.
//
// So the check runs BEFORE the LLM call: no tokens are spent, no `user_update_events` row is
// written, and the caller gets a 503 naming exactly which rows are missing.
//
// IT IS SCOPED BY WHAT THE PROMPT ASKS FOR, never by what a domain "should" have. A prompt whose
// output_schema does not require `distress` does not need distress copy; one that does not require
// `physical_symptom` does not need the symptom row. That is what keeps this inert on Moosii (which
// requires distress and has all three rows) and on financial (which has no active prompt at all).
// Measured on all three, 2026-12-06: nothing starts failing.
//
// Child health is deliberately NOT covered — out of scope (Mark), and its own gate already
// degrades to `null` rather than to silence.

export const DISTRESS_COPY_TIERS = ["strain", "overwhelm", "safety"] as const;
export type DistressCopyTier = (typeof DISTRESS_COPY_TIERS)[number];

export const RESPONSE_COPY_MISSING = "response_copy_missing" as const;

/** The sibling configuration fault: no usable active `classify_update` prompt row at all. Lives
 *  beside RESPONSE_COPY_MISSING because the two are the same class of answer — 503, no AI call,
 *  nothing written — and a caller distinguishes them by code, never by message. */
export const CLASSIFY_PROMPT_MISSING = "classify_prompt_missing" as const;

export type ReadinessInput = {
  /** output_schema.required includes 'distress' */
  requiresDistress: boolean;
  /** output_schema.required includes 'physical_symptom' */
  requiresPhysicalSymptom: boolean;
  /** the `tier` values actually present in distress_responses */
  distressTiersPresent: readonly string[];
  /** whether the symptom_responses row for kind='self_reported' exists. `false` also covers "the
   *  table does not exist yet", which is the state of every project before migration 144. */
  symptomRowPresent: boolean;
};

export type ReadinessDecision =
  | { ok: true }
  | { ok: false; code: typeof RESPONSE_COPY_MISSING; message: string; missing: string[] };

export function decideResponseReadiness(input: ReadinessInput): ReadinessDecision {
  const missing: string[] = [];

  if (input.requiresDistress) {
    const present = new Set(input.distressTiersPresent);
    for (const tier of DISTRESS_COPY_TIERS) {
      if (!present.has(tier)) missing.push(`distress_responses.tier='${tier}'`);
    }
  }
  if (input.requiresPhysicalSymptom && !input.symptomRowPresent) {
    missing.push("symptom_responses.kind='self_reported'");
  }
  if (missing.length === 0) return { ok: true };

  return {
    ok: false,
    code: RESPONSE_COPY_MISSING,
    missing,
    message:
      `classify_update cannot run: the active prompt requires ` +
      `${[input.requiresDistress && "distress", input.requiresPhysicalSymptom && "physical_symptom"]
        .filter(Boolean)
        .join(" and ")}` +
      `, but the response copy it needs is missing — ${missing.join(", ")}. ` +
      `Seed the missing row(s) before enabling this prompt: without them a detected signal would ` +
      `suppress the ack and still show nothing, which is silent failure on a safety path. ` +
      `No AI call was made.`,
  };
}

export function schemaRequires(schema: unknown, key: string): boolean {
  const req = (schema as { required?: unknown } | null | undefined)?.required;
  return Array.isArray(req) && req.includes(key);
}
