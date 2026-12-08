import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import GitlabIntelligenceApp from 'ee/explore/gitlab_intelligence/components/app.vue';

describe('GitlabIntelligenceApp', () => {
  it('renders the current page', () => {
    const wrapper = shallowMountExtended(GitlabIntelligenceApp, {
      stubs: { RouterView: { template: '<div data-testid="page"></div>' } },
    });

    expect(wrapper.findByTestId('page').exists()).toBe(true);
  });
});
