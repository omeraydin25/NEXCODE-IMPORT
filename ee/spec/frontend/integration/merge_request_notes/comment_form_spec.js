import {
  getText,
  setInputValue,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { discussionsRootDatasetClosed } from './rest_endpoints';
import {
  findCloseReopenButton,
  findCommentField,
  findCommentTypeDropdown,
  findCommentTypeItem,
  findCommentTypeToggle,
  findSubmitButton,
  mountMergeRequestNotesApp,
} from './test_setup';

const isMenuOpen = () => findCommentTypeToggle().getAttribute('aria-expanded') === 'true';

const isSelected = (value) => findCommentTypeItem(value).getAttribute('aria-selected') === 'true';

// The comment type menu is disabled until the field has text.
const typeComment = async (text) => {
  setInputValue(findCommentField(), text);
  await waitForAssertion(() => expect(findSubmitButton().disabled).toBe(false));
};

const openMenu = async () => {
  findCommentTypeToggle().click();
  await waitForAssertion(() => expect(isMenuOpen()).toBe(true));
};

const selectCommentType = async (value) => {
  await waitAndClick(() => findCommentTypeItem(value));
  await waitForAssertion(() => expect(isMenuOpen()).toBe(false));
};

describe('Merge request comment form', () => {
  describe('when the merge request is open', () => {
    setupBeforeEach(async () => {
      await mountMergeRequestNotesApp();
      await waitForElement(findCommentField);
    });

    describe('when the toggle is clicked', () => {
      beforeEach(async () => {
        await typeComment('My comment');
        await openMenu();
      });

      it('has a "Comment" item, selected by default, and a "Start thread" item', () => {
        expect(findCommentTypeDropdown().dataset.trackLabel).toBe('comment_button');
        expect(getText(findCommentTypeItem('comment'))).toBe(
          'Comment Add a general comment to this merge request.',
        );
        expect(getText(findCommentTypeItem('discussion'))).toBe(
          'Start thread Discuss a specific suggestion or question that needs to be resolved.',
        );
        expect(isSelected('comment')).toBe(true);
      });

      it('closes the menu when clicking the toggle or the comment field', async () => {
        findCommentTypeToggle().click();
        await waitForAssertion(() => expect(isMenuOpen()).toBe(false));

        await openMenu();
        findCommentField().click();

        await waitForAssertion(() => expect(isMenuOpen()).toBe(false));
      });

      describe('when selecting "Start thread"', () => {
        beforeEach(async () => {
          await selectCommentType('discussion');
        });

        it('keeps "Start thread" selected when typing', async () => {
          setInputValue(findCommentField(), '');
          await waitForAssertion(() =>
            expect(getText(findCloseReopenButton())).toBe('Close merge request'),
          );

          setInputValue(findCommentField(), 'b');

          await waitForAssertion(() =>
            expect(getText(findCloseReopenButton())).toBe('Start thread and close merge request'),
          );
        });

        it('has "Start thread" selected when opening the menu', async () => {
          await openMenu();

          expect(findCommentTypeDropdown().dataset.trackLabel).toBe('start_thread_button');
          expect(isSelected('discussion')).toBe(true);
          expect(isSelected('comment')).toBe(false);
        });

        describe('when selecting "Comment"', () => {
          beforeEach(async () => {
            await openMenu();
            await selectCommentType('comment');
          });

          it('updates the submit button text', () => {
            expect(getText(findSubmitButton())).toBe('Comment');
          });

          it('updates the close button text', () => {
            expect(getText(findCloseReopenButton())).toBe('Comment and close merge request');
          });

          it('has "Comment" selected when opening the menu', async () => {
            await openMenu();

            expect(isSelected('comment')).toBe(true);
            expect(isSelected('discussion')).toBe(false);
          });
        });
      });
    });
  });

  describe('when the merge request is closed', () => {
    setupBeforeEach(async () => {
      await mountMergeRequestNotesApp({ dataset: discussionsRootDatasetClosed });
      await waitForElement(findCommentField);
    });

    beforeEach(async () => {
      await typeComment('a');
    });

    it.each`
      label             | commentType     | buttonText
      ${'Comment'}      | ${'comment'}    | ${'Comment and reopen merge request'}
      ${'Start thread'} | ${'discussion'} | ${'Start thread and reopen merge request'}
    `(
      'shows a "$buttonText" button when "$label" is selected',
      async ({ commentType, buttonText }) => {
        await openMenu();
        await selectCommentType(commentType);

        await waitForAssertion(() => expect(getText(findCloseReopenButton())).toBe(buttonText));
      },
    );
  });
});
