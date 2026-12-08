import { GL_COLOR_NEUTRAL_300 } from '@gitlab/ui/src/tokens/build/js/tokens';
import {
  TOKEN_TYPE_ASSIGNEE,
  TOKEN_TYPE_AUTHOR,
  TOKEN_TYPE_LABEL,
  TOKEN_TYPE_MILESTONE,
} from '~/vue_shared/components/filtered_search_bar/constants';
import { NULL_SERIES_ID } from 'ee/analytics/shared/constants';

export { mockFilteredSearchChangePayload } from 'jest/explore/analytics_dashboards/mock_data';

export const TEST_ROUTER_BACK_HREF = 'go-back';

export const TEST_CUSTOM_DASHBOARDS_GROUP = {
  fullPath: 'test-namespace',
  id: 12,
  name: 'test-dashboards-namespace',
};

export const TEST_CUSTOM_DASHBOARDS_PROJECT = {
  fullPath: 'test/test-dashboards',
  id: 123,
  name: 'test-dashboards',
  defaultBranch: 'some-branch',
};

const getGraphQLDashboard = (options = {}) => ({
  slug: '',
  title: '',
  userDefined: false,
  status: null,
  gridHeight: 'DEFAULT',
  description: 'Understand your audience',
  __typename: 'CustomizableDashboard',
  errors: [],
  filters: {},
  ...options,
});

export const getGraphQLDashboardWithPanels = (options = {}) => ({
  ...getGraphQLDashboard(options),
  panels: {
    nodes: [
      {
        title: 'Daily Active Users',
        titleIcon: 'chart',
        tooltip: {
          description: `Number of unique users per day. %{linkStart}Learn more%{linkEnd}`,
          descriptionLink: 'https://gitlab.com',
        },
        gridAttributes: {
          yPos: 1,
          xPos: 0,
          width: 6,
          height: 5,
        },
        queryOverrides: {
          limit: 200,
        },
        visualization: {
          slug: 'line_chart',
          type: 'LineChart',
          options: {
            xAxis: {
              name: 'Time',
              type: 'time',
            },
            yAxis: {
              name: 'Counts',
              type: 'time',
            },
          },
          data: {
            type: 'cube_analytics',
            query: {
              measures: ['TrackedEvents.uniqueUsersCount'],
              timeDimensions: [
                {
                  dimension: 'TrackedEvents.derivedTstamp',
                  granularity: 'day',
                },
              ],
              limit: 100,
              timezone: 'UTC',
              filters: [],
              dimensions: [],
            },
          },
          errors: null,
          __typename: 'CustomizableDashboardVisualization',
        },
        views: [],
        __typename: 'CustomizableDashboardPanel',
      },
    ],
    __typename: 'CustomizableDashboardPanelConnection',
  },
});

export const TEST_DASHBOARD_GRAPHQL_404_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

export const TEST_CUSTOM_VSD_DASHBOARD_GRAPHQL_SUCCESS_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [
          getGraphQLDashboardWithPanels({
            slug: 'value_streams_dashboard',
            title: 'Value Streams Dashboard',
            userDefined: false,
          }),
        ],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

