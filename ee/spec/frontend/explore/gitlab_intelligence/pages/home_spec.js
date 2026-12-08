import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import HomePage from 'ee/explore/gitlab_intelligence/pages/home.vue';

describe('GitlabIntelligenceHome', () => {
  it('renders the page heading', () => {
    const wrapper = shallowMountExtended(HomePage);

    expect(wrapper.findComponent(PageHeading).props('heading')).toBe('GitLab Intelligence');
  });
});
