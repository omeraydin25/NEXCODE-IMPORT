import getGroupContacts from 'test_fixtures/graphql/work_items/integration/get_group_contacts.query.graphql.json';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

// The accessibility scan of this widget stays in Capybara, in
// 'work items crm contacts accessibility'.
describe('Work item CRM contacts widget', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const [contact] = getGroupContacts.data.group.contacts.nodes;
  const contactName = `${contact.firstName} ${contact.lastName}`;

  const findContactsWidget = () => workItemsHelpers.findInDrawer('work-item-crm-contacts');
  const findSearchInput = () =>
    findContactsWidget()?.querySelector('input[placeholder="Search"]') ?? null;
  const findContactOption = () =>
    testHelpers
      .within(findContactsWidget())
      .queryByRole('option', { name: new RegExp(contactName) });
  const findContactLink = () =>
    [...(findContactsWidget()?.querySelectorAll('[data-testid="contact"] a') ?? [])].find(
      (link) => testHelpers.getText(link) === contactName,
    ) ?? null;

  setupBeforeEach(async () => {
    mountWorkItemsListApp({ router });

    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitForElement(findContactsWidget);
  });

  it('searches for, adds and removes a contact', async () => {
    await workItemsHelpers.startEditing(findContactsWidget);
    await testHelpers.waitAndSetValue(findSearchInput, contact.firstName);

    await testHelpers.waitForAssertion(() => {
      expect(lastRequestVariables('contacts')).toMatchObject({ searchTerm: contact.firstName });
    });

    await testHelpers.waitAndClick(findContactOption);
    workItemsHelpers.closeListbox(findContactsWidget);
    await testHelpers.waitForElement(findContactLink);

    await workItemsHelpers.startEditing(findContactsWidget);
    await testHelpers.waitAndClick(workItemsHelpers.findClearButton(findContactsWidget));
    await testHelpers.waitForElementToBeNull(findContactLink);
  });
});
