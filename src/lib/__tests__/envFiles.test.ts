// Which local env file the repo loads, and in what order of precedence.
//
// WHY THIS EXISTS. The single `.env` had to serve three projects, so switching meant editing it
// by hand — and the predictable happened: `DOMAIN=financial` was left sitting beside Moosii's
// `SUPABASE_URL`, a pairing the boot check refuses (invariant 4), so the local server would not
// start and the cause was one line nobody thought to look at. These tests pin the replacement's
// rule, including the two cases that quietly do the wrong thing if they are not nailed down:
// a pointer naming a project whose file is missing, and a pointer naming something unknown.
//
// Pure: `chooseEnvFile` takes its `exists` probe as an argument, so no file is touched.
import { test } from "node:test";
import assert from "node:assert/strict";
import { chooseEnvFile, ENV_PROJECTS, ACTIVE_POINTER } from "../envFiles";

/** An `exists` probe over a fixed set of paths. */
const only = (...present: string[]) => (p: string) => present.includes(p);
const none = () => false;

test("ENV_FILE wins over everything, and is NOT restricted to the known projects", () => {
  // The escape hatch: pointing one command at a throwaway config (a local PG harness, say) must
  // not require inventing a project name.
  const c = chooseEnvFile({
    envFileVar: "docs/drafts/facts-v1/local-test/.env.local",
    pointerContents: "moosii",
    exists: only(".env", ".env.moosii"),
  });
  assert.equal(c.file, "docs/drafts/facts-v1/local-test/.env.local");
  assert.equal(c.via, "ENV_FILE");
  assert.equal(c.project, null);
});

test("a blank ENV_FILE is ignored rather than loading nothing", () => {
  // `ENV_FILE=` with no value is what an unset variable looks like after a shell expands it.
  for (const blank of ["", "   "]) {
    const c = chooseEnvFile({ envFileVar: blank, pointerContents: null, exists: only(".env") });
    assert.equal(c.file, ".env", JSON.stringify(blank));
    assert.equal(c.via, "legacy .env");
  }
});

test("the pointer resolves to .env.<project> for each known project", () => {
  for (const p of ENV_PROJECTS) {
    const c = chooseEnvFile({
      envFileVar: undefined,
      pointerContents: `${p}\n`,
      exists: only(`.env.${p}`),
    });
    assert.equal(c.file, `.env.${p}`, p);
    assert.equal(c.via, "env.active");
    assert.equal(c.project, p);
  }
});

test("the pointer is trimmed and case-folded — it is written by a human as often as a script", () => {
  const c = chooseEnvFile({
    envFileVar: undefined,
    pointerContents: "  FINANCIAL \r\n",
    exists: only(".env.financial"),
  });
  assert.equal(c.file, ".env.financial");
  assert.equal(c.project, "financial");
});

test("a pointer naming a project whose file is MISSING loads nothing and says which", () => {
  // The caller warns and falls back to `.env`. What must not happen is silently loading the
  // legacy file while the pointer claims a project — that is the original bug in a new costume.
  const c = chooseEnvFile({
    envFileVar: undefined,
    pointerContents: "onward",
    exists: only(".env"),
  });
  assert.equal(c.file, null, "not .env — the fallback is the caller's decision, and it warns");
  assert.equal(c.project, "onward", "the project is reported so the warning can name it");
});

test("a pointer naming something UNKNOWN is refused, not treated as a path", () => {
  // `.env.active` containing `../../somewhere/.env` must not load that file.
  for (const junk of ["prod", "../../other/.env", ".env.example", "moosii financial", ""]) {
    const c = chooseEnvFile({
      envFileVar: undefined,
      pointerContents: junk,
      exists: only(".env", ".env.moosii", ".env.example"),
    });
    assert.equal(c.file, null, JSON.stringify(junk));
    assert.equal(c.project, null, JSON.stringify(junk));
  }
});

test("NO pointer falls back to the legacy .env, so nothing that worked yesterday breaks", () => {
  const c = chooseEnvFile({ envFileVar: undefined, pointerContents: null, exists: only(".env") });
  assert.deepEqual(c, { file: ".env", via: "legacy .env", project: null });
});

test("nothing at all is 'none', not a throw — Render has no env FILE", () => {
  const c = chooseEnvFile({ envFileVar: undefined, pointerContents: null, exists: none });
  assert.deepEqual(c, { file: null, via: "none", project: null });
});

test("the pointer file name is the one the npm scripts and .gitignore agree on", () => {
  // `.gitignore` covers `.env*`, so this is ignored by the same rule that ignores the secrets.
  assert.equal(ACTIVE_POINTER, ".env.active");
});

test("the project list matches the three deployments, nothing more", () => {
  // 137 widened app_settings.domain's CHECK to exactly these. A fourth name here would let the
  // pointer load a file for a project that cannot exist.
  assert.deepEqual([...ENV_PROJECTS], ["moosii", "financial", "onward"]);
});
