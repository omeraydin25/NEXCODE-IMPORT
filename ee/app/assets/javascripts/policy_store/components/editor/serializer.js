import { isEqual, isObject, omit, pick, uniqBy } from 'lodash-es';
import { getIdFromGraphQLId, convertToGraphQLId } from '~/graphql_shared/utils';
import { TYPENAME_PROJECT } from '~/graphql_shared/constants';
import { ACTIONS } from '../../catalog/actions';
import { completeExpectation, hiddenFieldKeys } from '../../catalog/helpers';
import {
  RULES,
  RULE_AI_TOOL_CALL_CONTROL,
  RULE_CUSTOM,
  RULE_CALENDAR,
  RULE_SETTING_VALIDATION,
} from '../../catalog/rules';
import { SCOPE_ALL, SCOPE_SPECIFIC } from './constants';

// Translates between the editor's form state and the shape the Policy Store API persists.

const isBlankWindow = ({ name, tiers, starts_at: startsAt, ends_at: endsAt }) =>
  !name && !tiers?.length && !startsAt && !endsAt;

// Tier order is not part of a window's identity: the store sorts tiers before
// it compares, so [production, staging] and [staging, production] are one
// window to it and must be one here too.
const windowIdentity = ({ name, tiers, starts_at: startsAt, ends_at: endsAt }) =>
  JSON.stringify([name, [...(tiers ?? [])].sort(), startsAt, endsAt]);

/**
 * Drops abandoned editor rows and duplicates from a calendar rule's windows.
 *
 * A partially filled row is still persisted, so the store can report what is
 * missing. Duplicates go because the transpiler de-duplicates before it
 * compiles, so keeping them would list a window the program does not carry.
 */
const serializeCalendarValue = (config) => ({
  ...config,
  windows: uniqBy(
    (config.windows ?? []).filter((entry) => !isBlankWindow(entry)),
    windowIdentity,
  ),
});

// The editor already discards a value the moment a `showIf` hides it; this catches a
// policy stored before that `showIf` existed, whose value arrives hidden and uncorrectable.
const shownConfig = (entries, type, config) =>
  omit(config, hiddenFieldKeys(entries.find(({ id }) => id === type)?.fields ?? [], config));

/**
 * Serializes one selected rule into the `{ type, value }` pair the API persists.
 *
 * For the Rego rule `value` is the program itself; for typed rules `value` is
 * the rule's configuration object, minus any field a `showIf` hides. Hidden keys
 * go last because serializeCalendarValue normalises `windows` back in
 * unconditionally, so stripping before it would hand the store an empty window list.
 *
 * @param {string} id - Catalog id of the rule; persisted as the rule's `type`.
 * @param {Object} config - The rule's configuration from the form state.
 * @returns {{ type: string, value: (string|Object) }} The rule as persisted.
 */
const serializeRule = (id, config) => {
  if (id === RULE_CUSTOM) return { type: RULE_CUSTOM, value: config.policy || '' };

  const value = id === RULE_CALENDAR ? serializeCalendarValue(config) : config;

  return { type: id, value: shownConfig(RULES, id, value) };
};

// Keys the catalog no longer declares are dropped on read, so a value shape retired
// from the wizard (the calendar rule's pre-transpiler flat window, the block action's
// former `blockMessage`) is not silently re-persisted on the next save. An entry that
// declares no fields keeps nothing — only an entry the catalog does not know at all keeps
// its value untouched, because there is no declaration to judge it against.
//
// So if the store starts writing keys under a fieldless entry's `value`, declare them as
// fields or the editor drops them on read and re-saves the entry empty.
const pickDeclaredFields = (catalog, type, value) => {
  const entry = catalog.find(({ id }) => id === type);

  if (!entry) return { ...value };

  return pick(
    value,
    (entry.fields ?? []).map(({ key }) => key),
  );
};

/**
 * Reverses serializeRule: reads one persisted rule into a `[id, config]` entry
 * of the form state. Keys the catalog no longer declares are dropped.
 *
 * @param {{ type: string, value: (string|Object) }} rule - The rule as persisted.
 * @returns {[string, Object]} The rule's catalog id and its form configuration.
 */
