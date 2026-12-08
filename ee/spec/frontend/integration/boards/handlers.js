import { readdirSync } from 'node:fs';
import { join } from 'node:path';
import { cloneDeep, isEqual } from 'lodash-es';
import { HttpResponse } from 'msw';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import {
  loadFixturesMap,
  mapStaticOperationHandlers,
} from 'ee_jest/integration/core/fixture_utils';
import { getActiveVariant } from 'ee_jest/integration/core/fixture_variant_schema';
import './fixture_variants/board_drawer_work_item';
import './fixture_variants/board_drawer_time_tracking';

const FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/graphql/boards/integration/');
const fixtures = loadFixturesMap(FIXTURES_PATH);

export const PROJECT_FULL_PATH = 'flightjs/Flight';
export const GROUP_FULL_PATH = 'flightjs';

// The group_label used when recording the fixtures; handleListsIssuesEE keys off this id
// to decide which created list needs an issue inside it.
export const GROUP_LABEL_ID = fixtures.boardLabelsGroup.data.group.labels.nodes.find(
  ({ title }) => title === 'Frontend',
)?.id;

// Board ids come from the generator's id block, which shifts when a board generator is added.
export const groupBoardId = (name) =>
  fixtures.groupBoards.data.group.boards.nodes.find((board) => board.name === name).id;
export const projectBoardId = (name) =>
  fixtures.projectBoards.data.project.boards.nodes.find((board) => board.name === name).id;

// Operation names authored in PascalCase in the .graphql files don't match the camelCase
// `loadFixturesMap` derives from their (snake_case) fixture file names.
const OPERATION_NAME_OVERRIDES = {
  ProjectBoardMilestones: fixtures.projectBoardMilestones,
  GroupBoardMilestones: fixtures.groupBoardMilestones,
  group_boards: fixtures.groupBoards,
  group_recent_boards: fixtures.groupRecentBoards,
  project_boards: fixtures.projectBoards,
  project_recent_boards: fixtures.projectRecentBoards,
};

const STATIC_OPERATION_HANDLERS = mapStaticOperationHandlers({
  ...fixtures,
  ...OPERATION_NAME_OVERRIDES,
});

function pickByBoardType(variables, { project, group }) {
  return variables.isProject ? project : group;
}

// Each namespace has a board per recording, so switching boards serves the one picked. Any other
// id (the mounted dataset's) gets the namespace's first board.
const GROUP_BOARDS = [fixtures.groupBoard, fixtures.groupBoard2, fixtures.groupBoardCreated];
const GROUP_BOARD_LISTS = [
  fixtures.listIssuesGroup,
  fixtures.listIssuesGroup2,
  fixtures.listIssuesGroupCreated,
];
const PROJECT_BOARDS = [
  fixtures.projectBoard,
  fixtures.projectBoard2,
  fixtures.projectBoardCreated,
];
const PROJECT_BOARD_LISTS = [
  fixtures.listIssuesProject,
  fixtures.listIssuesProject2,
  fixtures.listIssuesProjectCreated,
];
const findBoardResponse = (responses, root, boardId) =>
  responses.find((response) => response.data[root].board.id === boardId) ?? responses[0];

function handleGroupBoard({ variables }) {
  return findBoardResponse(GROUP_BOARDS, 'namespace', variables.boardId);
}

function handleProjectBoard({ variables }) {
  return findBoardResponse(PROJECT_BOARDS, 'namespace', variables.boardId);
}

// `ListIssues` returns list metadata (not each list's issues, despite the query file's name).
function handleListIssues({ variables }) {
  return pickByBoardType(variables, {
    project: findBoardResponse(PROJECT_BOARD_LISTS, 'project', variables.boardId),
    group: findBoardResponse(GROUP_BOARD_LISTS, 'group', variables.boardId),
  });
}

