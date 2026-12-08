import namespaceWorkItemFeatures from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features.query.graphql.json';
import {
  expectGraphQLCalls,
  lastRequestVariables,
  snapshotRequests,
} from 'ee_jest/integration/core/operation_helpers';
import {
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
  waitForElementToBeNull,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findAddTreeChildToggle,
  findAddTreeForm,
  findConfirmButton,
  findInDrawer,
  findIssueToEdit,
  findWorkItemTree,
  selectIssue,
} from 'ee_jest/integration/work_items/test_helpers';
import {
  createWorkItem,
  workItemTreeQueryFeatures,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';
import { setQueryVariant, setUserSession } from '../../helpers/setup_utils';

setupWorkItemsListApollo();

// The drawer opens this work item, so a child created from its tree carries its id.
const PARENT_ID = namespaceWorkItemFeatures.data.namespace.workItem.id;
const RECORDED_CHILD =
  workItemTreeQueryFeatures.WITH_CHILDREN.data.workItem.features.hierarchy.children.nodes[0];

// Migrated from spec/features/work_items/detail/work_item_children_spec.rb.
//
// Drag-and-drop reorder stays in Capybara: jsdom has no layout or coordinate system, so
// SortableJS cannot be driven here. `setUserSession(false)` renders the non-draggable
// tree, which is what makes the rows visible under Vue 3.
describe('Work item children integration test', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const openTree = async ({ withChildren = true } = {}) => {
    if (withChildren) setQueryVariant(workItemTreeQueryFeatures).withChildren();

    mountWorkItemsListApp({ router });
    await waitForElement(findIssueToEdit);

    setUserSession(false);
    await selectIssue();

    return waitForElement(findWorkItemTree);
  };

  // Opens one of the add-child options from the split button's disclosure dropdown.
  const openAddChildForm = async (optionText) => {
    await waitAndClick(findAddTreeChildToggle);
    await waitAndClick(() => within(findWorkItemTree()).queryByText(optionText));

    return waitForElement(findAddTreeForm);
  };

  describe('when the work item has children', () => {
    setupBeforeEach(openTree);

    it('shows each child with its labels, milestone and assignee', async () => {
      await waitForAssertion(() => {
        const treeText = getText(findWorkItemTree());

        expect(treeText).toContain('Visible child task');
        expect(treeText).toContain('To Do');
        expect(treeText).toContain('v1.0');
        expect(treeText).toContain('Assignable User');
      });
    });
  });

  describe('when the work item has no children', () => {
    const findToggle = (expanded) => {
      const toggle = within(findWorkItemTree()).queryByTestId('crud-collapse-toggle');
      return toggle?.getAttribute('aria-expanded') === String(expanded) ? toggle : null;
    };
    // Collapsing hides the body with v-show, so the empty state stays in the DOM.
    const findVisibleEmptyState = () => {
      const body = within(findWorkItemTree()).queryByTestId('crud-body');
      if (!body || body.style.display === 'none') return null;
      return within(body).queryByTestId('crud-empty');
    };

    setupBeforeEach(async () => {
      // The card persists its collapsed state, so start each run from a clean store.
      localStorage.clear();
      await openTree({ withChildren: false });
    });

    it('starts collapsed with the empty state hidden', async () => {
      await waitForElement(() => findToggle(false));

      expect(findVisibleEmptyState()).toBe(null);
    });

    describe('when the card is expanded', () => {
      beforeEach(async () => {
        await waitAndClick(() => findToggle(false));
      });

      it('shows the empty state', async () => {
        await waitForElement(findVisibleEmptyState);

        expect(findToggle(true)).not.toBe(null);
      });

      describe('when the card is collapsed again', () => {
        beforeEach(async () => {
          await waitForElement(findVisibleEmptyState);
          await waitAndClick(() => findToggle(true));
        });

        it('hides the empty state', async () => {
          await waitForElementToBeNull(findVisibleEmptyState);

          expect(findToggle(false)).not.toBe(null);
        });
      });
    });
  });

  describe('when a child is removed from the tree', () => {
    // Toasts outlive their test, so read the newest one.
    const findToast = () => [...document.querySelectorAll('.gl-toast')].at(-1) ?? null;
    const findUndo = () => (findToast() ? within(findToast()).queryByText('Undo') : null);

    setupBeforeEach(async () => {
      await openTree();
      await waitAndClick(() => within(findWorkItemTree()).queryByTestId('remove-work-item-link'));
    });

    it('drops it from the tree and offers to undo', async () => {
      await waitForAssertion(() => {
        expect(getText(findWorkItemTree())).not.toContain(RECORDED_CHILD.title);
        expect(getText(findToast())).toContain('Child removed');
      });
      expect(lastRequestVariables('workItemUpdate').input).toEqual({
        id: RECORDED_CHILD.id,
        hierarchyWidget: { parentId: null },
      });
    });

    describe('when Undo is clicked', () => {
      beforeEach(async () => {
        // The toast shows a tick before the tree re-renders without the child.
        await waitForAssertion(() => {
          expect(getText(findWorkItemTree())).not.toContain(RECORDED_CHILD.title);
        });
        // The action is an anchor without href, which jsdom follows to the page URL on a
        // plain click. Cancelling the default keeps the handler and skips that navigation.
        const undo = await waitForElement(findUndo);
        undo.addEventListener('click', (event) => event.preventDefault(), { once: true });
        undo.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
      });

      it('puts the child back', async () => {
        await waitForAssertion(() => {
          expect(getText(findWorkItemTree())).toContain(RECORDED_CHILD.title);
          expect(lastRequestVariables('workItemUpdate').input).toEqual({
            id: RECORDED_CHILD.id,
            hierarchyWidget: { parentId: PARENT_ID },
          });
        });
      });
    });
  });

  describe('when the add-child form is opened', () => {
    setupBeforeEach(openTree);

    it('closes again on Cancel', async () => {
      expect(findAddTreeForm()).toBe(null);

      await openAddChildForm('New task');

      await waitAndClick(() => within(findAddTreeForm()).queryByRole('button', { name: 'Cancel' }));

      await waitForElementToBeNull(findAddTreeForm);
    });
  });

  describe('when a new child is created from the tree', () => {
    const findCreateButton = () =>
      within(findAddTreeForm()).queryByRole('button', { name: 'Create task' });

    let baselineRequests;

    setupBeforeEach(openTree);

    beforeEach(async () => {
      // The tree's create form sends a parent, so the response has to be the task recording.
      setQueryVariant(createWorkItem).childTask();

      await openAddChildForm('New task');

      const findTitleInput = () =>
        findInDrawer('work-items-create-form-group')?.querySelector('input') ?? null;
      await waitAndSetValue(findTitleInput, 'Child 1');

      // The Create button stays disabled until the title binding lands, so wait on it
      // rather than on the value being set.
      await waitForAssertion(() => {
        expect(findCreateButton().disabled).toBe(false);
      });

      baselineRequests = snapshotRequests();
      findCreateButton().click();

      await waitForAssertion(() => {
        expectGraphQLCalls(baselineRequests, { expect: ['createWorkItem'], forbid: [] });
      });
    });

    it('sends the typed title and the open work item as the parent', () => {
      const { input } = lastRequestVariables('createWorkItem');

      expect(input.title).toBe('Child 1');
      expect(input.hierarchyWidget.parentId).toBe(PARENT_ID);
    });

    it('shows the created child in the tree', async () => {
      // The row renders the recorded response, so the title here is the fixture's, not the
      // one typed above. What we typed is asserted on the request instead.
      await waitForAssertion(() => {
        expect(getText(findWorkItemTree())).toContain('New child task');
      });
    });

    it('writes the child into the cached tree instead of refetching it', async () => {
      await waitForAssertion(() => {
        expect(getText(findWorkItemTree())).toContain('New child task');
      });
      // A cache-miss refetch is issued one turn after the mutation resolves, so the forbid
      // check has to let the task queue drain or it passes while that refetch is pending.
      await new Promise((resolve) => {
        setTimeout(resolve, 0);
      });

      // Only the tree is updated in place. The list is evicted on purpose, because
      // `planning_view.vue` binds `@add-child` to `refetchItems`.
      expectGraphQLCalls(baselineRequests, {
        expect: ['createWorkItem'],
        forbid: ['workItemTreeQuery'],
      });
    });
  });

  describe('when /add_child is posted from the comment form', () => {
    const findTextarea = () =>
      document.getElementById('contextual-panel-portal')?.querySelector('textarea');
    let baselineRequests;

    setupBeforeEach(async () => {
      // Keep the signed-in session so the comment form mounts. openTree() signs
      // the user out first, and flipping gon after the drawer is open does not
      // remount the notes form.
      setQueryVariant(workItemTreeQueryFeatures).withChildren();
      mountWorkItemsListApp({ router });
      await waitForElement(findIssueToEdit);
      await selectIssue();
      await waitForElement(findTextarea);
      // The comment form and the development widget load after the textarea shows. Waiting for
      // them here keeps their responses out of the wait after posting the comment.
      await waitForAssertion(() => {
        expect(window.pendingRequests).toBe(0);
        expect(window.pendingApolloRequests).toBe(0);
      });
    });

    beforeEach(async () => {
      await waitAndSetValue(findTextarea, '/add_child #2');

      baselineRequests = snapshotRequests();
      await waitAndClick(findConfirmButton);
    });

    it('refetches the tree query and does not refetch the notes pages', async () => {
      await waitForAssertion(() => {
        expectGraphQLCalls(baselineRequests, { expect: ['workItemTreeQuery'], forbid: [] });
      });
      // The notes refetch starts one turn after the tree response is written to the cache,
      // so wait one more turn or the forbid check passes before it is sent.
      await new Promise((resolve) => {
        setTimeout(resolve, 0);
      });

      expectGraphQLCalls(baselineRequests, {
        expect: ['createWorkItemNote', 'workItemTreeQuery'],
        forbid: ['workItemNotesByIid'],
      });
    });
  });
});
