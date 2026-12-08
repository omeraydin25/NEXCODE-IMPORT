import { GlButton } from '@gitlab/ui';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AppLink from '~/gitlab_apps/components/app_link.vue';

describe('AppLink', () => {
  let wrapper;

  const app = {
    id: 'gitlab_app_planner',
    title: 'GitLab Planner',
    icon: 'planning',
    link: '/group/project/-/apps/planner?pipeline_id=1',
  };

  const findButton = () => wrapper.findComponent(GlButton);

  it('links to the app page with its icon and title', () => {
    wrapper = shallowMountExtended(AppLink, { propsData: { app } });

    expect(findButton().props('icon')).toBe('planning');
    expect(findButton().attributes('href')).toBe(app.link);
    expect(findButton().text()).toBe('GitLab Planner');
  });

  it('opens the app page in the same tab', () => {
    wrapper = mountExtended(AppLink, { propsData: { app } });

    expect(wrapper.find('a').attributes('target')).toBeUndefined();
  });
});