// The recorded per-list issues payloads are for a label list. Without this, answering them for
// the Open, Closed or a non-label list overwrites that list's `listType` in the Apollo cache.
const LIST_TYPE_BY_ID = Object.fromEntries([
  ...[
    ...PROJECT_BOARD_LISTS.map(({ data }) => data.project),
    ...GROUP_BOARD_LISTS.map(({ data }) => data.group),
  ].flatMap(({ board }) => board.lists.nodes.map(({ id, listType }) => [id, listType])),
  ...[
    fixtures.boardListCreateMilestone,
    fixtures.boardListCreateAssignee,
    fixtures.boardListCreateIteration,
    fixtures.boardListCreateStatus,
  ].map(
    ({
      data: {
        boardListCreate: { list },
      },
    }) => [(list.milestone ?? list.assignee ?? list.iteration ?? list.status).id, list.listType],
  ),
]);

// Only the GROUP_LABEL_ID list gets the seeded issue. The fixtures are recorded on the
// project board, so a group board gets the same payload re-keyed onto its own group and board.
function handleListsIssuesEE({ variables }) {
  const base =
    variables.id === GROUP_LABEL_ID ? fixtures.listsIssuesWithIssue : fixtures.listsIssuesEmpty;
  const { project } = cloneDeep(base).data;
  const [list] = project.board.lists.nodes;
  list.id = variables.id;
  list.listType = LIST_TYPE_BY_ID[variables.id] ?? list.listType;

  if (variables.isProject) {
    project.board.id = handleProjectBoard({ variables }).data.namespace.board.id;
    return { data: { project } };
  }

  const { board: groupBoard, ...group } = handleGroupBoard({ variables }).data.namespace;
  return {
    data: { group: { ...group, board: { ...project.board, id: groupBoard.id } } },
  };
}

function handleBoardLabels({ variables }) {
  return pickByBoardType(variables, {
    project: fixtures.boardLabelsProject,
    group: fixtures.boardLabelsGroup,
  });
}

// Declines other domains' paths, so they never get the "Board Owner" fixture by accident.
function handleUsersAutocomplete({ variables }) {
  if (![PROJECT_FULL_PATH, GROUP_FULL_PATH].includes(variables.fullPath)) return null;

  return pickByBoardType(variables, {
    project: fixtures.usersAutocompleteProject,
    group: fixtures.usersAutocompleteGroup,
  });
}

function handleSearchIterations({ variables }) {
  return pickByBoardType(variables, {
    project: fixtures.searchIterationsProject,
    group: fixtures.searchIterationsGroup,
  });
}

// The deferred per-list issue count/weight query. No spec asserts on these numbers, so a
// generic zeroed response keyed by the requested list id is enough to answer every list.
function handleListCount({ variables }) {
  return {
    data: {
      boardList: {
        id: variables.id,
        totalIssueWeight: '0',
        issuesCount: 0,
        __typename: 'BoardList',
      },
    },
  };
}

// The create-list fixture was recorded for "Frontend", so a list for any other label (for
// example "Backend") takes its title and color from the labels fixtures instead.
function labelById(labelId) {
  const projectLabels = fixtures.boardLabelsProject.data.project.labels.nodes;
  const groupLabels = fixtures.boardLabelsGroup.data.group.labels.nodes;

  return [...projectLabels, ...groupLabels].find(({ id }) => id === labelId);
}

// Picks the recorded create-list response matching whichever scope id the form submitted,
// then gives the new list its own id derived from that scope id, so two lists created in the
// same test (for example Backlog then Closed) never collide in the Apollo cache.
function handleCreateList({ variables }) {
  const { labelId, milestoneId, assigneeId, iterationId, statusId } = variables;
  const scopeId = labelId ?? milestoneId ?? assigneeId ?? iterationId ?? statusId;

  const FIXTURE_BY_SCOPE = [
    [labelId, fixtures.boardListCreateLabel],
    [milestoneId, fixtures.boardListCreateMilestone],
    [assigneeId, fixtures.boardListCreateAssignee],
    [iterationId, fixtures.boardListCreateIteration],
    [statusId, fixtures.boardListCreateStatus],
  ];
  const match = FIXTURE_BY_SCOPE.find(([scoped]) => scoped);
  if (!match) {
    throw new Error('createBoardListEE: no scope id (label, milestone, ...) in the variables');
  }
  const base = match[1];

  const response = cloneDeep(base);
  const { list } = response.data.boardListCreate;
  list.id = scopeId;

  if (labelId) {
    // The labels query's Label fragment doesn't select descriptionHtml, but
    // BoardListFragment's does, so the match is merged onto the recorded label
    // (which has the full field set) instead of replacing it outright.
    const label = labelById(labelId);
    list.label = { ...list.label, ...label };
    list.title = label.title;
  }

  return response;
}

