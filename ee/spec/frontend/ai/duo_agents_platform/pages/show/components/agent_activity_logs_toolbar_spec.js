import { GlCollapsibleListbox, GlSearchBoxByType } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentActivityLogsToolbar from 'ee/ai/duo_agents_platform/pages/show/components/agent_activity_logs_toolbar.vue';

describe('AgentActivityLogsToolbar', () => {
  let wrapper;

  const createComponent = ({ props = {} } = {}) => {
    wrapper = shallowMountExtended(AgentActivityLogsToolbar, {
      propsData: { ...props },
    });
  };

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findLabel = () => wrapper.findByTestId('message-kinds-label');
  const findToolbar = () => wrapper.findByTestId('activity-logs-toolbar');
  const findSearchBox = () => wrapper.findComponent(GlSearchBoxByType);

  describe('listbox', () => {
    beforeEach(() => createComponent());

    it('renders a multi-select of the message kinds', () => {
      expect(findListbox().props()).toMatchObject({
        multiple: true,
        selected: [],
        headerText: 'Filter by type',
        resetButtonLabel: 'Clear',
        icon: 'filter',
      });
      expect(findListbox().props('items')).toEqual([
        { value: 'PROMPT', text: 'User prompts' },
        { value: 'RESPONSE', text: 'AI responses' },
        { value: 'STEP', text: 'Intermediate steps' },
        { value: 'TOOL', text: 'Tool calls' },
      ]);
    });

    it('names the toggle with a visually hidden label', () => {
      expect(findLabel().text()).toBe('Filter by type');
      expect(findLabel().classes()).toContain('gl-sr-only');
      expect(findListbox().props('toggleAriaLabelledBy')).toBe(findLabel().attributes('id'));
    });

    it('emits kinds-change with the selection', () => {
      findListbox().vm.$emit('select', ['PROMPT', 'TOOL']);

      expect(wrapper.emitted('kinds-change')).toEqual([[['PROMPT', 'TOOL']]]);
    });

    it('emits kinds-change with no kinds on reset', () => {
      findListbox().vm.$emit('reset');

      expect(wrapper.emitted('kinds-change')).toEqual([[[]]]);
    });
  });

  describe.each`
    selectedKinds                             | toggleText
    ${[]}                                     | ${'All types'}
    ${['TOOL']}                               | ${'Tool calls'}
    ${['PROMPT', 'TOOL']}                     | ${'2 types'}
    ${['PROMPT', 'RESPONSE', 'STEP', 'TOOL']} | ${'All types'}
  `('with $selectedKinds selected', ({ selectedKinds, toggleText }) => {
    beforeEach(() => createComponent({ props: { selectedKinds } }));

    it(`marks the selection and reads "${toggleText}"`, () => {
      expect(findListbox().props('selected')).toEqual(selectedKinds);
      expect(findListbox().props('toggleText')).toBe(toggleText);
    });
  });

  describe('find in log', () => {
    describe('with no search term', () => {
      beforeEach(() => createComponent());

      it('renders an empty search box that reads "Find in log" inside a search landmark', () => {
        expect(findSearchBox().props('value')).toBe('');
        expect(findSearchBox().attributes('placeholder')).toBe('Find in log');
        expect(findToolbar().attributes('role')).toBe('search');
      });

      it('lets the search box debounce typing', () => {
        expect(findSearchBox().attributes('debounce')).toBe('250');
      });

      it('emits search-change with whatever the search box emits', () => {
        findSearchBox().vm.$emit('input', 'spec');
        findSearchBox().vm.$emit('input', 'spec');

        expect(wrapper.emitted('search-change')).toEqual([['spec'], ['spec']]);
      });
    });

    describe('with a term', () => {
      beforeEach(() => createComponent({ props: { searchTerm: 'spec' } }));

      it('fills the search box with the term', () => {
        expect(findSearchBox().props('value')).toBe('spec');
      });

      it('follows a new term from the parent', async () => {
        await wrapper.setProps({ searchTerm: 'other' });

        expect(findSearchBox().props('value')).toBe('other');
      });
    });
  });
});
