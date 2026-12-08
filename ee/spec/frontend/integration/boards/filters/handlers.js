import { join } from 'node:path';
import { camelCase, isEmpty, isEqual, lowerFirst, omit, upperFirst } from 'lodash-es';
import { HttpResponse } from 'msw';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';
import { getActiveVariant } from 'ee_jest/integration/core/fixture_variant_schema';
import awardEmojiVariants from './fixture_variants/award_emojis';
import './fixture_variants/lists_issues_milestone';

const FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/graphql/boards/filters_integration/');
export const fixtures = loadFixturesMap(FIXTURES_PATH);

// The filter specs mount their boards on these paths, so this suite answers only for them and
// every other board request falls through to the shared boards handler.
export const FILTERS_GROUP_PATH = 'filters-group';
export const FILTERS_PROJECT_PATH = `${FILTERS_GROUP_PATH}/filters-project`;

const NAMESPACE_BY_PATH = {
  [FILTERS_PROJECT_PATH]: 'project',
  [FILTERS_GROUP_PATH]: 'group',
};

const listIdOf = (namespace, listType) =>
  fixtures[`listIssues${upperFirst(namespace)}`].data[namespace].board.lists.nodes.find(
    (list) => list.listType === listType,
  ).id;

export const EPIC_ID = fixtures.searchEpicsGroup.data.group.epics.nodes[0].id;
export const CURRENT_SPRINT_ID =
  fixtures.searchIterationsProject.data.project.iterations.nodes.find(
    ({ title }) => title === 'Current sprint',
  ).id;

const isUnfiltered = (filters = {}) => isEmpty(omit(filters, 'not')) && isEmpty(filters.not);

function handleListsIssues({ variables }, namespace) {
  const fixturePrefix = `listsIssues${upperFirst(namespace)}`;

  if (variables.id === listIdOf(namespace, 'closed')) {
    return fixtures[`${fixturePrefix}Closed`];
  }

  if (isUnfiltered(variables.filters)) {
    return fixtures[`${fixturePrefix}Backlog`];
  }

  // The generator records the `filters` it sent for each backlog, keyed by fixture name.
  const [name] =
    Object.entries(fixtures.filteredBacklogs).find(([, filters]) =>
      isEqual(filters, variables.filters),
    ) ?? [];
  const response =
    name === 'milestone' && namespace === 'project'
      ? (getActiveVariant('boardFiltersMilestoneBacklog') ?? fixtures.listsIssuesProjectMilestone)
      : name && fixtures[`${fixturePrefix}${upperFirst(camelCase(name))}`];

  // Fail loudly instead of showing the whole backlog, which would read as a broken filter.
  if (!response) {
    throw new Error(
      `No ${namespace} backlog recorded for filters ${JSON.stringify(variables.filters)}`,
    );
  }

  return response;
}

const OPERATION_HANDLERS = {
  ProjectBoard: () => fixtures.projectBoard,
  GroupBoard: () => fixtures.groupBoard,
  BoardListsEE: handleListsIssues,
};

export function handleBoardFiltersOperation({ operationName, variables }) {
  const namespace = NAMESPACE_BY_PATH[variables?.fullPath];

  if (!namespace) {
    return null;
  }

  const handler = OPERATION_HANDLERS[operationName];
  // Search and list queries that differ only by namespace are recorded as `<operation><Namespace>`.
  const payload = handler
    ? handler({ variables }, namespace)
    : fixtures[`${lowerFirst(operationName)}${upperFirst(namespace)}`];

  return payload ? HttpResponse.json(payload) : null;
}

// Registered ahead of the work items endpoints, which answer `/-/releases.json` and the emoji
// autocomplete with an empty list for any path.
export const boardFiltersRestEndpoints = [
  {
    name: 'boardFiltersProjectReleases',
    method: 'get',
    path: new RegExp(`/${FILTERS_PROJECT_PATH}/-/releases\\.json`),
    response: fixtures.projectReleases,
  },
  {
    name: 'boardFiltersGroupReleases',
    method: 'get',
    path: new RegExp(`/groups/${FILTERS_GROUP_PATH}/-/releases`),
    response: fixtures.groupReleases,
  },
  {
    name: 'boardFiltersAwardEmojis',
    method: 'get',
    path: /\/-\/autocomplete\/award_emojis/,
    variants: awardEmojiVariants,
  },
];
