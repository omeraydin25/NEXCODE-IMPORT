import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DuoCodeReviewFeedbackLink from 'ee/notes/components/duo_code_review_feedback_link.vue';

describe('DuoCodeReviewFeedbackLink', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(DuoCodeReviewFeedbackLink, { propsData: props });
  };

  const findLink = () => wrapper.findComponent(GlButton);

  it('renders the "Leave feedback" link', () => {
    createComponent();

    expect(findLink().text()).toBe('Leave feedback');
  });

  it.each`
    level         | url
    ${undefined}  | ${'https://gitlab.com/gitlab-org/gitlab/-/issues/517386'}
    ${'lite'}     | ${'https://gitlab.com/gitlab-org/gitlab/-/issues/517386'}
    ${'standard'} | ${'https://gitlab.com/gitlab-org/gitlab/-/issues/641277'}
  `('links to $url when the level is $level', ({ level, url }) => {
    createComponent({ level });

    expect(findLink().attributes('href')).toBe(url);
  });
});
