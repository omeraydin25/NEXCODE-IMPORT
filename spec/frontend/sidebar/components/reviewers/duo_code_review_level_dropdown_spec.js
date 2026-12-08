import { GlDisclosureDropdown, GlDisclosureDropdownItem } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import DuoCodeReviewLevelDropdown from '~/sidebar/components/reviewers/duo_code_review_level_dropdown.vue';

describe('DuoCodeReviewLevelDropdown', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(DuoCodeReviewLevelDropdown, {
      propsData: { defaultLevel: 'LITE', ...props },
    });
  };

  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findItems = () => wrapper.findAllComponents(GlDisclosureDropdownItem);

  it.each`
    lastLevel     | toggleText
    ${'STANDARD'} | ${'Standard'}
    ${null}       | ${'Lite'}
  `('shows $toggleText when the last level is $lastLevel', ({ lastLevel, toggleText }) => {
    createComponent({ lastLevel });

    expect(findDropdown().props()).toMatchObject({
      toggleText,
      toggleAriaLabel: `Review level: ${toggleText}`,
    });
  });

  it('marks the last and default levels', () => {
    createComponent({ lastLevel: 'STANDARD' });

    expect(findItems().wrappers.map((item) => item.text().replace(/\s+/g, ' '))).toEqual([
      'Lite Default Fast review for routine changes',
      'Standard Last run Thorough review for complex changes, including more of the codebase',
    ]);
  });

  it('emits the selected level', () => {
    createComponent();

    findDropdown().props('items')[0].action();

    expect(wrapper.emitted('select')).toEqual([['LITE']]);
  });

  it('disables the dropdown', () => {
    createComponent({ disabled: true });

    expect(findDropdown().props('disabled')).toBe(true);
  });
});
