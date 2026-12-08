import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findAssigneesWidget,
  findClearButton,
  startEditing,
} from 'ee_jest/integration/work_items/test_helpers';
import { SIDEBAR_ASSIGNEE_PROJECT_PATH, SIDEBAR_ASSIGNEE_BOARD_ID } from './handlers';
import {
  closeDrawerIfOpen,
  mountBoardApp,
  waitForBoard,
  openCardInDrawer,
  findBoardCardByTitle,
  findBoardCardAssigneeNames,
  findOptionByText,
} from './test_setup';

const MAINTAINER = 'Board Maintainer';
const DEVELOPER = 'Board Developer';
const UNASSIGNED_ISSUE = 'Unassigned issue';
const ASSIGNED_ISSUE = 'Assigned issue';

describe('Board sidebar assignee', () => {
  const listCount = 3; // Open, Development and Closed

  const findOption = (name) => findOptionByText(findAssigneesWidget(), name);
  const findAssignYourself = () =>
    findAssigneesWidget()?.querySelector('[data-testid="assign-self"]') ?? null;

  const openAssigneesDropdown = async () => {
    await startEditing(findAssigneesWidget);
    await waitForElement(() => findOption(MAINTAINER));
  };

  // The board records a single-assignee licence, so picking a user saves it and closes the list.
  const pickAssignee = async (name) => {
    await openAssigneesDropdown();
    findOption(name).click();
  };

  const expectCardAssignees = (title, names) =>
    waitForAssertion(() => {
      expect(findBoardCardAssigneeNames(findBoardCardByTitle(title))).toEqual(
        names.map((name) => expect.stringContaining(name)),
      );
    });

  const mountBoard = () =>
    mountBoardApp({
      fullPath: SIDEBAR_ASSIGNEE_PROJECT_PATH,
      dataset: { boardId: SIDEBAR_ASSIGNEE_BOARD_ID },
    });

  afterEach(() => closeDrawerIfOpen());

  describe('when an unassigned card is opened with the assignees dropdown open', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(() => findBoardCardByTitle(UNASSIGNED_ISSUE));
      await openAssigneesDropdown();
    });

    it('assigns the picked user and shows them on the card', async () => {
      findOption(DEVELOPER).click();

      await waitForAssertion(() => {
        expect(getText(findAssigneesWidget())).toContain(DEVELOPER);
      });
      await expectCardAssignees(UNASSIGNED_ISSUE, [DEVELOPER]);
    });
  });

  describe('when an unassigned card is opened', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(() => findBoardCardByTitle(UNASSIGNED_ISSUE));
    });

    it('assigns the current user from the empty state', async () => {
      await waitAndClick(findAssignYourself);

      await waitForElementToBeNull(findAssignYourself);
      expect(getText(findAssigneesWidget())).toContain(MAINTAINER);
      await expectCardAssignees(UNASSIGNED_ISSUE, [MAINTAINER]);
    });
  });

  describe('when another card is opened after a user is picked', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(() => findBoardCardByTitle(UNASSIGNED_ISSUE));
      await pickAssignee(DEVELOPER);
      await expectCardAssignees(UNASSIGNED_ISSUE, [DEVELOPER]);
      await openCardInDrawer(() => findBoardCardByTitle(ASSIGNED_ISSUE));
    });

    describe('when the assignees dropdown is opened', () => {
      beforeEach(async () => {
        await openAssigneesDropdown();
      });

      it('selects the assignee of that card in the dropdown', async () => {
        await waitForAssertion(() => {
          expect(findOption(MAINTAINER).getAttribute('aria-selected')).toBe('true');
          expect(findOption(DEVELOPER).getAttribute('aria-selected')).not.toBe('true');
        });
      });
    });
  });

  describe('when an assigned card is opened with the assignees dropdown open', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(() => findBoardCardByTitle(ASSIGNED_ISSUE));
      await expectCardAssignees(ASSIGNED_ISSUE, [MAINTAINER]);
      await openAssigneesDropdown();
    });

    it('removes the assignee and clears the card', async () => {
      await waitAndClick(findClearButton(findAssigneesWidget));

      await waitForAssertion(() => {
        expect(getText(findAssigneesWidget())).toContain('None');
      });
      await expectCardAssignees(ASSIGNED_ISSUE, []);
    });
  });
});
