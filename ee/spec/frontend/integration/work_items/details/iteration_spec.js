import namespaceWorkItemFeatures from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features.query.graphql.json';
import projectIterations from 'test_fixtures/graphql/work_items/integration/project_iterations.query.graphql.json';
import projectIterationsSearch from 'test_fixtures/graphql/work_items/integration/project_iterations_search.query.graphql.json';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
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

// Closed iterations are absent because the dropdown queries `state: opened`; the fixture
// generator asserts that filter, so everything here is the open set.
const openIterations = projectIterations.data.namespace.attributes.nodes;
const seededIteration =
  namespaceWorkItemFeatures.data.namespace.workItem.features.iteration.iteration;

const [targetIteration] = projectIterationsSearch.data.namespace.attributes.nodes;

const uniqueCadenceTitles = (iterations) =>
  [...new Set(iterations.map(({ iterationCadence }) => iterationCadence.title))].sort();

describe('Work item iteration widget', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  // The widget renders on the presence of the ITERATION widget in the detail query, so
  // opening the drawer exercises the same component tree as the full-page work item route.
  const findIterationWidget = () => workItemsHelpers.findInDrawer('work-item-iteration');
  const findIterationLink = () => workItemsHelpers.findInDrawer('work-item-iteration-link');
  const findListbox = () => findIterationWidget()?.querySelector('[role="listbox"]') ?? null;
  const findSearchInput = () =>
    findIterationWidget()?.querySelector('input[type="search"]') ?? null;

  const findCadenceGroups = () =>
    Array.from(findListbox()?.querySelectorAll('[role="group"]') ?? []);
  const cadenceTitleOf = (group) =>
    testHelpers.getText(group.querySelector('[role="presentation"]'));
  const findVisibleCadenceTitles = () => findCadenceGroups().map(cadenceTitleOf).sort();
  const findAllOptions = () => Array.from(findListbox()?.querySelectorAll('[role="option"]') ?? []);

  const findTargetOption = () => {
    const group = findCadenceGroups().find(
      (candidate) => cadenceTitleOf(candidate) === targetIteration.iterationCadence.title,
    );
    return group?.querySelector('[role="option"]') ?? null;
  };

  const findClearButton = () =>
    testHelpers.findButtonContainingText('Clear', findIterationWidget());

  const startEditing = () => workItemsHelpers.startEditing(findIterationWidget);

  const openDrawer = async () => {
    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitForElement(findIterationWidget);
  };

  const reopenDrawer = async () => {
    workItemsHelpers.clickIssue();
    await testHelpers.waitForElementToBeNull(workItemsHelpers.findWorkItemDetail);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitForElement(findIterationWidget);
  };

  const expectIterationLinkTo = (iteration) =>
    testHelpers.waitForAssertion(() => {
      const link = findIterationLink();
      expect(link).not.toBe(null);
      expect(link.dataset.iteration).toBe(String(getIdFromGraphQLId(iteration.id)));
      expect(link.getAttribute('href')).toBe(iteration.webPath);
      expect(testHelpers.getText(findIterationWidget())).toContain(
        iteration.iterationCadence.title,
      );
    });

  describe('the dropdown', () => {
    setupBeforeEach(async () => {
      mountWorkItemsListApp({ router });
      await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
      await workItemsHelpers.selectIssue();
      await testHelpers.waitForElement(workItemsHelpers.findEnabledEditButton(findIterationWidget));
      await startEditing();
    });

    it('lists every open iteration grouped by its cadence', async () => {
      await testHelpers.waitForAssertion(() => {
        expect(findAllOptions()).toHaveLength(openIterations.length);
        expect(findVisibleCadenceTitles()).toEqual(uniqueCadenceTitles(openIterations));
      });
    });

    it('narrows the list to the cadence matching the search term', async () => {
      await testHelpers.waitForAssertion(() => {
        expect(findVisibleCadenceTitles()).toEqual(uniqueCadenceTitles(openIterations));
      });

      await testHelpers.waitAndSetValue(findSearchInput, 'plan');

      await testHelpers.waitForAssertion(() => {
        expect(findVisibleCadenceTitles()).toEqual(
          uniqueCadenceTitles(projectIterationsSearch.data.namespace.attributes.nodes),
        );
      });
    });
  });

  describe('with the drawer open on the work items list', () => {
    setupBeforeEach(async () => {
      mountWorkItemsListApp({ router });
      await openDrawer();
    });

    it('shows the seeded iteration', async () => {
      await expectIterationLinkTo(seededIteration);
    });
  });

  describe('with the iteration dropdown open on the work items list', () => {
    setupBeforeEach(async () => {
      mountWorkItemsListApp({ router });
      await openDrawer();
      await startEditing();
    });

    describe('when the iteration is cleared', () => {
      beforeEach(async () => {
        await testHelpers.waitAndClick(findClearButton);
      });

      it('shows None and no iteration link', async () => {
        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(findIterationWidget())).toContain('None');
          expect(findIterationLink()).toBe(null);
        });
      });
    });

    describe('when an iteration from another cadence is selected', () => {
      let optionText;

      beforeEach(async () => {
        const option = await testHelpers.waitForElement(findTargetOption);
        optionText = testHelpers.getText(option);
        option.click();
      });

      it('links the selected iteration with the period the dropdown showed', async () => {
        await expectIterationLinkTo(targetIteration);

        expect(testHelpers.getText(findIterationLink())).toBe(optionText);
      });

      describe('when the drawer is reopened', () => {
        beforeEach(async () => {
          await expectIterationLinkTo(targetIteration);
          await reopenDrawer();
        });

        it('still shows the selected iteration', async () => {
          await expectIterationLinkTo(targetIteration);
        });
      });
    });
  });

  const selectIterationFromDrawer = async () => {
    // Snapshot once the dropdown has its options, just before the update mutation fires.
    const option = await testHelpers.waitForElement(findTargetOption);
    const baseline = snapshotRequests();

    option.click();

    // The readonly view only renders the new iteration once the mutation has resolved and
    // its result is in the cache, so any cache-miss refetch has been issued by this point.
    await expectIterationLinkTo(targetIteration);

    return baseline;
  };

  // Selecting an iteration must update the Apollo cache in place via the workItemUpdate
  // mutation and must NOT refetch the work item list or the detail query.
  describeNoRefetchOnMutation({
    router,
    description: 'selects an iteration without refetching the work item list',
    open: async () => {
      await openDrawer();
      await startEditing();
    },
    perform: selectIterationFromDrawer,
    expectOps: ['workItemUpdate'],
    forbidOps: [...FORBIDDEN_LIST_REFETCHES, 'namespaceWorkItem'],
  });

  // The frontend has no notion of a licence: the widget renders on the presence of
  // `features.iteration` in the payload, and an unlicensed namespace leaves it null. Iteration
  // is also group only, so a project in a personal namespace returns this same payload, which
  // is why the variant covers that case as well. The list rows land on the same cached work
  // item as the detail query's, so the list gets the unlicensed payload too.
  describe('when the namespace is not licensed for iteration', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeaturesVariants).iterationUnlicensed();
      setQueryVariant(restWorkItemsListVariants).iterationUnlicensed();

      mountWorkItemsListApp({ router });

      await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
      await workItemsHelpers.selectIssue();
      await testHelpers.waitForElement(workItemsHelpers.findAssigneesWidget);
    });

    it('does not show the iteration widget', async () => {
      await testHelpers.waitForElement(workItemsHelpers.findAssigneesWidget);

      expect(findIterationWidget()).toBe(null);
    });
  });
});
