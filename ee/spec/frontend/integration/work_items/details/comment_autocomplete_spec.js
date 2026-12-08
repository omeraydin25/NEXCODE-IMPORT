import {
  getText,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { findIssueToEdit, selectIssue } from 'ee_jest/integration/work_items/test_helpers';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

const findTextarea = () =>
  document.getElementById('contextual-panel-portal')?.querySelector('textarea') ?? null;
// at.js keeps one hidden view per trigger, so look up the menu by its source.
const findMenu = (source) => document.querySelector(`#at-view-${source} ul`);

// at.js reads the caret to find the trigger, so the selection has to be set before the
// input event it listens to.
const typeInReply = (text) => {
  const textarea = findTextarea();
  textarea.focus();
  textarea.value = text;
  textarea.setSelectionRange(text.length, text.length);
  textarea.dispatchEvent(new Event('input', { bubbles: true }));
  textarea.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }));
};

const pickHighlightedItem = () =>
  findTextarea().dispatchEvent(
    new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, bubbles: true }),
  );

// The suggestions come from the autocomplete_sources endpoints in rich_text_editor/rest_endpoints.js.
describe('Work item comment autocomplete', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  setupBeforeEach(async () => {
    mountWorkItemsListApp({ router });
    await waitForElement(findIssueToEdit);
    await selectIssue();
    await waitForElement(findTextarea);
  });

  describe('when a wiki link is started in a reply', () => {
    beforeEach(() => typeInReply('[[My'));

    it('offers matching wiki pages and inserts the picked one', async () => {
      await waitForAssertion(() => {
        expect(getText(findMenu('wikis'))).toContain('My Cool Wiki Page (My-Cool-Wiki-Page)');
      });

      pickHighlightedItem();

      await waitForAssertion(() => {
        expect(findTextarea().value).toContain('[[My Cool Wiki Page|My-Cool-Wiki-Page]]');
      });
    });
  });

  describe('when a label with spaces in its title is started in a reply', () => {
    beforeEach(() => typeInReply('~My'));

    it('offers matching labels and inserts the picked one in double quotes', async () => {
      await waitForAssertion(() => {
        expect(getText(findMenu('labels'))).toContain('My Cool Label');
      });

      pickHighlightedItem();

      await waitForAssertion(() => {
        expect(findTextarea().value).toContain('~"My Cool Label"');
      });
    });
  });
});
