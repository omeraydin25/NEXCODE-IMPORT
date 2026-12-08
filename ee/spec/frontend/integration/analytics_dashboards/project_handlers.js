import { join } from 'node:path';
import { isEqual, omit, omitBy, isUndefined } from 'lodash-es';
import { HttpResponse } from 'msw';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';
import { getActiveVariant } from 'ee_jest/integration/core/fixture_variant_schema';
import usageOverviewVariants from './fixture_variants/project_usage_overview';

const FIXTURES_PATH = join(
  'tmp/tests/frontend/fixtures-ee/analytics/project_analytics_dashboards/integration/',
);
const fixtures = loadFixturesMap(FIXTURES_PATH);

// The project `project_analytics_dashboards_integration.rb` records from.
export const PROJECT_PATH = 'vsd-test-group/vsd-project';

const dashboardsBySlug = {
  value_streams_dashboard: fixtures.getCustomizableDashboardValueStreamsDashboard,
  dora_metrics: fixtures.getCustomizableDashboardDoraMetrics,
  merge_request_analytics: fixtures.getCustomizableDashboardMergeRequestAnalytics,
};

// The page computes its date ranges from today, so recordings match on everything else.
const DATE_VARIABLES = ['startDate', 'endDate'];
const withoutDates = (variables) => omit(omitBy(variables, isUndefined), DATE_VARIABLES);
const recordedFor = (entries) => (variables) =>
  entries.find((entry) => isEqual(withoutDates(entry.variables), withoutDates(variables)))
    ?.response ?? null;

const OPERATION_HANDLERS = {
  getAllCusomizableDashboards: () => fixtures.getAllCusomizableDashboards,
  getCustomizableDashboard: ({ slug }) => dashboardsBySlug[slug] ?? null,
  getGroupOrProject: () => fixtures.getGroupOrProject,
  getGroupOrProjectEE: () => fixtures.getGroupOrProjectEe,
  getUsageOverview: (variables) =>
    recordedFor(getActiveVariant(usageOverviewVariants.query) ?? fixtures.usageOverviewWithoutData)(
      variables,
    ),
  doraMetricsQuery: recordedFor(fixtures.doraMetricsResponses),
  flowMetricsQuery: recordedFor(fixtures.flowMetricsResponses),
  mergeRequests: recordedFor(fixtures.mergeRequestsResponses),
  vulnerabilitiesQuery: recordedFor(fixtures.vulnerabilitiesResponses),
  getThroughputChartData: recordedFor(fixtures.throughputChartResponses),
  getThroughputTableData: recordedFor(fixtures.throughputTableResponses),
};

export function handleProjectAnalyticsDashboardOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  if (!handler || variables?.fullPath !== PROJECT_PATH) {
    return null;
  }

  const response = handler(variables);

  return response ? HttpResponse.json(response) : null;
}
