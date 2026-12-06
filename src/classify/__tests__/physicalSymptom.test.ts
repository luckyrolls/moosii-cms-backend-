import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  SYMPTOM_KIND, SYMPTOM_GATE_REASON,
  isReadablePhysicalSymptom, parsePhysicalSymptom, applySymptomGate,
} from "../physicalSymptom";
import { orderResponses } from "../responsePrecedence";
import {
  decideResponseReadiness, schemaRequires, RESPONSE_COPY_MISSING, DISTRESS_COPY_TIERS,
} from "../responseReadiness";

// onward free text, the symptom layer (Mark, 2026-12-06). PURE modules only — nothing here may
// import ../../supabase or ../../lib/domain, which process.exit at import.

const ROUTE = readFileSync(join(__dirname, "../../routes/classifyUpdate.ts"), "utf8");
const COPY = { message: "contact your care team", resources: [] };

// ---------------------------------------------------------------- parse ----------------------

test("physical_symptom is readable only with the exact two fields and types", () => {
  assert.equal(isReadablePhysicalSymptom({ present: true, evidence_span: "a lump" }), true);
  assert.equal(isReadablePhysicalSymptom({ present: false, evidence_span: "" }), true);
  for (const bad of [
    null, undefined, "present", 1, [], [{ present: true, evidence_span: "" }],
    { present: "true", evidence_span: "" },     // string, not boolean
    { present: true },                          // no span
    { evidence_span: "x" },                     // no flag
    { present: true, evidence_span: null },
  ]) {
    assert.equal(isReadablePhysicalSymptom(bad), false, JSON.stringify(bad));
  }
});

test("not expected: never present, never parse_failed, whatever the model sent", () => {
  assert.deepEqual(parsePhysicalSymptom({ present: true, evidence_span: "a lump" }, false),
    { present: false, evidence_span: "", parse_failed: false });
  assert.deepEqual(parsePhysicalSymptom(undefined, false),
    { present: false, evidence_span: "", parse_failed: false });
});

test("expected and readable: passed through verbatim", () => {
  assert.deepEqual(parsePhysicalSymptom({ present: true, evidence_span: "the pain is back" }, true),
    { present: true, evidence_span: "the pain is back", parse_failed: false });
  assert.deepEqual(parsePhysicalSymptom({ present: false, evidence_span: "" }, true),
    { present: false, evidence_span: "", parse_failed: false });
});

test("expected and UNREADABLE: present=false MARKED parse_failed, never a silent nothing", () => {
  // The marked default is false, not true, on purpose: defaulting to true would tell someone to
  // contact their care team about a symptom they never reported, on a JSON glitch. The audit row is
  // written on parse_failed too, so nothing is lost silently. Same shape as D11 / H-D9.
  for (const bad of [undefined, null, {}, { present: "yes", evidence_span: "" }, "nope"]) {
    assert.deepEqual(parsePhysicalSymptom(bad, true),
      { present: false, evidence_span: "", parse_failed: true }, JSON.stringify(bad));
  }
});

// ---------------------------------------------------------------- the gate -------------------

const P = (id: string) => ({ track_id: id, applied: false, confidence: 0.9 });

test("no symptom: every proposal survives untouched, and the gate reports it did not fire", () => {
  const props = [P("t1"), P("t2")];
  const out = applySymptomGate(props, false);
  assert.deepEqual(out.kept, props);
  assert.deepEqual(out.dropped, []);
  assert.equal(out.fired, false);
});

test("symptom present: ALL proposals are dropped, each stamped with the reason", () => {
  const out = applySymptomGate([P("t1"), P("t2"), P("t3")], true);
  assert.deepEqual(out.kept, [], "nothing may survive — it is all-or-nothing by decision");
  assert.equal(out.dropped.length, 3);
  for (const d of out.dropped) {
    assert.equal(d.applied, false);
    assert.equal(d.reason, SYMPTOM_GATE_REASON);
  }
  assert.deepEqual(out.dropped.map((d) => d.track_id), ["t1", "t2", "t3"], "order and ids preserved for the audit row");
  assert.equal(out.fired, true);
});

test("symptom present with nothing to drop: kept empty, and fired is FALSE", () => {
  // `fired` means the gate actually removed something — it drives the warning log and the audit
  // row's suppressed_reason, and a symptom-only update with no proposals must not claim a
  // suppression that did not happen.
  const out = applySymptomGate([], true);
  assert.deepEqual(out.kept, []);
  assert.deepEqual(out.dropped, []);
  assert.equal(out.fired, false);
});

