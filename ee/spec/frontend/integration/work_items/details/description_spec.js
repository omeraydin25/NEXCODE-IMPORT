import autocompleteMembers from 'test_fixtures/rich_text_editor/integration/autocomplete_members.json';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

// Heading anchors and the edit conflict stay in Capybara, in 'work items description'.
describe('Work item description editor', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const [member] = autocompleteMembers;

  const findDescriptionWrapper = () =>
    workItemsHelpers.findInDrawer('work-item-description-wrapper');
  const findEditButton = () => workItemsHelpers.findInDrawer('work-item-edit-form-button');
  const findTextarea = () =>
    findDescriptionWrapper()?.querySelector('textarea.markdown-area') ?? null;
  // Icon buttons carry their name, with the shortcut, in `aria-label`. The rest in their text.
  const findToolbarButton = (label) =>
    [...(findDescriptionWrapper()?.querySelectorAll('button') ?? [])].find((button) =>
      (button.getAttribute('aria-label') ?? button.textContent.trim()).startsWith(label),
    ) ?? null;
  // The suggestions render in a container appended to the document body.
  const findSuggestions = (id) => document.getElementById(id);

  const typeInDescription = (text) => {
    const textarea = findTextarea();
    textarea.focus();
    textarea.value = text;
    textarea.setSelectionRange(text.length, text.length);
    textarea.dispatchEvent(new Event('input', { bubbles: true }));
    textarea.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true, key: text.at(-1) }));
  };

  setupBeforeEach(async () => {
    mountWorkItemsListApp({ router });

    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitAndClick(findEditButton);
    await testHelpers.waitForElement(findTextarea);
  });

  it('shows the markdown toolbar', () => {
    [
      'Preview',
      'Add bold text',
      'Add italic text',
      'Add strikethrough text',
      'Insert a quote',
      'Insert code',
      'Add a link',
      'Add a bullet list',
      'Add a numbered list',
      'Add a checklist',
      'Insert table',
      'Attach a file or image',
      'Add a quick action',
    ].forEach((label) => {
      expect(findToolbarButton(label)).not.toBe(null);
    });
    expect(findToolbarButton('Insert comment template')).toBe(null);
    // The drawer hides it. The full page shows it, see work_item_description_spec.js.
    expect(findToolbarButton('Go full screen')).toBe(null);
  });

  it('suggests members after @', async () => {
    typeInDescription(`@${member.username}`);

    await testHelpers.waitForAssertion(() => {
      expect(testHelpers.getText(findSuggestions('at-view-users'))).toContain(member.name);
    });
  });

  it('suggests quick actions after /', async () => {
    typeInDescription('/');

    await testHelpers.waitForAssertion(() => {
      const suggestions = testHelpers.getText(findSuggestions('at-view-commands'));
      expect(suggestions).toContain('shrug');
      expect(suggestions).toContain('tableflip');
      expect(suggestions).toContain('close');
    });
  });
});
