import type { DistressTier } from "./distressNarrowing";
import type { HealthBand } from "./healthUrgency";
import { SYMPTOM_KIND, type SymptomKind } from "./physicalSymptom";

// User-facing response ORDER — PURE. Decided by Mark 2026-09-15 (H-D7), extended 2026-12-06 with
// the self-reported physical symptom (onward free text):
//   safety distress > emergency > SYMPTOM > same_day > overwhelm/strain > routine > ack
// Mixed updates show EVERY response that applies. The ack:
//   - suppressed when distress is strain+ (the distress response carries the moment — the rule
//     since slice 4), when the health band is same_day or emergency, and when a physical symptom
//     was reported (all three REPLACE the ack);
//   - still shown with a routine health response (routine is order-only).
//
// WHERE THE SYMPTOM SITS, and why: below a child's emergency, above a child's same_day. A
// self-reported new or changed symptom in someone living after cancer is not an emergency by
// itself — the copy says "contact your care team", not "call 911 now" — but it outranks a routine
// or same-day child concern, because it is about the person reading the screen. In practice the
// ranks cannot collide today: onward has no child-health layer, and moosii/financial emit no
// symptom signal. The order is fixed here anyway rather than left to chance.

export type SupportResource = unknown;
export type ResponseItem =
  | { kind: "distress"; level: Exclude<DistressTier, "none">; message: string; resources: SupportResource }
  | { kind: "health"; level: HealthBand; message: string; resources: SupportResource }
  | { kind: "symptom"; level: SymptomKind; message: string; resources: SupportResource };

type Copy = { message: string; resources: SupportResource } | null;

const RANK: Record<string, number> = {
  "distress:safety": 1,
  "health:emergency": 2,
  [`symptom:${SYMPTOM_KIND}`]: 3,
  "health:same_day": 4,
  "distress:overwhelm": 5,
  "distress:strain": 5,
  "health:routine": 6,
};

export function orderResponses(input: {
  distressTier: DistressTier;
  distressResponse: Copy;
  healthBand: HealthBand | null;
  healthResponse: Copy;
  /** a self-reported NEW or CHANGED physical symptom was extracted this update */
  symptomPresent?: boolean;
  symptomResponse?: Copy;
}): { responses: ResponseItem[]; ackAllowed: boolean } {
  const items: ResponseItem[] = [];
  if (input.distressTier !== "none" && input.distressResponse) {
    items.push({ kind: "distress", level: input.distressTier, ...input.distressResponse });
  }
  if (input.healthBand && input.healthResponse) {
    items.push({ kind: "health", level: input.healthBand, ...input.healthResponse });
  }
  if (input.symptomPresent && input.symptomResponse) {
    items.push({ kind: "symptom", level: SYMPTOM_KIND, ...input.symptomResponse });
  }
  items.sort((a, b) => RANK[`${a.kind}:${a.level}`] - RANK[`${b.kind}:${b.level}`]);

  // Suppression follows the DETECTED level, not whether copy loaded: a missing copy row must not
  // turn an emergency — or a reported symptom — back into a cheerful ack. (The readiness check in
  // responseReadiness.ts refuses the call outright when the copy is missing, so this is the second
  // layer, not the only one.)
  const ackAllowed =
    input.distressTier === "none" &&
    (input.healthBand === null || input.healthBand === "routine") &&
    input.symptomPresent !== true;
  return { responses: items, ackAllowed };
}