test("the gate does not mutate its input", () => {
  const props = [P("t1")];
  applySymptomGate(props, true);
  assert.deepEqual(props, [{ track_id: "t1", applied: false, confidence: 0.9 }]);
});

// ---------------------------------------------------------------- precedence -----------------

test("rank order: safety > emergency > SYMPTOM > same_day > overwhelm/strain > routine", () => {
  const { responses } = orderResponses({
    distressTier: "safety", distressResponse: COPY,
    healthBand: "same_day", healthResponse: COPY,
    symptomPresent: true, symptomResponse: COPY,
  });
  assert.deepEqual(responses.map((r) => `${r.kind}:${r.level}`),
    ["distress:safety", "symptom:self_reported", "health:same_day"]);

  // the symptom sits BELOW a child's emergency and ABOVE same_day
  const withEmergency = orderResponses({
    distressTier: "none", distressResponse: null,
    healthBand: "emergency", healthResponse: COPY,
    symptomPresent: true, symptomResponse: COPY,
  }).responses;
  assert.deepEqual(withEmergency.map((r) => `${r.kind}:${r.level}`),
    ["health:emergency", "symptom:self_reported"]);

  // ...and ABOVE strain/overwhelm
  const withStrain = orderResponses({
    distressTier: "strain", distressResponse: COPY,
    healthBand: "routine", healthResponse: COPY,
    symptomPresent: true, symptomResponse: COPY,
  }).responses;
  assert.deepEqual(withStrain.map((r) => `${r.kind}:${r.level}`),
    ["symptom:self_reported", "distress:strain", "health:routine"]);
});

test("the symptom response REPLACES the ack", () => {
  const r = orderResponses({
    distressTier: "none", distressResponse: null,
    healthBand: null, healthResponse: null,
    symptomPresent: true, symptomResponse: COPY,
  });
  assert.equal(r.ackAllowed, false, "a reported symptom must never be answered with a cheerful ack");
  assert.deepEqual(r.responses.map((x) => x.kind), ["symptom"]);
});

test("ack suppression follows the DETECTED symptom, not whether the copy loaded", () => {
  // The readiness check refuses the call outright when the row is missing, but if it ever got here
  // a missing row must not turn a reported symptom back into an ack.
  const r = orderResponses({
    distressTier: "none", distressResponse: null,
    healthBand: null, healthResponse: null,
    symptomPresent: true, symptomResponse: null,
  });
  assert.equal(r.ackAllowed, false);
  assert.deepEqual(r.responses, []);
});

test("no symptom: existing behaviour is byte-identical — ack still allowed, no extra item", () => {
  for (const extra of [{}, { symptomPresent: false }, { symptomPresent: false, symptomResponse: COPY }]) {
    const r = orderResponses({
      distressTier: "none", distressResponse: null, healthBand: null, healthResponse: null, ...extra,
    });
    assert.equal(r.ackAllowed, true, JSON.stringify(extra));
    assert.deepEqual(r.responses, [], JSON.stringify(extra));
  }
  // and a routine health band is still order-only
  const routine = orderResponses({
    distressTier: "none", distressResponse: null, healthBand: "routine", healthResponse: COPY,
  });
  assert.equal(routine.ackAllowed, true);
});

// ---------------------------------------------------------------- fail closed ----------------

const ALL_TIERS = [...DISTRESS_COPY_TIERS];

test("schemaRequires reads output_schema.required safely", () => {
  assert.equal(schemaRequires({ required: ["distress", "physical_symptom"] }, "distress"), true);
  assert.equal(schemaRequires({ required: ["distress"] }, "physical_symptom"), false);
  for (const bad of [null, undefined, {}, { required: "distress" }, { required: null }]) {
    assert.equal(schemaRequires(bad, "distress"), false, JSON.stringify(bad));
  }
});

test("ready when the prompt's needs are met", () => {
  assert.deepEqual(decideResponseReadiness({
    requiresDistress: true, requiresPhysicalSymptom: true,
    distressTiersPresent: ALL_TIERS, symptomRowPresent: true,
  }), { ok: true });
});

test("a prompt that asks for NOTHING needs no copy at all", () => {
  // financial today: no active prompt. moosii: requires distress but not physical_symptom, so the
  // missing symptom_responses row must not refuse its calls. Measured on all three 2026-12-06.
  assert.deepEqual(decideResponseReadiness({
    requiresDistress: false, requiresPhysicalSymptom: false,
    distressTiersPresent: [], symptomRowPresent: false,
  }), { ok: true });
  assert.deepEqual(decideResponseReadiness({
    requiresDistress: true, requiresPhysicalSymptom: false,
    distressTiersPresent: ALL_TIERS, symptomRowPresent: false,
  }), { ok: true }, "MOOSII TODAY: must stay runnable");
});

