import { shallowMount } from '@vue/test-utils';
import ProjectCell from '~/ci/admin/jobs_table/components/cells/project_cell.vue';
import LinkCell from '~/ci/runner/components/cells/link_cell.vue';

const createJob = (project) => ({ pipeline: { project } });

describe('Project cell', () => {
  let wrapper;

  const findProjectLink = () => wrapper.findComponent(LinkCell);

  const createComponent = (job) => {
    wrapper = shallowMount(ProjectCell, { propsData: { job } });
  };

  it("links the project's full path to its `webPath`", () => {
    createComponent(
      createJob({
        fullPath: 'gitlab-org/gitlab',
        webPath: '/gitlab-org/gitlab',
        webUrl: 'http://gdk.test:3000/gitlab-org/gitlab',
      }),
    );

    expect(findProjectLink().text()).toBe('gitlab-org/gitlab');
    expect(findProjectLink().props('href')).toBe('/gitlab-org/gitlab');
  });

  it('renders no href when the project has no `webPath`', () => {
    createComponent(createJob({ fullPath: 'gitlab-org/gitlab', webPath: null }));

    expect(findProjectLink().text()).toBe('gitlab-org/gitlab');
    expect(findProjectLink().props('href')).toBe(null);
  });
});
