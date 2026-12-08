import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { getText, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import {
  getDashboards,
  getSystemDashboard,
} from 'ee_jest/integration/analytics_dashboards/fixture_variants';
import { dashboardsResponse } from 'ee_jest/integration/analytics_dashboards/handlers';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import {
  DAP_IMPACT_SLUG,
  findDashboardFilters,
  findDashboardListLink,
  findDashboardTitle,
  findNoNamespaceEmptyState,
  findNotFound,
  mountAnalyticsDashboard,
  mountAnalyticsDashboardsList,
} from './test_setup';

const VSD_SLUG = 'value_streams_dashboard';
const dashboardName = (dashboardSlug) =>
  dashboardsResponse.data.customDashboards.nodes.find(({ slug }) => slug === dashboardSlug).name;
const VSD_TITLE = dashboardName(VSD_SLUG);
const DAP_IMPACT_NAME = dashboardName(DAP_IMPACT_SLUG);

// Gated by `constraints.feature_flag: gi_migration_value_streams_dashboard` while it moves from
// the group and project pages to Explore.
describe('Value Streams Dashboard', () => {
  describe('on the dashboards list', () => {
    it('links to the dashboard when the flag is on', async () => {
      mountAnalyticsDashboardsList();

      const link = await waitForElement(() => findDashboardListLink(VSD_TITLE));

      expect(link.getAttribute('href')).toBe(`/explore/analytics_dashboards/${VSD_SLUG}`);
    });

    it('hides the dashboard when the flag is off', async () => {
      setQueryVariant(getDashboards).valueStreamsFeatureFlagDisabled();
      mountAnalyticsDashboardsList();

      await waitForElement(() => findDashboardListLink(DAP_IMPACT_NAME));

      expect(findDashboardListLink(VSD_TITLE)).toBe(null);
    });
  });

  describe('on the dashboard page', () => {
    it('asks for a group or project when there is no scope', async () => {
      setQueryVariant(getSystemDashboard).valueStreams();
      mountAnalyticsDashboard(VSD_SLUG);

      await waitForElement(() => findDashboardTitle(VSD_TITLE));

      expect(await waitForElement(findNoNamespaceEmptyState)).not.toBe(null);
    });

    it('shows not found when the flag is off', async () => {
      const captureException = jest.spyOn(Sentry, 'captureException');

      setQueryVariant(getSystemDashboard).valueStreamsFeatureFlagDisabled();
      mountAnalyticsDashboard(VSD_SLUG);

      const notFound = await waitForElement(findNotFound);

      expect(getText(notFound)).toContain('Dashboard not found');
      expect(findDashboardTitle(VSD_TITLE)).toBe(null);
      expect(findDashboardFilters()).toBe(null);
      expect(captureException).not.toHaveBeenCalled();
    });

    // Each needs its panels' queries recorded first.
    // See https://gitlab.com/gitlab-org/gitlab/-/work_items/639250
    describe('with a group scope', () => {
      it.todo('titles each panel with the group name');
      it.todo('shows the usage overview counts');
      it.todo('shows the lifecycle, DORA and security comparison tables');
      it.todo('shows the DORA performers score and projects by DORA metric');
      it.todo('shows the requires Ultimate message without DORA or security permissions');
    });

    describe('with a project scope', () => {
      it.todo('titles each panel with the project name');
      it.todo('shows the group-only panels as unsupported');
    });
  });
});
