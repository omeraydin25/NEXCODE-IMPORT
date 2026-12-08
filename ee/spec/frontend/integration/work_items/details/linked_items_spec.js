import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findIssueToEdit,
  findLinkItemAddButton,
  findLinkItemForm,
  findLinkItemsCancelButton,
  findLinkWorkItemSubmitButton,
  findLinkedItemsBody,
  findLinkedItemsCollapseToggle,
  findLinkedItemBlockedByIcon,
  findLinkedItemsEmptyState,
  findLinkedItemRow,
  findLinkedItemRows,
  findLinkedItemsDisplayOptions,
  findShowClosedItemsButton,
  findShowClosedToggle,
  findRelationshipsWidget,
  findRemoveLinkedItemButton,
  findTokenSelectorInput,
  findTokenSelectorResult,
  findWorkItemDetail,
  selectIssue,
} from 'ee_jest/integration/work_items/test_helpers';
import { lastRequestVariables, snapshotRequests } from 'ee_jest/integration/core/operation_helpers';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  describeNoRefetchOnMutation,
  mountWorkItemsListApp,
  FORBIDDEN_LIST_REFETCHES,
} from '../drawer_shared_test_helpers';
import { setUserSession, setQueryVariant } from '../../helpers/setup_utils';
import workItemLinkedItemsFeatures from '../fixture_variants/work_item_linked_items_features';

setupWorkItemsListApollo();

const BLOCKER =
  workItemLinkedItemsFeatures.ALL_CATEGORIES.data.namespace.workItem.features.linkedItems.linkedItems.nodes.find(
    ({ linkType }) => linkType === 'is_blocked_by',
  ).workItem;

const findCommentForm = () =>
  document.getElementById('contextual-panel-portal')?.querySelector('textarea')?.form ?? null;
const findButton = (findContainer, text) => () =>
  [...(findContainer()?.querySelectorAll('button') ?? [])].find(
    (button) => getText(button) === text,
  ) ?? null;
const findCloseButton = findButton(findCommentForm, 'Close issue');
// BModal ignores clicks until its `show` class lands, so the modal counts once shown.
const findModal = () => document.querySelector('.modal.show .modal-content');
const findClosedBadge = () =>
  [...(findWorkItemDetail()?.querySelectorAll('.gl-badge') ?? [])].find(
    (badge) => getText(badge) === 'Closed',
  ) ?? null;

