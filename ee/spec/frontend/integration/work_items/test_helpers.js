import { within } from '@testing-library/vue';
import { escapeRegExp } from 'lodash-es';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import {
  createPaneledPage,
  findByGraphQLId,
  waitForElement,
  waitForAssertion,
  whenEnabled,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  labelsResponse,
  autocompleteUsersResponse,
  milestonesResponse,
  baseUpdateResponse,
} from './handlers';

/**
 * Work item specific test helpers for frontend integration tests.
 * These helpers are specific to work item drawer/panel interactions.
 */

/**
 * Finds an element within the contextual panel portal by data-testid.
 * @param {string} testId - The data-testid value to search for
 * @returns {HTMLElement|null}
 */
function withinDrawer() {
  const portalEl = document.getElementById('contextual-panel-portal');
  if (!portalEl) return null;
  return within(portalEl);
}

export function findInDrawer(testId) {
  return withinDrawer()?.queryByTestId(testId) ?? null;
}

/**
 * Creates a portal element for testing drawer/modal interactions.
 * Should be called in beforeAll hook.
 * @param {string} [id='contextual-panel-portal'] - The ID for the portal element
 * @returns {HTMLElement}
 */
export function createPortalElement(id = 'contextual-panel-portal') {
  const existing = document.getElementById(id);
  if (existing) return existing;

  const portalEl = document.createElement('div');
  portalEl.id = id;
  document.body.appendChild(portalEl);
  return portalEl;
}

/**
 * Returns a fresh mount point inside a `.js-paneled-view` with a panel actions portal
 * target, so `PanelActionsPortal` content (such as the New item button) renders.
 * Call it once per mount: mounting replaces the returned element.
 * @returns {HTMLElement}
 */
export function createPaneledViewMountPoint() {
  const paneledView =
    document.querySelector('.js-paneled-view') ?? createPaneledPage('work-items-page');

  const mountPoint = document.createElement('div');
  paneledView.appendChild(mountPoint);
  return mountPoint;
}

export const firstLabel = labelsResponse.data.namespace.labels.nodes[0];
export const firstUser = autocompleteUsersResponse.data.namespace.users[0];
export const firstMilestone = milestonesResponse.data.namespace.attributes.nodes[0];
export const workItemId = baseUpdateResponse.data.workItemUpdate.workItem.id;

export const findIssueToEdit = () => findByGraphQLId(workItemId, getIdFromGraphQLId);

export const findWorkItemDetail = () => findInDrawer('work-item-detail');
export const findEditFormButton = () => findInDrawer('work-item-edit-form-button');
export const findTitleInput = () => findInDrawer('work-item-title-input');
export const findWorkItemTitle = () => findInDrawer('work-item-title');
export const findDescriptionWrapper = () => findInDrawer('work-item-description-wrapper');
export const findAssigneesWidget = () => findInDrawer('work-item-assignees');
export const findLabelsWidget = () => findInDrawer('work-item-labels');
export const findActionsDropdown = () =>
  findInDrawer('work-item-actions-dropdown')?.querySelector('button') ?? null;
export const findConfidentialityAction = () => findInDrawer('confidentiality-toggle-action');

const findDrawerButtonByText = (text) =>
  [...(document.getElementById('contextual-panel-portal')?.querySelectorAll('button') ?? [])].find(
    (button) => button.textContent.trim() === text,
  ) ?? null;

export const findCloseWorkItemAction = () => findDrawerButtonByText('Close issue');
export const findReopenWorkItemAction = () => findDrawerButtonByText('Reopen issue');
// The drawer renders the badge in both the sticky header and the body, so take the first.
export const findConfidentialBadge = () =>
  withinDrawer()?.queryAllByTestId('confidential-badge-text')[0] ?? null;
export const findLockedBadge = () => withinDrawer()?.queryAllByTestId('locked-badge')[0] ?? null;
export const findMilestoneWidget = () => findInDrawer('work-item-milestone');
export const findSubscribeButton = () => findInDrawer('subscribe-button');
export const findDatesWidget = () => findInDrawer('work-item-due-dates');
export const findConfirmButton = () => findInDrawer('confirm-button');
export const findApplyButton = () => findInDrawer('apply-button');
export const findStartDateValue = () => findInDrawer('start-date-value');
export const findDueDateValue = () => findInDrawer('due-date-value');
export const findUserListboxItem = () =>
  withinDrawer()?.queryByRole('option', { name: new RegExp(escapeRegExp(firstUser.name), 'i') }) ??
  null;
export const findLabelListboxItem = () =>
  withinDrawer()?.queryByRole('option', {
    name: new RegExp(escapeRegExp(firstLabel.title), 'i'),
  }) ?? null;
export const findMilestoneListboxItem = () =>
  withinDrawer()?.queryByRole('option', {
    name: new RegExp(escapeRegExp(firstMilestone.title), 'i'),
  }) ?? null;
export const findWorkItemTree = () => findInDrawer('work-item-tree');
export const findAddTreeForm = () => findInDrawer('add-tree-form');
// The add-child control is a GlDisclosureDropdown, so the clickable toggle is its inner button.
export const findAddTreeChildToggle = () =>
  findInDrawer('add-tree-child-button')?.querySelector('button') ?? null;

