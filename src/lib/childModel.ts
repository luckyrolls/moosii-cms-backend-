// Whether a deployment has a CHILD in its data model, and what that means for one classify call.
// Pure (no env, no DB, no supabase import) so it can be unit-tested; callers pass DOMAIN in —
// the same shape and the same reason as `ageAxis.ts`.
//
// Moosii's whole content model hangs off a child: age bands, milestones, the health rules. Neither
// financial nor onward has children at all — onward's demo users are adults living after cancer
// (decision D5, 2026-12-02) and its `children` table is empty and will stay empty. Until now
// `POST /classify-update` required `child_id` in BOTH caller modes, which made free-text updates
// unreachable on onward: there is no child to name, and APP mode's ownership check
// (children.parent_id) could never pass. See docs/FINDINGS-onward-freetext.md §1.

// Type-only import: erased at compile time, so importing this module never runs domain.ts's
// validate-and-exit-at-import (which would kill a test runner).
import type { Domain } from "./domain";

// An allow-list of ONE, so a future domain defaults to NO child model rather than silently
// inheriting Moosii's requirement — the same deliberate direction as domainHasAgeAxis.
export function domainHasChildModel(domain: Domain): boolean {
  return domain === "moosii";
}

export type ChildScopeDecision =
  | { ok: true; child_id: string | null }
  | { ok: false; status: 400; code: "invalid_request"; message: string };

/** The ONE place that decides whether a classify call may proceed without a child, for BOTH caller
 *  modes (console and app).
 *
 *  - Moosii: unchanged — a missing or blank `child_id` is `400 invalid_request "child_id is
 *    required"`, the exact status, code and message the route returned before.
 *  - financial / onward: `child_id` is omitted and the call scopes to the user alone.
 *  - A `child_id` SUPPLIED on a domain with no child model is REFUSED rather than ignored. It can
 *    only be a caller bug (there are no rows for it to name), and accepting it would stamp a
 *    dangling uuid onto `user_update_events.child_id` and every audit row linked to it. Refusing
 *    is also the loud version: the CMS console learns it is sending a field this deployment has no
 *    use for, instead of the field quietly doing nothing. */
export function decideChildScope(input: { domain: Domain; childId: unknown }): ChildScopeDecision {
  const supplied = typeof input.childId === "string" ? input.childId.trim() : "";

  if (domainHasChildModel(input.domain)) {
    if (!supplied) {
      return { ok: false, status: 400, code: "invalid_request", message: "child_id is required" };
    }
    return { ok: true, child_id: supplied };
  }

  if (supplied) {
    return {
      ok: false,
      status: 400,
      code: "invalid_request",
      message: `child_id is not accepted on the ${input.domain} deployment: it has no children in its data model`,
    };
  }
  return { ok: true, child_id: null };
}

/** Whether this call may resolve milestone facts at all.
 *
 *  THIS IS THE STRUCTURAL GUARANTEE behind the no-child path, not a nicety. `apply_classification`
 *  (migration 021) touches `p_child_id` in exactly ONE statement — the `INSERT INTO
 *  child_milestones (child_id, …) SELECT p_child_id, … FROM jsonb_array_elements(p_milestones)` —
 *  and `child_milestones.child_id` is **NOT NULL**. So with an empty `p_milestones` the insert
 *  selects zero rows, a NULL `p_child_id` never reaches a column, and the track-add path is
 *  untouched; with a non-empty one it would raise 23502. An empty milestone list is therefore the
 *  thing that makes a NULL child safe, which is why it is decided here rather than inferred at the
 *  call site. */
export function milestoneFactsAllowed(childId: string | null | undefined): boolean {
  return typeof childId === "string" && childId.length > 0;
}

/** The label that introduces the person's own words in the classifier's USER prompt.
 *
 *  It was hardcoded `PARENT UPDATE` at `src/routes/classifyUpdate.ts`, which meant the words
 *  "PARENT UPDATE" reached the model on onward no matter what the system_message said — the one
 *  piece of child/parent language a prompt rewrite could not remove.
 *
 *  **Moosii's string must stay byte-identical.** It is part of a prompt that has been tuned against
 *  this exact wording, and changing it would silently change behaviour on the live catalogue. A
 *  test pins it. Domains with no child in their model get the neutral label instead. */
export function updateLabelFor(domain: Domain): string {
  return domainHasChildModel(domain) ? "PARENT UPDATE" : "UPDATE";
}
