import {
  getText,
  screen,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findActionsDropdown,
  findInDrawer,
  findIssueToEdit,
  selectIssue,
} from 'ee_jest/integration/work_items/test_helpers';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

describe('Work item change type', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const findChangeTypeAction = () =>
    findInDrawer('change-type-action')?.querySelector('button') ?? null;
  const findTypeSelect = () => screen.queryByTestId('work-item-change-type-select');
  const findWarning = () => screen.queryByTestId('change-type-warning-message');
  const findModal = () => findTypeSelect()?.closest('[role="dialog"]') ?? null;
  const findSubmitButton = () =>
    findModal() ? within(findModal()).queryByRole('button', { name: 'Change type' }) : null;

  const selectType = (name) => {
    const select = findTypeSelect();
    select.value = [...select.options].find((option) => option.text === name).value;
    select.dispatchEvent(new Event('change', { bubbles: true }));
  };

  setupBeforeEach(async () => {
    mountWorkItemsListApp({ router });
    await waitForElement(findIssueToEdit);
    await selectIssue();

    await waitAndClick(findActionsDropdown);
    await waitAndClick(findChangeTypeAction);
    // The options arrive with the work item types query.
    await waitForAssertion(() => {
      expect(findTypeSelect().options.length).toBeGreaterThan(1);
    });
  });

  // The open issue has a weight, and an incident has no weight widget.
  describe('when the new type lacks a field the item has set', () => {
    beforeEach(() => selectType('Incident'));

    it('names the field that would be lost and still allows the change', async () => {
      await waitForAssertion(() => {
        const warning = getText(findWarning());

        expect(warning).toContain('If you change type now, this information will be lost.');
        expect(warning).toContain('Weight');
      });
      expect(findSubmitButton().disabled).toBe(false);
    });
  });

  // A task keeps the weight but drops the health status, so a warning still shows.
  describe('when the new type keeps the weight', () => {
    beforeEach(() => selectType('Task'));

    it('does not list it', async () => {
      await waitForAssertion(() => {
        expect(getText(findWarning())).toContain('Health status');
      });
      expect(getText(findWarning())).not.toContain('Weight');
    });
  });
});
