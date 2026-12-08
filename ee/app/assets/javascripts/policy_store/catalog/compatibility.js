import { sprintf, s__ } from '~/locale';
import { ACTION_ASK_USER, ACTION_BLOCK } from './actions';
import { RULE_AI_TOOL_CALL_CONTROL, RULE_CUSTOM } from './rules';
import { TRIGGER_AI_AGENT_TOOL_CALL_REQUESTED, TRIGGER_KIND_EVENT } from './triggers';

// The only actions and rules a trigger can be answered with, matching what the store accepts
// for it (`Rules::TOOL_CALL_TRIGGER_TYPES` in the gem). A trigger missing here offers every
// building block.
const TRIGGER_OFFERS = {
  [TRIGGER_AI_AGENT_TOOL_CALL_REQUESTED]: {
    actions: [ACTION_BLOCK, ACTION_ASK_USER],
    rules: [RULE_CUSTOM, RULE_AI_TOOL_CALL_CONTROL],
  },
};

// An entry listing `triggers` reads input only those triggers build.
const offeredFor = (trigger, entry, kind) =>
  !trigger ||
  !entry ||
  ((!entry.triggers || entry.triggers.includes(trigger.id)) &&
    (!TRIGGER_OFFERS[trigger.id] || TRIGGER_OFFERS[trigger.id][kind].includes(entry.id)));

const unofferedReasonFor = (trigger) =>
  sprintf(s__('PolicyStore|Not available with %{trigger}.'), { trigger: trigger.label }, false);

/**
 * Whether a trigger can be ruled out as answerable by an action. An `event` trigger is told
 * after the change already happened, so nothing hanging off it can stop anything: GOVERN-016
 * has the registry reject a blocking action on an `event` trigger at save time, whatever
 * enforcement mode the policy runs in.
 * https://gitlab.com/gitlab-org/architecture/govern/design-doc/-/merge_requests/28
 *
 * The rule runs one way only. A `gate` trigger may carry a blocking action; it does not have
 * to, and a non-blocking action such as recording the decision is just as valid before the
 * change as after it.
 *
 * A `true` result means the pairing is not ruled out here, not that the store supports it:
 * whether a given trigger's call site implements a given action is per-trigger knowledge that
 * lives in the gitlab-policy-store gem, next to `Roles.for_trigger`.
 *
 * An entry with no `kind` this catalog knows, or that declares no `blocking`, is one the local
 * catalog does not know — a bare entry synthesised for a remote id, or a kind a later ADR
 * revision adds. Both allow the pairing deliberately: hiding something the backend advertises
 * behind a rule the frontend invented is the worse failure.
 *
 * @param {Object|undefined} trigger - The selected trigger's catalog entry, if any.
 * @param {Object} action - An ACTIONS-shaped catalog entry.
 * @returns {boolean}
 */
export const actionAllowedFor = (trigger, action) =>
  (trigger?.kind !== TRIGGER_KIND_EVENT || !action?.blocking) &&
  offeredFor(trigger, action, 'actions');

// sprintf must not escape: the reason renders as tooltip text, so escaping here would show
// entities for translated labels like "Projet créé".
const reasonFor = (trigger) =>
  sprintf(
    s__(
      'PolicyStore|Not available with %{trigger}, which runs after the change: there is nothing left to stop.',
    ),
    { trigger: trigger.label },
    false,
  );

/**
 * The actions a trigger cannot be answered with, as a map of action id to the sentence
 * saying why — what `catalog_group.vue` needs to disable an entry and explain it rather
 * than hide it. No trigger selected means nothing is disabled.
 *
 * @param {Object|undefined} trigger - The selected trigger's catalog entry, if any.
 * @param {Array} actions - ACTIONS-shaped catalog entries.
 * @returns {Object}
 */
export const disabledActionReasons = (trigger, actions = []) => {
  const disabled = actions.filter((action) => !actionAllowedFor(trigger, action));

  if (!disabled.length) return {};

  return Object.fromEntries(
    disabled.map((action) => [
      action.id,
      offeredFor(trigger, action, 'actions') ? reasonFor(trigger) : unofferedReasonFor(trigger),
    ]),
  );
};