const EPIC_FIXTURES_PATH = 'tmp/tests/frontend/fixtures-ee/graphql/boards/epic_integration/';
const epicFixtures = loadFixturesMap(EPIC_FIXTURES_PATH);
// A board with a label list, on which a new epic is created.
const newEpicFixtures = loadFixturesMap(join(EPIC_FIXTURES_PATH, 'new_epic/'));

// Board ids come from the generator's id block, so they are looked up by name.
export const epicBoardId = (name) =>
  epicFixtures.epicBoards.data.group.boards.nodes.find((board) => board.name === name).id;
export const NEW_EPIC_BOARD_ID = newEpicFixtures.epicBoard.data.namespace.board.id;
export const NEW_EPIC_GROUP_PATH = newEpicFixtures.getSubGroups.data.group.fullPath;
export const NEW_EPIC_LABEL_ID = getIdFromGraphQLId(
  newEpicFixtures.boardListEpics.data.group.board.lists.nodes.find(
    ({ title }) => title === 'Label1',
  ).label.id,
);

// One recording per board, including the board the create mutation adds.
const EPIC_BOARDS = [
  epicFixtures.epicBoard,
  epicFixtures.epicBoard2,
  epicFixtures.epicBoardCreated,
  newEpicFixtures.epicBoard,
];
const EPIC_BOARD_LISTS = [
  epicFixtures.boardListEpics,
  epicFixtures.boardListEpics2,
  epicFixtures.boardListEpicsCreated,
  newEpicFixtures.boardListEpics,
];
const EPIC_LIST_EPICS = [
  epicFixtures.epicBoardListEpicsWithColorBacklog,
  epicFixtures.epicBoardListEpicsWithColorClosed,
  newEpicFixtures.epicBoardListEpicsWithColorBacklogList,
  newEpicFixtures.epicBoardListEpicsWithColorLabelList,
  newEpicFixtures.epicBoardListEpicsWithColorClosedList,
];
const EPIC_LIST_COUNTS = [
  epicFixtures.epicBoardListEeBacklog,
  epicFixtures.epicBoardListEeClosed,
  newEpicFixtures.epicBoardListEeBacklogList,
  newEpicFixtures.epicBoardListEeLabelList,
  newEpicFixtures.epicBoardListEeClosedList,
];

const findEpicBoardResponse = (responses, root, boardId) =>
  responses.find((response) => response.data[root].board.id === boardId);

const EPIC_BOARD_OPERATION_HANDLERS = {
  EpicBoards: () => epicFixtures.epicBoards,
  EpicBoard: ({ variables }) => findEpicBoardResponse(EPIC_BOARDS, 'namespace', variables.boardId),
  boardListEpics: ({ variables }) =>
    findEpicBoardResponse(EPIC_BOARD_LISTS, 'group', variables.boardId),
  epicBoardListEpicsWithColor: ({ variables }) =>
    EPIC_LIST_EPICS.find(({ data }) => data.group.board.lists.nodes[0].id === variables.id),
  EpicBoardListEE: ({ variables }) =>
    EPIC_LIST_COUNTS.find(({ data }) => data.epicBoardList.id === variables.id),
  createEpicBoard: () => epicFixtures.createEpicBoard,
  destroyEpicBoard: () => epicFixtures.destroyEpicBoard,
  getSubGroups: ({ variables }) =>
    variables.fullPath === NEW_EPIC_GROUP_PATH ? newEpicFixtures.getSubGroups : null,
  CreateEpic: ({ variables }) =>
    variables.input.groupPath === NEW_EPIC_GROUP_PATH ? newEpicFixtures.createEpic : null,
};

