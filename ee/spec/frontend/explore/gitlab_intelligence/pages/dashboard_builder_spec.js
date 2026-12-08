import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import DashboardBuilderPage from 'ee/explore/gitlab_intelligence/pages/dashboard_builder.vue';

describe('GitlabIntelligenceDashboardBuilder', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(DashboardBuilderPage, { propsData: props });
  };

  const findHeading = () => wrapper.findComponent(PageHeading);

  it('is headed as a new dashboard without an id', () => {
    createComponent();

    expect(findHeading().props('heading')).toBe('New dashboard');
  });

  it('is headed as an edited dashboard with an id', () => {
    createComponent({ id: '7' });

    expect(findHeading().props('heading')).toBe('Edit dashboard');
  });
});
