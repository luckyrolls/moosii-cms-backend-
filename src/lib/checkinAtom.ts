// ---------------------------------------------------------------------------
// The CHECK-IN atom: what the model is allowed to return, and what the handler refuses.
//
// A check-in is NOT a scored questionnaire. It has no score bands, no add_threshold and no
// questionnaire_response rule; routing comes from PER-ANSWER actions
// (questionnaire_answer_actions), which the check-in arm of questionnaire_responses_tracks
// reads with `add = true` hardcoded (migrations 048/049). So every rule that the scored path
// expresses as score math has to be expressed here as an allow-list instead.
//
// EVERYTHING IN THIS FILE IS PURE. The handler loads the allow-lists and does the writing;
// this decides only whether a generated atom is acceptable. That split is what makes the
// rules unit-testable without a database or an LLM.
//
// WHY AN ALLOW-LIST AND NOT TRUST. The actions a check-in answer carries are permanent in two
// different ways: `add_track` grants a track that the check-in vocabulary has NO way to remove
// (048's arm hardcodes add=true), and `record_milestone` writes a `child_milestones` fact that
// is monotonic with no un-record path. A model inventing a plausible-looking uuid, or
// attaching "reached the milestone" to "not yet", is therefore not a cosmetic error.
// ---------------------------------------------------------------------------

export const CHECKIN_ACTION_TYPES = ["add_track", "add_tag", "record_milestone"] as const;
export type CheckinActionType = (typeof CHECKIN_ACTION_TYPES)[number];

/** A stance per answer, so "neutral carries no action" and "milestone only on reached" are
 *  DETERMINISTIC checks rather than string-matching guesses. The model must label each one. */
export const CHECKIN_STANCES = ["affirmative", "negative", "neutral"] as const;
export type CheckinStance = (typeof CHECKIN_STANCES)[number];

/**
 * ONE `target_id`, not three nullable columns — deliberately.
 *
 * The table stores the target in whichever of track_id / tag_id / milestone_id the
 * action_type requires, with the other two NULL (`qaa_payload_matches_type`). But the MODEL
 * must not be asked for that shape: OpenAI's strict structured outputs require every property
 * of every object to be listed in `required` (`toStrictSchema`, src/llm/providers/openai.ts),
 * so a three-column action object would force the model to emit all three ids on every action
 * — precisely the combination the CHECK forbids. With a single `target_id` the illegal case is
 * unrepresentable, and the handler fans it out to the right column on the way to SQL.
 */
export type CheckinAction = {
  action_type: CheckinActionType;
  target_id: string;
};

/** The column `action_type` stores its target in — the mapping the handler applies. */
export const ACTION_TARGET_COLUMN: Record<CheckinActionType, "track_id" | "tag_id" | "milestone_id"> = {
  add_track: "track_id",
  add_tag: "tag_id",
  record_milestone: "milestone_id",
};

export type CheckinGenAnswer = {
  answer_text: string;
  stance: CheckinStance;
  actions?: CheckinAction[];
};

export type CheckinGenQuestion = {
  question_text: string;
  answers: CheckinGenAnswer[];
};

export type CheckinGenAtom = {
  questionnaire_name: string;
  intro_text: string;
  questions: CheckinGenQuestion[];
};

/** What the CMS supplied, already resolved and group-checked by the precondition. The model
 *  may draw action targets from these ids and NOTHING else. */
export type CheckinAllow = {
  track_ids: readonly string[];
  tag_ids: readonly string[];
  /** ONE milestone or none (Mark, 2026-12-01) — a check-in can only retire on one, because
   *  suppression reads the single `questionnaire.milestone_id`. */
  milestone_id: string | null;
};

export type CheckinAtomSummary = {
  questions: number;
  answers: number;
  actions: number;
  actions_by_type: Record<CheckinActionType, number>;
  /** The milestone a `record_milestone` action recorded, which the handler MUST also write to
   *  `questionnaire.milestone_id` — see the note on milestone agreement below. */
  milestone_recorded: string | null;
};

// An answer whose text is one of these is a NEUTRAL opt-out whatever the model labelled it.
// The stance label is the primary check; this catches the specific failure of labelling "not
// sure" as affirmative and hanging a permanent milestone fact on it.
//
// MATCHING. The phrase anywhere in the normalized text, but only in a SHORT answer (<= 6
// words) — an opt-out is terse by nature. "I'd prefer not to say" and "Not sure yet" are
// caught (a leading pronoun must not smuggle an opt-out past the check), while a real answer
// that happens to contain the words — "I'm not sure we're ready to stop swaddling" — is not.
const NEUTRAL_PHRASES = [
  "not sure",
  "unsure",
  "none of these",
  "none of the above",
  "dont know",
  "do not know",
  "prefer not to say",
  "skip",
  "no answer",
] as const;

