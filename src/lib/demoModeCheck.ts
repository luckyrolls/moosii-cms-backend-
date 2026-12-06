// DEMO MODE — `app_settings.demo_mode`, the database's own record that it is a DEMO project whose
// content is approved and published by its own operator rather than by a clinician.
// Seeded by `migrations/onward/005_demo_mode.sql` (Mark, 2026-12-05).
//
// TWO THINGS LIVE HERE, and they share ONE boot read:
//   1. A BOOT GATE for onward: refuse to start when this database is NOT marked demo but someone
//      holds `can_approve_clinical` or `can_publish`. onward/001's VERIFY asserts "0 clinical
//      approvers and 0 publishers" (decision D1) — but only AT APPLY TIME, and nothing re-checks
//      it afterwards. So a capability granted by hand later (SQL editor, a stray copy of
//      onward/005, a dump restored from the demo project) breaks D1 silently, and the first anyone
//      knows is a published lesson. This makes 001's assertion continuous instead of a one-off.
//   2. `demo_mode` on `GET /version`, so the CMS can show a DEMO banner. The CMS cannot read the
//      row itself: `app_settings` is RLS-on with ZERO policies, so its anon/authenticated client
//      gets nothing (checked on onward, 2026-12-06). The backend is the only door.
//
// THIS FILE IS THE PURE HALF and imports NOTHING with a side effect — same split as
// domainCheck.ts ↔ domain.ts, and for the same reason: `supabase.ts` and `domain.ts` both call
// process.exit AT IMPORT when their env is unset, so a test that imported them would kill the
// test runner. The boot half (the read, the cache, the exits) is `demoMode.ts`.
//
// ONLY THE EXACT STRING 'true' COUNTS. 'TRUE', '1', 'yes' and ' true ' all read as NOT demo, which
// FAILS SAFE: a typo'd value refuses the boot (when a publisher exists) rather than quietly
// licensing one. The database also constrains it — `app_settings_demo_mode_valid` admits only
// 'true' or 'false' (onward/005) — so a mistyped value cannot be written there in the first place.

export const DEMO_MODE_KEY = "demo_mode";

/** The ONE domain the boot gate applies to. moosii and financial have legitimate clinical
 *  approvers and publishers and no demo_mode row, so the gate must never fire there. */
export const DEMO_GATED_DOMAIN = "onward";

export type DemoModeInputs = {
  domain: string;
  /** app_settings.demo_mode as read, or null when the row (or the table) is absent. */
  demoModeValue: string | null | undefined;
  clinicalApprovers: number;
  publishers: number;
  /** true when app_settings itself does not exist (pre-064). demo_mode cannot be true then. */
  settingsTableMissing?: boolean;
};

export type DemoModeDecision =
  | { kind: "ok"; demoMode: boolean; note: string | null }
  | { kind: "fatal"; demoMode: boolean; message: string };

/** Exact-string test. Exported so the route, the gate and the tests cannot drift on it. */
export function parseDemoMode(value: string | null | undefined): boolean {
  return value === "true";
}

export function decideDemoMode(input: DemoModeInputs): DemoModeDecision {
  const demoMode = parseDemoMode(input.demoModeValue);
  const capable = input.clinicalApprovers + input.publishers;

  if (input.domain !== DEMO_GATED_DOMAIN) {
    // Not gated. The flag is still REPORTED (GET /version) wherever it is set.
    return { kind: "ok", demoMode, note: null };
  }

  if (demoMode) {
    return {
      kind: "ok",
      demoMode: true,
      note:
        `[demo] this database is marked ${DEMO_MODE_KEY}=true: its content is approved and ` +
        `published by its own operator, not by a clinician (${input.clinicalApprovers} clinical ` +
        `approver(s), ${input.publishers} publisher(s)). Decision D1 does NOT apply to this ` +
        `project. If this is the real pilot database, that is a mistake — see onward/005.`,
    };
  }

  if (capable > 0) {
    const why = input.settingsTableMissing
      ? `app_settings does not exist, so ${DEMO_MODE_KEY} cannot be set`
      : `app_settings.${DEMO_MODE_KEY} is ${
          input.demoModeValue === null || input.demoModeValue === undefined
            ? "absent"
            : `${JSON.stringify(input.demoModeValue)} (only the exact string "true" counts)`
        }`;
    return {
      kind: "fatal",
      demoMode: false,
      message:
        `FATAL: decision D1 has lapsed on this ${DEMO_GATED_DOMAIN} database. ` +
        `${input.clinicalApprovers} user(s) hold can_approve_clinical and ${input.publishers} hold ` +
        `can_publish, but ${why} — so nothing records that this project is a demo. D1 says nobody ` +
        `on ${DEMO_GATED_DOMAIN} can clinically approve or publish, and onward/001 asserted that ` +
        `at apply time; a capability granted afterwards would otherwise go unnoticed until ` +
        `something was published. Pick one and restart: (a) this IS a demo database — apply ` +
        `migrations/onward/005_demo_mode.sql, which seeds ${DEMO_MODE_KEY}=true deliberately; or ` +
        `(b) this is the real pilot — revoke the capability: UPDATE public."user" SET ` +
        `can_approve_clinical = false, can_publish = false WHERE can_approve_clinical OR can_publish;`,
    };
  }

  return {
    kind: "ok",
    demoMode: false,
    note: `[demo] D1 holds on this ${DEMO_GATED_DOMAIN} database: 0 clinical approvers, 0 publishers.`,
  };
}
