import { GlBadge } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DuoCodeReviewLevelBadge from 'ee/notes/components/duo_code_review_level_badge.vue';

describe('DuoCodeReviewLevelBadge', () => {
  let wrapper;

  const createComponent = (level) => {
    wrapper = shallowMountExtended(DuoCodeReviewLevelBadge, { propsData: { level } });
  };

  const findBadge = () => wrapper.findComponent(GlBadge);

  it.each`
    level         | label
    ${'lite'}     | ${'Lite review'}
    ${'standard'} | ${'Standard review'}
  `('shows the $level review level', ({ level, label }) => {
    createComponent(level);

    expect(findBadge().text()).toBe(label);
  });

  it('does not render an unknown level', () => {
    createComponent('deep');

    expect(findBadge().exists()).toBe(false);
  });
});