export const findRelationshipsWidget = () => findInDrawer('work-item-relationships');
export const findLinkItemAddButton = () => findInDrawer('link-item-add-button');
export const findLinkItemForm = () => findInDrawer('link-work-item-form');
export const findLinkWorkItemSubmitButton = () => findInDrawer('link-work-item-button');
export const findRemoveLinkedItemButton = () => findInDrawer('remove-work-item-link');
// Scoped to the widget: the drawer renders a CRUD body per widget.
const withinRelationships = (testId) => () =>
  findRelationshipsWidget()?.querySelector(`[data-testid="${testId}"]`) ?? null;

export const findLinkedItemsCollapseToggle = withinRelationships('crud-collapse-toggle');
export const findLinkedItemsBody = withinRelationships('crud-body');
export const findLinkedItemsEmptyState = withinRelationships('crud-empty');
export const findLinkedItemRow = withinRelationships('links-child');
export const findLinkedItemRows = () => [
  ...(findRelationshipsWidget()?.querySelectorAll('[data-testid="links-child"]') ?? []),
];
const findRelationshipsButtonByText = (text) =>
  [...(findRelationshipsWidget()?.querySelectorAll('button') ?? [])].find(
    (button) => button.textContent.trim() === text,
  ) ?? null;
export const findLinkedItemsDisplayOptions = () => findRelationshipsButtonByText('Display options');
export const findShowClosedToggle = () =>
  [
    ...(findRelationshipsWidget()?.querySelectorAll('[data-testid="disclosure-dropdown-item"]') ??
      []),
  ]
    .find((item) => item.textContent.includes('Show closed items'))
    ?.querySelector('button') ?? null;
export const findShowClosedItemsButton = () =>
  withinRelationships('work-item-show-closed')()?.querySelector('button') ?? null;
export const findLinkedItemBlockedByIcon = () =>
  findLinkedItemRow()?.querySelector('[data-testid="relationship-blocked-by-icon"]') ?? null;
export const findLinkItemsCancelButton = () =>
  [...(findLinkItemForm()?.querySelectorAll('button') ?? [])].find(
    (button) => button.textContent.trim() === 'Cancel',
  ) ?? null;
export const findTokenSelectorInput = () =>
  withinDrawer()?.queryByTestId('work-item-token-select-input')?.querySelector('input') ?? null;
export const findTokenSelectorResult = () => {
  const form = findLinkItemForm();
  return form ? within(form).queryByText('Linkable test issue', { exact: false }) : null;
};
/**
 * The to-do toggle is a single button that relabels itself, so its label is what
 * distinguishes "mark done" from "add". It has no `aria-pressed`: the changing label
 * already carries the state.
 *
 * Found by test id rather than by role+name: this drawer renders ~180 buttons, and
 * `queryByRole` computes an accessible name for every one of them on each poll, which
 * cost seconds per wait.
 */
export const findTodosToggle = () => findInDrawer('todos-toggle');

export const findTodosToggleWithPending = (pending) => () => {
  const button = findTodosToggle();
  const label = pending ? 'Mark as done' : 'Add to To-Do List';
  return button?.getAttribute('aria-label') === label ? button : null;
};

export const findIssuableTitleLink = () =>
  within(findIssueToEdit()).queryByTestId('issuable-title-link');
export const findAssigneeLinks = () => within(findIssueToEdit()).queryAllByTestId('assignee-link');
export const findConfidentialIcon = () =>
  within(findIssueToEdit()).queryByTestId('confidential-icon-container');
export const findIssuableComments = () =>
  within(findIssueToEdit()).queryByTestId('issuable-comments');
export const findIssuableDueDate = () =>
  within(findIssueToEdit()).queryByTestId('issuable-due-date');

export const clickIssue = () => {
  findIssueToEdit().click();
};

export const selectIssue = async () => {
  clickIssue();
  await waitForElement(findWorkItemDetail);
};

/**
 * Returns the widget's edit button, which sidebar widgets only render while the
 * work item is editable.
 *
 * @param {Function} finder - A function that returns the widget element
 * @returns {Function} A finder for the edit button, or null when it is absent
 */
export const findEditButton = (finder) => () => {
  const widget = finder();
  return widget ? within(widget).queryByTestId('edit-button') : null;
};

/**
 * Returns the widget's Clear button, which sidebar widgets render while editing.
 *
 * @param {Function} finder - A function that returns the widget element
 * @returns {Function} A finder for the Clear button, or null when it is absent
 */
export const findClearButton = (finder) => () => {
  const widget = finder();
  return widget ? within(widget).queryByRole('button', { name: 'Clear' }) : null;
};

/**
 * Returns the widget's edit button only once it accepts clicks.
 *
 * @param {Function} finder - A function that returns the widget element
 * @returns {Function} A finder for the edit button, or null while it is disabled
 */
export const findEnabledEditButton = (finder) => whenEnabled(findEditButton(finder));

export const startEditing = async (finder) => {
  const button = await waitForElement(findEnabledEditButton(finder));
  button.click();
  await waitForAssertion(() => {
    expect(finder().querySelector('[role="listbox"]')).not.toBe(null);
  });
};

export const closeListbox = (finder) => {
  within(finder()).queryByTestId('base-dropdown-toggle').click();
};