// The work item drawer the board opens for the created epic. The work items domain answers the
// same operations for every path, so this runs ahead of it and answers for this group only.
const newEpicDrawerFixtures = loadFixturesMap(join(EPIC_FIXTURES_PATH, 'new_epic/drawer/'));
const NEW_EPIC_DRAWER_RESPONSES = {
  ...newEpicDrawerFixtures,
  workItemMetadataEE: newEpicDrawerFixtures.workItemMetadata,
};
const NEW_EPIC_WORK_ITEM_ID = newEpicDrawerFixtures.namespaceWorkItem.data.namespace.workItem.id;

export function handleNewEpicDrawerOperation({ operationName, variables }) {
  const forNewEpic =
    variables.fullPath === NEW_EPIC_GROUP_PATH || variables.id === NEW_EPIC_WORK_ITEM_ID;
  const payload = forNewEpic ? NEW_EPIC_DRAWER_RESPONSES[operationName] : null;

  return payload ? HttpResponse.json(payload) : null;
}

const QUERY_OPERATION_HANDLERS = {
  GroupBoard: handleGroupBoard,
  ProjectBoard: handleProjectBoard,
  ListIssues: handleListIssues,
  BoardListsEE: handleListsIssuesEE,
  BoardLabels: handleBoardLabels,
  usersAutocomplete: handleUsersAutocomplete,
  searchIterations: handleSearchIterations,
  BoardListCountEE: handleListCount,
};

const MUTATION_OPERATION_HANDLERS = {
  createBoardListEE: handleCreateList,
  createBoard: ({ variables }) =>
    variables.input.projectPath ? fixtures.createProjectBoard : fixtures.createBoard,
};

const OPERATION_HANDLERS = {
  ...STATIC_OPERATION_HANDLERS,
  ...QUERY_OPERATION_HANDLERS,
  ...MUTATION_OPERATION_HANDLERS,
  ...EPIC_BOARD_OPERATION_HANDLERS,
};

export function handleBoardsOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  if (!handler) {
    return null;
  }

  const payload = handler({ variables });

  return payload ? HttpResponse.json(payload) : null;
}

export const boardsRestEndpoints = [];

// --- Board with label lists, and the work item drawer opened from its cards ---
//
// The work items domain answers the drawer's operations for its own recorded work item. Once a
// spec mounts this board, handleBoardSidebarOperation runs ahead of it and answers them with the
// board as Rails returned it, before and after each recorded update.

const SIDEBAR_FIXTURES_PATH = join(
  'tmp/tests/frontend/fixtures-ee/graphql/boards/sidebar_integration/',
);
const sidebarFixtures = loadFixturesMap(SIDEBAR_FIXTURES_PATH);
const loadBoard = (name) => loadFixturesMap(join(SIDEBAR_FIXTURES_PATH, name));

const INITIAL_BOARD = loadBoard('initial');
const UPDATED_BOARDS = readdirSync(SIDEBAR_FIXTURES_PATH, { withFileTypes: true })
  .filter((entry) => entry.isDirectory() && entry.name !== 'initial')
  .map(({ name }) => loadBoard(name));

// Set on mount and kept through teardown, so the drawer-close refetches that outlive a test are
// still answered from this board instead of leaking another domain's lists into the next test.
let board = null;

export function resetLabelListsBoard() {
  board = INITIAL_BOARD;
}

// Other boards' specs share the drawer helpers, so only a mounted board is rewound.
export function rewindLabelListsBoard() {
  if (board) board = INITIAL_BOARD;
}

// A mutation switches the board to the one Rails recorded after receiving the same variables.
function handleRecordedMutation(operationName, variables) {
  const recorded = UPDATED_BOARDS.find(({ requests }) =>
    isEqual(requests[operationName], variables),
  );
  if (!recorded) {
    throw new Error(`No board recorded after ${operationName} ${JSON.stringify(variables)}`);
  }

  board = recorded;
  return board[operationName];
}

// The drawer's other queries for one card, recorded per card iid or work item id.
function handleCardQuery(operationName, { iid, id }) {
  const response = board.cardQueries[operationName][iid ?? id];
  if (!response) {
    throw new Error(`No ${operationName} recorded for ${iid ?? id}`);
  }

  return response;
}

