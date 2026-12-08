import { GlEmptyState } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import TestCaseEmptyState from '~/work_items/list/components/test_case_empty_state.vue';

describe('TestCaseEmptyState component', () => {
  let wrapper;

  const findGlEmptyState = () => wrapper.findComponent(GlEmptyState);
  const findNewTestCaseButton = () => wrapper.find('[data-testid="new-test-case-button"]');

  const createComponent = ({ slots } = {}) => {
    wrapper = shallowMount(TestCaseEmptyState, {
      slots,
      stubs: { GlEmptyState },
    });
  };

  it('renders empty state', () => {
    createComponent();

    expect(findGlEmptyState().props()).toMatchObject({
      title: 'Improve quality with test cases',
      description:
        'Create testing scenarios by defining project conditions in your development platform.',
      illustrationName: 'empty-todos-md',
    });
  });

  it('renders the new test case button slot', () => {
    createComponent({
      slots: { 'new-test-case-button': '<button data-testid="new-test-case-button" />' },
    });

    expect(findNewTestCaseButton().exists()).toBe(true);
  });
});