// Names the action, unlike the picker's reason: the save blockers are a list, and the
// picker's sentence would repeat verbatim for every blocking action selected. No escaping,
// for the same reason as above — the sentences render through `{{ }}`.
const blockerFor = (trigger, action) => {
  if (!offeredFor(trigger, action, 'actions')) {
    return sprintf(
      s__('PolicyStore|%{action} is not available with %{trigger}.'),
      { action: action.label, trigger: trigger.label },
      false,
    );
  }

  return sprintf(
    s__(
      'PolicyStore|%{action} is not available with %{trigger}, which runs after the change: there is nothing left to stop.',
    ),
    { action: action.label, trigger: trigger.label },
    false,
  );
};

/**
 * Save blockers for selected actions the trigger cannot be answered with. The picker already
 * refuses these pairings, but a policy loaded from the API can hold one, so the review step
 * names it rather than leaving the author to find out from a generic alert at save time.
 * This covers the one rule the frontend knows; per-trigger support is validated per pair in
 * the backend, https://gitlab.com/gitlab-org/gitlab/-/issues/631712.
 *
 * @param {Object} catalogs - `{ triggers, actions }`, TRIGGERS- and ACTIONS-shaped entries.
 * @param {string|null} triggerId - The selected trigger id, if any.
 * @param {string[]} actionIds - The selected action ids.
 * @returns {string[]}
 */
export const actionTriggerBlockers = (
  { triggers = [], actions = [] },
  triggerId,
  actionIds = [],
) => {
  const trigger = triggers.find(({ id }) => id === triggerId);

  if (!trigger) return [];

  return actionIds
    .map((id) => actions.find((action) => action.id === id))
    .filter((action) => action && !actionAllowedFor(trigger, action))
    .map((action) => blockerFor(trigger, action));
};

/**
 * Whether a rule can be used with a trigger, by the same `triggers` and TRIGGER_OFFERS
 * declarations that limit actions. No trigger selected means every rule is allowed.
 *
 * @param {Object|undefined} trigger - The selected trigger's catalog entry, if any.
 * @param {Object} rule - A RULES-shaped catalog entry.
 * @returns {boolean}
 */
export const ruleAllowedFor = (trigger, rule) => offeredFor(trigger, rule, 'rules');

/**
 * The rules a trigger cannot evaluate, as a map of rule id to the sentence saying why.
 *
 * @param {Object|undefined} trigger - The selected trigger's catalog entry, if any.
 * @param {Array} rules - RULES-shaped catalog entries.
 * @returns {Object}
 */
export const disabledRuleReasons = (trigger, rules = []) => {
  const disabled = rules.filter((rule) => !ruleAllowedFor(trigger, rule));

  if (!disabled.length) return {};

  const reason = unofferedReasonFor(trigger);

  return Object.fromEntries(disabled.map((rule) => [rule.id, reason]));
};

/**
 * Save blockers for selected rules the trigger cannot evaluate, for a policy loaded from
 * the API that already holds one.
 *
 * @param {Object} catalogs - `{ triggers, rules }`, TRIGGERS- and RULES-shaped entries.
 * @param {string|null} triggerId - The selected trigger id, if any.
 * @param {string[]} ruleIds - The selected rule ids.
 * @returns {string[]}
 */
export const ruleTriggerBlockers = ({ triggers = [], rules = [] }, triggerId, ruleIds = []) => {
  const trigger = triggers.find(({ id }) => id === triggerId);

  if (!trigger) return [];

  return ruleIds
    .map((id) => rules.find((rule) => rule.id === id))
    .filter((rule) => rule && !ruleAllowedFor(trigger, rule))
    .map((rule) =>
      sprintf(
        s__('PolicyStore|%{rule} is not available with %{trigger}.'),
        { rule: rule.label, trigger: trigger.label },
        false,
      ),
    );
};
