import * as urlUtility from '~/lib/utils/url_utility';
import {
  screen,
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { setUserSession } from 'ee_jest/integration/helpers/setup_utils';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import {
  mountBoardApp,
  findNewListButton,
  findValueDropdownToggle,
  findAddToBoardButton,
  findBoardLists,
  findListByHeaderText,
  findListboxLoader,
  findOptionByText,
  waitForBoard,
} from './test_setup';
import { groupBoardId, projectBoardId } from './handlers';

const HIDDEN_BOARDS_WARNING = 'Some of your boards are hidden, add a license to see them again.';

const findSwitcher = () => screen.queryByTestId('boards-dropdown');
const findSwitcherToggle = () => findSwitcher()?.querySelector('.gl-new-dropdown-toggle') ?? null;
const findCreateBoardButton = () => screen.queryByTestId('create-new-board-button');
const findBoardOption = (name) => findOptionByText(findSwitcher(), name);
const findBoardModal = () => {
  const modal = document.querySelector('.board-config-modal');
  return modal?.classList.contains('show') ? modal : null;
};
const findInModal = (selector) => findBoardModal()?.querySelector(selector) ?? null;
const findModalButton = (testId) => findInModal(`[data-testid="${testId}"]`);
// The top bar renders the button once per breakpoint.
const findConfigButton = () => screen.queryAllByTestId('boards-config-button')[0] ?? null;

const openSwitcher = async () => {
  await waitAndClick(findSwitcherToggle);
  await waitForElement(() => findBoardOption('Board2'));
};

// The switcher ignores clicks until the current board has loaded.
const waitForSwitcher = () =>
  waitForAssertion(() => expect(getText(findSwitcherToggle())).toBe('Board1'));

const switchToBoard = async (name) => {
  await openSwitcher();
  await waitAndClick(() => findBoardOption(name));
  await waitForAssertion(() => expect(getText(findSwitcherToggle())).toBe(name));
};

describe.each`
  boardType    | fullPath             | boardsUrl                      | boardQuery        | boardsQuery         | label         | pathKey          | boardId
  ${'project'} | ${'flightjs/Flight'} | ${'/flightjs/Flight/-/boards'} | ${'ProjectBoard'} | ${'project_boards'} | ${'Bug'}      | ${'projectPath'} | ${projectBoardId}
  ${'group'}   | ${'flightjs'}        | ${'/groups/flightjs/-/boards'} | ${'GroupBoard'}   | ${'group_boards'}   | ${'Frontend'} | ${'groupPath'}   | ${groupBoardId}
`(
  'Multiple $boardType issue boards',
  ({ boardType, fullPath, boardsUrl, boardQuery, boardsQuery, label, pathKey, boardId }) => {
    describe('as a maintainer', () => {
      setupBeforeEach(async () => {
        mountBoardApp({ boardType, dataset: { multipleBoardsAvailable: 'true' } });

        await waitForBoard();
        await waitForSwitcher();
      });

      it('lists every board in the switcher, with a link to create one', async () => {
        await openSwitcher();

        expect(findBoardOption('Board1')).not.toBeNull();
        expect(findCreateBoardButton()).not.toBeNull();
        expect(getText(findSwitcher())).not.toContain(HIDDEN_BOARDS_WARNING);
        expect(lastRequestVariables(boardsQuery)).toEqual({ fullPath });
      });

      it('switches to another board', async () => {
        await switchToBoard('Board2');

        expect(lastRequestVariables(boardQuery)).toEqual({ fullPath, boardId: boardId('Board2') });
      });

      it('creates a board without detailed configuration and switches to it', async () => {
        await openSwitcher();
        await waitAndClick(findCreateBoardButton);
        await waitAndSetValue(() => findInModal('#board-new-name'), 'This is a new board');
        await waitAndClick(() => findModalButton('save-changes-button'));

        await waitForAssertion(() =>
          expect(getText(findSwitcherToggle())).toBe('This is a new board'),
        );
        expect(lastRequestVariables('createBoard')).toEqual({
          input: {
            name: 'This is a new board',
            hideBacklogList: false,
            hideClosedList: false,
            [pathKey]: fullPath,
          },
        });
      });

      it('deletes the current board and reloads the boards page', async () => {
        const visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});

        await waitAndClick(findConfigButton);
        await waitAndClick(() => findModalButton('delete-board-button'));
        await waitForAssertion(() =>
          expect(getText(screen.queryByTestId('delete-confirmation-message'))).toBe(
            'Are you sure you want to delete this board?',
          ),
        );
        await waitAndClick(() => findModalButton('save-changes-button'));

        await waitForAssertion(() => expect(visitUrlSpy).toHaveBeenCalledWith(boardsUrl));
        expect(lastRequestVariables('destroyBoard')).toEqual({ id: boardId('Board1') });
      });

      it('adds a list to the second board without changing the first', async () => {
        await switchToBoard('Board2');
        await waitAndClick(findNewListButton);
        await waitAndClick(findValueDropdownToggle);
        await waitAndClick(() => {
          if (findListboxLoader()) return null;
          return screen.queryByRole('option', { name: label });
        });
        await waitAndClick(findAddToBoardButton);
        await waitForAssertion(() => {
          expect(findListByHeaderText(label)).not.toBeNull();
          expect(findBoardLists()).toHaveLength(3);
        });
        expect(lastRequestVariables('createBoardListEE')).toMatchObject({
          boardId: boardId('Board2'),
        });

        await switchToBoard('Board1');

        await waitForAssertion(() => {
          expect(findListByHeaderText(label)).toBeNull();
          expect(findBoardLists()).toHaveLength(2);
        });
      });
    });

    describe('as a signed-out visitor', () => {
      setupBeforeEach(() => {
        setUserSession(false);
        mountBoardApp({
          boardType,
          dataset: {
            multipleBoardsAvailable: 'true',
            canAdminBoard: 'false',
            canAdminList: 'false',
            canUpdate: 'false',
          },
        });

        // Without the admin abilities there is no New list button for `waitForBoard` to wait on.
        return waitForSwitcher();
      });

      it('lists every board without the create action', async () => {
        await openSwitcher();

        expect(findBoardOption('Board1')).not.toBeNull();
        expect(findCreateBoardButton()).toBeNull();
      });

      describe('when the board settings are open', () => {
        beforeEach(async () => {
          await waitAndClick(findConfigButton);
          await waitForElement(findBoardModal);
        });

        it('offers no delete action', () => {
          expect(findModalButton('delete-board-button')).toBeNull();
        });
      });

      it('switches to another board', async () => {
        await switchToBoard('Board2');

        expect(lastRequestVariables(boardQuery)).toMatchObject({ boardId: boardId('Board2') });
      });
    });
  },
);

describe('Multiple group issue boards', () => {
  describe('without the multiple group issue boards license', () => {
    describe('when the group has more than one board', () => {
      setupBeforeEach(async () => {
        mountBoardApp({ boardType: 'group', dataset: { hasMissingBoards: 'true' } });

        await waitForBoard();
        await waitForSwitcher();
      });

      it('warns that boards are hidden and offers no link to create one', async () => {
        await openSwitcher();

        expect(getText(findSwitcher())).toContain(HIDDEN_BOARDS_WARNING);
        expect(findCreateBoardButton()).toBeNull();
      });
    });

    describe('when the group has one board', () => {
      setupBeforeEach(() => {
        mountBoardApp({ boardType: 'group' });

        return waitForBoard();
      });

      it('shows neither the switcher nor the warning', () => {
        expect(findSwitcher()).toBeNull();
        expect(document.body.textContent).not.toContain(HIDDEN_BOARDS_WARNING);
      });
    });
  });
});
