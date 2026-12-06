// The demo-mode boot gate (onward/005) and the `demo_mode` field on GET /version.
// The PURE decision (`demoModeCheck.ts`) plus two source-level wiring guards on index.ts.
// It must not import `demoMode.ts`: that one pulls in supabase/domain, which exit at import.
// Run: `npm test`.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import {
  decideDemoMode,
  parseDemoMode,
  DEMO_MODE_KEY,
  DEMO_GATED_DOMAIN,
  type DemoModeInputs,
} from "../demoModeCheck";

const base: DemoModeInputs = {
  domain: "onward",
  demoModeValue: null,
  clinicalApprovers: 0,
  publishers: 0,
};

test("DEMO_GATED_DOMAIN is onward, and the key is demo_mode", () => {
  assert.equal(DEMO_GATED_DOMAIN, "onward");
  assert.equal(DEMO_MODE_KEY, "demo_mode");
});

// ---- only the exact string counts -----------------------------------------------------------
test("parseDemoMode accepts ONLY the exact string 'true'", () => {
  assert.equal(parseDemoMode("true"), true);
  for (const v of ["TRUE", "True", " true", "true ", " true ", "1", "yes", "on", "false", "", null, undefined]) {
    assert.equal(parseDemoMode(v as string | null | undefined), false, `must not accept ${JSON.stringify(v)}`);
  }
});

// ---- the gate fires ---------------------------------------------------------------------------
test("onward + not marked demo + a publisher → FATAL", () => {
  const d = decideDemoMode({ ...base, publishers: 1 });
  assert.equal(d.kind, "fatal");
  assert.equal(d.demoMode, false);
  if (d.kind === "fatal") {
    assert.match(d.message, /^FATAL: decision D1 has lapsed/);
    assert.match(d.message, /1 hold can_publish/);
    assert.match(d.message, /onward\/005_demo_mode\.sql/, "names the file that seeds demo mode");
    assert.match(d.message, /can_approve_clinical = false, can_publish = false/, "names the revoke");
  }
});

test("onward + not marked demo + a clinical approver → FATAL", () => {
  const d = decideDemoMode({ ...base, clinicalApprovers: 1 });
  assert.equal(d.kind, "fatal");
  if (d.kind === "fatal") assert.match(d.message, /1 user\(s\) hold can_approve_clinical/);
});

test("onward + not marked demo + BOTH → FATAL, both counts named", () => {
  const d = decideDemoMode({ ...base, clinicalApprovers: 2, publishers: 3 });
  assert.equal(d.kind, "fatal");
  if (d.kind === "fatal") {
    assert.match(d.message, /2 user\(s\) hold can_approve_clinical/);
    assert.match(d.message, /3 hold can_publish/);
  }
});

test("a near-miss value is NOT demo mode, and the message quotes what it found", () => {
  for (const v of ["TRUE", "1", "yes", " true ", "false"]) {
    const d = decideDemoMode({ ...base, demoModeValue: v, publishers: 1 });
    assert.equal(d.kind, "fatal", `${JSON.stringify(v)} must not license a publisher`);
    if (d.kind === "fatal") {
      assert.ok(
        d.message.includes(JSON.stringify(v)),
        `the message must quote what it found; got: ${d.message}`
      );
      assert.match(d.message, /only the exact string "true" counts/);
    }
  }
});

test("app_settings missing entirely (pre-064) + a publisher → FATAL, and says why", () => {
  const d = decideDemoMode({ ...base, settingsTableMissing: true, publishers: 1 });
  assert.equal(d.kind, "fatal");
  if (d.kind === "fatal") assert.match(d.message, /app_settings does not exist/);
});

// ---- the gate stays quiet ---------------------------------------------------------------------
test("onward + demo_mode true + approvers → ok and demoMode true (that is the whole point)", () => {
  const d = decideDemoMode({ ...base, demoModeValue: "true", clinicalApprovers: 1, publishers: 1 });
  assert.equal(d.kind, "ok", "a database marked demo is ALLOWED to have an approver and a publisher");
  if (d.kind === "ok") {
    assert.equal(d.demoMode, true);
    assert.match(d.note ?? "", /marked demo_mode=true/);
    assert.match(d.note ?? "", /D1 does NOT apply/);
  }
});

test("onward + D1 holding (nobody capable) → ok, demoMode false, note says D1 holds", () => {
  const d = decideDemoMode(base);
  assert.equal(d.kind, "ok");
  if (d.kind === "ok") {
    assert.equal(d.demoMode, false);
    assert.match(d.note ?? "", /D1 holds/);
    assert.match(d.note ?? "", /0 clinical approvers, 0 publishers/);
  }
});

test("onward + demo_mode false + nobody capable → ok, not demo, never fatal", () => {
  const d = decideDemoMode({ ...base, demoModeValue: "false" });
  assert.equal(d.kind, "ok");
  if (d.kind === "ok") assert.equal(d.demoMode, false);
});

test("moosii and financial are NEVER gated, however many approvers they have", () => {
  for (const domain of ["moosii", "financial"]) {
    const d = decideDemoMode({ domain, demoModeValue: null, clinicalApprovers: 9, publishers: 9 });
    assert.equal(d.kind, "ok", `${domain} must not be gated — its approvers are legitimate`);
    if (d.kind === "ok") {
      assert.equal(d.demoMode, false);
      assert.equal(d.note, null, "no note on an ungated domain");
    }
  }
});

test("the flag is still REPORTED on an ungated domain if someone sets it", () => {
  const d = decideDemoMode({ domain: "financial", demoModeValue: "true", clinicalApprovers: 3, publishers: 3 });
  assert.equal(d.kind, "ok");
  if (d.kind === "ok") assert.equal(d.demoMode, true, "GET /version reports what the database says");
});

// ---- wiring guards: cheap, and they catch the two mistakes that would matter ------------------
const INDEX = readFileSync(path.join(__dirname, "..", "..", "index.ts"), "utf8");

test("GET /version reports demo_mode from the cache and does NO database work", () => {
  const route = INDEX.slice(INDEX.indexOf('app.get("/version"'));
  const body = route.slice(0, route.indexOf("});") + 3);
  assert.match(body, /demo_mode: isDemoMode\(\)/, "the field comes from the boot cache");
  assert.ok(!/await|supabase|from\(/.test(body), `/version must stay database-free, got: ${body}`);
});

test("the boot gate runs AFTER the domain check and BEFORE listen", () => {
  const domainAt = INDEX.indexOf("await assertDomainMatchesDatabase()");
  const demoAt = INDEX.indexOf("await assertDemoModeConsistent()");
  const listenAt = INDEX.indexOf("app.listen(port");
  assert.ok(domainAt > 0 && demoAt > 0 && listenAt > 0, "all three must be present");
  assert.ok(domainAt < demoAt, "the domain check proves it is the right database first");
  assert.ok(demoAt < listenAt, "nothing may be served before the flag is read");
});