const deserializeRule = ({ type, value }) => {
  if (type === RULE_CUSTOM) return [type, { policy: value || '' }];

  return [type, pickDeclaredFields(RULES, type, value)];
};

const patternLines = (text) =>
  String(text ?? '')
    .split('\n')
    .map((line) => line.replace(/\r$/, ''))
    .filter((line) => line.trim());

// The custom pattern fields, each persisted as one rule of its own target.
const CUSTOM_TOOL_CALL_PATTERNS = [
  { key: 'commandPatterns', target: 'command', patternsKey: 'blocked_patterns' },
  { key: 'filePatterns', target: 'file', patternsKey: 'path_patterns', operations: ['any'] },
  { key: 'mcpServerPatterns', target: 'mcp', patternsKey: 'server_patterns' },
];

/**
 * Fans the wizard's tool call entry out into one `ai_tool_call_control` rule per picked
 * preset and per custom pattern field. A preset takes the catalog's current patterns, so
 * saving again picks up a changed preset; the patterns stored with the rule are the
 * fallback when the catalog does not hold the preset.
 */
const serializeToolCallRules = (config, toolCallPresets) => {
  const presetRules = (config.presets ?? []).flatMap((presetId) => {
    const value =
      toolCallPresets.find(({ id }) => id === presetId)?.value ?? config.presetValues?.[presetId];

    return value
      ? [{ type: RULE_AI_TOOL_CALL_CONTROL, value: { ...value, preset_id: presetId } }]
      : [];
  });

  const customRules = CUSTOM_TOOL_CALL_PATTERNS.flatMap(
    ({ key, target, patternsKey, operations }) => {
      const patterns = patternLines(config[key]);

      if (!patterns.length) return [];

      const value = { target, ...(operations && { operations }), [patternsKey]: patterns };

      return [{ type: RULE_AI_TOOL_CALL_CONTROL, value }];
    },
  );

  const storedRules = (config.storedRules ?? []).map((value) => ({
    type: RULE_AI_TOOL_CALL_CONTROL,
    value,
  }));

  return [...presetRules, ...customRules, ...storedRules];
};

// The custom pattern field a stored value reads into, when the value is exactly the shape
// that field writes.
const customPatternField = (value) =>
  CUSTOM_TOOL_CALL_PATTERNS.find(
    ({ target, patternsKey, operations }) =>
      Array.isArray(value?.[patternsKey]) &&
      isEqual(omit(value, patternsKey), { target, ...(operations && { operations }) }),
  );

// Reverses serializeToolCallRules. A custom rule the text fields cannot show, such as a file
// rule for some operations or an MCP rule with tool patterns, is kept whole under
// `storedRules` so saving again writes it back unchanged.
const toolCallEntry = (rules) => {
  const presetRules = rules.filter(({ value }) => value?.preset_id);
  const customValues = rules.filter(({ value }) => !value?.preset_id).map(({ value }) => value);
  const storedRules = customValues.filter((value) => !customPatternField(value));
  const customLines = (custom) =>
    customValues
      .filter((value) => customPatternField(value) === custom)
      .flatMap((value) => value[custom.patternsKey])
      .join('\n');

  return [
    RULE_AI_TOOL_CALL_CONTROL,
    {
      presets: presetRules.map(({ value }) => value.preset_id),
      presetValues: Object.fromEntries(
        presetRules.map(({ value: { preset_id: presetId, ...value } }) => [presetId, value]),
      ),
      ...Object.fromEntries(
        CUSTOM_TOOL_CALL_PATTERNS.map((custom) => [custom.key, customLines(custom)]),
      ),
      ...(storedRules.length && { storedRules }),
    },
  ];
};

