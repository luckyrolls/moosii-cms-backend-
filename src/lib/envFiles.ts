// ---------------------------------------------------------------------------
// WHICH LOCAL ENV FILE — the pure half: the names, and the resolution rule.
//
// Separated from `loadEnv.ts` because that module LOADS the file as an import side effect, and
// `src/scripts/envSelect.ts` needs the names without loading anything (importing the loader
// just to read a constant printed a spurious "no env file loaded" line before the pointer it
// was about to write existed).
//
// WHY ANY OF THIS EXISTS. One `.env` had to serve three projects, so switching meant
// hand-editing it — and the obvious failure mode duly happened: `DOMAIN=financial` was left
// beside Moosii's `SUPABASE_URL`, which the boot check (invariant 4) refuses, so the local
// server would not start and the reason was a line nobody had looked at (found 2026-12-03).
// Per-project files cannot be in that state: each is internally consistent, and switching is a
// deliberate act that leaves a trace.
//
// THE BOOT CHECK IS STILL THE GUARD. This chooses a file; `src/lib/domainCheck.ts` is what
// proves `DOMAIN` matches the database `SUPABASE_URL` points at, and it still runs every boot.
// A wrong pairing inside a per-project file fails exactly as loudly as before.
//
// RESOLUTION ORDER, first hit wins:
//   1. `ENV_FILE=<path>`   — explicit, for one command. Beats everything, and is not restricted
//                            to the known projects: the point is to allow something ad hoc.
//   2. `.env.active`       — the pointer `npm run env:<project>` writes. ONE WORD, not a path,
//                            resolving to `.env.<word>`; a pointer that could name any file
//                            would be a second way to do (1) and a way to load `.env.example`
//                            by accident.
//   3. `.env`              — the legacy single file. Still honoured, so nothing that worked
//                            yesterday stops working.
//
// NO NEW DEPENDENCY. `cross-env` is the usual way to put `ENV_FILE=…` in front of an npm
// script, but npm scripts run through cmd.exe on Windows where that syntax is silently wrong. A
// pointer file behaves identically on every shell and is inspectable with `cat`.
// ---------------------------------------------------------------------------

/** The projects that can have a local env file. Matches `app_settings.domain`'s CHECK (137). */
export const ENV_PROJECTS = ["moosii", "financial", "onward"] as const;
export type EnvProject = (typeof ENV_PROJECTS)[number];

export const ACTIVE_POINTER = ".env.active";

export type EnvChoice = {
  /** Path actually loaded, relative to the repo root; null when nothing was found. */
  file: string | null;
  /** How it was chosen, for the boot line. */
  via: "ENV_FILE" | "env.active" | "legacy .env" | "none";
  /** The project name, when the pointer named one. */
  project: EnvProject | null;
};

/** PURE apart from the two `existsSync` probes it is given. Exported for the unit test. */
export function chooseEnvFile(args: {
  envFileVar: string | undefined;
  pointerContents: string | null;
  exists: (p: string) => boolean;
}): EnvChoice {
  const { envFileVar, pointerContents, exists } = args;

  // 1. Explicit, for one command. Not validated against ENV_PROJECTS — the whole point is to
  //    be able to point at something ad hoc, e.g. a throwaway local-PG config.
  if (envFileVar && envFileVar.trim() !== "") {
    return { file: envFileVar.trim(), via: "ENV_FILE", project: null };
  }

  // 2. The pointer. A name, not a path: a pointer that could name any file would be a second
  //    way to do (1) and a way to point at `.env.example` by accident.
  if (pointerContents !== null) {
    const word = pointerContents.trim().toLowerCase();
    const project = (ENV_PROJECTS as readonly string[]).includes(word) ? (word as EnvProject) : null;
    if (project) {
      const file = `.env.${project}`;
      if (exists(file)) return { file, via: "env.active", project };
      // The pointer names a project whose file is missing. Fall through to `.env` rather than
      // load nothing silently — but the caller's warning says what happened.
      return { file: null, via: "none", project };
    }
    return { file: null, via: "none", project: null };
  }

  // 3. Legacy.
  if (exists(".env")) return { file: ".env", via: "legacy .env", project: null };
  return { file: null, via: "none", project: null };
}
