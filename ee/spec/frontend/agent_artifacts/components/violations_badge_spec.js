import { GlBadge } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ViolationsBadge from 'ee/agent_artifacts/components/violations_badge.vue';

describe('ViolationsBadge', () => {
  let wrapper;

  const createComponent = (count) => {
    wrapper = shallowMountExtended(ViolationsBadge, {
      propsData: { count },
      stubs: { GlBadge },
    });
  };

  const findBadge = () => wrapper.findComponent(GlBadge);

  it.each`
    count   | text
    ${1}    | ${'1 violation'}
    ${3}    | ${'3 violations'}
    ${1200} | ${'1,200 violations'}
  `('shows $text as a danger badge', ({ count, text }) => {
    createComponent(count);

    expect(findBadge().text()).toBe(text);
    expect(findBadge().props()).toMatchObject({ variant: 'danger', icon: 'warning' });
  });

  it.each([0, null])('shows nothing for %s', (count) => {
    createComponent(count);

    expect(findBadge().exists()).toBe(false);
  });
});