const CARD_OPERATION_HANDLERS = Object.fromEntries(
  Object.keys(INITIAL_BOARD.cardQueries).map((operationName) => [
    operationName,
    ({ variables }) => handleCardQuery(operationName, variables),
  ]),
);

// The two fixture generators seed separate databases, so their ids can collide. Serving this
// board's own metadata keeps the Apollo cache from mixing the two boards.
const SIDEBAR_OPERATION_HANDLERS = {
  ...CARD_OPERATION_HANDLERS,
  ProjectBoard: () => sidebarFixtures.projectBoard,
  ListIssues: () => sidebarFixtures.boardLists,
  BoardListsEE: ({ variables }) => board.listsIssues[variables.id],
  namespaceWorkItem: ({ variables }) => board.namespaceWorkItem[variables.iid],
  projectLabels: () => board.projectLabels,
  workItemUpdate: ({ variables }) => handleRecordedMutation('workItemUpdate', variables),
  createLabel: ({ variables }) => handleRecordedMutation('createLabel', variables),
};

// Registered ahead of the work items domain, so it only answers once the board is mounted.
export function handleBoardSidebarOperation({ operationName, variables }) {
  const handler = board && SIDEBAR_OPERATION_HANDLERS[operationName];

  return handler ? HttpResponse.json(handler({ variables })) : null;
}

// Sidebar assignee board: a separate recording whose issues the work item drawer opens.
// The drawer's queries share operation names with the work items domain, which answers
// first, so these are served by `handleBoardSidebarAssigneeOperation`, registered ahead of
// it and scoped to this board's page so no other suite sees them.
const SIDEBAR_ASSIGNEE_FIXTURES_PATH = join(FIXTURES_PATH, 'sidebar_assignee/');
const sidebarAssigneeFixtures = loadFixturesMap(SIDEBAR_ASSIGNEE_FIXTURES_PATH);

const sidebarAssigneeListIssues =
  sidebarAssigneeFixtures.listsIssuesDevelopment.data.project.board.lists.nodes[0].issues.nodes;

export const SIDEBAR_ASSIGNEE_PROJECT_PATH =
  sidebarAssigneeListIssues[0].referencePath.split('#')[0];
export const SIDEBAR_ASSIGNEE_BOARD_ID = getIdFromGraphQLId(
  sidebarAssigneeFixtures.listIssues.data.project.board.id,
).toString();

const sidebarAssigneeWorkItems = [
  sidebarAssigneeFixtures.workItemAssigned,
  sidebarAssigneeFixtures.workItemUnassigned,
];
const sidebarAssigneeUpdates = [
  sidebarAssigneeFixtures.updateWorkItemAssignDeveloper,
  sidebarAssigneeFixtures.updateWorkItemAssignSelf,
  sidebarAssigneeFixtures.updateWorkItemUnassign,
];

const isSidebarAssigneeBoardPage = () =>
  window.location.pathname.startsWith(`/${SIDEBAR_ASSIGNEE_PROJECT_PATH}/`);

// Each list has its own recording, so the real list id and `listType` reach the Apollo cache.
const sidebarAssigneeListsIssues = [
  sidebarAssigneeFixtures.listsIssuesBacklog,
  sidebarAssigneeFixtures.listsIssuesDevelopment,
  sidebarAssigneeFixtures.listsIssuesClosed,
];

function handleSidebarAssigneeListsIssues({ variables }) {
  return sidebarAssigneeListsIssues.find(
    (response) => response.data.project.board.lists.nodes[0].id === variables.id,
  );
}

function handleSidebarAssigneeWorkItem({ variables }) {
  return sidebarAssigneeWorkItems.find(
    (response) => response.data.namespace.workItem.iid === variables.iid,
  );
}

// The widget sends the whole assignee list, so each update is answered by the response Rails
// recorded for the same work item and assignees.
function handleSidebarAssigneeUpdate({ variables }) {
  const { id, assigneesWidget } = variables.input;
  if (!assigneesWidget) {
    return null;
  }

  const response = sidebarAssigneeUpdates.find(({ data }) => {
    const { workItem } = data.workItemUpdate;
    const assigneeIds = workItem.features.assignees.assignees.nodes.map((user) => user.id);
    return workItem.id === id && isEqual(assigneeIds, assigneesWidget.assigneeIds);
  });
  if (!response) {
    throw new Error(`No assignees update recorded for ${JSON.stringify(variables.input)}`);
  }

  return response;
}

