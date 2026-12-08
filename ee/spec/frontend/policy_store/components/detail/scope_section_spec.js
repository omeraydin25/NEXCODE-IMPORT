import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlLink } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo from 'helpers/mock_apollo_helper';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import ScopeSection from 'ee/policy_store/components/detail/scope_section.vue';
import SummarySection from 'ee/policy_store/components/detail/summary_section.vue';
import getOrganizationProjects from 'ee/policy_store/graphql/get_organization_projects.query.graphql';
import getGroupProjects from 'ee/security_orchestration/graphql/queries/get_group_projects.query.graphql';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

describe('PolicyScopeSection', () => {
  let wrapper;
  let organizationHandler;
  let groupHandler;

  const pageInfo = {
    hasNextPage: false,
    hasPreviousPage: false,
    startCursor: null,
    endCursor: null,
    __typename: 'PageInfo',
  };

  const project = (id, fullPath) => ({
    id: `gid://gitlab/Project/${id}`,
    name: fullPath.split('/').pop(),
    fullPath,
    repository: { rootRef: 'main', __typename: 'Repository' },
    __typename: 'Project',
  });

  const organizationResponse = (nodes) => ({
    data: {
      organization: {
        id: 'gid://gitlab/Organizations::Organization/1',
        projects: { nodes, pageInfo, __typename: 'ProjectConnection' },
        __typename: 'Organization',
      },
    },
  });

  const groupResponse = (nodes) => ({
    data: {
      group: {
        id: 'gid://gitlab/Group/1',
        projects: {
          nodes: nodes.map((node) => ({
            ...node,
            group: { id: 'gid://gitlab/Group/1', __typename: 'Group' },
          })),
          pageInfo,
          __typename: 'ProjectConnection',
        },
        __typename: 'Group',
      },
    },
  });

  const createComponent = async ({ policyScope = null, groupPath } = {}) => {
    wrapper = shallowMountExtended(ScopeSection, {
      apolloProvider: createMockApollo([
        [getOrganizationProjects, organizationHandler],
        [getGroupProjects, groupHandler],
      ]),
      propsData: { policyScope, groupPath },
      provide: { organizationId: '1' },
      stubs: {
        SummarySection: stubComponent(SummarySection, {
          template: '<section><slot></slot></section>',
        }),
      },
    });
    await waitForPromises();
  };

  const findProjects = () => wrapper.findAllByTestId('scope-project');

  beforeEach(() => {
    organizationHandler = jest
      .fn()
      .mockResolvedValue(
        organizationResponse([project(1, 'flightjs/flight'), project(2, 'flightjs/web')]),
      );
    groupHandler = jest.fn().mockResolvedValue(groupResponse([project(1, 'flightjs/flight')]));
  });

  it('renders inside a summary section titled Applied scope', async () => {
    await createComponent();

    expect(wrapper.findComponent(SummarySection).props()).toMatchObject({
      label: 'Applied scope',
      testid: 'scope',
    });
  });

  describe('when the policy is not limited to any projects', () => {
    it.each`
      owner             | groupPath     | help
      ${'organization'} | ${undefined}  | ${'Every project in this organization, including newly created ones'}
      ${'group'}        | ${'flightjs'} | ${'Every project in this group, including newly created ones'}
    `('applies to every project in the owning $owner', async ({ groupPath, help }) => {
      await createComponent({ groupPath });

      expect(wrapper.findByTestId('scope-all').text()).toBe('All projects');
      expect(wrapper.text()).toContain(help);
      expect(organizationHandler).not.toHaveBeenCalled();
      expect(groupHandler).not.toHaveBeenCalled();
    });
  });

  describe('when the policy is limited to selected projects', () => {
    const policyScope = { projects: { including: [1, { id: 2 }] } };

    it('looks the projects up in the organization by id', async () => {
      await createComponent({ policyScope });

      expect(organizationHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          id: 'gid://gitlab/Organizations::Organization/1',
          projectIds: ['gid://gitlab/Project/1', 'gid://gitlab/Project/2'],
        }),
      );
    });

    it('looks the projects up in the group that owns the policy', async () => {
      await createComponent({ policyScope, groupPath: 'flightjs' });

      expect(groupHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          fullPath: 'flightjs',
          projectIds: ['gid://gitlab/Project/1', 'gid://gitlab/Project/2'],
        }),
      );
      expect(organizationHandler).not.toHaveBeenCalled();
    });

    it('looks each project up once when the scope repeats it', async () => {
      await createComponent({ policyScope: { projects: { including: [1, { id: 1 }, 2] } } });

      expect(organizationHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          projectIds: ['gid://gitlab/Project/1', 'gid://gitlab/Project/2'],
        }),
      );
      expect(wrapper.findByTestId('scope-specific').text()).toBe('2 projects');
      expect(wrapper.findByTestId('scope-hidden-projects').exists()).toBe(false);
    });

    it('shows a loading icon while the projects load', async () => {
      organizationHandler.mockReturnValue(new Promise(() => {}));

      await createComponent({ policyScope });

      expect(wrapper.findByTestId('scope-loading').exists()).toBe(true);
    });

    it('counts and links each selected project', async () => {
      await createComponent({ policyScope });

      expect(wrapper.findByTestId('scope-specific').text()).toBe('2 projects');
      expect(findProjects()).toHaveLength(2);
      expect(findProjects().at(0).findComponent(GlLink).attributes('href')).toBe(
        '/flightjs/flight',
      );
      expect(findProjects().at(0).text()).toContain('flightjs/flight');
      expect(wrapper.findByTestId('scope-hidden-projects').exists()).toBe(false);
    });

    it('counts the selected projects the lookup did not return', async () => {
      organizationHandler.mockResolvedValue(organizationResponse([project(1, 'flightjs/flight')]));

      await createComponent({ policyScope });

      expect(findProjects()).toHaveLength(1);
      expect(wrapper.findByTestId('scope-hidden-projects').text()).toBe('1 project not shown');
    });

    it('says the projects could not be loaded when the lookup fails', async () => {
      organizationHandler.mockRejectedValue(new Error('API is down'));

      await createComponent({ policyScope });

      expect(wrapper.findByTestId('scope-specific').text()).toBe('2 projects');
      expect(wrapper.findByTestId('scope-projects-failed').exists()).toBe(true);
      expect(findProjects()).toHaveLength(0);
      expect(wrapper.findByTestId('scope-hidden-projects').exists()).toBe(false);
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });
});
