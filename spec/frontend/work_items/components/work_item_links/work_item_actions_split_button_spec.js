import { GlDisclosureDropdown, GlDisclosureDropdownGroup, GlPopover, GlIcon } from '@gitlab/ui';
import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import WorkItemActionsSplitButton from '~/work_items/components/work_item_links/work_item_actions_split_button.vue';

const okrActions = [
  {
    name: 'Objective',
    items: [
      {
        text: 'New objective',
      },
      {
        text: 'Existing objective',
      },
    ],
  },
  {
    name: 'Key result',
    items: [
      {
        text: 'New key result',
      },
      {
        text: 'Existing key result',
      },
    ],
  },
];

const okrActionsAtLimit = [
  {
    name: 'Objective',
    atDepthLimit: true,
    items: [
      {
        text: 'New objective',
        extraAttrs: {
          disabled: true,
        },
      },
      {
        text: 'Existing objective',
        extraAttrs: {
          disabled: true,
        },
      },
    ],
  },
];

describe('WorkItemActionsSplitButton', () => {
  let wrapper;

  const createComponent = ({ actions = okrActions } = {}) => {
    wrapper = mountExtended(WorkItemActionsSplitButton, {
      propsData: {
        actions,
      },
      stubs: {
        GlDisclosureDropdown,
      },
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
    });
  };

  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findTooltip = () => getBinding(findDropdown().element, 'gl-tooltip');
  const findToggleButton = () => wrapper.findByRole('button', { name: 'Add item' });
  const findAllGroups = () => wrapper.findAllComponents(GlDisclosureDropdownGroup);
  const findGroup = (i = 0) => wrapper.findAllComponents(GlDisclosureDropdownGroup).at(i);
  const findPopover = () => wrapper.findComponent(GlPopover);
  const findInfoIcon = () => wrapper.findComponent(GlIcon);

  it('gives the toggle an accessible name with screen-reader-only text', async () => {
    createComponent();

    expect(findDropdown().props()).toMatchObject({
      toggleText: 'Add item',
      textSrOnly: true,
    });
    expect(findTooltip().value).toBe('Add item');
    expect(findToggleButton().exists()).toBe(true);

    findDropdown().vm.$emit('shown');
    await nextTick();

    expect(findTooltip().value).toBe('');
    expect(findToggleButton().exists()).toBe(true);
  });

  it('renders objective and key results sections', () => {
    createComponent();

    expect(findAllGroups()).toHaveLength(okrActions.length);
    expect(findGroup(0).props('group').name).toBe('Objective');
    expect(findGroup(1).props('group').name).toBe('Key result');
    expect(findGroup(0).props('group').items).toEqual([
      expect.objectContaining({ text: 'New objective' }),
      expect.objectContaining({ text: 'Existing objective' }),
    ]);
    expect(findGroup(1).props('group').items).toEqual([
      expect.objectContaining({ text: 'New key result' }),
      expect.objectContaining({ text: 'Existing key result' }),
    ]);
  });

  it('receives correct data if a group reached the limit', () => {
    createComponent({ actions: okrActionsAtLimit });

    expect(findGroup(0).props('group').atDepthLimit).toBe(true);

    findGroup(0)
      .props('group')
      .items.forEach((item) => {
        expect(item.extraAttrs.disabled).toBe(true);
      });
  });

  it('renders popover and info icon if a group reached the limit', () => {
    createComponent({ actions: okrActionsAtLimit });

    expect(findPopover().exists()).toBe(true);
    expect(findInfoIcon().exists()).toBe(true);
  });
});