export const TEST_CUSTOM_GROUP_VSD_DASHBOARD_GRAPHQL_SUCCESS_RESPONSE = {
  data: {
    project: null,
    group: {
      id: 'gid://gitlab/Group/1',
      customizableDashboards: {
        nodes: [
          getGraphQLDashboard({
            slug: 'value_streams_dashboard',
            title: 'Value Streams Dashboard',
            userDefined: false,
            panels: [],
          }),
        ],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Group',
    },
  },
};

export const TEST_AI_IMPACT_DASHBOARD_GRAPHQL_SUCCESS_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [
          getGraphQLDashboardWithPanels({
            slug: 'duo_and_sdlc_trends',
            title: 'GitLab Duo and SDLC trends',
            userDefined: false,
          }),
        ],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

export const TEST_DASHBOARD_GRAPHQL_EMPTY_SUCCESS_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

const mockUsageOverviewPanel = {
  __typename: 'CustomizableDashboardPanel',
  title: 'Usage overview',
  titleIcon: null,
  tooltip: null,
  gridAttributes: { yPos: 0, xPos: 0, width: 12, height: 1 },
  queryOverrides: null,
  visualization: {
    __typename: 'CustomizableDashboardVisualization',
    slug: 'usage_overview',
    type: 'UsageOverview',
    options: {},
    data: {
      type: 'usage_overview',
      query: { include: ['groups', 'projects', 'issues', 'merge_requests', 'pipelines'] },
    },
    errors: null,
  },
  views: [],
};

const mockUsageCountPanel = {
  __typename: 'CustomizableDashboardPanel',
  title: 'Issues',
  titleIcon: null,
  tooltip: null,
  gridAttributes: { yPos: 1, xPos: 0, width: 4, height: 4 },
  queryOverrides: null,
  visualization: {
    __typename: 'CustomizableDashboardVisualization',
    slug: 'issues_count',
    type: 'SingleStat',
    options: {},
    data: {
      type: 'usage_count',
      query: { metric: 'issues' },
    },
    errors: null,
  },
  views: [],
};

const usageDashboardResponse = (panel) => ({
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [
          getGraphQLDashboard({
            slug: 'value_streams_dashboard',
            title: 'Value Streams Dashboard',
            userDefined: false,
            panels: {
              nodes: [panel],
              __typename: 'CustomizableDashboardPanelConnection',
            },
          }),
        ],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
});

export const TEST_DASHBOARD_WITH_USAGE_OVERVIEW_GRAPHQL_SUCCESS_RESPONSE =
  usageDashboardResponse(mockUsageOverviewPanel);

export const TEST_DASHBOARD_WITH_USAGE_COUNT_GRAPHQL_SUCCESS_RESPONSE =
  usageDashboardResponse(mockUsageCountPanel);

export const mockInvalidDashboardErrors = [
  'root is missing required keys: version',
  "property '/panels/0' is missing required keys: queryOverrides",
  "property '/panels/0/id' is invalid: error_type=schema",
  "property '/panels/1' is missing required keys: queryOverrides",
  "property '/panels/1/id' is invalid: error_type=schema",
  "property '/panels/2' is missing required keys: queryOverrides",
  "property '/panels/2/id' is invalid: error_type=schema",
];

export const TEST_INVALID_CUSTOM_DASHBOARD_GRAPHQL_SUCCESS_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [
          getGraphQLDashboardWithPanels({
            slug: 'custom_dashboard',
            title: 'Custom Dashboard',
            userDefined: true,
            errors: mockInvalidDashboardErrors,
          }),
        ],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

export const createGroupDashboardGraphqlSuccessResponse = (dashboardNodes) => ({
  data: {
    project: null,
    group: {
      id: 'gid://gitlab/Group/1',
      customizableDashboards: {
        nodes: [dashboardNodes],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Group',
    },
  },
});

export const createDashboardGraphqlSuccessResponse = (dashboardNodes) => ({
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [dashboardNodes],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
});

export const mockGroupUsageMetricsQueryResponse = {
  group: {
    id: 'gid://gitlab/Group/225',
    fullName: 'GitLab Org',
    avatarUrl: '/avatar.png',
    visibility: 'public',
    __typename: 'Group',
    groups: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'GROUPS',
      count: 58,
      recordedAt: '2023-11-27T23:59:59Z',
    },
    projects: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'PROJECTS',
      count: 97,
      recordedAt: '2023-11-27T21:59:59Z',
    },
    users: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'USERS',
      count: 90,
      recordedAt: '2023-11-27T21:59:59Z',
    },
    issues: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'ISSUES',
      count: 123,
      recordedAt: '2023-11-26T23:59:59Z',
    },
    pipelines: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'PIPELINES',
      count: 123,
      recordedAt: undefined,
    },
    merge_requests: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'MERGE_REQUESTS',
      count: 183,
      recordedAt: '2022-11-27T23:59:59Z',
    },
  },
  project: null,
};

export const mockGroupUsageMetricsZeroQueryResponse = {
  group: {
    id: 'gid://gitlab/Group/225',
    fullName: 'GitLab Org',
    avatarUrl: '/avatar.png',
    visibility: 'public',
    __typename: 'Group',
    groups: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'GROUPS',
      count: 0,
      recordedAt: '2023-11-27T23:59:59Z',
    },
    projects: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'PROJECTS',
      count: 0,
      recordedAt: '2023-11-27T21:59:59Z',
    },
    users: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'USERS',
      count: 0,
      recordedAt: '2023-11-27T21:59:59Z',
    },
    issues: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'ISSUES',
      count: 0,
      recordedAt: '2023-11-26T23:59:59Z',
    },
    pipelines: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'PIPELINES',
      count: 0,
      recordedAt: undefined,
    },
    merge_requests: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'MERGE_REQUESTS',
      count: 0,
      recordedAt: '2022-11-27T23:59:59Z',
    },
  },
  project: null,
};