/**
 * Serializes the editor's form state into the policy data the API persists.
 *
 * The shapes here follow the write endpoints' declared params exactly —
 * anything else is dropped by the API on write:
 * - The trigger is persisted as `trigger_type` (the endpoints never adopted
 *   the prototype's `trigger_id` name).
 * - Rules and actions are `{ type, value }` pairs; configs live under `value`.
 * - There is no `trigger_config` param, and none of the shipped triggers
 *   declare config fields, so trigger config is not sent.
 *
 * @param {Object} [formState] - The editor's form state.
 * @param {string|null} [formState.trigger] - Selected trigger id.
 * @param {string[]} [formState.rules] - Selected rule ids.
 * @param {Object} [formState.ruleConfigs] - Rule configurations keyed by rule id.
 * @param {string[]} [formState.actions] - Selected action ids.
 * @param {Object} [formState.actionConfigs] - Action configurations keyed by action id.
 * @param {Object[]} [toolCallPresets] - The policy store's tool call presets.
 * @returns {{ trigger_type: (string|null), rules: Object[], actions: Object[] }}
 *   The policy data as persisted.
 */
export const serializePolicyData = (
  { trigger = null, rules = [], ruleConfigs = {}, actions = [], actionConfigs = {} } = {},
  toolCallPresets = [],
) => ({
  trigger_type: trigger,
  // The API takes one rule per { setting, value } pair, so the wizard's rows fan out
  // into one rule each. An incomplete row is not yet policy content. The row calls the
  // required value `expected`, which is the word the violation detail uses; `value` is the
  // word it is authored under.
  rules: rules.flatMap((id) => {
    if (id === RULE_SETTING_VALIDATION) {
      return ((ruleConfigs[id] || {}).expectations || [])
        .filter(completeExpectation)
        .map(({ setting, expected }) => ({ type: id, value: { setting, value: expected } }));
    }

    if (id === RULE_AI_TOOL_CALL_CONTROL) {
      return serializeToolCallRules(ruleConfigs[id] || {}, toolCallPresets);
    }

    return [serializeRule(id, ruleConfigs[id] || {})];
  }),
  actions: actions.map((id) => ({
    type: id,
    value: shownConfig(ACTIONS, id, actionConfigs[id] || {}),
  })),
});

const firstPerType = (entries) => {
  const seen = new Map();

  entries.forEach(([type, config]) => {
    if (!seen.has(type)) seen.set(type, config);
  });

  return [...seen.entries()];
};

/**
 * Reverses serializePolicyData: reads persisted policy data into the editor's
 * form state.
 *
 * @param {Object} [policyData] - The policy data as persisted.
 * @param {string} [policyData.trigger_type] - The trigger's catalog id.
 * @param {Object[]} [policyData.rules] - Rules as `{ type, value }` pairs.
 * @param {Object[]} [policyData.actions] - Actions as `{ type, value }` pairs.
 * @returns {Object} The editor's form state: selected ids under `trigger`, `rules`
 *   and `actions`, their configurations under `triggerConfig`, `ruleConfigs` and
 *   `actionConfigs`.
 */
export const deserializePolicyData = ({ trigger_type: triggerType, rules, actions } = {}) => {
  // Reverses the setting validation fan-out. Every persisted pair becomes one row of the
  // single wizard entry.
  const settingRules = (rules || []).filter(({ type }) => type === RULE_SETTING_VALIDATION);
  const settingEntry = [
    RULE_SETTING_VALIDATION,
    {
      expectations: settingRules.map(({ value }) => ({
        setting: value?.setting ?? '',
        expected: value?.value ?? null,
      })),
    },
  ];

  // Mapped in place rather than appended, so the collapsed entry keeps the position of the
  // first pair the author authored; `rules` order is the wizard's render order.
  const toolCallRules = (rules || []).filter(({ type }) => type === RULE_AI_TOOL_CALL_CONTROL);
  const toolCallRuleEntry = toolCallEntry(toolCallRules);

  const ruleEntries = firstPerType(
    (rules || []).map((rule) => {
      if (rule.type === RULE_SETTING_VALIDATION) return settingEntry;
      if (rule.type === RULE_AI_TOOL_CALL_CONTROL) return toolCallRuleEntry;

      return deserializeRule(rule);
    }),
  );

  const actionEntries = firstPerType(
    (actions || []).map(({ type, value }) => [type, pickDeclaredFields(ACTIONS, type, value)]),
  );

  return {
    trigger: triggerType || null,
    triggerConfig: {},
    rules: ruleEntries.map(([type]) => type),
    ruleConfigs: Object.fromEntries(ruleEntries),
    actions: actionEntries.map(([type]) => type),
    actionConfigs: Object.fromEntries(actionEntries),
  };
};

