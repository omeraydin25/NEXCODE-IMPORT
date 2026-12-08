import {
  CONTRIBUTOR_METRICS,
  DATE_RANGE_CUSTOM_VALUE,
  DATE_RANGE_LIMIT,
  DORA_METRICS,
  FLOW_METRICS,
  MERGE_REQUEST_METRICS,
  VULNERABILITY_METRICS,
  dateFormats,
} from '~/analytics/shared/constants';
import { METRIC_LINKS as CE_METRIC_LINKS } from '~/analytics/shared/links';
import dateFormat from '~/lib/dateformat';
import { getStartOfDay, nDaysBefore } from '~/lib/utils/datetime_utility';
import {
  groupAnalyticsCycleAnalyticsPath,
  groupAnalyticsDashboardsPath,
  groupAnalyticsProductivityAnalyticsPath,
  groupContributionAnalyticsPath,
  groupIssuesAnalyticsPath,
  groupSecurityVulnerabilitiesPath,
} from 'ee/lib/utils/path_helpers/group';
import {
  projectAnalyticsDashboardsPath,
  projectAnalyticsIssuesAnalyticsPath,
  projectSecurityVulnerabilityReportIndexPath,
} from 'ee/lib/utils/path_helpers/project';

const startOfToday = getStartOfDay(new Date(), { utc: true });
const formatDateParam = (date) => dateFormat(date, dateFormats.isoDate, true);

const doraMetricsLinks = {
  groupPath: (fullPath) => groupAnalyticsDashboardsPath(fullPath, 'dora_metrics'),
  projectPath: (fullPath) => projectAnalyticsDashboardsPath(fullPath, 'dora_metrics'),
};

const issuesAnalyticsLinks = {
  groupPath: groupIssuesAnalyticsPath,
  projectPath: projectAnalyticsIssuesAnalyticsPath,
};

const mergeRequestAnalyticsLinks = {
  groupPath: groupAnalyticsProductivityAnalyticsPath,
  projectPath: (fullPath) =>
    projectAnalyticsDashboardsPath(fullPath, 'merge_request_analytics', {
      date_range_option: DATE_RANGE_CUSTOM_VALUE,
      start_date: formatDateParam(nDaysBefore(startOfToday, DATE_RANGE_LIMIT, { utc: true })),
      end_date: formatDateParam(startOfToday),
    }),
};

const vulnerabilityLinks = (severity) => ({
  groupPath: (fullPath) => groupSecurityVulnerabilitiesPath(fullPath, { severity }),
  projectPath: (fullPath) => projectSecurityVulnerabilityReportIndexPath(fullPath, { severity }),
});

export const METRIC_LINKS = {
  ...CE_METRIC_LINKS,
  [DORA_METRICS.DEPLOYMENT_FREQUENCY]: doraMetricsLinks,
  [DORA_METRICS.LEAD_TIME_FOR_CHANGES]: doraMetricsLinks,
  [DORA_METRICS.TIME_TO_RESTORE_SERVICE]: doraMetricsLinks,
  [DORA_METRICS.CHANGE_FAILURE_RATE]: doraMetricsLinks,
  [FLOW_METRICS.LEAD_TIME]: {
    ...CE_METRIC_LINKS[FLOW_METRICS.LEAD_TIME],
    groupPath: groupAnalyticsCycleAnalyticsPath,
  },
  [FLOW_METRICS.CYCLE_TIME]: {
    ...CE_METRIC_LINKS[FLOW_METRICS.CYCLE_TIME],
    groupPath: groupAnalyticsCycleAnalyticsPath,
  },
  [FLOW_METRICS.ISSUES]: issuesAnalyticsLinks,
  [FLOW_METRICS.ISSUES_COMPLETED]: issuesAnalyticsLinks,
  [FLOW_METRICS.DEPLOYS]: mergeRequestAnalyticsLinks,
  [CONTRIBUTOR_METRICS.COUNT]: {
    ...CE_METRIC_LINKS[CONTRIBUTOR_METRICS.COUNT],
    groupPath: groupContributionAnalyticsPath,
  },
  [VULNERABILITY_METRICS.CRITICAL]: vulnerabilityLinks('CRITICAL'),
  [VULNERABILITY_METRICS.HIGH]: vulnerabilityLinks('HIGH'),
  [MERGE_REQUEST_METRICS.THROUGHPUT]: mergeRequestAnalyticsLinks,
  [FLOW_METRICS.MEDIAN_TIME_TO_MERGE]: mergeRequestAnalyticsLinks,
};

export const analyticsDashboardsPath = ({ namespacePath, isGroup, dashboardSlug }) =>
  isGroup
    ? groupAnalyticsDashboardsPath(namespacePath, dashboardSlug)
    : projectAnalyticsDashboardsPath(namespacePath, dashboardSlug);
