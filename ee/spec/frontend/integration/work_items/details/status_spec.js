import namespaceWorkItemFeatures from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features.query.graphql.json';
import namespaceWorkItemTypes from 'test_fixtures/graphql/work_items/integration/namespace_work_item_types.query.graphql.json';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { snapshotRequests } from 'ee_jest/integration/core/operation_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  namespaceWorkItemFeatures as namespaceWorkItemFeaturesVariants,
  restWorkItemsList as restWorkItemsListVariants,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
  describeNoRefetchOnMutation,
  FORBIDDEN_LIST_REFETCHES,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

const { workItemType, features } = namespaceWorkItemFeatures.data.namespace.workItem;

// The fixture seeds a status, so the spec moves the widget off it rather than assuming
// which one is seeded.
const SEEDED_STATUS = features.status.status.name;

// Unlike health status, the options are not a client-side constant: they come from the
// allowed statuses the namespace defines for this work item type.
const ALLOWED_STATUSES = namespaceWorkItemTypes.data.namespace.workItemTypes.nodes
  .find(({ name }) => name === workItemType.name)
  .widgetDefinitions.find(({ type }) => type === 'STATUS')
  .allowedStatuses.map(({ name }) => name);

const OTHER_STATUS = ALLOWED_STATUSES.find((name) => name !== SEEDED_STATUS);

describe('Work item status widget', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  // The widget renders on the presence of the STATUS widget in the detail query, so opening
  // the drawer exercises the same component tree as the full-page work item route.
  const findStatusWidget = () => workItemsHelpers.findInDrawer('work-item-status');
  // Child items in the hierarchy section render status badges of their own, so this stays
  // scoped to the widget rather than searching the whole drawer.
  const findStatusBadge = () => {
    const widget = findStatusWidget();
    return widget ? testHelpers.within(widget).queryByTestId('work-item-status-badge') : null;
  };

  // The list row carries a status badge of its own, read off the work item in the Apollo
  // cache. The widget shows the picked option before the mutation resolves, so the row is
  // what proves the response landed - and that the list stays in step with the drawer.
  const findRowStatusBadge = () => {
    const row = workItemsHelpers.findIssueToEdit();
    return row ? testHelpers.within(row).queryByTestId('work-item-status-badge') : null;
  };

  const findOption = (name) => () => {
    const widget = findStatusWidget();
    return widget ? testHelpers.within(widget).queryByRole('option', { name }) : null;
  };

  const findOptionNames = () =>
    testHelpers
      .within(findStatusWidget())
      .queryAllByRole('option')
      .map((option) => testHelpers.getText(option));

  const startEditing = () => workItemsHelpers.startEditing(findStatusWidget);

  const openDrawer = async () => {
    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitForElement(findStatusWidget);
  };

  const expectStatus = (name) =>
    testHelpers.waitForAssertion(() => {
      expect(testHelpers.getText(findStatusBadge())).toContain(name);
    });

  const expectRowStatus = (name) =>
    testHelpers.waitForAssertion(() => {
      expect(testHelpers.getText(findRowStatusBadge())).toContain(name);
    });

  describe('with the work items list mounted', () => {
    const mountAndOpenDrawer = () => {
      mountWorkItemsListApp({ router });
      return openDrawer();
    };

    describe('with the drawer open', () => {
      setupBeforeEach(mountAndOpenDrawer);

      it('shows the seeded status on the work item and its list row', async () => {
        await expectStatus(SEEDED_STATUS);
        await expectRowStatus(SEEDED_STATUS);
      });
    });

    describe('when the status dropdown is open', () => {
      setupBeforeEach(async () => {
        await mountAndOpenDrawer();
        await startEditing();
      });

      it('changes the status and moves the list row with it', async () => {
        await testHelpers.waitAndClick(findOption(OTHER_STATUS));

        await expectStatus(OTHER_STATUS);
        await expectRowStatus(OTHER_STATUS);
      });

      // The dropdown only fetches the work item types, and with them the allowed statuses,
      // once it is opened, so this covers that deferred query as well as the options.
      it('offers the statuses the namespace allows for this work item type', async () => {
        await testHelpers.waitForAssertion(() => {
          expect(findOptionNames()).toEqual(ALLOWED_STATUSES);
        });
      });
    });
  });

  const selectStatusFromDrawer = async () => {
    // Snapshot once the dropdown has its options, just before the update mutation fires.
    const option = await testHelpers.waitForElement(findOption(OTHER_STATUS));
    const baseline = snapshotRequests();

    option.click();

    // The list row only turns over once the mutation result is in the cache, so any
    // cache-miss refetch has been issued by this point. The widget badge is no use here:
    // it renders the picked option straight away, ahead of the response.
    await expectRowStatus(OTHER_STATUS);

    return baseline;
  };

  // Changing the status must update the Apollo cache in place via the workItemUpdate
  // mutation and must NOT refetch the work item list or the detail query.
  describeNoRefetchOnMutation({
    router,
    description: 'changes the status without refetching the work item list',
    open: async () => {
      await openDrawer();
      await startEditing();
    },
    perform: selectStatusFromDrawer,
    expectOps: ['workItemUpdate'],
    forbidOps: [...FORBIDDEN_LIST_REFETCHES, 'namespaceWorkItem'],
  });

  // The frontend has no notion of a licence: the widget renders on the presence of the STATUS
  // widget in the payload, and an unlicensed namespace leaves it out. The fixtures are
  // captured from such a namespace, so this keeps proving what one actually returns. The
  // list rows land on the same cached work item as the detail query's, so the list needs its
  // unlicensed payload too.
  describe('when the namespace is not licensed for status', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeaturesVariants).statusUnlicensed();
      setQueryVariant(restWorkItemsListVariants).statusUnlicensed();

      mountWorkItemsListApp({ router });

      await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
      await workItemsHelpers.selectIssue();
      await testHelpers.waitForElement(workItemsHelpers.findAssigneesWidget);
    });

    it('shows no status on the work item or its list row', () => {
      // A sibling widget proves the sidebar rendered, otherwise an empty drawer would pass.
      expect(workItemsHelpers.findAssigneesWidget()).not.toBe(null);
      expect(findStatusWidget()).toBe(null);
      expect(findRowStatusBadge()).toBe(null);
    });
  });
});
