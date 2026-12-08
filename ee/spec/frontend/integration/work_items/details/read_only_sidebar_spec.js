import namespaceWorkItemFeatures from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features.query.graphql.json';
import namespaceWorkItemFeaturesWithLabel from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features_with_label.query.graphql.json';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  namespaceWorkItemFeatures as namespaceWorkItemFeaturesVariants,
  workItemCrmContactsFeatures as workItemCrmContactsFeaturesVariants,
  workItemTreeQueryFeatures as workItemTreeQueryFeaturesVariants,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

const { features } = namespaceWorkItemFeatures.data.namespace.workItem;
const SEEDED_STATUS = features.status.status.name;
const SEEDED_ASSIGNEE = features.assignees.assignees.nodes[0].name;
const SEEDED_MILESTONE = features.milestone.milestone.title;
// The READ_ONLY variant is captured with a label on the work item.
const SEEDED_LABEL =
  namespaceWorkItemFeaturesWithLabel.data.namespace.workItem.features.labels.labels.nodes[0].title;

// A guest cannot set work item metadata, so every sidebar widget loses its edit button except
// Parent, which `WorkItemPolicy` still allows through `admin_work_item_link`. Asserting Parent
// stays editable is also what proves the sidebar settled before the negative checks run.
describe('Work item sidebar for a guest', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const findSidebar = () => workItemsHelpers.findInDrawer('work-item-overview-right-sidebar');
  const findStatusWidget = () => workItemsHelpers.findInDrawer('work-item-status');
  const findParentWidget = () => workItemsHelpers.findInDrawer('work-item-parent');
  const findEditButtonsIn = (element) =>
    testHelpers.within(element).queryAllByTestId('edit-button');
  const findRemoveLabelButtons = () =>
    workItemsHelpers.findLabelsWidget().querySelectorAll('.gl-label-close');

  describe('with the work items list mounted', () => {
    beforeEach(async () => {
      // Apollo normalises all of these onto the same work item, so they have to agree on its
      // permissions or whichever resolves last decides what the sidebar renders.
      setQueryVariant(namespaceWorkItemFeaturesVariants).readOnly();
      setQueryVariant(workItemCrmContactsFeaturesVariants).readOnly();
      setQueryVariant(workItemTreeQueryFeaturesVariants).readOnly();
      mountWorkItemsListApp({ router });

      await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
      await workItemsHelpers.selectIssue();
      await testHelpers.waitForElement(findStatusWidget);
      await testHelpers.waitForElement(findParentWidget);
    });

    it('renders the attributes', () => {
      expect(testHelpers.getText(findStatusWidget())).toContain(SEEDED_STATUS);
      expect(testHelpers.getText(workItemsHelpers.findAssigneesWidget())).toContain(
        SEEDED_ASSIGNEE,
      );
      expect(testHelpers.getText(workItemsHelpers.findMilestoneWidget())).toContain(
        SEEDED_MILESTONE,
      );
      expect(testHelpers.getText(workItemsHelpers.findLabelsWidget())).toContain(SEEDED_LABEL);
    });

    it('offers no way to remove a label', () => {
      expect(testHelpers.getText(workItemsHelpers.findLabelsWidget())).toContain(SEEDED_LABEL);
      expect(findRemoveLabelButtons()).toHaveLength(0);
    });

    it.each(['work-item-status', 'work-item-assignees', 'work-item-labels'])(
      'does not offer to edit %s',
      (testId) => {
        expect(findEditButtonsIn(workItemsHelpers.findInDrawer(testId))).toHaveLength(0);
      },
    );

    it('still offers to edit the parent', () => {
      expect(findEditButtonsIn(findParentWidget())).toHaveLength(1);
    });

    it('offers no other way to edit the sidebar', () => {
      expect(findEditButtonsIn(findSidebar())).toHaveLength(1);
    });
  });
});
