import {
  within,
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { findLabelsWidget, startEditing } from 'ee_jest/integration/work_items/test_helpers';
import { DRAWER_TITLES } from '../handlers';
import {
  closeDrawerIfOpen,
  findBoardCardByTitle,
  mountDrawerBoardApp,
  openCardInDrawer,
  waitForDrawerBoard,
  findOptionByText,
} from '../test_setup';

describe('Board work item drawer - scoped labels', () => {
  const scopedLabelsDataset = { scopedLabels: 'true', wiHasScopedLabelsFeature: 'true' };

  const findOption = (title) => findOptionByText(findLabelsWidget(), title);
  const findApplyButton = () => within(findLabelsWidget()).queryByTestId('apply-button');
  const findScopedLabels = (container) => [...container.querySelectorAll('.gl-label-scoped')];

  const openCard = async (title) => {
    await mountDrawerBoardApp(scopedLabelsDataset);
    await waitForDrawerBoard();
    await openCardInDrawer(() => findBoardCardByTitle(title));
    await waitForElement(findLabelsWidget);
  };

  // Opening the dropdown loads the project labels, so it is setup.
  const openLabelsDropdown = async () => {
    await startEditing(findLabelsWidget);
    await waitForElement(() => findOption('Scoped1::Label1'));
  };

  afterEach(() => closeDrawerIfOpen());

  describe('on a card with no scoped labels', () => {
    const title = DRAWER_TITLES.weighted;

    describe('when the drawer opens', () => {
      setupBeforeEach(() => openCard(title));

      it('shows no scoped labels', () => {
        expect(findScopedLabels(findLabelsWidget())).toHaveLength(0);
        expect(findScopedLabels(findBoardCardByTitle(title))).toHaveLength(0);
      });
    });

    describe('when two scoped labels with different scopes are applied', () => {
      setupBeforeEach(async () => {
        await openCard(title);
        await openLabelsDropdown();
      });

      beforeEach(async () => {
        await waitAndClick(() => findOption('Scoped1::Label1'));
        await waitAndClick(() => findOption('Scoped2::Label2'));
        await waitAndClick(findApplyButton);
      });

      it('shows both in the drawer', async () => {
        await waitForAssertion(() => {
          expect(findScopedLabels(findLabelsWidget())).toHaveLength(2);
          expect(getText(findLabelsWidget())).toContain('Scoped1');
          expect(getText(findLabelsWidget())).toContain('Label1');
          expect(getText(findLabelsWidget())).toContain('Scoped2');
          expect(getText(findLabelsWidget())).toContain('Label2');
        });
      });
    });
  });

  describe('on a card with two scoped labels', () => {
    const title = DRAWER_TITLES.scoped;
    const waitForCardScopedLabels = () =>
      waitForElement(() => findScopedLabels(findBoardCardByTitle(title)).length === 2 || null);

    describe('when the drawer opens', () => {
      setupBeforeEach(async () => {
        await openCard(title);
        await waitForCardScopedLabels();
      });

      it('shows both scoped labels in the drawer and on the card', () => {
        expect(findScopedLabels(findLabelsWidget())).toHaveLength(2);
        expect(getText(findBoardCardByTitle(title))).toContain('Scoped1');
        expect(getText(findBoardCardByTitle(title))).toContain('Scoped2');
      });
    });

    describe('when one scoped label is removed', () => {
      setupBeforeEach(async () => {
        await openCard(title);
        await waitForCardScopedLabels();
        await openLabelsDropdown();
      });

      beforeEach(async () => {
        await waitAndClick(() => findOption('Scoped1::Label1'));
        await waitAndClick(findApplyButton);
      });

      it('removes it from the drawer and the card', async () => {
        await waitForAssertion(() => {
          expect(findScopedLabels(findLabelsWidget())).toHaveLength(1);
          expect(getText(findLabelsWidget())).not.toContain('Label1');
          expect(getText(findLabelsWidget())).toContain('Label2');

          expect(findScopedLabels(findBoardCardByTitle(title))).toHaveLength(1);
          expect(getText(findBoardCardByTitle(title))).not.toContain('Scoped1');
          expect(getText(findBoardCardByTitle(title))).toContain('Scoped2');
        });
      });
    });
  });
});