const SIDEBAR_ASSIGNEE_OPERATION_HANDLERS = {
  ProjectBoard: () => sidebarAssigneeFixtures.projectBoard,
  workspacePermissions: () => sidebarAssigneeFixtures.workspacePermissions,
  projectGenerateDescriptionPermissions: () => sidebarAssigneeFixtures.aiPermissionsForProject,
  getProjectRootRef: () => sidebarAssigneeFixtures.getProjectRootRef,
  getDuoWorkflowStatusCheck: () => sidebarAssigneeFixtures.getDuoWorkflowStatusCheck,
  ListIssues: () => sidebarAssigneeFixtures.listIssues,
  BoardListsEE: handleSidebarAssigneeListsIssues,
  namespaceWorkItem: handleSidebarAssigneeWorkItem,
  workspaceAutocompleteUsersSearch: () => sidebarAssigneeFixtures.workspaceAutocompleteUsersSearch,
  currentUser: () => sidebarAssigneeFixtures.currentUser,
  workItemUpdate: handleSidebarAssigneeUpdate,
};

export function handleBoardSidebarAssigneeOperation({ operationName, variables }) {
  const handler = SIDEBAR_ASSIGNEE_OPERATION_HANDLERS[operationName];

  if (!handler || !isSidebarAssigneeBoardPage()) {
    return null;
  }

  const payload = handler({ variables });

  return payload ? HttpResponse.json(payload) : null;
}

// Work item drawer on the board. The work items domain answers the same drawer operations
// for its own project and is registered first, so this resolver runs ahead of it. It only
// answers for the drawer board's project, group and work items, and declines the rest.
const DRAWER_FIXTURES_PATH = 'tmp/tests/frontend/fixtures-ee/graphql/boards/drawer/integration/';
const drawerFixtures = (dir) => loadFixturesMap(join(DRAWER_FIXTURES_PATH, dir));
const boardFixtures = drawerFixtures('board');
const projectFixtures = {
  ...drawerFixtures('project'),
  workItemMetadataEE: drawerFixtures('project').workItemMetadata,
};
const itemFixtures = {
  weighted: drawerFixtures('items/weighted'),
  parent: drawerFixtures('items/parent'),
  scoped: drawerFixtures('items/scoped'),
};

const workItemOf = (fixture) => fixture.data.namespace.workItem;
const DRAWER_WORK_ITEMS = Object.fromEntries(
  Object.entries(itemFixtures).map(([key, { namespaceWorkItem }]) => [
    key,
    workItemOf(namespaceWorkItem),
  ]),
);

const [drawerCard] =
  boardFixtures.listsIssuesDevelopment.data.project.board.lists.nodes[0].issues.nodes;
export const DRAWER_FULL_PATH = drawerCard.referencePath.split('#')[0];
export const DRAWER_GROUP_PATH = DRAWER_FULL_PATH.split('/')[0];
export const DRAWER_BOARD_ID = boardFixtures.projectBoard.data.namespace.board.id.split('/').pop();
export const DRAWER_TITLES = Object.fromEntries(
  Object.entries(DRAWER_WORK_ITEMS).map(([key, { title }]) => [key, title]),
);
export const DRAWER_EPICS = projectFixtures.groupWorkItems.data.namespace.workItems.nodes;
export const DRAWER_USERS =
  projectFixtures.workspaceAutocompleteUsersSearch.data.namespace.users.map(
    ({ id, avatarUrl, name, username, webUrl, webPath }) => ({
      id,
      avatarUrl,
      name,
      username,
      webUrl,
      webPath,
      __typename: 'UserCore',
    }),
  );
export const DRAWER_CURRENT_USER = projectFixtures.currentUser.data.currentUser;

