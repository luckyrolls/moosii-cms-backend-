import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  domainHasChildModel,
  decideChildScope,
  milestoneFactsAllowed,
  updateLabelFor,
  type ChildScopeDecision,
} from "../childModel";

// Slice B: child_id optional on POST /classify-update (docs/FINDINGS-onward-freetext.md §1).
// This module imports ../childModel ONLY. It must never import ../domain or ../supabase, which
// process.exit AT IMPORT and would kill the runner — the same split as domainCheck/domain and
// demoModeCheck/demoMode.

const SRC = readFileSync(join(__dirname, "../../routes/classifyUpdate.ts"), "utf8");

function err(d: ChildScopeDecision): { status: number; code: string; message: string } {
  assert.equal(d.ok, false, "expected a refusal");
  if (d.ok) throw new Error("unreachable");
  return { status: d.status, code: d.code, message: d.message };
}

test("only moosii has a child in its data model", () => {
  assert.equal(domainHasChildModel("moosii"), true);
  assert.equal(domainHasChildModel("financial"), false);
  assert.equal(domainHasChildModel("onward"), false);
});

// ---- MOOSII: byte-identical to the behaviour before this slice ------------------------------

test("moosii: a missing child_id is still 400 invalid_request with the SAME message", () => {
  // The exact status, code and string the route returned before Slice B — a client parsing the
  // message (the CMS console does) must see no change.
  for (const childId of [undefined, null, "", "   ", 42, {}, [], true]) {
    const d = decideChildScope({ domain: "moosii", childId });
    assert.deepEqual(err(d), { status: 400, code: "invalid_request", message: "child_id is required" },
      `childId=${JSON.stringify(childId)}`);
  }
});

test("moosii: a supplied child_id is accepted and trimmed", () => {
  const d = decideChildScope({ domain: "moosii", childId: "  11111111-2222-4333-8444-555555555555  " });
  assert.deepEqual(d, { ok: true, child_id: "11111111-2222-4333-8444-555555555555" });
});

// ---- financial / onward: no child, and no child_id accepted ---------------------------------

test("financial and onward: omitting child_id is OK and the call scopes to the user alone", () => {
  for (const domain of ["financial", "onward"] as const) {
    for (const childId of [undefined, null, "", "   "]) {
      assert.deepEqual(decideChildScope({ domain, childId }), { ok: true, child_id: null },
        `${domain} childId=${JSON.stringify(childId)}`);
    }
  }
});

test("financial and onward: SUPPLYING a child_id is refused, not ignored", () => {
  for (const domain of ["financial", "onward"] as const) {
    const d = err(decideChildScope({ domain, childId: "11111111-2222-4333-8444-555555555555" }));
    assert.equal(d.status, 400);
    assert.equal(d.code, "invalid_request");
    assert.match(d.message, /child_id is not accepted/);
    assert.match(d.message, new RegExp(domain), "the message must name the deployment");
  }
});

// ---- the no-child => no milestone rows chain ------------------------------------------------

test("milestoneFactsAllowed: a child is required, and only a non-empty string counts", () => {
  assert.equal(milestoneFactsAllowed(null), false);
  assert.equal(milestoneFactsAllowed(undefined), false);
  assert.equal(milestoneFactsAllowed(""), false);
  assert.equal(milestoneFactsAllowed("11111111-2222-4333-8444-555555555555"), true);
});

