import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { namespaceWorkItemFeatures as namespaceWorkItemFeaturesVariants } from 'ee_jest/integration/work_items/fixture_variants';
import {
  expectGraphQLCalls,
  lastRequestVariables,
  snapshotRequests,
} from 'ee_jest/integration/core/operation_helpers';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

describe('Work item discussion lock', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const findLockAction = () => workItemsHelpers.findInDrawer('lock-action');
  const findLockedNotice = () => workItemsHelpers.findInDrawer('issuable-note-warning');

  const openDrawer = async () => {
    mountWorkItemsListApp({ router });

    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitForElement(workItemsHelpers.findActionsDropdown);
  };

  const toggleLock = async () => {
    workItemsHelpers.findActionsDropdown().click();
    const lockAction = await testHelpers.waitForElement(findLockAction);
    lockAction.querySelector('button').click();
  };

  // The toggle runs in setupBeforeEach: the mutation response rewrites the whole features
  // fragment, which makes the first wait after the click too slow for the per-test budget.
  describe('when the discussion is locked from the actions menu', () => {
    let baseline;

    setupBeforeEach(async () => {
      await openDrawer();
      expect(workItemsHelpers.findLockedBadge()).toBe(null);
      baseline = snapshotRequests();
      await toggleLock();
      await testHelpers.waitForElement(workItemsHelpers.findLockedBadge);
    });

    it('shows the locked badge and the locked comment notice', async () => {
      await testHelpers.waitForElement(findLockedNotice);
      expectGraphQLCalls(baseline, { expect: ['workItemUpdate'], forbid: ['namespaceWorkItem'] });
      expect(lastRequestVariables('workItemUpdate')).toMatchObject({
        input: { id: workItemsHelpers.workItemId, notesWidget: { discussionLocked: true } },
      });
    });
  });

  describe('when the discussion is unlocked from the actions menu', () => {
    let baseline;

    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeaturesVariants).locked();
      await openDrawer();
      await testHelpers.waitForElement(workItemsHelpers.findLockedBadge);
      await testHelpers.waitForElement(findLockedNotice);
      baseline = snapshotRequests();
      await toggleLock();
      await testHelpers.waitForElementToBeNull(workItemsHelpers.findLockedBadge);
    });

    it('removes the locked badge and the locked comment notice', async () => {
      await testHelpers.waitForElementToBeNull(findLockedNotice);
      expectGraphQLCalls(baseline, { expect: ['workItemUpdate'], forbid: ['namespaceWorkItem'] });
      expect(lastRequestVariables('workItemUpdate')).toMatchObject({
        input: { id: workItemsHelpers.workItemId, notesWidget: { discussionLocked: false } },
      });
    });
  });
});
