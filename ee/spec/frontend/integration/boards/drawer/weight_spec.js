import {
  within,
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { findEnabledEditButton } from 'ee_jest/integration/work_items/test_helpers';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import workItemVariants from '../fixture_variants/board_drawer_work_item';
import { DRAWER_TITLES } from '../handlers';
import {
  clickCard,
  closeDrawerIfOpen,
  findBoardCardByTitle,
  findDrawerTitle,
  findInWorkItemDrawer,
  mountDrawerBoardApp,
  openCardInDrawer,
  waitForDrawerBoard,
} from '../test_setup';

describe('Board work item drawer - weight', () => {
  const title = DRAWER_TITLES.weighted;
  const findWeightWidget = () => findInWorkItemDrawer('work-item-weight');
  const findWeightInput = () => findWeightWidget()?.querySelector('#weight-widget-input') ?? null;
  const findInWeightWidget = (testId) => {
    const widget = findWeightWidget();
    return widget ? within(widget).queryByTestId(testId) : null;
  };

  const startEditingWeight = async () => {
    await waitAndClick(findEnabledEditButton(findWeightWidget));
    await waitForElement(findWeightInput);
  };

  const expectWeight = (text) =>
    waitForAssertion(() => {
      expect(getText(findWeightWidget())).toContain(text);
    });

  // Opening a card again shows what the server now returns for it.
  const reopenCard = async () => {
    await clickCard(title);
    await waitForAssertion(() => expect(findWeightWidget()).toBeNull());
    await clickCard(title);
    await waitForElement(findWeightWidget);
  };

  afterEach(() => closeDrawerIfOpen());

  describe('when the weight licence is available', () => {
    setupBeforeEach(async () => {
      await mountDrawerBoardApp();
      await waitForDrawerBoard();
      await openCardInDrawer(() => findBoardCardByTitle(title));
      await waitForElement(findWeightWidget);
    });

    it('shows the weight of the work item', async () => {
      await expectWeight('3');
    });

    describe('when a weight is set', () => {
      beforeEach(async () => {
        await startEditingWeight();
        await waitAndSetValue(findWeightInput, '1');
        await waitAndClick(() => findInWeightWidget('apply-button'));
      });

      it('shows and saves the new weight', async () => {
        await expectWeight('1');
        expect(lastRequestVariables('workItemUpdate').input.weightWidget).toEqual({ weight: 1 });
      });

      describe('and the card is opened again', () => {
        beforeEach(async () => {
          await expectWeight('1');
          await reopenCard();
        });

        it('keeps the new weight', async () => {
          await expectWeight('1');
        });
      });
    });

    describe('when the weight is removed', () => {
      beforeEach(async () => {
        await startEditingWeight();
        await waitAndClick(() => findInWeightWidget('remove-weight'));
      });

      it('shows and saves no weight', async () => {
        await expectWeight('None');
        expect(lastRequestVariables('workItemUpdate').input.weightWidget).toEqual({ weight: null });
      });

      describe('and the card is opened again', () => {
        beforeEach(async () => {
          await expectWeight('None');
          await reopenCard();
        });

        it('keeps no weight', async () => {
          await expectWeight('None');
        });
      });
    });

    describe('when another card is opened with an unsaved weight', () => {
      beforeEach(async () => {
        await startEditingWeight();
        await waitAndSetValue(findWeightInput, '1');

        await clickCard(DRAWER_TITLES.parent);
        await waitForAssertion(() => {
          expect(getText(findDrawerTitle())).toBe(DRAWER_TITLES.parent);
        });
        await clickCard(title);
        await waitForElement(findWeightWidget);
      });

      it('saves the weight', async () => {
        await expectWeight('1');
        expect(lastRequestVariables('workItemUpdate').input.weightWidget).toEqual({ weight: 1 });
      });
    });
  });

  // The weight licence only changes what the backend returns, so this renders the recorded
  // unlicensed work item.
  describe('without the weight licence', () => {
    setupBeforeEach(async () => {
      setQueryVariant(workItemVariants).weightUnlicensed();
      await mountDrawerBoardApp();
      await waitForDrawerBoard();
      await openCardInDrawer(() => findBoardCardByTitle(title));
      await waitForElement(() => findInWorkItemDrawer('work-item-assignees'));
    });

    it('hides the weight', () => {
      expect(findWeightWidget()).toBeNull();
    });
  });
});
