import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { findEnabledEditButton } from 'ee_jest/integration/work_items/test_helpers';
import { DRAWER_EPICS, DRAWER_TITLES } from '../handlers';
import {
  closeDrawerIfOpen,
  findBoardCardByTitle,
  findInWorkItemDrawer,
  mountDrawerBoardApp,
  openCardInDrawer,
  waitForDrawerBoard,
  findOptionByText,
} from '../test_setup';

const currentEpic = DRAWER_EPICS.find(({ title }) => title === 'Foo');
const otherEpic = DRAWER_EPICS.find(({ title }) => title === 'Bar');

describe('Board work item drawer - parent', () => {
  const findParentWidget = () => findInWorkItemDrawer('work-item-parent');
  const findParentLink = (title) =>
    [...(findParentWidget()?.querySelectorAll('a') ?? [])].find(
      (link) => getText(link) === title,
    ) ?? null;

  const openCard = async (title) => {
    await mountDrawerBoardApp();
    await waitForDrawerBoard();
    await openCardInDrawer(() => findBoardCardByTitle(title));
    await waitForElement(findParentWidget);
  };

  afterEach(() => closeDrawerIfOpen());

  describe('on a card with no parent', () => {
    setupBeforeEach(() => openCard(DRAWER_TITLES.weighted));

    it('shows None', () => {
      expect(getText(findParentWidget())).toContain('None');
    });
  });

  describe('on a card with a parent', () => {
    describe('when the drawer opens', () => {
      setupBeforeEach(() => openCard(DRAWER_TITLES.parent));

      it('links to the parent epic only', () => {
        expect(findParentLink(currentEpic.title)).not.toBeNull();
        expect(findParentLink(otherEpic.title)).toBeNull();
      });
    });

    describe('when another epic is picked', () => {
      // Opening the dropdown loads the group epics, so it is setup.
      setupBeforeEach(async () => {
        await openCard(DRAWER_TITLES.parent);
        await waitAndClick(findEnabledEditButton(findParentWidget));
        await waitForElement(() => findOptionByText(findParentWidget(), otherEpic.title));
      });

      beforeEach(() => waitAndClick(() => findOptionByText(findParentWidget(), otherEpic.title)));

      it('links to the new epic only', async () => {
        await waitForAssertion(() => {
          expect(findParentLink(otherEpic.title)).not.toBeNull();
          expect(findParentLink(currentEpic.title)).toBeNull();
        });
      });
    });
  });
});
