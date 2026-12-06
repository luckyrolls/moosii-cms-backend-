// PHYSICAL SYMPTOM — the onward free-text layer (Mark, 2026-12-06). PURE: no DB, no env.
//
// A SELF-REPORTED NEW OR CHANGED PHYSICAL SYMPTOM IS ITS OWN SIGNAL. It is not distress, it is not
// child health (which stays off on onward), and it NEVER routes to a track. The model EXTRACTS it;
// code decides what happens. Two consequences live here:
//
//   1. the gate — when a symptom is present OR the assessment was unreadable, EVERY proposed
//      enrichment for that update is dropped;
//   2. the fixed response — one row in `symptom_responses`, keyed by `kind = 'self_reported'`.
//
// WHY THE GATE IS STRUCTURAL and not left to prompt rule 3: the hazard is a symptom being read as
// evidence that the person is frightened, and so routing them onto a worry track. That is precisely
// the inference `tracks.classifier_eligible` exists to make impossible for the two held tracks, and
// the same reasoning applies to EVERY track here — a symptom says something about a body, not about
// which support content someone needs. A prompt instruction is a request; this is a filter.

export const SYMPTOM_KIND = "self_reported" as const;
export type SymptomKind = typeof SYMPTOM_KIND;

export type RawPhysicalSymptom = { present: boolean; evidence_span: string };

export type PhysicalSymptomResult = {
  present: boolean;
  evidence_span: string;
  /** true ONLY when the prompt asked for the object and it was still unreadable after the retries.
   *  Never a silent nothing: the caller writes an audit row on `parse_failed` as well as on
   *  `present`, the same contract as `health_detections`. */
  parse_failed: boolean;
};

/** Readable = the exact two fields with the exact two types. Deliberately strict, because an
 *  unreadable object triggers a RE-ASK (resolveClassification) rather than a guess. */
export function isReadablePhysicalSymptom(raw: unknown): raw is RawPhysicalSymptom {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return false;
  const r = raw as Record<string, unknown>;
  return typeof r.present === "boolean" && typeof r.evidence_span === "string";
}

/** The marked default after the retries are exhausted: `present: false` WITH `parse_failed: true`.
 *
 *  Chosen deliberately over defaulting to `present: true`. Both directions are "fail closed" for
 *  something; this picks the right one. Defaulting to true would tell someone to contact their care
 *  team about a symptom THEY NEVER REPORTED, on nothing but a JSON glitch — a harm of its own, and
 *  the fastest way to teach people to ignore the message. Defaulting to false loses nothing
 *  silently, because the audit row is written on `parse_failed` too. It is also exactly what the two
 *  siblings do: an unreadable distress tier defaults to `none` marked `parse_failed` (D11), an
 *  unreadable `child_health` to `band: null` marked `parse_failed` (H-D9). */
export function parsePhysicalSymptom(raw: unknown, expected: boolean): PhysicalSymptomResult {
  if (!expected) return { present: false, evidence_span: "", parse_failed: false };
  if (!isReadablePhysicalSymptom(raw)) {
    return { present: false, evidence_span: "", parse_failed: true };
  }
  return { present: raw.present === true, evidence_span: raw.evidence_span, parse_failed: false };
}

/** The reasons the gate can stamp on a dropped proposal, recorded in the audit trail.
 *
 *  TWO of them, because there are two ways the symptom layer can fail to clear a track:
 *    * `symptom_reported`   — a new or changed physical symptom WAS extracted;
 *    * `symptom_unreadable` — the prompt asked for the assessment and it was still unreadable
 *      after the retries (Mark, 2026-12-06). An unreadable answer must not let a track through:
 *      we do not know whether a symptom was reported, so we cannot know the proposals are safe.
 *      This is the ONE place the unreadable case is NOT treated as "no symptom" — the marked
 *      default `present: false` governs the MESSAGE (none is shown, because telling someone to
 *      contact their care team about a symptom they never reported is its own harm), while the
 *      GATE fails closed, because dropping an enrichment costs nothing but a delay.
 */
export const SYMPTOM_GATE_REASON = "symptom_reported" as const;
export const SYMPTOM_UNREADABLE_REASON = "symptom_unreadable" as const;
export const SYMPTOM_GATE_REASONS = [SYMPTOM_GATE_REASON, SYMPTOM_UNREADABLE_REASON] as const;
export type SymptomGateReason = (typeof SYMPTOM_GATE_REASONS)[number];

/** Which reason applies, or null when the gate must not fire. A reported symptom outranks an
 *  unreadable one (unreachable through `parsePhysicalSymptom`, which never returns both, but the
 *  precedence is written down rather than left to the caller's field order). */
export function symptomGateReason(
  symptom: Pick<PhysicalSymptomResult, "present" | "parse_failed">,
): SymptomGateReason | null {
  if (symptom.present) return SYMPTOM_GATE_REASON;
  if (symptom.parse_failed) return SYMPTOM_UNREADABLE_REASON;
  return null;
}

export type GateableProposal = { track_id: string; applied: boolean; reason?: string };

export type SymptomGateOutcome<T extends GateableProposal> = {
  /** What survives. EMPTY whenever the gate fires — this is all-or-nothing by decision. */
  kept: T[];
  /** What was dropped, each carrying `applied: false` and the gate's reason, so the response and
   *  the audit row say the same thing. */
  dropped: T[];
  /** The reason the gate fired, or null when it did not. Written to
   *  `symptom_detections.suppressed_reason` — which is why it is derived HERE and never
   *  re-decided at the insert. */
  reason: SymptomGateReason | null;
  /** true when the gate actually fired AND there was something to drop. */
  fired: boolean;
};

/** Applied AFTER `applyGate` — the confidence floor and the catalogue membership check run first,
 *  so `dropped` lists only proposals that would otherwise have been activated. ALL of them go: a
 *  symptom does not tell you WHICH track is wrong, so dropping a subset would be a judgement this
 *  layer has no basis for making.
 *
 *  Takes the whole PhysicalSymptomResult, NOT a boolean: the two failing states (`present` and
 *  `parse_failed`) both close the gate but record different reasons, and a boolean parameter is
 *  exactly the collapse that let an unreadable assessment through in the first draft. */
export function applySymptomGate<T extends GateableProposal>(
  proposals: readonly T[],
  symptom: Pick<PhysicalSymptomResult, "present" | "parse_failed">,
): SymptomGateOutcome<T> {
  const reason = symptomGateReason(symptom);
  if (reason === null) return { kept: [...proposals], dropped: [], reason: null, fired: false };
  const dropped = proposals.map((p) => ({ ...p, applied: false, reason }));
  return { kept: [], dropped, reason, fired: dropped.length > 0 };
}
