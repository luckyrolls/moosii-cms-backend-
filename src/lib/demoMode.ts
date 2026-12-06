// DEMO MODE, THE BOOT HALF — the one database read, the process-lifetime cache, and the exits.
// The DECISION is pure and lives in `demoModeCheck.ts`; this file only feeds it and acts on it.
// See that file for why demo mode exists and what it gates (onward/005, decision D1).

import { supabase } from "../supabase";
import { DOMAIN } from "./domain";
import { TABLE_MISSING_CODES, type DomainReadError } from "./domainCheck";
import { DEMO_MODE_KEY, DEMO_GATED_DOMAIN, decideDemoMode } from "./demoModeCheck";

// ---------------------------------------------------------------------------------------------
// The boot side. Read ONCE, cached for the process — neither the flag nor the capability set can
// change without a deploy or a deliberate database write, and `GET /version` must stay free of
// database work (it is the CMS's bootstrap call and the "what's deployed?" curl).
// ---------------------------------------------------------------------------------------------

let demoModeCached = false;
let loaded = false;

/** The value `GET /version` reports. false until the boot check has run. */
export function isDemoMode(): boolean {
  return demoModeCached;
}

/** Test seam only — resets the module-level cache. Never called by the server. */
export function __resetDemoModeCacheForTests(): void {
  demoModeCached = false;
  loaded = false;
}

async function countUsersWith(column: "can_approve_clinical" | "can_publish"): Promise<number> {
  const { count, error } = await supabase
    .from("user")
    .select("*", { count: "exact", head: true })
    .eq(column, true);
  if (error) {
    // A service that cannot read its own `user` table cannot verify D1 — and cannot authorise a
    // single request either (jwtAuth reads the same table). Refuse the boot rather than guess.
    console.error(
      `FATAL: could not count public."user".${column} (${error.code || "no code"}${
        error.message ? `: ${error.message}` : ""
      }). This service cannot verify whether decision D1 still holds, so it will not boot.`
    );
    process.exit(1);
  }
  return count ?? 0;
}

/**
 * Reads `app_settings.demo_mode`, caches it for `GET /version`, and on onward enforces the D1
 * gate. Call from start() AFTER assertDomainMatchesDatabase (which proves this is the right
 * database) and BEFORE app.listen (so /version never serves an unset flag).
 */
export async function assertDemoModeConsistent(): Promise<void> {
  const { data, error } = await supabase
    .from("app_settings")
    .select("value")
    .eq("key", DEMO_MODE_KEY)
    .maybeSingle();

  let demoModeValue: string | null = null;
  let settingsTableMissing = false;

  if (error) {
    const e = error as DomainReadError;
    const code = typeof e?.code === "string" ? e.code.trim() : "";
    if ((TABLE_MISSING_CODES as readonly string[]).includes(code)) {
      // Pre-064 only. Tolerated like the domain check tolerates it (CLAUDE.md "Migration first,
      // then code"); demo_mode is then necessarily absent, which the decision handles.
      settingsTableMissing = true;
      console.warn(
        `[demo] app_settings does not exist yet (${code}); ${DEMO_MODE_KEY} reads as absent. ` +
          `Expected only until migration 064 is applied.`
      );
    } else {
      console.error(
        `FATAL: could not read app_settings.${DEMO_MODE_KEY} (${code || "no code"}${
          error.message ? `: ${error.message}` : ""
        }). Same posture as the domain check: any failure other than "the table does not exist" ` +
          `means this service cannot read its own database, so it will not boot.`
      );
      process.exit(1);
    }
  } else {
    demoModeValue = typeof data?.value === "string" ? data.value : null;
  }

  // The capability counts are only needed where the gate applies — one fewer boot read elsewhere.
  const gated = DOMAIN === DEMO_GATED_DOMAIN;
  const clinicalApprovers = gated ? await countUsersWith("can_approve_clinical") : 0;
  const publishers = gated ? await countUsersWith("can_publish") : 0;

  const decision = decideDemoMode({
    domain: DOMAIN,
    demoModeValue,
    clinicalApprovers,
    publishers,
    settingsTableMissing,
  });

  if (decision.kind === "fatal") {
    console.error(decision.message);
    process.exit(1);
  }

  demoModeCached = decision.demoMode;
  loaded = true;
  if (decision.note) console.log(decision.note);
}

/** Whether the boot read has happened (diagnostics; not part of any response). */
export function demoModeLoaded(): boolean {
  return loaded;
}