function normalize(text: string): string {
  return text
    .toLowerCase()
    .replace(/['’]/g, "")
    .replace(/[^a-z0-9 ]+/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

const NEUTRAL_MAX_WORDS = 6;

export function looksNeutral(answerText: string): boolean {
  const n = normalize(answerText);
  if (n === "") return false;
  const short = n.split(" ").length <= NEUTRAL_MAX_WORDS;
  return NEUTRAL_PHRASES.some((p) => n === p || (short && n.includes(p)));
}

/** The target id, present and non-blank. The model cannot produce a wrong-column target (there
 *  is only one field), so what is left to check is that it produced one at all. */
function actionTarget(action: CheckinAction, where: string): string {
  const id = typeof action.target_id === "string" ? action.target_id.trim() : "";
  if (id === "") {
    throw new Error(
      `${where}: action "${action.action_type}" has no target_id — every action must name the ` +
      `track, tag or milestone it acts on`
    );
  }
  return id;
}

/**
 * Validate a generated check-in atom against the supplied allow-lists. THROWS with a message
 * the retry loop logs and the job surfaces; returns the counts the handler reports.
 *
 * The rules, in the order a reader of the brief would expect them:
 *   1. shape — a name, an intro, >= 1 question, each with text and >= 2 answers
 *   2. a labelled stance per answer, and the neutral-phrase cross-check
 *   3. every action's payload matches its type (the DB CHECK, early)
 *   4. every action target is in the supplied allow-lists — nothing invented
 *   5. a NEUTRAL answer carries no action at all
 *   6. record_milestone: affirmative answers only, the supplied milestone only, <= 1 per
 *      answer (051's unique index), and <= 1 in the whole atom
 *   7. at least one answer somewhere carries an action — else the check-in does nothing
 *   8. a supplied milestone_id MUST be recorded by some answer, or the check-in can never
 *      retire and would ask forever (the FINDINGS §8 trap)
 */
export function validateCheckinAtom(atom: CheckinGenAtom, allow: CheckinAllow): CheckinAtomSummary {
  if (!atom || typeof atom !== "object") throw new Error("atom is not an object");
  if (!atom.questionnaire_name?.trim()) throw new Error("missing questionnaire_name");
  if (!atom.intro_text?.trim()) throw new Error("missing intro_text");
  if (!Array.isArray(atom.questions) || atom.questions.length === 0) throw new Error("no questions");

  const tracks = new Set(allow.track_ids);
  const tags = new Set(allow.tag_ids);

  const byType: Record<CheckinActionType, number> = { add_track: 0, add_tag: 0, record_milestone: 0 };
  let answersTotal = 0;
  let actionsTotal = 0;
  let milestoneRecorded: string | null = null;

  atom.questions.forEach((q, qi) => {
    const qWhere = `question ${qi + 1}`;
    if (!q.question_text?.trim()) throw new Error(`${qWhere}: empty question_text`);
    if (!Array.isArray(q.answers) || q.answers.length < 2) {
      throw new Error(`${qWhere}: needs >= 2 answers (got ${q.answers?.length ?? 0})`);
    }

    q.answers.forEach((a, ai) => {
      const where = `${qWhere} answer ${ai + 1}`;
      if (!a.answer_text?.trim()) throw new Error(`${where}: empty answer_text`);
      if (!CHECKIN_STANCES.includes(a.stance)) {
        throw new Error(
          `${where}: stance must be one of ${CHECKIN_STANCES.join(" | ")} (got ${JSON.stringify(a.stance)})`
        );
      }
      if (a.stance !== "neutral" && looksNeutral(a.answer_text)) {
        throw new Error(
          `${where}: "${a.answer_text}" is an opt-out and must be labelled stance "neutral", not "${a.stance}"`
        );
      }
      answersTotal += 1;

      const actions = a.actions ?? [];
      if (!Array.isArray(actions)) throw new Error(`${where}: actions must be an array`);

      if (a.stance === "neutral" && actions.length > 0) {
        throw new Error(
          `${where}: a neutral answer ("${a.answer_text}") must carry NO action — it tells us nothing`
        );
      }

      let milestonesHere = 0;
      for (const action of actions) {
        if (!CHECKIN_ACTION_TYPES.includes(action?.action_type)) {
          throw new Error(
            `${where}: action_type must be one of ${CHECKIN_ACTION_TYPES.join(" | ")} ` +
            `(got ${JSON.stringify(action?.action_type)})`
          );
        }
        const id = actionTarget(action, where);

        if (action.action_type === "add_track" && !tracks.has(id)) {
          throw new Error(
            `${where}: add_track points at ${id}, which is not one of the supplied target tracks`
          );
        }
        if (action.action_type === "add_tag" && !tags.has(id)) {
          throw new Error(`${where}: add_tag points at ${id}, which is not one of the supplied tags`);
        }
        if (action.action_type === "record_milestone") {
          if (a.stance !== "affirmative") {
            throw new Error(
              `${where}: record_milestone may only sit on an AFFIRMATIVE "reached it" answer, ` +
              `not a "${a.stance}" one — a milestone fact is permanent and cannot be un-recorded`
            );
          }
          if (allow.milestone_id === null) {
            throw new Error(`${where}: record_milestone was emitted but no milestone_id was supplied`);
          }
          if (id !== allow.milestone_id) {
            throw new Error(
              `${where}: record_milestone points at ${id}, but the supplied milestone is ${allow.milestone_id}`
            );
          }
          milestonesHere += 1;
          if (milestonesHere > 1) {
            throw new Error(`${where}: at most ONE record_milestone per answer (migration 051)`);
          }
          if (milestoneRecorded !== null && milestoneRecorded !== id) {
            throw new Error(`${where}: two different milestones recorded in one check-in`);
          }
          milestoneRecorded = id;
        }

        byType[action.action_type] += 1;
        actionsTotal += 1;
      }
    });
  });

  if (actionsTotal === 0) {
    throw new Error(
      "no answer carries an action — the check-in would ask a question and change nothing"
    );
  }

  // MILESTONE AGREEMENT, half one. Suppression reads `questionnaire.milestone_id` and NEVER the
  // action's (rebuildMlp.ts:69-71, :119-122), so a check-in that records a fact but is not
  // itself mapped writes the fact and then keeps asking forever. The handler writes
  // `questionnaire.milestone_id = milestone_recorded`; this is the other half — a supplied
  // milestone that no answer records would produce a mapped questionnaire nothing can satisfy.
  if (allow.milestone_id !== null && milestoneRecorded === null) {
    throw new Error(
      `milestone_id ${allow.milestone_id} was supplied but no answer records it — the check-in ` +
      `could never retire, so it would ask forever`
    );
  }

  return {
    questions: atom.questions.length,
    answers: answersTotal,
    actions: actionsTotal,
    actions_by_type: byType,
    milestone_recorded: milestoneRecorded,
  };
}

// ---------------------------------------------------------------------------
// The WRITE payload — pure, so what a run would write can be inspected without calling an
// LLM or touching a database (and so the dry-run proves the real thing, not a copy of it).
// ---------------------------------------------------------------------------

// The CMS writes no `type` when it adds a question (useAddQuestion, moosii-cms
// data/questionnaires.ts), so the column default — an empty string — is what every hand-built
// check-in carries, including "crawling" on Moosii. The app selects `type` and branches on
// NOTHING, so neither surface "expects" a value; this matches the existing check-in rows
// rather than inventing a vocabulary. (The scored path writes 'Single Selection'.)
export const CHECKIN_QUESTION_TYPE = "";

// The scored path sends no `points` and inherits the column default (7). A check-in PAYS ON
// EVERY COMPLETION — migration 112 exempts only diagnostics from repeat payment — so a
// check-in writes it EXPLICITLY, never inherited, and a run may override it.
export const CHECKIN_DEFAULT_POINTS = 7;

export type CheckinWriteContext = {
  host_track_id: string;
  /** COPIED from the host track, as the scored path copies the target's; never NULL. */
  priority: number;
  age_months: number;
  points: number;
  topic_id: string | null;
  onboarding_image: string;
};

/**
 * PURE. The exact jsonb `create_questionnaire_atom` is called with.
 *
 * Three things are decided here rather than left to the model or the database:
 *   • `milestone_id` on the QUESTIONNAIRE is the milestone its answers record. Suppression
 *     reads this column and never the action's (rebuildMlp.ts:69-71, :119-122), so a check-in
 *     that records a fact without being mapped would write the fact and keep asking forever.
 *   • every answer `score` is an explicit 0 — a check-in carries no score semantics (the app
 *     writes 0 as the completion score) and no `repeat_after_days` anywhere: no recurrence in
 *     v1, so it is one-shot until a human authors an interval.
 *   • each action's single `target_id` is fanned out to the one column its type requires,
 *     with the other two NULL — the shape `qaa_payload_matches_type` demands.
 * There is NO `response` key: a check-in has no routing rule, and 132's function treats it as
 * optional, returning response_rule_id null.
 */
export function buildCheckinAtomPayload(
  atom: CheckinGenAtom,
  summary: CheckinAtomSummary,
  ctx: CheckinWriteContext
): Record<string, unknown> {
  return {
    questionnaire: {
      questionnaire_name: atom.questionnaire_name,
      description: atom.intro_text,
      track_id: ctx.host_track_id,
      priority: ctx.priority,
      topic_id: ctx.topic_id,
      kind: "checkin",
      is_published: false, // draft; publishing is the human approve
      age: ctx.age_months,
      onboarding_text: atom.intro_text,
      onboarding_image: ctx.onboarding_image,
      with_quiz: false,
      points: ctx.points,
      milestone_id: summary.milestone_recorded,
    },
    questions: atom.questions.map((question) => ({
      question_text: question.question_text,
      type: CHECKIN_QUESTION_TYPE,
      answer_status: "pending", // publish-time approval flips this to 'approved'
      answers: question.answers.map((a) => ({
        answer_text: a.answer_text,
        score: 0,
        actions: (a.actions ?? []).map((action) => ({
          action_type: action.action_type,
          track_id: null as string | null,
          tag_id: null as string | null,
          milestone_id: null as string | null,
          [ACTION_TARGET_COLUMN[action.action_type]]: action.target_id,
        })),
      })),
    })),
  };
}
