import setWindowLocation from 'helpers/set_window_location_helper';
import projectDashboardsPage from 'test_fixtures/analytics/project_analytics_dashboards/integration/project_dashboards_page.html';
import projectDashboardsPageWithAggregation from 'test_fixtures/analytics/project_analytics_dashboards/integration/project_dashboards_page_with_aggregation.html';
import initAnalyticsDashboards from 'ee/analytics/analytics_dashboards';
import { defaultClient as dataSourcesClient } from '~/explore/analytics_dashboards/graphql/client';
import { setAbilities, setLicensedFeatures } from 'ee_jest/integration/helpers/setup_utils';
import { registerBootstrappedApp, screen, within } from 'ee_jest/integration/helpers/test_helpers';

const APP_SELECTOR = '#js-analytics-dashboards-list-app';

// The dashboards' data sources query this module-level client, outside the app's provider.
beforeEach(() => dataSourcesClient.clearStore());

export const PAGES = {
  default: projectDashboardsPage,
  withAggregation: projectDashboardsPageWithAggregation,
};

// The controller pushes these through `gon`, which the recorded page leaves out.
const DEVELOPER_LICENSED_FEATURES = { dora4Analytics: true, securityDashboard: true };
const DEVELOPER_ABILITIES = {
  readDora4Analytics: true,
  readCycleAnalytics: true,
  readSecurityResource: true,
};

export const mountProjectAnalyticsDashboards = ({ page = PAGES.default, slug } = {}) => {
  const root = new DOMParser().parseFromString(page, 'text/html').querySelector(APP_SELECTOR);
  // The fixture helper writes the recorded paths as absolute URLs; the router needs the path.
  const routerBase = new URL(root.dataset.routerBase).pathname;
  root.dataset.routerBase = routerBase;

  setLicensedFeatures(DEVELOPER_LICENSED_FEATURES);
  setAbilities(DEVELOPER_ABILITIES);
  setWindowLocation(`${routerBase}${slug ? `/${slug}` : ''}`);
  document.body.appendChild(document.adoptNode(root));

  return registerBootstrappedApp(initAnalyticsDashboards());
};

export const findDashboard = () => screen.queryByTestId('analytics-dashboard');
export const findDashboardListItems = () => screen.queryAllByTestId('dashboard-list-item');
export const findPanel = (testId) => screen.queryByTestId(`panel-${testId}`);
export const findWithinPanel = (testId, innerTestId) => {
  const panel = findPanel(testId);
  return panel ? within(panel).queryByTestId(innerTestId) : null;
};