test("the no-child path cannot write a milestone row: the chain, link by link", () => {
  // LINK 1 — the decision: no child on a childless domain.
  const scope = decideChildScope({ domain: "onward", childId: undefined });
  assert.deepEqual(scope, { ok: true, child_id: null });
  const childId = scope.ok ? scope.child_id : "unreachable";

  // LINK 2 — the gate: resolveMilestoneFacts is not even reached, so the list is [].
  assert.equal(milestoneFactsAllowed(childId), false);

  // LINK 3 — the wiring: that gate is the ONLY thing standing in front of the ONLY call to
  // resolveMilestoneFacts in the classify-update path, and its result is the ONLY thing passed as
  // p_milestones. A later edit that reorders or drops the gate fails here.
  const resolveCalls = SRC.match(/resolveMilestoneFacts\(/g) ?? [];
  assert.equal(resolveCalls.length, 1, `expected ONE resolveMilestoneFacts call, found ${resolveCalls.length}`);
  assert.ok(
    SRC.includes("signals.length > 0 && milestoneFactsAllowed(child_id)"),
    "the milestone resolution must be gated on milestoneFactsAllowed(child_id)",
  );
  assert.ok(SRC.includes("p_milestones: milestoneFacts"), "p_milestones must be the gated list");
  const applyCalls = SRC.match(/rpc\("apply_classification"/g) ?? [];
  assert.equal(applyCalls.length, 1, "apply_classification must have exactly one call site");
  assert.ok(
    !/from\("child_milestones"\)/.test(SRC),
    "classify-update must never write child_milestones directly — only through apply_classification",
  );

  // LINK 4 — the SQL: with p_milestones = [], the one statement that touches p_child_id selects
  // zero rows, so a NULL child never reaches child_milestones.child_id (which is NOT NULL).
  const m021 = readFileSync(
    join(__dirname, "../../../migrations/021_apply_classification_return_milestone_names.sql"),
    "utf8",
  );
  const inserts = m021.match(/INSERT INTO child_milestones/g) ?? [];
  assert.equal(inserts.length, 1, "021 must touch child_milestones in exactly one statement");
  assert.ok(
    /INSERT INTO child_milestones[\s\S]{0,400}?FROM jsonb_array_elements\(p_milestones\)/.test(m021),
    "that insert must be driven by jsonb_array_elements(p_milestones), so an empty list inserts nothing",
  );
  const childIdUses = m021.match(/p_child_id/g) ?? [];
  // the argument declaration + the one SELECT
  assert.equal(childIdUses.length, 2, `p_child_id should appear twice in 021, found ${childIdUses.length}`);
});

// ---- the route wiring for the rest of the slice ----------------------------------------------

test("both caller modes go through decideChildScope, and the ownership check survives", () => {
  const decisions = SRC.match(/decideChildScope\(\{ domain: DOMAIN, childId \}\)/g) ?? [];
  assert.equal(decisions.length, 2, "console mode and app mode must each call decideChildScope");
  // The old unconditional 400s are gone...
  assert.ok(
    !SRC.includes('message: "child_id is required"'),
    "the route must not hardcode the child_id 400 any more — childModel owns it",
  );
  // ...and the ownership check still runs, now only when a child was named.
  assert.ok(SRC.includes("if (scoped.child_id) {"), "ownership must be checked when a child IS supplied");
  assert.ok(
    SRC.includes('.eq("id", scoped.child_id).eq("parent_id", userId)'),
    "the children.parent_id ownership check must be unchanged",
  );
  assert.ok(
    SRC.includes('message: "child does not belong to the authenticated user"'),
    "the 403 for a child that is not the caller's must be unchanged",
  );
});

test("child age is simply unknown without a child — no query, no warning", () => {
  assert.ok(
    SRC.includes("async function loadChildAgeMonths(childId: string | null)"),
    "loadChildAgeMonths must accept null",
  );
  assert.ok(
    /if \(!childId\) return null;/.test(SRC),
    "a null child must short-circuit before the children query (a miss would log a false warning)",
  );
});

// ---- the user-prompt label (2026-12-06) -----------------------------------------------------

test("MOOSII'S LABEL IS PINNED: exactly \"PARENT UPDATE\", byte for byte", () => {
  // The live classify_update prompt has been tuned against this exact wording. Changing it would
  // silently change behaviour on the live catalogue, so this test exists to make that impossible
  // to do by accident. If you are here because this failed, you did not mean to.
  const label = updateLabelFor("moosii");
  assert.equal(label, "PARENT UPDATE");
  assert.equal(label.length, 13);
  assert.equal(JSON.stringify(label), '"PARENT UPDATE"');
});

test("domains with no child model get the neutral label", () => {
  assert.equal(updateLabelFor("financial"), "UPDATE");
  assert.equal(updateLabelFor("onward"), "UPDATE");
  // the label follows the child model, so the two can never disagree
  for (const d of ["moosii", "financial", "onward"] as const) {
    assert.equal(updateLabelFor(d) === "PARENT UPDATE", domainHasChildModel(d), d);
  }
});

test("the route builds the label from the domain, never from a literal", () => {
  assert.ok(SRC.includes("${updateLabelFor(DOMAIN)}:"), "the user prompt must use the helper");
  assert.ok(
    !SRC.includes("PARENT UPDATE"),
    "the route must not hardcode PARENT UPDATE any more — childModel owns the label",
  );
});
