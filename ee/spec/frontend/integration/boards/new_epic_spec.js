import {
  within,
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
} from 'ee_jest/integration/helpers/test_helpers';
import { createPortalElement } from 'ee_jest/integration/work_items/test_helpers';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import {
  closeDrawerIfOpen,
  findBoardCardByTitle,
  findDrawerTitle,
  findListByHeaderText,
  waitForBoard,
} from './test_setup';
import { mountEpicBoardApp } from './epic_test_setup';
import { NEW_EPIC_BOARD_ID, NEW_EPIC_GROUP_PATH, NEW_EPIC_LABEL_ID } from './handlers';

const findLabelList = () => findListByHeaderText('Label1');
const findInLabelList = (selector) => findLabelList()?.querySelector(selector) ?? null;

describe('Creating an epic in an epic board list', () => {
  setupBeforeEach(async () => {
    createPortalElement();
    mountEpicBoardApp({ fullPath: NEW_EPIC_GROUP_PATH, boardId: NEW_EPIC_BOARD_ID });

    // The Open, Label1 and Closed lists.
    await waitForBoard({ listCount: 3 });

    await waitAndClick(() => findInLabelList('[aria-label="Create new epic"]'));
    await waitAndSetValue(() => findInLabelList('.board-new-issue-form .form-control'), 'epic bug');
    await waitAndClick(() => findInLabelList('[data-testid="create-button"]'));
    await waitForAssertion(() => expect(getText(findDrawerTitle())).toBe('epic bug'));
  });

  afterEach(() => closeDrawerIfOpen());

  it('adds the epic to the list and opens it in the drawer', () => {
    const card = findBoardCardByTitle('epic bug');

    expect(within(card).queryByTestId('board-card-title-link').getAttribute('href')).toBe(
      '/groups/epic-board-new-epic/-/epics/1',
    );
    expect(getText(within(card).queryByTestId('work-item-id-text'))).toBe('&1');
    expect(getText(within(findLabelList()).queryByTestId('issue-count-badge'))).toBe('1');
    expect(getText(findDrawerTitle())).toBe('epic bug');
    expect(lastRequestVariables('CreateEpic')).toEqual({
      input: {
        title: 'epic bug',
        groupPath: 'epic-board-new-epic',
        addLabelIds: [NEW_EPIC_LABEL_ID],
      },
    });
  });
});
