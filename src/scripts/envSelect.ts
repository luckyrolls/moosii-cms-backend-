// Pick which local env file the repo uses, or report the current choice.
//
//   npm run env:which        -> what is active now, and whether its file exists
//   npm run env:moosii       -> point .env.active at .env.moosii
//   npm run env:financial    -> .env.financial
//   npm run env:onward       -> .env.onward
//
// A tiny script rather than a `node -e` one-liner in package.json on purpose: the one-liner had
// to be escaped through JSON and then through cmd.exe, and the first version shipped a literal
// newline into the shell and died. This is readable and the same on every shell.
//
// It writes a POINTER, never a secret, and prints only file names and DOMAIN — see
// src/lib/envFiles.ts for why the choice is a pointer file and not an environment variable.
import fs from "fs";
import path from "path";
import { ENV_PROJECTS, ACTIVE_POINTER, type EnvProject } from "../lib/envFiles";

const root = process.cwd();
const pointerPath = path.join(root, ACTIVE_POINTER);

function readActive(): string | null {
  try {
    return fs.readFileSync(pointerPath, "utf8").trim() || null;
  } catch {
    return null;
  }
}

/** DOMAIN only — it is not a secret, and a mismatch with the database is the failure that
 *  matters. No other line of the file is read. */
function domainOf(file: string): string {
  try {
    const hit = fs
      .readFileSync(path.join(root, file), "utf8")
      .split(/\r?\n/)
      .find((l) => l.startsWith("DOMAIN="));
    return hit ? hit.slice("DOMAIN=".length).trim() || "(empty)" : "(unset)";
  } catch {
    return "(unreadable)";
  }
}

function report(): void {
  const active = readActive();
  if (!active) {
    const legacy = fs.existsSync(path.join(root, ".env"));
    console.log(
      `active: none — ${legacy ? "falling back to .env (legacy)" : "NO env file; nothing will load"}`
    );
  } else {
    const file = `.env.${active}`;
    const there = fs.existsSync(path.join(root, file));
    console.log(
      `active: ${active} -> ${file}${there ? ` (DOMAIN=${domainOf(file)})` : " — MISSING, create it"}`
    );
  }
  const present = ENV_PROJECTS.filter((p) => fs.existsSync(path.join(root, `.env.${p}`)));
  console.log(`available: ${present.length > 0 ? present.join(", ") : "(none)"}`);
}

const arg = process.argv[2];
if (!arg) {
  report();
} else if ((ENV_PROJECTS as readonly string[]).includes(arg)) {
  fs.writeFileSync(pointerPath, `${arg}\n`, "utf8");
  const file = `.env.${arg as EnvProject}`;
  if (!fs.existsSync(path.join(root, file))) {
    console.warn(`[env] pointed at ${file}, but that file does not exist yet — create it first.`);
  }
  report();
} else {
  console.error(`Unknown project "${arg}". Expected one of: ${ENV_PROJECTS.join(" | ")}`);
  process.exit(1);
}
