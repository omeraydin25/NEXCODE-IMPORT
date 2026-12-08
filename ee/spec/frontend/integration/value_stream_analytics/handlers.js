import { join } from 'node:path';
import { HttpResponse } from 'msw';
import { loadFixturesMap, matchFixture } from 'ee_jest/integration/core/fixture_utils';
import stageRecordsVariants from './fixture_variants/stage_records';

const FIXTURES_PATH = join(
  'tmp/tests/frontend/fixtures-ee/analytics/value_stream_analytics/integration/',
);
const fixtures = loadFixturesMap(FIXTURES_PATH);

// The groups `value_stream_analytics_integration.rb` records from.
export const GROUP_PATH = 'vsa-group';
export const SUB_GROUP_PATH = 'vsa-group/vsa-sub-group';
export const EMPTY_GROUP_PATH = 'vsa-empty-group';

export const [groupValueStream] = fixtures.valueStreams;
export const [subGroupValueStream] = fixtures.subGroupValueStreams;

const averageDurationsTable = [0, 1, 2].flatMap((index) =>
  [
    fixtures[`getValueStreamStageAverageDurations${index}`],
    fixtures[`getValueStreamStageAverageDurationsSubGroup${index}`],
  ].map((fixture) => ({
    matches: ({ stageId }) => stageId === fixture.data.group.valueStreams.nodes[0].stages[0].id,
    fixture: () => fixture,
  })),
);

const byGroupPath = (path, groupFixture, subGroupFixture) =>
  ({ [GROUP_PATH]: groupFixture, [SUB_GROUP_PATH]: subGroupFixture })[path] ?? null;

const OPERATION_HANDLERS = {
  getValueStreamStageAverageDurations: (variables) =>
    matchFixture(variables, averageDurationsTable, 'getValueStreamStageAverageDurations').fixture(),
  analyticsGetGroupProjects: ({ groupFullPath, search }) =>
    search
      ? null
      : byGroupPath(
          groupFullPath,
          fixtures.analyticsGetGroupProjects,
          fixtures.analyticsGetGroupProjectsSubGroup,
        ),
  getTasksByTypeLabels: ({ fullPath, searchTerm }) =>
    searchTerm
      ? null
      : byGroupPath(fullPath, fixtures.getTasksByTypeLabels, fixtures.getTasksByTypeLabelsSubGroup),
  flowMetricsQuery: ({ fullPath }) =>
    byGroupPath(fullPath, fixtures.flowMetricsQuery, fixtures.flowMetricsQuerySubGroup),
};

export function handleValueStreamAnalyticsOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  if (!handler) {
    return null;
  }

  const response = handler(variables);

  return response ? HttpResponse.json(response) : null;
}

const valueStreamsPath = (groupPath) =>
  `*/groups/${groupPath}/-/analytics/value_stream_analytics/value_streams`;

const RECORDED_GROUPS = [
  { groupPath: GROUP_PATH, valueStreamId: groupValueStream.id },
  { groupPath: SUB_GROUP_PATH, valueStreamId: subGroupValueStream.id },
];

// Every recorded stage is empty, so one recording answers each of them.
const stageEndpoints = RECORDED_GROUPS.flatMap(({ groupPath, valueStreamId }) => {
  const stagePath = (action) =>
    `${valueStreamsPath(groupPath)}/${valueStreamId}/stages/:stageId/${action}`;

  return [
    {
      name: 'stageMedian',
      method: 'get',
      path: stagePath('median'),
      response: fixtures.stageMedian,
    },
    { name: 'stageCount', method: 'get', path: stagePath('count'), response: fixtures.stageCount },
    {
      name: 'stageRecords',
      method: 'get',
      path: stagePath('records'),
      variants: stageRecordsVariants,
    },
    {
      name: 'topLabels',
      method: 'get',
      path: `*/groups/${groupPath}/-/analytics/type_of_work/tasks_by_type/top_labels`,
      response: fixtures.topLabels,
    },
  ];
});

export const valueStreamAnalyticsRestEndpoints = [
  {
    name: 'valueStreams',
    method: 'get',
    path: valueStreamsPath(GROUP_PATH),
    response: fixtures.valueStreams,
  },
  {
    name: 'valueStreams',
    method: 'get',
    path: valueStreamsPath(SUB_GROUP_PATH),
    response: fixtures.subGroupValueStreams,
  },
  {
    name: 'valueStreams',
    method: 'get',
    path: valueStreamsPath(EMPTY_GROUP_PATH),
    response: fixtures.emptyGroupValueStreams,
  },
  {
    name: 'valueStreamStages',
    method: 'get',
    path: `${valueStreamsPath(GROUP_PATH)}/${groupValueStream.id}/stages`,
    response: fixtures.stages,
  },
  {
    name: 'valueStreamStages',
    method: 'get',
    path: `${valueStreamsPath(SUB_GROUP_PATH)}/${subGroupValueStream.id}/stages`,
    response: fixtures.subGroupStages,
  },
  {
    name: 'valueStreamStages',
    method: 'get',
    path: `${valueStreamsPath(EMPTY_GROUP_PATH)}/default/stages`,
    response: fixtures.emptyGroupStages,
  },
  ...stageEndpoints,
];