describe('Work item linked items integration test', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const openWorkItemWithLinkedItem = async () => {
    // Same as below: render the non-draggable list so the row shows on Vue 3.
    setUserSession(false);
    const baseline = snapshotRequests();

    await selectIssue();
    await waitForElement(findLinkedItemRow);
    await waitForElement(findLinkedItemBlockedByIcon);

    return baseline;
  };

  const findLinkTypeRadio = (linkType) => () =>
    findLinkItemForm()?.querySelector(`input[type="radio"][value="${linkType}"]`) ?? null;
  const findListHeadings = () =>
    [
      ...(findRelationshipsWidget()?.querySelectorAll('[data-testid="work-items-list-heading"]') ??
        []),
    ].map((heading) => heading.textContent.trim());
  const findCountBadge = () =>
    findRelationshipsWidget()?.querySelector('[data-testid="linked-items-count-badge"]') ?? null;

  const openLinkItemForm = async () => {
    await selectIssue();

    await waitForElement(findRelationshipsWidget);
    await waitAndClick(findLinkItemAddButton);
    await waitForElement(findLinkItemForm);
  };

  const addLinkedItemFromDrawer = async (linkType) => {
    const input = await waitForElement(findTokenSelectorInput);
    input.dispatchEvent(new Event('focus', { bubbles: true }));

    await waitAndClick(findTokenSelectorResult);
    if (linkType) await waitAndClick(findLinkTypeRadio(linkType));

    // Snapshot once the linked item is selected, just before the add mutation fires.
    const baseline = snapshotRequests();

    await waitAndClick(findLinkWorkItemSubmitButton);

    return baseline;
  };

  const removeLinkedItemFromDrawer = async () => {
    // `vuedraggable` does not render rows in jsdom on Vue 3, so force the
    // non-draggable list (`canReorder` is `isLoggedIn() && canUpdate`) to get a
    // clickable remove button. Cache/network behaviour is the same either way.
    setUserSession(false);
    await selectIssue();
    await waitForElement(findRelationshipsWidget);

    // The linked items query seeds one item, so a row renders on mount.
    // Snapshot once it is rendered, just before the remove mutation fires.
    await waitForElement(findRemoveLinkedItemButton);
    const baseline = snapshotRequests();

    await waitAndClick(findRemoveLinkedItemButton);

    return baseline;
  };

  describe('when the work item has no linked items', () => {
    setupBeforeEach(async () => {
      setQueryVariant(workItemLinkedItemsFeatures).empty();
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findRelationshipsWidget);

      await waitForAssertion(() => {
        expect(findLinkedItemsCollapseToggle()?.getAttribute('aria-label')).toBe('Expand');
      });
    });

    it('hides the empty state', () => {
      expect(findLinkedItemsEmptyState()).not.toBeVisible();
    });

    describe('when the card is expanded', () => {
      beforeEach(async () => {
        await waitAndClick(findLinkedItemsCollapseToggle);
      });

      it('shows the empty state', async () => {
        await waitForAssertion(() => {
          expect(findLinkedItemsEmptyState()).toBeVisible();
        });
      });

      describe('when the card is collapsed again', () => {
        beforeEach(async () => {
          await waitForAssertion(() => {
            expect(findLinkedItemsEmptyState()).toBeVisible();
          });
          await waitAndClick(findLinkedItemsCollapseToggle);
        });

        it('hides the empty state again', async () => {
          await waitForAssertion(() => {
            expect(findLinkedItemsEmptyState()).not.toBeVisible();
          });
        });
      });
    });
  });

  describe('when the work item has a linked item', () => {
    setupBeforeEach(async () => {
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findRelationshipsWidget);
    });

    it('toggles the body and the add form', async () => {
      expect(findLinkItemAddButton()).not.toBe(null);
      expect(findLinkItemForm()).toBe(null);
      expect(findLinkedItemsBody()).toBeVisible();

      await waitAndClick(findLinkedItemsCollapseToggle);
      await waitForAssertion(() => {
        expect(findLinkedItemsBody()).not.toBeVisible();
      });

      await waitAndClick(findLinkedItemsCollapseToggle);
      await waitForAssertion(() => {
        expect(findLinkedItemsBody()).toBeVisible();
      });

      await waitAndClick(findLinkItemAddButton);
      await waitForElement(findLinkItemForm);

      await waitAndClick(findLinkItemsCancelButton);
      await waitForElementToBeNull(findLinkItemForm);
    });
  });

  describe('when the work item has items in all three categories', () => {
    setupBeforeEach(async () => {
      setQueryVariant(workItemLinkedItemsFeatures).allCategories();
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findRelationshipsWidget);
    });

    it('groups the items under Blocking, Blocked by and Related to headings', async () => {
      await waitForAssertion(() => {
        expect(findListHeadings()).toEqual(['Blocking', 'Blocked by', 'Related to']);
      });
      expect(getText(findCountBadge())).toBe('3');
    });
  });

  describe('when the work item is blocked by an open item', () => {
    setupBeforeEach(async () => {
      setQueryVariant(workItemLinkedItemsFeatures).allCategories();
      // The modal only becomes clickable once its enter transition has run, which the stub skips.
      mountWorkItemsListApp({ router, stubs: { transition: false } });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findCloseButton);
      // The close action only warns once the linked items query has loaded the blocker.
      await waitForAssertion(() => {
        expect(getText(findCountBadge())).toBe('3');
      });
    });

    describe('when `Close issue` is clicked below the comment field', () => {
      beforeEach(async () => {
        await waitAndClick(findCloseButton);
        await waitForElement(findModal);
      });

      it('asks to confirm and links the blocker', () => {
        expect(getText(findModal())).toContain(
          'Are you sure you want to close this blocked issue?',
        );
        expect(getText(findModal().querySelector('a'))).toBe(`#${BLOCKER.iid}`);
      });

      describe('when closing is confirmed', () => {
        beforeEach(async () => {
          await waitAndClick(findButton(findModal, 'Yes, close issue'));
        });

        it('closes the work item', async () => {
          await waitForElement(findClosedBadge);

          expect(lastRequestVariables('workItemUpdate').input.stateEvent).toBe('CLOSE');
        });
      });
    });
  });

  describe.each`
    label              | linkType
    ${'relates to'}    | ${'RELATED'}
    ${'blocks'}        | ${'BLOCKS'}
    ${'is blocked by'} | ${'BLOCKED_BY'}
  `('when the work item $label the linked item being added', ({ linkType }) => {
    setupBeforeEach(async () => {
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await openLinkItemForm();
    });

    beforeEach(async () => {
      await addLinkedItemFromDrawer(linkType);
    });

    it(`sends the ${linkType} link type`, async () => {
      await waitForAssertion(() => {
        expect(lastRequestVariables('addLinkedItems').input.linkType).toBe(linkType);
      });
    });
  });

  describe('when the work item has a closed linked item', () => {
    const findClosedLinkedItem = () =>
      findLinkedItemRows().find((row) => row.textContent.includes('Closed test issue')) ?? null;

    setupBeforeEach(async () => {
      // `vuedraggable` does not render rows in jsdom on Vue 3, so force the non-draggable list
      // (see `removeLinkedItemFromDrawer`).
      setUserSession(false);
      setQueryVariant(workItemLinkedItemsFeatures).withClosed();
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findClosedLinkedItem);
    });

    it('hides and shows closed items', async () => {
      await waitAndClick(findLinkedItemsDisplayOptions);
      await waitAndClick(findShowClosedToggle);
      await waitForElementToBeNull(findClosedLinkedItem);
      expect(findLinkedItemRows()).toHaveLength(1);

      await waitAndClick(findShowClosedItemsButton);
      await waitForElement(findClosedLinkedItem);
      expect(findLinkedItemRows()).toHaveLength(2);
    });
  });

  describe('when the labels field is toggled in the display options', () => {
    const findLabelsItem = (selector) => () =>
      findRelationshipsWidget()?.querySelector(
        `[data-testid="work-item-metadata-toggle-labels"] ${selector}`,
      ) ?? null;
    const findLabelsToggle = findLabelsItem('button.gl-toggle');
    // Select the dropdown item, as a user does. On Vue 3 a click on the nested toggle does not
    // reach the item's action.
    const findLabelsItemButton = findLabelsItem('button.gl-new-dropdown-item-content');
    const findRowLabel = () =>
      [...(findLinkedItemRow()?.querySelectorAll('.gl-label') ?? [])].find((label) =>
        getText(label).includes('To Do'),
      ) ?? null;

    setupBeforeEach(async () => {
      // `vuedraggable` does not render rows in jsdom on Vue 3, so force the non-draggable list
      // (see `removeLinkedItemFromDrawer`).
      setUserSession(false);
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findRowLabel);
    });

    it('hides and shows the labels on the linked item', async () => {
      await waitAndClick(findLinkedItemsDisplayOptions);
      expect(findLabelsToggle().getAttribute('aria-checked')).toBe('true');

      await waitAndClick(findLabelsItemButton);
      await waitForElementToBeNull(findRowLabel);
      expect(findLabelsToggle().getAttribute('aria-checked')).toBe('false');

      await waitAndClick(findLabelsItemButton);
      await waitForElement(findRowLabel);
      expect(findLabelsToggle().getAttribute('aria-checked')).toBe('true');
    });
  });

  // The linked item is also a row in the list, so a linked items query that leaves its cached
  // work item incomplete makes the list refetch.
  describeNoRefetchOnMutation({
    router,
    description: 'opens a work item with a linked item without refetching the work item list',
    perform: openWorkItemWithLinkedItem,
    expectOps: ['workItemLinkedItems'],
    forbidOps: FORBIDDEN_LIST_REFETCHES,
  });

  // Adding a linked item must update the Apollo cache in place via the
  // addLinkedItems mutation and must NOT trigger a refetch of the
  // workItemLinkedItems query.
  describeNoRefetchOnMutation({
    router,
    description: 'adds a linked item without refetching the linked items list',
    open: openLinkItemForm,
    perform: addLinkedItemFromDrawer,
    expectOps: ['addLinkedItems'],
    forbidOps: ['workItemLinkedItems', 'namespaceWorkItem', ...FORBIDDEN_LIST_REFETCHES],
  });

  // Removing a linked item must update the Apollo cache in place via the
  // removeLinkedItems mutation and must NOT trigger a refetch of the
  // workItemLinkedItems query.
  describeNoRefetchOnMutation({
    router,
    description: 'removes a linked item without refetching the linked items list',
    perform: removeLinkedItemFromDrawer,
    expectOps: ['removeLinkedItems'],
    forbidOps: ['workItemLinkedItems', 'namespaceWorkItem', ...FORBIDDEN_LIST_REFETCHES],
  });
});
