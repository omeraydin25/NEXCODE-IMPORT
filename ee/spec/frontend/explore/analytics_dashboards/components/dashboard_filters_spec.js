import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DashboardFiltersEE from 'ee/explore/analytics_dashboards/components/dashboard_filters.vue';
import getOrganizationPermissionsQuery from 'ee/explore/analytics_dashboards/graphql/get_organization_permissions.query.graphql';
import DashboardFilters from '~/explore/analytics_dashboards/components/dashboard_filters.vue';
import { captureException } from '~/sentry/sentry_browser_wrapper';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

describe('DashboardFiltersEE', () => {
  let wrapper;
  let organizationPermissionsHandler;

  const dashboardScope = { showOrganization: true, requirePermissions: ['readProAiAnalytics'] };

  const organizationPermissionsResponse = (userPermissions = { readProAiAnalytics: true }) => ({
    data: {
      organization: {
        __typename: 'Organization',
        id: 'gid://gitlab/Organizations::Organization/1',
        userPermissions: { __typename: 'OrganizationPermissions', ...userPermissions },
      },
    },
  });

  const createComponent = ({
    scope = dashboardScope,
    organizationScope = true,
    handler = jest.fn().mockResolvedValue(organizationPermissionsResponse()),
    props = {},
    listeners = {},
  } = {}) => {
    organizationPermissionsHandler = handler;

    wrapper = shallowMountExtended(DashboardFiltersEE, {
      apolloProvider: createMockApollo([[getOrganizationPermissionsQuery, handler]]),
      propsData: { dashboardFilters: { scope }, ...props },
      listeners,
      provide: { glFeatures: { exploreDashboardsOrganizationScope: organizationScope } },
    });
  };

  const createWithPermissions = async (options) => {
    createComponent(options);
    await waitForPromises();
  };

  const findDashboardFilters = () => wrapper.findComponent(DashboardFilters);

  describe('passing through to the CE filters', () => {
    const scopePaths = ['gitlab-org'];

    beforeEach(() => createWithPermissions({ props: { scopePaths, hasNamespace: true } }));

    it('hands over the dashboard filters config and the other props', () => {
      expect(findDashboardFilters().props()).toMatchObject({
        dashboardFilters: { scope: dashboardScope },
        scopePaths,
        hasNamespace: true,
      });
    });
  });

  it('forwards the CE filters events to the page', async () => {
    const onSetScope = jest.fn();
    const payload = [{ id: 1, fullPath: 'gitlab-org', type: 'Group' }];

    await createWithPermissions({ listeners: { 'set-scope': onSetScope } });
    findDashboardFilters().vm.$emit('set-scope', payload);

    expect(onSetScope).toHaveBeenCalledWith(payload);
  });

  describe('the Organization option', () => {
    it('does not query the organization when the dashboard does not opt in', async () => {
      await createWithPermissions({ scope: { requirePermissions: ['readProAiAnalytics'] } });

      expect(organizationPermissionsHandler).not.toHaveBeenCalled();
      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });

    it('does not query the organization when the feature flag is off', async () => {
      await createWithPermissions({ organizationScope: false });

      expect(organizationPermissionsHandler).not.toHaveBeenCalled();
      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });

    it('holds back the filters until the permissions load', async () => {
      createComponent();

      expect(findDashboardFilters().exists()).toBe(false);

      await waitForPromises();

      expect(findDashboardFilters().exists()).toBe(true);
    });

    it('is offered when the user holds the organization ability the dashboard requires', async () => {
      await createWithPermissions();

      expect(findDashboardFilters().props('showOrganization')).toBe(true);
    });

    it('ignores the group-only permissions on the ignore list', async () => {
      await createWithPermissions({
        scope: {
          ...dashboardScope,
          requirePermissions: ['readProAiAnalytics', 'readEnterpriseAiAnalytics'],
        },
      });

      expect(findDashboardFilters().props('showOrganization')).toBe(true);
    });

    it('is not offered when the user lacks the ability, as on GitLab.com', async () => {
      await createWithPermissions({
        handler: jest
          .fn()
          .mockResolvedValue(organizationPermissionsResponse({ readProAiAnalytics: false })),
      });

      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });

    it('is not offered when the dashboard requires no permissions', async () => {
      await createWithPermissions({ scope: { showOrganization: true } });

      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });

    it('is not offered when every required permission is ignored', async () => {
      await createWithPermissions({
        scope: { showOrganization: true, requirePermissions: ['readEnterpriseAiAnalytics'] },
      });

      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });

    it('is not offered when a required permission is unknown to the organization', async () => {
      await createWithPermissions({
        scope: {
          ...dashboardScope,
          requirePermissions: ['readProAiAnalytics', 'readSomethingNew'],
        },
      });

      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });

    it('is not offered when the permissions fail to load', async () => {
      const error = new Error('Network error');

      await createWithPermissions({ handler: jest.fn().mockRejectedValue(error) });

      expect(captureException).toHaveBeenCalledWith(error);
      expect(findDashboardFilters().props('showOrganization')).toBe(false);
    });
  });
});