export const mockProjectUsageMetricsQueryResponse = {
  group: null,
  project: {
    id: 'gid://gitlab/Project/7',
    nameWithNamespace: 'GitLab Org / GitLab',
    avatarUrl: '/avatar.png',
    visibility: 'internal',
    __typename: 'Project',
    issues: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'ISSUES',
      count: 133,
      recordedAt: '2023-11-26T23:59:59Z',
    },
    pipelines: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'PIPELINES',
      count: 150,
      recordedAt: undefined,
    },
    merge_requests: {
      __typename: 'ValueStreamDashboardCount',
      identifier: 'MERGE_REQUESTS',
      count: 200,
      recordedAt: '2022-11-27T23:59:59Z',
    },
  },
};

export const mockUsageGroupNamespaceData = {
  id: 225,
  avatarUrl: '/avatar.png',
  fullName: 'GitLab Org',
  namespaceType: 'Group',
  visibilityLevelIcon: 'earth',
  visibilityLevelTooltip:
    'Public - The group and any public projects can be viewed without any authentication.',
};

export const mockUsageProjectNamespaceData = {
  id: 7,
  avatarUrl: '/avatar.png',
  fullName: 'GitLab Org / GitLab',
  namespaceType: 'Project',
  visibilityLevelIcon: 'shield',
  visibilityLevelTooltip:
    'Internal - The project can be accessed by any logged in user except external users.',
};

export const mockGroupUsageMetrics = [
  {
    identifier: 'groups',
    value: 58,
    recordedAt: '2023-11-27T23:59:59Z',
    options: {
      title: 'Groups',
      metricIcon: 'group',
    },
  },
  {
    identifier: 'projects',
    value: 97,
    recordedAt: '2023-11-27T21:59:59Z',
    options: {
      title: 'Projects',
      metricIcon: 'project',
    },
  },
  {
    identifier: 'users',
    value: 90,
    recordedAt: '2023-11-27T21:59:59Z',
    options: {
      title: 'Users',
      metricIcon: 'user',
    },
  },
  {
    identifier: 'issues',
    value: 123,
    recordedAt: '2023-11-26T23:59:59Z',
    options: {
      title: 'Issues',
      metricIcon: 'work-item-issue',
    },
  },
  {
    identifier: 'merge_requests',
    value: 183,
    recordedAt: '2022-11-27T23:59:59Z',
    options: {
      title: 'Merge requests',
      metricIcon: 'merge-request',
    },
  },
  {
    identifier: 'pipelines',
    value: 123,
    recordedAt: undefined,
    options: {
      title: 'Pipelines',
      metricIcon: 'pipeline',
    },
  },
];

export const mockProjectUsageMetrics = [
  {
    identifier: 'issues',
    value: 133,
    recordedAt: '2023-11-26T23:59:59Z',
    options: {
      title: 'Issues',
      metricIcon: 'work-item-issue',
    },
  },
  {
    identifier: 'merge_requests',
    value: 200,
    recordedAt: '2022-11-27T23:59:59Z',
    options: {
      title: 'Merge requests',
      metricIcon: 'merge-request',
    },
  },
  {
    identifier: 'pipelines',
    value: 150,
    recordedAt: undefined,
    options: {
      title: 'Pipelines',
      metricIcon: 'pipeline',
    },
  },
];

export const mockUsageMetricsNoData = [
  {
    identifier: 'groups',
    value: 0,
    recordedAt: undefined,
    options: { title: 'Groups', metricIcon: 'group' },
  },
  {
    identifier: 'projects',
    value: 0,
    recordedAt: undefined,
    options: { title: 'Projects', metricIcon: 'project' },
  },
  {
    identifier: 'users',
    value: 0,
    recordedAt: undefined,
    options: { title: 'Users', metricIcon: 'user' },
  },
  {
    identifier: 'issues',
    value: 0,
    recordedAt: undefined,
    options: { title: 'Issues', metricIcon: 'work-item-issue' },
  },
  {
    identifier: 'merge_requests',
    value: 0,
    recordedAt: undefined,
    options: { title: 'Merge requests', metricIcon: 'merge-request' },
  },
  {
    identifier: 'pipelines',
    value: 0,
    recordedAt: undefined,
    options: { title: 'Pipelines', metricIcon: 'pipeline' },
  },
];

