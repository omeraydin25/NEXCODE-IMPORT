import fs from 'fs';
import path from 'path';
import {
  TOOL_CALL_PRESET_TEXT,
  prefillToolCallMessages,
} from 'ee/policy_store/catalog/tool_call_presets';

const CATALOG_DIR = path.join(
  __dirname,
  '../../../../../gems/gitlab-policy-store/lib/gitlab/policy_store/tool_call_catalog',
);

const gemPresets = fs
  .readdirSync(CATALOG_DIR)
  .filter((file) => file.endsWith('.json'))
  .map((file) => JSON.parse(fs.readFileSync(path.join(CATALOG_DIR, file), 'utf8')));

describe('tool call preset text', () => {
  it('translates exactly the presets the gem catalog serves', () => {
    expect(Object.keys(TOOL_CALL_PRESET_TEXT).sort()).toEqual(
      gemPresets.map(({ id }) => id).sort(),
    );
  });

  it.each(gemPresets.map((preset) => [preset.id, preset]))(
    'keeps the English text of %s in step with the gem catalog',
    (id, { name, description, message }) => {
      expect(TOOL_CALL_PRESET_TEXT[id]).toEqual({ name, description, message });
    },
  );
});

describe('prefillToolCallMessages', () => {
  const presets = [
    { id: 'ci', action: 'ask_user', message: 'Change CI?' },
    { id: 'keys', action: 'block', message: 'Keys are blocked.' },
    { id: 'publish', action: 'block', message: 'Publishing is blocked.' },
  ];

  const policyData = ({ actionConfigs = {}, presetIds = ['ci', 'keys', 'publish'] } = {}) => ({
    rules: ['ai_tool_call_control'],
    ruleConfigs: { ai_tool_call_control: { presets: presetIds } },
    actions: ['block'],
    actionConfigs,
  });

  it('fills an empty message with the first picked preset that has the selected action', () => {
    expect(prefillToolCallMessages(policyData(), presets).actionConfigs).toEqual({
      block: { message: 'Keys are blocked.' },
    });
  });

  it('keeps a message the author wrote', () => {
    const data = policyData({ actionConfigs: { block: { message: 'Mine' } } });

    expect(prefillToolCallMessages(data, presets)).toBe(data);
  });

  it('leaves the message empty when no picked preset has the selected action', () => {
    const data = policyData({ presetIds: ['ci'] });

    expect(prefillToolCallMessages(data, presets)).toBe(data);
  });

  it('ignores presets left in the config once the rule is gone', () => {
    const data = { ...policyData(), rules: ['setting_validation'] };

    expect(prefillToolCallMessages(data, presets)).toBe(data);
  });
});
