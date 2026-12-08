import { GlAvatarLink } from '@gitlab/ui';
import { mount } from '@vue/test-utils';
import AssigneeAvatars from '~/explore/analytics_dashboards/components/visualizations/data_table/assignee_avatars.vue';

describe('AssigneeAvatars', () => {
  it('links each assignee avatar to the assignee `webPath`', () => {
    const wrapper = mount(AssigneeAvatars, {
      propsData: {
        nodes: [
          {
            name: 'GitLab',
            webPath: '/gitlab-org/gitlab',
          },
          {
            name: 'GitLab UI',
            webPath: '/gitlab-org/gitlab-ui',
          },
        ],
      },
    });

    const links = wrapper.findAllComponents(GlAvatarLink);
    expect(links).toHaveLength(2);
    expect(links.at(0).attributes()).toMatchObject({
      title: 'GitLab',
      href: '/gitlab-org/gitlab',
    });
    expect(links.at(1).attributes()).toMatchObject({
      title: 'GitLab UI',
      href: '/gitlab-org/gitlab-ui',
    });
  });
});
