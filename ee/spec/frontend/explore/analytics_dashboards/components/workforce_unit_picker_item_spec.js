import { GlButton, GlFormCheckbox, GlTruncate } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective } from 'helpers/vue_mock_directive';
import WorkforceUnitPickerItem from 'ee/explore/analytics_dashboards/components/workforce_unit_picker_item.vue';

describe('WorkforceUnitPickerItem', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(WorkforceUnitPickerItem, {
      propsData: { value: 'eng', text: 'Engineering', ...props },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
    });
  };

  const findCheckbox = () => wrapper.findComponent(GlFormCheckbox);
  const findExpandButton = () => wrapper.findComponent(GlButton);
  const findParent = () => wrapper.findByTestId('workforce-unit-picker-item-parent');
  const findConnectors = () => wrapper.findAllByTestId('workforce-unit-picker-connector');

  it('renders the name in a presentational checkbox', () => {
    createComponent();

    expect(wrapper.findComponent(GlTruncate).props('text')).toBe('Engineering');
    expect(findCheckbox().attributes('aria-hidden')).toBe('true');
    expect(findCheckbox().props()).toMatchObject({ checked: false, indeterminate: false });
  });

  it('passes the selected, partial and disabled states to the checkbox', () => {
    createComponent({ selected: true, indeterminate: true, disabled: true });

    expect(findCheckbox().props()).toMatchObject({
      checked: true,
      indeterminate: true,
      disabled: true,
    });
  });

  it('has no expand button without children', () => {
    createComponent();

    expect(findExpandButton().exists()).toBe(false);
  });

  describe('when expandable', () => {
    it('shows a chevron for pointers only, pointing right while collapsed', () => {
      createComponent({ expandable: true });

      expect(findExpandButton().props('icon')).toBe('chevron-right');
      expect(findExpandButton().attributes()).toMatchObject({
        'aria-hidden': 'true',
        tabindex: '-1',
      });
    });

    it('points the chevron down while expanded', () => {
      createComponent({ expandable: true, expanded: true });

      expect(findExpandButton().props('icon')).toBe('chevron-down');
    });

    it('emits toggle-expanded when clicked', () => {
      createComponent({ expandable: true });
      findExpandButton().vm.$emit('click', new Event('click'));

      expect(wrapper.emitted('toggle-expanded')).toHaveLength(1);
    });
  });

  describe('tree state for screen readers', () => {
    const findState = () => wrapper.findByTestId('workforce-unit-picker-item-state');

    it.each`
      props                                             | text
      ${{ level: 2 }}                                   | ${'Level 2'}
      ${{ level: 1, expandable: true }}                 | ${'Level 1, collapsed'}
      ${{ level: 1, expandable: true, expanded: true }} | ${'Level 1, expanded'}
    `('states $text', ({ props, text }) => {
      createComponent(props);

      expect(findState().text()).toBe(text);
    });

    it('states nothing outside the tree', () => {
      createComponent({ expandable: true });

      expect(findState().exists()).toBe(false);
    });
  });

  it('draws one connector per level of depth', () => {
    createComponent({ depth: 2 });

    expect(findConnectors()).toHaveLength(2);
  });

  it('draws no connector at the top level', () => {
    createComponent();

    expect(findConnectors()).toHaveLength(0);
  });

  it('names the parent when given one', () => {
    createComponent({ parentName: 'Acme' });

    expect(findParent().text()).toBe('Acme');
  });

  it('names no parent by default', () => {
    createComponent();

    expect(findParent().exists()).toBe(false);
  });
});
