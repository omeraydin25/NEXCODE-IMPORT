import {
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  closeListbox,
  findLabelsWidget,
  startEditing,
} from 'ee_jest/integration/work_items/test_helpers';
import {
  closeDrawer,
  closeDrawerIfOpen,
  findCardByTitle,
  findCardLabelTitles,
  findCards,
  findListByHeaderText,
  mountLabelListsBoard,
  openCardInDrawer,
  waitForBoard,
} from './test_setup';

// Seeded by ee/spec/frontend/fixtures/boards_sidebar_integration.rb.
const STRETCH_ISSUE = 'Stretch goal issue'; // Development and Stretch labels
const DEVELOPMENT_ISSUE = 'Development issue'; // Development label
const BACKLOG_ISSUE = 'Backlog issue'; // no labels

describe('Board sidebar - labels', () => {
  const listCount = 4; // Open, Development, Bug and Closed

  const findBacklogList = () => findListByHeaderText('Open');
  const findDevelopmentList = () => findListByHeaderText('Development');
  const findBugList = () => findListByHeaderText('Bug');
  const findStretchCard = () => findCardByTitle(findDevelopmentList(), STRETCH_ISSUE);

  const findOptions = () => [...(findLabelsWidget()?.querySelectorAll('[role="option"]') ?? [])];
  const findOption = (title) => () =>
    findOptions().find((option) => getText(option) === title) ?? null;
  const findSelectedOptionTitles = () =>
    findOptions()
      .filter((option) => option.getAttribute('aria-selected') === 'true')
      .map((option) => getText(option));
  const findWidgetLabelTitles = () =>
    [...findLabelsWidget().querySelectorAll('.gl-label-text')].map((label) => getText(label));

  const toggleLabels = async (titles) => {
    for (const title of titles) {
      // eslint-disable-next-line no-await-in-loop
      await waitAndClick(findOption(title));
    }
    closeListbox(findLabelsWidget);
  };

  const mountBoard = () => {
    // Every page sets the suggested colours, and the create label form renders them.
    window.gon.suggested_label_colors = { '#cc338b': 'Magenta-pink' };
    mountLabelListsBoard();
  };

  const openLabelsDropdown = async () => {
    await startEditing(findLabelsWidget);
    await waitForElement(findOption('Bug'));
  };

  afterEach(() => closeDrawerIfOpen());

  describe('when a card in a label list is open in the drawer', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(findStretchCard);
    });

    describe('when the labels dropdown is opened', () => {
      beforeEach(async () => {
        await openLabelsDropdown();
      });

      it('marks the current labels as selected', () => {
        expect(findSelectedOptionTitles()).toEqual(['Development', 'Stretch']);
      });
    });
  });

  describe('when a card in a label list is open in the drawer with the labels dropdown open', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(findStretchCard);
      await openLabelsDropdown();
    });

    it('adds a label, and the card also shows in that label list', async () => {
      await toggleLabels(['Bug']);

      await waitForAssertion(() => {
        expect(findWidgetLabelTitles()).toEqual(['Bug', 'Development', 'Stretch']);
        // The card leaves out the label of the list it is in.
        expect(findCardLabelTitles(findStretchCard())).toEqual(['Bug', 'Stretch']);
      });

      await closeDrawer();

      await waitForAssertion(() => {
        const bugCard = findCardByTitle(findBugList(), STRETCH_ISSUE);
        expect(findCards(findBugList())).toHaveLength(1);
        expect(findCardLabelTitles(bugCard)).toEqual(['Development', 'Stretch']);
      });
    });

    it('adds multiple labels', async () => {
      await toggleLabels(['Bug', 'Regression']);

      await waitForAssertion(() => {
        expect(findWidgetLabelTitles()).toEqual(['Bug', 'Development', 'Regression', 'Stretch']);
        expect(findCardLabelTitles(findStretchCard())).toEqual(['Bug', 'Regression', 'Stretch']);
      });
    });

    it('removes a label', async () => {
      await toggleLabels(['Stretch']);

      await waitForAssertion(() => {
        expect(findWidgetLabelTitles()).toEqual(['Development']);
      });
      await waitForAssertion(() => {
        expect(findCardLabelTitles(findStretchCard())).toEqual([]);
      });
    });

    it('removes the list label, and the card moves to the backlog', async () => {
      await toggleLabels(['Development']);
      await waitForAssertion(() => {
        expect(findWidgetLabelTitles()).toEqual(['Stretch']);
      });
      await closeDrawer();

      await waitForAssertion(() => {
        expect(findCardByTitle(findBacklogList(), STRETCH_ISSUE)).not.toBeNull();
        expect(findCards(findBacklogList())).toHaveLength(2);
        expect(findStretchCard()).toBeNull();
        expect(findCards(findDevelopmentList())).toHaveLength(1);
        expect(findCardByTitle(findDevelopmentList(), DEVELOPMENT_ISSUE)).not.toBeNull();
      });
    });

    it('creates a project label and applies it', async () => {
      await waitAndClick(() => findLabelsWidget().querySelector('[data-testid="create-label"]'));
      await waitAndSetValue(
        () => findLabelsWidget().querySelector('#label-title-input'),
        'test label',
      );
      await waitAndSetValue(
        () => findLabelsWidget().querySelector('input[placeholder="Use custom color #FF0000"]'),
        '#cc338b',
      );
      await waitAndClick(() => findLabelsWidget().querySelector('[data-testid="create-button"]'));

      await waitForElementToBeNull(() => findLabelsWidget().querySelector('#label-title-input'));
      await waitForElement(findOption('test label'));
      await waitForAssertion(() => {
        expect(findOption('test label')()?.getAttribute('aria-selected')).toBe('true');
      });

      closeListbox(findLabelsWidget);

      await waitForAssertion(() => {
        expect(findWidgetLabelTitles()).toContain('test label');
      });
    });
  });

  describe('when a card in the backlog is open in the drawer with the labels dropdown open', () => {
    setupBeforeEach(async () => {
      mountBoard();
      await waitForBoard({ listCount });
      await openCardInDrawer(() => findCardByTitle(findBacklogList(), BACKLOG_ISSUE));
      await openLabelsDropdown();
    });

    it('adds a list label, and the card moves to that list', async () => {
      await toggleLabels(['Development']);
      await waitForAssertion(() => {
        expect(findWidgetLabelTitles()).toEqual(['Development']);
      });
      await closeDrawer();

      await waitForAssertion(() => {
        expect(findCards(findBacklogList())).toHaveLength(0);
        expect(findCards(findDevelopmentList())).toHaveLength(3);
        expect(findCardByTitle(findDevelopmentList(), BACKLOG_ISSUE)).not.toBeNull();
      });
    });
  });
});
