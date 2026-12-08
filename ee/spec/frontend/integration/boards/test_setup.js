import { waitFor } from '@testing-library/vue';
import setWindowLocation from 'helpers/set_window_location_helper';
import {
  screen,
  within,
  getText,
  registerBootstrappedApp,
  waitAndClick,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';
import initBoardsApp from '~/boards/index';
import {
  createPortalElement,
  findInDrawer,
  findWorkItemDetail,
} from 'ee_jest/integration/work_items/test_helpers';
import { defaultClient } from '~/graphql_shared/issuable_client';
import {
  DRAWER_BOARD_ID,
  DRAWER_CURRENT_USER,
  DRAWER_FULL_PATH,
  GROUP_FULL_PATH,
  PROJECT_FULL_PATH,
  resetDrawerWorkItems,
  resetLabelListsBoard,
  rewindLabelListsBoard,
} from './handlers';

// Jest keeps `vuedraggable` on its Vue 2 build (see jest.config.base.js), which
// renders none of DraggableCompat's items, so no board list or card would ever show up.
jest.mock('vuedraggable', () => ({
  name: 'DraggableStub',
  props: {
    modelValue: { type: Array, required: false, default: () => [] },
    itemKey: { type: [String, Function], required: false, default: 'id' },
  },
  template: `<div>
          <slot name="header"></slot>
          <template v-for="(element, index) in modelValue">
            <slot name="item" :element="element" :index="index"></slot>
          </template>
          <slot name="footer"></slot>
        </div>`,
}));

export const PROJECT_BOARD_ID = '1';
export const GROUP_BOARD_ID = '2';
// A fresh board always has the default Open and Closed lists.
export const DEFAULT_LIST_COUNT = 2;

// Matches the `false` string every other board_data boolean ships as; mountBoardApp's
// `overrides` turn specific ones on per test, mirroring what stub_licensed_features
// does for the Capybara spec this harness replaces.
const BASE_DATASET = {
  rootPath: '/',
  disabled: 'false',
  canUpdate: 'true',
  canAdminList: 'true',
  canAdminBoard: 'true',
  hasMissingBoards: 'false',
  multipleBoardsAvailable: 'false',
  timeTrackingLimitToHours: 'false',
  weights: '[]',
  wiCanCreateLabel: 'true',
  wiHasScopedLabelsFeature: 'false',
  hasCustomFieldsFeature: 'false',
  epicFeatureAvailable: 'false',
  iterationFeatureAvailable: 'false',
  weightFeatureAvailable: 'false',
  scopedLabels: 'false',
  milestoneListsAvailable: 'false',
  assigneeListsAvailable: 'false',
  iterationListsAvailable: 'false',
  healthStatusFeatureAvailable: 'false',
  scopedIssueBoardFeatureEnabled: 'false',
  subEpicsFeatureAvailable: 'false',
  hasLinkedItemsEpicsFeature: 'false',
  statusListsAvailable: 'false',
  workItemStatusAvailable: 'false',
};

/**
 * Boots the real `boards` page bundle, the same way `app/views/shared/boards/_show.html.haml`
 * does through `#js-issuable-board-app`'s dataset (see `BoardsHelper#board_data`).
 *
 * @param {Object} [options]
 * @param {'project'|'group'} [options.boardType] - which board to mount.
 * @param {string} [options.fullPath] - the board's namespace, when a suite records its own board.
 * @param {Object} [options.dataset] - overrides merged onto the base dataset, for example
 *   `{ milestoneListsAvailable: 'true' }` to turn on a licensed list type.
 * @param {string} [options.search] - the raw query string, with its leading `?`, for example
 *   `'?health_status=onTrack'` to mount the board with a filter applied.
 * @param {Function} [options.bootstrap] - the page bundle's init, for example the epic boards one.
 * @param {string} [options.boardsPath] - the boards route segment, `'epic_boards'` for epic boards.
 */
export function mountBoardApp({
  boardType = 'project',
  fullPath: namespacePath,
  dataset = {},
  search = '',
  bootstrap = initBoardsApp,
  boardsPath = 'boards',
} = {}) {
  const isGroup = boardType === 'group';
  const fullPath = namespacePath ?? (isGroup ? GROUP_FULL_PATH : PROJECT_FULL_PATH);
  const boardId = isGroup ? GROUP_BOARD_ID : PROJECT_BOARD_ID;
  const basePath = isGroup ? `/groups/${fullPath}/-/${boardsPath}` : `/${fullPath}/-/${boardsPath}`;

  setWindowLocation(`${basePath}/${boardId}${search}`);

  const el = document.createElement('div');
  el.id = 'js-issuable-board-app';
  Object.assign(el.dataset, {
    ...BASE_DATASET,
    boardId,
    fullPath,
    parent: boardType,
    wiGroupPath: isGroup ? fullPath : fullPath.split('/')[0],
    wiIssuesListPath: `/${fullPath}/-/issues`,
    wiReportAbusePath: '/-/abuse_reports/add_category',
    labelsManagePath: isGroup ? `/groups/${fullPath}/-/labels` : `/${fullPath}/-/labels`,
    releasesFetchPath: `/${fullPath}/-/releases.json`,
    boardBaseUrl: basePath,
    ...dataset,
  });
  document.body.appendChild(el);

  return registerBootstrappedApp(bootstrap());
}

export const findNewListButton = () => screen.queryByTestId('boards-create-list');
export const findValueDropdownToggle = () => document.getElementById('board-value-dropdown');
export const findAddToBoardButton = () => screen.queryByTestId('addNewColumnButton');
export const findBoardLists = () => screen.queryAllByTestId('board-list');
export const findListTypeRadio = (text) => screen.queryByRole('radio', { name: text });
export const findListboxLoader = () => screen.queryByTestId('listbox-search-loader');

// Boot is setup: call it from `setupBeforeEach`. Waits for the New list button and the initial lists.
export const waitForBoard = ({ listCount = DEFAULT_LIST_COUNT } = {}) =>
  waitFor(() => {
    expect(findNewListButton()).not.toBeNull();
    expect(findBoardLists()).toHaveLength(listCount);
  });

// A fresh board always carries the default Open (backlog) and Closed lists ahead of
// whatever a test creates, so tests look up the list they created by its header text
// instead of a fragile position in `findBoardLists()`.
export const findListByHeaderText = (text) =>
  findBoardLists().find((list) => {
    const header = within(list).queryByTestId('board-list-header');
    return header && getText(header).includes(text);
  }) ?? null;

// --- Work item drawer opened from a board card ---

/**
 * Mounts a project board with Development and Bug label lists (see `handleBoardSidebarOperation`).
 * The board shows four lists: Open, Development, Bug and Closed.
 */
export function mountLabelListsBoard() {
  resetLabelListsBoard();
  createPortalElement();

  return mountBoardApp();
}

export const findCards = (list) => (list ? within(list).queryAllByTestId('board-card') : []);
export const findCardByTitle = (list, title) =>
  findCards(list).find((card) => getText(card).includes(title)) ?? null;
// Labels on a card leave out the label of the list the card is in.
export const findCardLabelTitles = (card) =>
  [...card.querySelectorAll('.gl-label-text')].map((label) => getText(label));

export const findDrawerCloseButton = () => {
  const panel = findInDrawer('work-item-detail-panel');
  return panel ? within(panel).queryByTestId('panel-close-button') : null;
};

export const findWorkItemDrawer = () => screen.queryByTestId('work-item-detail-panel');
// The drawer repeats the title in its sticky header, so this takes the first one.
export const findDrawerTitle = () => {
  const drawer = findWorkItemDrawer();
  return drawer ? (within(drawer).queryAllByTestId('work-item-title')[0] ?? null) : null;
};

/**
 * Opens a card in the work item drawer, the way a user clicks it on the board. The drawer
 * fetches the work item, so call this from `setupBeforeEach`.
 *
 * @param {Function} findCard - returns the card element, or null while it is not rendered.
 */
export async function openCardInDrawer(findCard) {
  createPortalElement();
  let title;
  await waitAndClick(() => {
    const card = findCard();
    if (!card) return null;
    title = getText(within(card).queryByTestId('board-card-title-link'));
    return within(card).queryByTestId('board-card-button');
  });
  // Checks the title too, because the drawer may still show the card that was open before.
  await waitFor(() => {
    expect(findWorkItemDetail()).not.toBeNull();
    expect(getText(findDrawerTitle())).toBe(title);
  });
}

export async function closeDrawer() {
  await waitAndClick(findDrawerCloseButton);
  await waitForElementToBeNull(findWorkItemDetail);
}

// The drawer's portal throws when the app is unmounted with the drawer still open, which
// leaves that app mounted into the next test. Call this from `afterEach`.
export async function closeDrawerIfOpen() {
  if (findDrawerCloseButton()) {
    // Closing refetches lists after the test ends, and those responses reach the next test's
    // cache, so they must carry the board that test starts from.
    rewindLabelListsBoard();
    await closeDrawer();
  }
}

export const findBoardCardByTitle = (title) =>
  screen
    .queryAllByTestId('board-card')
    .find((card) => getText(within(card).queryByTestId('board-card-title-link')) === title) ?? null;

// The card renders each assignee's name inside its avatar tooltip.
export const findBoardCardAssigneeNames = (card) =>
  [...card.querySelectorAll('.board-card-assignee .js-assignee-tooltip')].map((el) => getText(el));

// --- Board recorded for the drawer specs ---

export const findInWorkItemDrawer = (testId) => {
  const drawer = findWorkItemDrawer();
  return drawer ? within(drawer).queryByTestId(testId) : null;
};

// Not `queryByRole` with `name`: it computes accessible names on every poll, which is slow on CI.
export const findOptionByText = (container, text) =>
  [...(container?.querySelectorAll('[role="option"]') ?? [])].find((option) =>
    getText(option).includes(text),
  ) ?? null;

// Waits for the card to render instead of throwing when it is briefly missing.
export const clickCard = (title) =>
  waitAndClick(
    () => findBoardCardByTitle(title)?.querySelector('[data-testid="board-card-button"]') ?? null,
  );

/**
 * Mounts the project board recorded for the drawer specs. It has a Development label list
 * that holds the cards the drawer opens.
 * @param {Object} [dataset] - overrides merged onto the base dataset.
 */
export const mountDrawerBoardApp = async (dataset = {}) => {
  // The drawer's work item queries outlive the board app in the shared client's cache.
  await defaultClient.cache.reset();
  createPortalElement();
  resetDrawerWorkItems();
  // Signed-in pages always carry these (lib/gitlab/gon_helper.rb); the create form reads them.
  window.gon = {
    ...window.gon,
    current_username: DRAWER_CURRENT_USER.username,
    current_user_fullname: DRAWER_CURRENT_USER.name,
    current_user_avatar_url: DRAWER_CURRENT_USER.avatarUrl,
  };

  return mountBoardApp({
    fullPath: DRAWER_FULL_PATH,
    dataset: { boardId: DRAWER_BOARD_ID, ...dataset },
  });
};

// The drawer board has the Open, Development and Closed lists.
export const waitForDrawerBoard = () => waitForBoard({ listCount: 3 });