export const mockGroupUsageOverviewData = {
  namespace: mockUsageGroupNamespaceData,
  metrics: mockGroupUsageMetrics,
};

export const mockProjectUsageOverviewData = {
  namespace: mockUsageProjectNamespaceData,
  metrics: mockProjectUsageMetrics,
};

export const TEST_ALL_DASHBOARDS_GRAPHQL_SUCCESS_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [
          getGraphQLDashboard({ slug: 'audience', title: 'Audience' }),
          getGraphQLDashboard({ slug: 'behavior', title: 'Behavior' }),
          getGraphQLDashboard({ slug: 'new_dashboard', title: 'new_dashboard', userDefined: true }),
          getGraphQLDashboard({
            slug: 'audience_copy',
            title: 'Audience (Copy)',
            userDefined: true,
          }),
        ],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

export const TEST_DASHBOARD_GRAPHQL_SUCCESS_RESPONSE = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      customizableDashboards: {
        nodes: [getGraphQLDashboardWithPanels({ slug: 'audience', title: 'Audience' })],
        __typename: 'CustomizableDashboardConnection',
      },
      __typename: 'Project',
    },
    group: null,
  },
};

export const mockDateRangeFilterChangePayload = {
  startDate: new Date('2016-01-01'),
  endDate: new Date('2016-02-01'),
  dateRangeOption: 'foo',
};

export const mockFilteredSearchQueryObj = {
  [TOKEN_TYPE_MILESTONE]: ['Any'],
  [TOKEN_TYPE_AUTHOR]: ['root'],
  [TOKEN_TYPE_LABEL]: ['Afterpod'],
  [TOKEN_TYPE_ASSIGNEE]: ['root'],
  [`not[${TOKEN_TYPE_ASSIGNEE}]`]: ['vsm-user-1-1737989060'],
};

export const mockFilteredSearchEmptyQueryObj = {
  [TOKEN_TYPE_MILESTONE]: null,
  [TOKEN_TYPE_AUTHOR]: null,
  [TOKEN_TYPE_LABEL]: null,
  [TOKEN_TYPE_ASSIGNEE]: null,
  [`not[${TOKEN_TYPE_MILESTONE}]`]: null,
  [`not[${TOKEN_TYPE_AUTHOR}]`]: null,
  [`not[${TOKEN_TYPE_LABEL}]`]: null,
  [`not[${TOKEN_TYPE_ASSIGNEE}]`]: null,
};

export const mockGroupNamespaceMetadata = {
  id: 225,
  avatarUrl: '/avatar.png',
  fullName: 'GitLab Org',
  namespaceType: 'Group',
  namespaceTypeIcon: 'group',
  visibilityLevelIcon: 'earth',
  visibilityLevelTooltip:
    'Public - The group and any public projects can be viewed without any authentication.',
};

export const mockProjectNamespaceMetadata = {
  id: 7,
  avatarUrl: '/avatar.png',
  fullName: 'GitLab Org / GitLab',
  namespaceType: 'Project',
  namespaceTypeIcon: 'project',
  visibilityLevelIcon: 'shield',
  visibilityLevelTooltip:
    'Internal - The project can be accessed by any logged in user except external users.',
};

export const dataSeries = {
  areaStyle: {
    opacity: 0,
  },
  data: [[null, 23508]],
  itemStyle: {
    color: '#617ae2',
  },
  lineStyle: {
    color: '#617ae2',
  },
  name: 'Lead time for changes',
  showAllSymbol: true,
  showSymbol: true,
  symbolSize: 8,
};

export const medianSeries = {
  areaStyle: {
    opacity: 0,
  },
  showSymbol: false,
  data: [[null, 23508]],
  name: 'Median (last 180d)',
};

export const nullSeries = {
  areaStyle: {
    color: 'none',
  },
  data: [[null, null]],
  itemStyle: {
    color: GL_COLOR_NEUTRAL_300,
  },
  lineStyle: {
    color: GL_COLOR_NEUTRAL_300,
    type: 'dashed',
  },
  name: 'No merge requests were deployed during this period',
  showSymbol: false,
  id: NULL_SERIES_ID,
};

export const TEST_EMPTY_DASHBOARD_SVG_PATH = 'illustration/empty-state/empty-dashboard-md';
