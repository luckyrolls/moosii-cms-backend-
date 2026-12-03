// ---------------------------------------------------------------------------
// LOADS the local env file chosen by `src/lib/envFiles.ts`. Importing this module IS the load,
// which is why every entry point does `import "./lib/loadEnv"` as its first line — the
// resolution rule itself lives next door, side-effect free, so a script can read the names
// without loading anything.
//
// It prints which file it loaded and the DOMAIN that file asked for, NEVER any other value.
// The point of that line is that a session talking to the wrong project is visible in the first
// line of output rather than three confusing queries later.
// ---------------------------------------------------------------------------
import fs from "fs";
import path from "path";
import dotenv from "dotenv";
import { chooseEnvFile, ACTIVE_POINTER, type EnvChoice } from "./envFiles";

export { ENV_PROJECTS, ACTIVE_POINTER, type EnvProject, type EnvChoice } from "./envFiles";

function readPointer(root: string): string | null {
  try {
    return fs.readFileSync(path.join(root, ACTIVE_POINTER), "utf8");
  } catch {
    return null;
  }
}

export function loadEnv(root: string = process.cwd()): EnvChoice {
  const exists = (p: string) => fs.existsSync(path.isAbsolute(p) ? p : path.join(root, p));
  let choice = chooseEnvFile({
    envFileVar: process.env.ENV_FILE,
    pointerContents: readPointer(root),
    exists,
  });

  if (choice.file === null && choice.project !== null) {
    console.warn(
      `[env] ${ACTIVE_POINTER} names "${choice.project}" but .env.${choice.project} does not exist — ` +
        `falling back. Run: npm run env:${choice.project} after creating it.`
    );
    if (exists(".env")) choice = { file: ".env", via: "legacy .env", project: null };
  }

  if (choice.file === null) {
    // Not fatal here: Render injects real environment variables and has no file at all, and the
    // boot check is what refuses a genuinely unusable configuration.
    console.log("[env] no local env file loaded (expected on Render, where the env is injected)");
    return choice;
  }

  const full = path.isAbsolute(choice.file) ? choice.file : path.join(root, choice.file);
  const res = dotenv.config({ path: full });
  if (res.error) {
    console.warn(`[env] could not read ${choice.file}: ${res.error.message}`);
    return { file: null, via: "none", project: choice.project };
  }
  // The FILE and the DOMAIN it asked for — never a value from it. `DOMAIN` is not a secret and
  // is the one field worth seeing, because a mismatch with the database is the failure this
  // whole module exists to prevent.
  console.log(
    `[env] loaded ${choice.file} (via ${choice.via}), DOMAIN=${process.env.DOMAIN ?? "(unset)"}`
  );
  return choice;
}

loadEnv();