/**
 * @returns {Object} The empty form state for a policy that has nothing selected yet.
 */
export const emptyPolicyData = () => ({
  trigger: null,
  triggerConfig: {},
  rules: [],
  ruleConfigs: {},
  actions: [],
  actionConfigs: {},
});

const scopedProjectIds = (projects) => projects.map(({ id }) => getIdFromGraphQLId(id));

/**
 * Serializes the Scope step's state into the `policy_scope` hash the API
 * persists. The two shapes are unrelated: the Scope step holds GraphQL project
 * nodes (`gid://` ids) from the projects dropdown, while the store persists
 * criteria as plain arrays of numeric ids and rejects any other shape. "All
 * projects" serializes to an empty hash, which the store treats as applying
 * to every project.
 *
 * @param {Object} [scope] - The Scope step's state.
 * @param {string} [scope.mode] - SCOPE_ALL or SCOPE_SPECIFIC.
 * @param {Object[]} [scope.projects] - Included projects, with GraphQL ids.
 * @returns {Object} The policy scope as persisted.
 */
export const serializeScope = ({ mode = SCOPE_ALL, projects = [] } = {}) => {
  if (mode !== SCOPE_SPECIFIC || !projects.length) return {};

  return { projects: { including: scopedProjectIds(projects) } };
};

// A stored criterion entry is an id or an `{ id }` hash. A stored `excluding`
// list has no wizard representation at all: it survives a save only while the
// Scope step is untouched (the scopeChanged guard skips policy_scope on
// update), and editing the scope rebuilds policy_scope from the wizard's
// include-only state and drops it. Accepted gap until the Scope step can
// author exclusions again.
const scopedIds = (criterion) =>
  (Array.isArray(criterion) ? criterion : [])
    .map((entry) => (isObject(entry) ? entry.id : entry))
    .filter((id) => id != null);

const toScopedProject = (id) => ({ id: convertToGraphQLId(TYPENAME_PROJECT, id) });

/**
 * Reverses serializeScope: reads a persisted `policy_scope` into the Scope
 * step's state. Only project ids survive the round trip, so the projects come
 * back as id-only stubs the project dropdowns resolve.
 *
 * @param {Object} [policyScope] - The policy scope as persisted.
 * @returns {{ mode: string, projects: Object[] }}
 */
export const deserializeScope = (policyScope) => {
  const including = scopedIds(policyScope?.projects?.including);

  return {
    mode: including.length ? SCOPE_SPECIFIC : SCOPE_ALL,
    projects: including.map(toScopedProject),
  };
};

/**
 * Serializes everything the wizard edits into the params the create and update
 * endpoints accept.
 *
 * @param {Object} wizardState
 * @param {string} wizardState.name
 * @param {string} wizardState.description
 * @param {string} wizardState.mode - Enforcement mode.
 * @param {Object} wizardState.scope - The Scope step's state.
 * @param {Object} wizardState.policyData - The Build step's form state.
 * @param {Object[]} [wizardState.toolCallPresets] - The policy store's tool call presets.
 * @returns {Object} The request params for the Policy Store write endpoints.
 */
export const serializePolicyParams = ({
  name,
  description,
  mode,
  scope,
  policyData,
  toolCallPresets = [],
}) => ({
  // Trimmed on create and on update alike, so names differing only by
  // surrounding whitespace collide with the store's duplicate-name check
  // instead of listing as look-alikes.
  name: name.trim(),
  description,
  mode,
  policy_scope: serializeScope(scope),
  ...serializePolicyData(policyData, toolCallPresets),
});
