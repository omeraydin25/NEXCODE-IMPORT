import { GlCollapsibleListbox } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import ToolCallPresetsField from 'ee/policy_store/components/editor/fields/tool_call_presets_field.vue';

describe('ToolCallPresetsField', () => {
  let wrapper;

  const field = {
    key: 'presets',
    label: 'Built-in rules',
    options: [
      { id: 'command_publish_artifacts', label: 'Prevent publishing', target: 'command' },
      {
        id: 'file_shell_history',
        label: 'Shell history',
        description: 'Blocks shell history.',
        target: 'file',
      },
      { id: 'file_ssh_keys', label: 'SSH keys', target: 'file' },
      { id: 'mcp_known_malicious_servers', label: 'Malicious servers', target: 'mcp' },
    ],
  };

  const createComponent = (props = {}) => {
    wrapper = mountExtended(ToolCallPresetsField, { propsData: { field, ...props } });
  };

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findSelected = () => wrapper.findByTestId('selected-presets');

  it('groups the presets by the kind of tool call they match', () => {
    createComponent();

    expect(findListbox().props('items')).toEqual([
      {
        text: 'Commands',
        options: [{ value: 'command_publish_artifacts', text: 'Prevent publishing' }],
      },
      {
        text: 'Files',
        options: [
          { value: 'file_shell_history', text: 'Shell history' },
          { value: 'file_ssh_keys', text: 'SSH keys' },
        ],
      },
      {
        text: 'MCP servers',
        options: [{ value: 'mcp_known_malicious_servers', text: 'Malicious servers' }],
      },
    ]);
  });

  it('allows picking several presets', () => {
    createComponent();

    expect(findListbox().props()).toMatchObject({ multiple: true, searchable: true });
  });

  it('filters the presets by the search', async () => {
    createComponent();

    await findListbox().vm.$emit('search', 'ssh');

    expect(findListbox().props('items')).toEqual([
      { text: 'Files', options: [{ value: 'file_ssh_keys', text: 'SSH keys' }] },
    ]);
  });

  it('emits the picked preset ids', () => {
    createComponent();

    findListbox().vm.$emit('select', ['file_ssh_keys']);

    expect(wrapper.emitted('input')).toEqual([[['file_ssh_keys']]]);
  });

  it('shows the picked presets on edit', () => {
    createComponent({ value: ['file_shell_history', 'retired_preset'] });

    expect(findListbox().props()).toMatchObject({
      selected: ['file_shell_history', 'retired_preset'],
      toggleText: '2 built-in rules',
    });
    expect(findSelected().text()).toContain('Shell history');
    expect(findSelected().text()).toContain('Blocks shell history.');
    expect(findSelected().text()).toContain('retired_preset');
  });

  it('prompts for a pick when none is selected', () => {
    createComponent();

    expect(findListbox().props('toggleText')).toBe('Select built-in rules');
    expect(findSelected().exists()).toBe(false);
  });
});
