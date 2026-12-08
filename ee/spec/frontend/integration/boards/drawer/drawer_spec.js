import {
  screen,
  within,
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
  waitForElementToBeNull,
  findToastMessages,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findActionsDropdown,
  findConfidentialBadge,
  findConfidentialityAction,
  findDescriptionWrapper,
  findEditFormButton,
  findSubscribeButton,
  findTitleInput,
} from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import timeTrackingVariants from '../fixture_variants/board_drawer_time_tracking';
import { DRAWER_TITLES } from '../handlers';
import {
  clickCard,
  closeDrawerIfOpen,
  findBoardCardByTitle,
  findDrawerTitle,
  findInWorkItemDrawer,
  findWorkItemDrawer,
  mountDrawerBoardApp,
  openCardInDrawer,
  waitForDrawerBoard,
} from '../test_setup';

describe('Board work item drawer', () => {
  const title = DRAWER_TITLES.weighted;
  const findCloseButton = () => findInWorkItemDrawer('panel-close-button');
  const findTimeTracking = () => findInWorkItemDrawer('work-item-time-tracking');
  const findModalTitleInput = () => screen.queryByTestId('work-item-title-input');
  // Not `queryByRole` with `name`: it computes accessible names and polls too slowly on CI.
  const findModalCreateButton = () => {
    const modalBody = screen.queryByTestId('create-work-item-modal-body');
    return modalBody ? within(modalBody).queryByTestId('create-button') : null;
  };

  afterEach(() => closeDrawerIfOpen());

  describe('when a card is clicked', () => {
    const isSubscribed = () => findSubscribeButton()?.dataset.subscribed;

    setupBeforeEach(async () => {
      await mountDrawerBoardApp();
      await waitForDrawerBoard();
      await openCardInDrawer(() => findBoardCardByTitle(title));
    });

    it('shows the work item in the drawer', () => {
      expect(getText(findDrawerTitle())).toBe(title);
    });

    it('focuses the reference link at the top of the drawer', async () => {
      await waitForAssertion(() => {
        expect(document.activeElement).toBe(
          findInWorkItemDrawer('work-item-detail-panel-ref-link'),
        );
      });
    });

    it('highlights the card', () => {
      expect(findBoardCardByTitle(title).classList).toContain('is-active');
    });

    it('shows the work item as not confidential, with notifications off', async () => {
      expect(findConfidentialBadge()).toBeNull();
      await waitForAssertion(() => expect(isSubscribed()).toBe('false'));
    });

    describe('when the close button is clicked', () => {
      beforeEach(() => waitAndClick(findCloseButton));

      it('closes the drawer and removes the highlight', async () => {
        await waitForElementToBeNull(findWorkItemDrawer);
        expect(findBoardCardByTitle(title).classList).not.toContain('is-active');
        expect(findBoardCardByTitle(title).classList).not.toContain('multi-select');
      });
    });

    describe('when the same card is clicked again', () => {
      beforeEach(() => clickCard(title));

      it('closes the drawer', async () => {
        await waitForElementToBeNull(findWorkItemDrawer);
      });
    });

    describe('when the title is edited', () => {
      const newTitle = 'Edited from the drawer';

      beforeEach(async () => {
        await waitAndClick(findEditFormButton);
        await waitAndSetValue(findTitleInput, newTitle);
        // The description editor loads after the form; a user only submits once it is there.
        await waitForElement(() => findDescriptionWrapper()?.querySelector('textarea'));
        findDescriptionWrapper()
          .querySelector('form')
          .dispatchEvent(new Event('submit', { bubbles: true }));
      });

      it('updates the drawer and the card', async () => {
        await waitForAssertion(() => {
          expect(getText(findDrawerTitle())).toBe(newTitle);
          expect(findBoardCardByTitle(newTitle)).not.toBeNull();
          expect(findBoardCardByTitle(title)).toBeNull();
        });
      });
    });

    describe('when notifications are turned on', () => {
      beforeEach(async () => {
        await waitForAssertion(() => expect(isSubscribed()).toBe('false'));
        await waitAndClick(findSubscribeButton);
      });

      it('shows them as on', async () => {
        await waitForAssertion(() => {
          expect(isSubscribed()).toBe('true');
          expect(findToastMessages()).toContain('Notifications turned on.');
        });
      });

      describe('and turned off again', () => {
        beforeEach(async () => {
          await waitForAssertion(() => expect(isSubscribed()).toBe('true'));
          await waitAndClick(findSubscribeButton);
        });

        it('shows them as off', async () => {
          await waitForAssertion(() => {
            expect(isSubscribed()).toBe('false');
            expect(findToastMessages()).toContain('Notifications turned off.');
          });
        });
      });
    });

    describe('when the work item is made confidential', () => {
      beforeEach(async () => {
        await waitAndClick(findActionsDropdown);
        await waitAndClick(() => findConfidentialityAction()?.querySelector('button'));
      });

      it('shows the confidential badge', async () => {
        await waitForAssertion(() => {
          expect(getText(findConfidentialBadge())).toBe('Confidential');
        });
      });
    });
  });

  describe('when a related item is created from the actions menu', () => {
    // The modal loads its own form, so opening it is setup.
    setupBeforeEach(async () => {
      await mountDrawerBoardApp();
      await waitForDrawerBoard();
      await openCardInDrawer(() => findBoardCardByTitle(title));
      await waitAndClick(findActionsDropdown);
      await waitAndClick(() =>
        findInWorkItemDrawer('new-related-work-item')?.querySelector('button'),
      );
      await waitForElement(findModalTitleInput);
    });

    beforeEach(async () => {
      await waitAndSetValue(findModalTitleInput, 'New related work item from drawer');
      await waitAndClick(findModalCreateButton);
    });

    it('creates the item and closes the modal', async () => {
      await waitForAssertion(() => {
        expect(findToastMessages()).toContain('Issue created.');
      });
      // The drawer does not close while the modal is still open.
      await waitForElementToBeNull(() => document.querySelector('.create-work-item-modal'));
    });
  });

  describe('time tracking', () => {
    const expectTimeTracking = (...texts) =>
      waitForAssertion(() => {
        texts.forEach((text) => expect(getText(findTimeTracking())).toContain(text));
      });

    describe('when no time is recorded', () => {
      setupBeforeEach(async () => {
        await mountDrawerBoardApp();
        await waitForDrawerBoard();
        await openCardInDrawer(() => findBoardCardByTitle(title));
        await waitForElement(findTimeTracking);
      });

      it('shows the default message', async () => {
        await expectTimeTracking('Time tracking', 'Add an estimate or time spent');
      });
    });

    describe('when only time spent is recorded', () => {
      setupBeforeEach(async () => {
        setQueryVariant(timeTrackingVariants).timeSpent();
        await mountDrawerBoardApp();
        await waitForDrawerBoard();
        await openCardInDrawer(() => findBoardCardByTitle(title));
        await waitForElement(findTimeTracking);
      });

      it('shows only the time spent', async () => {
        await expectTimeTracking('Spent 1h');
        expect(getText(findTimeTracking())).not.toContain('Estimate');
      });
    });

    describe('when only an estimate is recorded', () => {
      setupBeforeEach(async () => {
        setQueryVariant(timeTrackingVariants).timeEstimate();
        await mountDrawerBoardApp();
        await waitForDrawerBoard();
        await openCardInDrawer(() => findBoardCardByTitle(title));
        await waitForElement(findTimeTracking);
      });

      it('shows the estimate and no time spent', async () => {
        await expectTimeTracking('Estimate 1h', 'Spent 0h');
      });
    });

    describe('when an estimate and time spent are recorded', () => {
      setupBeforeEach(async () => {
        setQueryVariant(timeTrackingVariants).timeEstimateAndSpent();
        await mountDrawerBoardApp();
        await waitForDrawerBoard();
        await openCardInDrawer(() => findBoardCardByTitle(title));
        await waitForElement(findTimeTracking);
      });

      it('shows a progress bar with both times', async () => {
        await expectTimeTracking('Spent 30m', 'Estimate 1h');
        expect(findTimeTracking().querySelector('[role="progressbar"]')).not.toBeNull();
      });
    });
  });
});
