import { GlBadge, GlPopover, GlSprintf } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import FalsePositiveBadge from 'ee/vulnerabilities/components/false_positive_badge.vue';

const TITLE = 'False positive detected';
const MESSAGE =
  'The scanner determined this vulnerability to be a false positive. Verify the evaluation before changing its status. %{linkStart}Learn more about false positive detection.%{linkEnd}';

describe('False positive badge component', () => {
  let wrapper;

  const createWrapper = (provide) => {
    return shallowMount(FalsePositiveBadge, {
      provide: {
        canViewFalsePositive: true,
        ...provide,
      },
    });
  };

  it('should render the alert badge', () => {
    wrapper = createWrapper();

    expect(wrapper.findComponent(GlPopover).props('title')).toEqual(TITLE);
    expect(wrapper.findComponent(GlSprintf).props('message')).toEqual(MESSAGE);

    expect(wrapper.element).toMatchSnapshot();
  });

  it('should not render the alert badge when canViewFalsePositive is false', () => {
    wrapper = createWrapper({ canViewFalsePositive: false });

    expect(wrapper.findComponent(GlBadge).exists()).toEqual(false);
  });
});