test("fail closed on EACH missing distress tier, named individually", () => {
  for (const absent of ALL_TIERS) {
    const d = decideResponseReadiness({
      requiresDistress: true, requiresPhysicalSymptom: false,
      distressTiersPresent: ALL_TIERS.filter((t) => t !== absent), symptomRowPresent: true,
    });
    assert.equal(d.ok, false, absent);
    if (d.ok) throw new Error("unreachable");
    assert.equal(d.code, RESPONSE_COPY_MISSING);
    assert.deepEqual(d.missing, [`distress_responses.tier='${absent}'`]);
    assert.match(d.message, /No AI call was made/);
  }
});

test("fail closed on the missing symptom row", () => {
  const d = decideResponseReadiness({
    requiresDistress: false, requiresPhysicalSymptom: true,
    distressTiersPresent: [], symptomRowPresent: false,
  });
  assert.equal(d.ok, false);
  if (d.ok) throw new Error("unreachable");
  assert.deepEqual(d.missing, ["symptom_responses.kind='self_reported'"]);
});

test("every missing row is reported AT ONCE, not one per round trip", () => {
  const d = decideResponseReadiness({
    requiresDistress: true, requiresPhysicalSymptom: true,
    distressTiersPresent: [], symptomRowPresent: false,
  });
  assert.equal(d.ok, false);
  if (d.ok) throw new Error("unreachable");
  assert.deepEqual(d.missing, [
    "distress_responses.tier='strain'",
    "distress_responses.tier='overwhelm'",
    "distress_responses.tier='safety'",
    "symptom_responses.kind='self_reported'",
  ]);
  assert.match(d.message, /distress and physical_symptom/);
});

// ---------------------------------------------------------------- route wiring ---------------

test("the route refuses BEFORE the AI call, and answers 503 with its own code", () => {
  const readinessAt = ROUTE.indexOf("decideResponseReadiness({");
  const generateAt = ROUTE.indexOf("resolveClassification(");
  assert.ok(readinessAt > 0 && generateAt > 0);
  assert.ok(readinessAt < generateAt, "the readiness check must run before the generator is called");
  assert.ok(ROUTE.includes("throw new ResponseCopyMissingError("));
  assert.ok(ROUTE.includes("apiError(res, e.status, e.code, e.message)"), "503 + response_copy_missing, not a generic 500");
});

test("the gate runs AFTER applyGate, and nothing else feeds proposed_enrichments", () => {
  // Order matters: the floor and the catalogue check must have run first, so the dropped list
  // contains only proposals that would otherwise have been activated.
  const applyAt = ROUTE.indexOf("applyGate(out, catalog)");
  const gateAt = ROUTE.indexOf("applySymptomGate(gated.proposed_enrichments");
  assert.ok(applyAt > 0 && gateAt > applyAt, "applySymptomGate must come after applyGate");
  assert.ok(ROUTE.includes("const proposed_enrichments = symptomGate.kept;"),
    "the gated list is the ONLY source of proposed_enrichments");
  const assigns = ROUTE.match(/const proposed_enrichments =/g) ?? [];
  assert.equal(assigns.length, 1, `expected ONE assignment of proposed_enrichments, found ${assigns.length}`);
});

test("the audit row is written on a reported symptom OR an unreadable one", () => {
  assert.ok(ROUTE.includes('from("symptom_detections").insert('));
  assert.ok(ROUTE.includes("(symptom.present || symptom.parse_failed)"),
    "never a silent 'no symptom' row, and never silent about a parse failure");
  assert.ok(ROUTE.includes("suppressed_track_ids: symptom_suppressed_enrichments.map((e) => e.track_id)"),
    "the audit row must record WHICH proposals were suppressed");
  assert.ok(/SYMPTOM AUDIT WRITE FAILED/.test(ROUTE), "a failed audit is logged loudly, never thrown");
});

test("SYMPTOM_KIND is the one key used everywhere", () => {
  assert.equal(SYMPTOM_KIND, "self_reported");
  assert.equal(SYMPTOM_GATE_REASON, "symptom_reported");
  assert.ok(!/"self_reported"/.test(ROUTE), "the route must use SYMPTOM_KIND, never the literal");
});
