import * as urlUtility from '~/lib/utils/url_utility';
import {
  screen,
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { findOptionByText } from './test_setup';
import { mountEpicBoardApp } from './epic_test_setup';
import { epicBoardId } from './handlers';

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

const waitForSwitcherText = (name) =>
  waitForAssertion(() => expect(getText(findSwitcherToggle())).toBe(name));

const openSwitcher = async () => {
  await waitAndClick(findSwitcherToggle);
  await waitForElement(() => findBoardOption('Epic board 2'));
};

describe('Multiple group epic boards', () => {
  setupBeforeEach(async () => {
    mountEpicBoardApp({ fullPath: 'epic-boards', boardId: epicBoardId('Epic board 1') });

    // The switcher ignores clicks until the current board has loaded.
    await waitForSwitcherText('Epic board 1');
  });

  it('shows the current epic board name', () => {
    expect(getText(findSwitcherToggle())).toBe('Epic board 1');
    expect(lastRequestVariables('EpicBoard')).toEqual({
      fullPath: 'epic-boards',
      boardId: epicBoardId('Epic board 1'),
    });
  });

  it('lists every epic board in the switcher, with a link to create one', async () => {
    await openSwitcher();

    expect(findBoardOption('Epic board 1')).not.toBeNull();
    expect(findBoardOption('Epic board 2')).not.toBeNull();
    expect(findCreateBoardButton()).not.toBeNull();
    expect(lastRequestVariables('EpicBoards')).toEqual({ fullPath: 'epic-boards' });
  });

  it('switches to another epic board', async () => {
    await openSwitcher();
    await waitAndClick(() => findBoardOption('Epic board 2'));

    await waitForSwitcherText('Epic board 2');
    expect(lastRequestVariables('EpicBoard')).toEqual({
      fullPath: 'epic-boards',
      boardId: epicBoardId('Epic board 2'),
    });
  });

  it('creates an epic board without detailed configuration and switches to it', async () => {
    await openSwitcher();
    await waitAndClick(findCreateBoardButton);
    await waitAndSetValue(() => findInModal('#board-new-name'), 'This is a new board');
    await waitAndClick(() => findModalButton('save-changes-button'));

    await waitForSwitcherText('This is a new board');
    expect(lastRequestVariables('createEpicBoard')).toEqual({
      input: {
        name: 'This is a new board',
        hideBacklogList: false,
        hideClosedList: false,
        groupPath: 'epic-boards',
        labelIds: [],
      },
    });
  });

  it('deletes the current epic board and reloads the epic boards page', async () => {
    const visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});

    await waitAndClick(findConfigButton);
    await waitAndClick(() => findModalButton('delete-board-button'));
    await waitForAssertion(() =>
      expect(getText(screen.queryByTestId('delete-confirmation-message'))).toBe(
        'Are you sure you want to delete this board?',
      ),
    );
    await waitAndClick(() => findModalButton('save-changes-button'));

    await waitForAssertion(() =>
      expect(visitUrlSpy).toHaveBeenCalledWith('/groups/epic-boards/-/epic_boards'),
    );
    expect(lastRequestVariables('destroyEpicBoard')).toEqual({ id: epicBoardId('Epic board 1') });
  });
});