const DRAWER_LISTS_ISSUES = {
  backlog: boardFixtures.listsIssuesBacklog,
  label: boardFixtures.listsIssuesDevelopment,
  closed: boardFixtures.listsIssuesClosed,
};
const DRAWER_LIST_TYPES = Object.fromEntries(
  boardFixtures.listIssues.data.project.board.lists.nodes.map(({ id, listType }) => [id, listType]),
);

const itemKeyBy = (field, value) =>
  Object.keys(DRAWER_WORK_ITEMS).find((key) => DRAWER_WORK_ITEMS[key][field] === value);

// Fixture variants stand in for the weighted card's recorded responses.
const DRAWER_VARIANT_QUERIES = {
  namespaceWorkItem: 'boardDrawerWorkItem',
  workItemTimeTracking: 'boardDrawerTimeTracking',
};

// Each recorded update directory holds the variables the drawer sends, the mutation response
// and the work item Rails returns after it.
const drawerUpdates = (key) => {
  const dir = join(DRAWER_FIXTURES_PATH, 'items', key, 'updates');
  return readdirSync(dir).map((name) => loadFixturesMap(join(dir, name)));
};
const DRAWER_UPDATES = Object.fromEntries(
  Object.keys(itemFixtures).map((key) => [key, drawerUpdates(key)]),
);

// The work item each card shows after its last update, so a refetch serves the edit.
let currentWorkItem = {};

function itemResponse(key, operationName) {
  const variantQuery = DRAWER_VARIANT_QUERIES[operationName];
  const variant = variantQuery ? getActiveVariant(variantQuery) : null;
  if (operationName === 'namespaceWorkItem') {
    return variant ?? currentWorkItem[key] ?? itemFixtures[key].namespaceWorkItem;
  }
  return variant ?? itemFixtures[key][operationName] ?? null;
}

function handleDrawerWorkItemUpdate(key, operationName, variables) {
  const recorded = DRAWER_UPDATES[key].find(
    (update) => update[operationName] && isEqual(update.request, variables),
  );
  if (!recorded) {
    throw new Error(`No ${operationName} recorded for ${JSON.stringify(variables)}`);
  }

  currentWorkItem[key] = recorded.namespaceWorkItem;
  return recorded[operationName];
}

const DRAWER_BOARD_OPERATIONS = {
  ProjectBoard: () => boardFixtures.projectBoard,
  ListIssues: () => boardFixtures.listIssues,
  BoardListsEE: ({ id }) => DRAWER_LISTS_ISSUES[DRAWER_LIST_TYPES[id]],
};

const DRAWER_WORK_ITEM_MUTATIONS = ['workItemUpdate', 'workItemUpdateParent'];

// Work item ids from separate fixture runs can collide, so requests that name only an id
// are answered only while the drawer board is the page.
const isDrawerBoardPage = () => window.location.pathname.startsWith(`/${DRAWER_FULL_PATH}/`);

export const resetDrawerWorkItems = () => {
  currentWorkItem = {};
};

function drawerResponse({ operationName, variables }) {
  const path = variables.fullPath ?? variables.projectFullPath ?? variables.projectPath;

  if (path === DRAWER_FULL_PATH) {
    if (DRAWER_BOARD_OPERATIONS[operationName]) {
      return DRAWER_BOARD_OPERATIONS[operationName](variables);
    }
    const key = itemKeyBy('iid', variables.iid);
    return key ? itemResponse(key, operationName) : projectFixtures[operationName];
  }

  if (path === DRAWER_GROUP_PATH) {
    return projectFixtures[operationName];
  }

  // The drawer's own signed-in user, so "assign yourself" sends an id that was recorded.
  if (operationName === 'currentUser') {
    return isDrawerBoardPage() ? projectFixtures.currentUser : null;
  }

  const key = isDrawerBoardPage() && itemKeyBy('id', variables.id ?? variables.input?.id);
  if (!key) {
    return null;
  }
  return DRAWER_WORK_ITEM_MUTATIONS.includes(operationName)
    ? handleDrawerWorkItemUpdate(key, operationName, variables)
    : itemResponse(key, operationName);
}

export function handleBoardsDrawerOperation({ operationName, variables }) {
  const payload = drawerResponse({ operationName, variables });

  return payload ? HttpResponse.json(payload) : null;
}
