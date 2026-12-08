import {
  within,
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findAssigneesWidget,
  findEnabledEditButton,
  closeListbox,
} from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import workItemVariants from '../fixture_variants/board_drawer_work_item';
import { DRAWER_CURRENT_USER, DRAWER_TITLES, DRAWER_USERS } from '../handlers';
import {
  clickCard,
  closeDrawerIfOpen,
  findBoardCardByTitle,
  findDrawerTitle,
  findInWorkItemDrawer,
  mountDrawerBoardApp,
  openCardInDrawer,
  waitForDrawerBoard,
  findOptionByText,
} from '../test_setup';

// The weighted card starts with the drawer owner assigned; the parent card starts with none.
const owner = DRAWER_USERS.find(({ username }) => username === 'drawer-owner');
const developer = DRAWER_USERS.find(({ username }) => username === 'drawer-developer');

describe('Board work item drawer - assignees', () => {
  const findCardAvatars = (title) => [
    ...(findBoardCardByTitle(title)?.querySelectorAll('.board-card-assignee .user-avatar-link') ??
      []),
  ];
  const findOption = (name) => findOptionByText(findAssigneesWidget(), name);
  const findSelectedOptions = () => [
    ...findAssigneesWidget().querySelectorAll('[role="option"][aria-selected="true"]'),
  ];

  // Opening the dropdown loads the project users, so it is setup.
  const startEditing = async () => {
    await waitAndClick(findEnabledEditButton(findAssigneesWidget));
    await waitForElement(() => findOption(owner.name));
  };

  const openCard = async (title) => {
    await mountDrawerBoardApp();
    await waitForDrawerBoard();
    await openCardInDrawer(() => findBoardCardByTitle(title));
    await waitForElement(findAssigneesWidget);
  };

  const pickDeveloper = async () => {
    await waitAndClick(() => findOption(developer.name));
    closeListbox(findAssigneesWidget);
  };

  afterEach(() => closeDrawerIfOpen());

  describe('on a card with no assignees', () => {
    const title = DRAWER_TITLES.parent;

    describe('when the drawer opens', () => {
      setupBeforeEach(() => openCard(title));

      it('shows no assignees in the drawer or on the card', () => {
        expect(getText(findAssigneesWidget())).toContain('None');
        expect(findCardAvatars(title)).toHaveLength(0);
      });
    });

    describe('when "assign yourself" is clicked', () => {
      setupBeforeEach(() => openCard(title));

      beforeEach(() => waitAndClick(() => findInWorkItemDrawer('assign-self')));

      it('shows the current user in the drawer and on the card', async () => {
        await waitForAssertion(() => {
          expect(getText(findAssigneesWidget())).toContain(DRAWER_CURRENT_USER.name);
          expect(findCardAvatars(title)).toHaveLength(1);
        });
      });
    });

    describe('when a user is picked', () => {
      setupBeforeEach(async () => {
        await openCard(title);
        await startEditing();
      });

      beforeEach(pickDeveloper);

      it('shows them in the drawer and on the card', async () => {
        await waitForAssertion(() => {
          expect(getText(findAssigneesWidget())).toContain(developer.name);
          expect(findCardAvatars(title)).toHaveLength(1);
        });
      });

      describe('and another card is opened before this one is reopened', () => {
        beforeEach(async () => {
          await waitForAssertion(() => {
            expect(getText(findAssigneesWidget())).toContain(developer.name);
          });
          await clickCard(DRAWER_TITLES.weighted);
          await waitForAssertion(() => {
            expect(getText(findDrawerTitle())).toBe(DRAWER_TITLES.weighted);
          });
          await clickCard(title);
          await waitForAssertion(() => {
            expect(getText(findDrawerTitle())).toBe(title);
          });
          await startEditing();
        });

        it('keeps the selection', () => {
          expect(findSelectedOptions().map((option) => getText(option))).toEqual([
            expect.stringContaining(developer.name),
          ]);
        });
      });
    });
  });

  describe('on a card with an assignee', () => {
    const title = DRAWER_TITLES.weighted;

    describe('when the drawer opens', () => {
      setupBeforeEach(() => openCard(title));

      it('shows the assignee in the drawer and on the card', () => {
        expect(getText(findAssigneesWidget())).toContain(owner.name);
        expect(getText(findAssigneesWidget())).not.toContain(developer.name);
        expect(findCardAvatars(title)).toHaveLength(1);
      });
    });

    describe('when a second user is picked', () => {
      setupBeforeEach(async () => {
        await openCard(title);
        await startEditing();
      });

      beforeEach(pickDeveloper);

      it('shows both in the drawer and on the card', async () => {
        await waitForAssertion(() => {
          expect(getText(findAssigneesWidget())).toContain(owner.name);
          expect(getText(findAssigneesWidget())).toContain(developer.name);
          expect(findCardAvatars(title)).toHaveLength(2);
        });
      });
    });

    describe('when the assignees are cleared', () => {
      setupBeforeEach(async () => {
        await openCard(title);
        await startEditing();
      });

      beforeEach(() =>
        waitAndClick(() => within(findAssigneesWidget()).queryByTestId('listbox-reset-button')),
      );

      it('removes the assignee from the drawer and the card', async () => {
        await waitForAssertion(() => {
          expect(getText(findAssigneesWidget())).toContain('None');
          expect(findCardAvatars(title)).toHaveLength(0);
        });
      });
    });
  });

  // The multiple assignees licence only changes what the backend returns, so this renders
  // the recorded unlicensed work item.
  describe('without the multiple assignees licence', () => {
    beforeEach(() => setQueryVariant(workItemVariants).singleAssigneeUnlicensed());

    describe('when the drawer opens', () => {
      setupBeforeEach(() => openCard(DRAWER_TITLES.weighted));

      it('shows the assignee', () => {
        expect(getText(findAssigneesWidget())).toContain(owner.name);
      });
    });

    describe('when another user is picked', () => {
      setupBeforeEach(async () => {
        await openCard(DRAWER_TITLES.weighted);
        await startEditing();
      });

      beforeEach(() => waitAndClick(() => findOption(developer.name)));

      it('replaces the assignee', async () => {
        await waitForAssertion(() => {
          expect(getText(findAssigneesWidget())).toContain(developer.name);
          expect(getText(findAssigneesWidget())).not.toContain(owner.name);
        });
      });
    });
  });
});
