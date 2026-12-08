import { chartsProjectPipelinesPath } from '~/lib/utils/path_helpers/pipelines';
import { projectCycleAnalyticsPath } from '~/lib/utils/path_helpers/project';
import { projectGraphPath } from '~/lib/utils/path_helpers/repository';
import { CONTRIBUTOR_METRICS, FLOW_METRICS, PIPELINE_ANALYTICS_METRICS } from './constants';

// HEAD resolves to the project's default branch, which is not always named master
const projectContributorsGraphPath = (fullPath) => projectGraphPath(fullPath, 'HEAD');

const pipelineChartsLinks = { projectPath: chartsProjectPipelinesPath };

export const METRIC_LINKS = {
  [FLOW_METRICS.LEAD_TIME]: { projectPath: projectCycleAnalyticsPath },
  [FLOW_METRICS.CYCLE_TIME]: { projectPath: projectCycleAnalyticsPath },
  [CONTRIBUTOR_METRICS.COUNT]: { projectPath: projectContributorsGraphPath },
  [PIPELINE_ANALYTICS_METRICS.COUNT]: pipelineChartsLinks,
  [PIPELINE_ANALYTICS_METRICS.SUCCESS_RATE]: pipelineChartsLinks,
  [PIPELINE_ANALYTICS_METRICS.FAILURE_RATE]: pipelineChartsLinks,
  [PIPELINE_ANALYTICS_METRICS.OTHER_RATE]: pipelineChartsLinks,
  [PIPELINE_ANALYTICS_METRICS.MEDIAN]: pipelineChartsLinks,
};

// CE has no analytics dashboards; the real implementation lives in the EE counterpart.
export const analyticsDashboardsPath = () => '';
