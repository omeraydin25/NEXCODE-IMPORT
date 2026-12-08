// This is a shared helper module (not a test file): it intentionally exports
// reusable setup functions and `describe`-block factories that take a dynamic
// `it` title from the calling spec.
/* eslint-disable jest/no-export, jest/valid-title */
import { setupBeforeEach } from '@gitlab/frontend-tests/integration/setup-budget';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import WorkItemsRoot from '~/work_items/components/app.vue';
import { createRouter } from '~/work_items/router';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import {
  assignRouter,
  fullMount,
  waitForElement,
  waitForAssertion,
} from 'ee_jest/integration/helpers/test_helpers';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant, setFeatureFlags } from 'ee_jest/integration/helpers/setup_utils';
import namespaceWorkItemFeatures from 'ee_jest/integration/work_items/fixture_variants/namespace_work_item_features';
import namespaceWorkItemFeaturesFixture from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features.query.graphql.json';
import {
  expectGraphQLCalls,
  lastRequestVariables,
  snapshotRequests,
} from 'ee_jest/integration/core/operation_helpers';
import { newDate } from '~/lib/utils/datetime/date_calculation_utility';
import { humanTimeframe } from '~/lib/utils/datetime/date_format_utility';

/**
 * Installs VueApollo. Call this once at the top of a spec module.
 */
export function setupWorkItemsListApollo() {
  Vue.use(VueApollo);
}

/**
 * Builds the work items router. Call this in the describe body (not a hook) so the
 * router is registered at the same time as the existing per-spec convention.
 */
export const createWorkItemsListRouter = () =>
  assignRouter(createRouter, {
    fullPath: 'gitlab-org/gitlab',
    routerPath: 'work_items',
  });

/**
 * Mounts the work items list app (which hosts the work item drawer) with the
 * standard provide/inject configuration used across the drawer integration specs.
 */
export function mountWorkItemsListApp({
  router,
  glFeatures = {},
  isSignedIn = true,
  stubs = {},
} = {}) {
  setFeatureFlags(glFeatures);

  fullMount(WorkItemsRoot, {
    router,
    stubs,
    propsData: {
      rootPageFullPath: 'gitlab-org/gitlab',
    },
    apolloProvider,
    provide: {
      isGroup: false,
      fullPath: 'gitlab-org/gitlab',
      groupPath: 'gitlab-org',
      workItemType: 'Issue',
      isSignedIn,
      initialSort: 'created_desc',
      isServiceDeskSupported: false,
    },
  });
}

/**
 * Registers the beforeAll/beforeEach hooks shared by the drawer integration specs:
 * creates the drawer portal, resets gon, and resets the Apollo cache.
 */
export function setupWorkItemsDrawerHooks() {
  beforeAll(() => {
    workItemsHelpers.createPortalElement();
  });

  beforeEach(async () => {
    window.gon = { ...window.gon, api_version: 'v4' };
    await apolloProvider.defaultClient.cache.reset();
  });
}

/**
 * Runs a drawer mutation interaction and asserts it updates the Apollo cache in place
 * without refetching forbidden queries (the most common cache-miss regression).
 *
 * @param {Object} options
 * @param {Object} options.router - Router from createWorkItemsListRouter().
 * @param {string} options.description - The `it` description.
 * @param {Function} [options.open] - async () => void. Runs from `setupBeforeEach` after the
 *   list mounts, to open the view the mutation runs in.
 * @param {Function} options.perform - async () => baselineSnapshot. Performs the
 *   interaction, waits for the UI to settle, and returns the snapshotRequests()
 *   baseline captured just before the mutation fires.
 * @param {Array<string>} options.expectOps - Operations that MUST fire.
 * @param {Array<string|RegExp>} options.forbidOps - Operations that must NOT fire.
 */
export function describeNoRefetchOnMutation({
  router,
  description,
  open,
  perform,
  expectOps,
  forbidOps,
}) {
  describe('with the work items list mounted', () => {
    setupBeforeEach(async () => {
      mountWorkItemsListApp({ router });
      await waitForElement(workItemsHelpers.findIssueToEdit);
      await open?.();
    });

    it(description, async () => {
      const baseline = await perform();

      // The UI settles before the mutation request is recorded, so wait for the
      // expected operations first and then give a cache-miss-triggered refetch one
      // turn of the task queue to be issued. Asserting `forbidOps` any earlier
      // passes while that refetch is still pending.
      await waitForAssertion(() => {
        expectGraphQLCalls(baseline, { expect: expectOps, forbid: [] });
      });
      await new Promise((resolve) => {
        setTimeout(resolve, 0);
      });

      expectGraphQLCalls(baseline, { expect: expectOps, forbid: forbidOps });
    });
  });
}

/**
 * Full work item list refetches.
 *
 * These are the most important operations to guard against: a mutation on a
 * single work item must NOT trigger a re-fetch of the entire list. The cache
 * should be updated in place instead.
 */
export const FORBIDDEN_LIST_REFETCHES = [
  'getWorkItemsFullEE',
  'getWorkItemsFull',
  'getWorkItemsSlimEE',
  'getWorkItemsSlim',
  'getWorkItemsRestEE',
  'getWorkItemsRest',
];

/**
 * @param {Object} options
 * @param {Function} options.mountList - async () => void. Mounts the list and waits for it.
 *   Each block boots from it in `setupBeforeEach`.
 */
export function describeDrawerInteractions({ mountList }) {
  const openDrawer = async () => {
    await mountList();
    await workItemsHelpers.selectIssue();
    await waitForElement(workItemsHelpers.findActionsDropdown);
  };

  const openWidget = (finder) => async () => {
    await openDrawer();
    await workItemsHelpers.startEditing(finder);
  };

  describe('when navigating to a work item', () => {
    setupBeforeEach(mountList);

    beforeEach(async () => {
      await workItemsHelpers.selectIssue();
    });

    it('opens the work item detail in the drawer', async () => {
      await testHelpers.waitForElement(workItemsHelpers.findWorkItemDetail);
    });
  });

  describe('when clicking the same issue again', () => {
    setupBeforeEach(mountList);

    beforeEach(async () => {
      await workItemsHelpers.selectIssue();
      workItemsHelpers.clickIssue();
    });

    it('closes the drawer', async () => {
      await testHelpers.waitForElementToBeNull(workItemsHelpers.findWorkItemDetail);
    });
  });

  describe('when user adds a comment from the drawer', () => {
    // NOTE: A cache-integrity assertion (creating a comment must not refetch the
    // work item list) is intentionally omitted here because it currently fails
    // under Vue 3 - creating a comment refetches the list via cache.modify on
    // userDiscussionsCount. Tracked in:
    // https://gitlab.com/gitlab-org/gitlab/-/work_items/603641
    // Once fixed, re-add the `expectGraphQLCalls` assertion (see the issue).
    const findTextarea = () =>
      document.getElementById('contextual-panel-portal')?.querySelector('textarea');

    setupBeforeEach(async () => {
      await mountList();
      await workItemsHelpers.selectIssue();
      await waitForElement(findTextarea);
    });

    it('updates comment count', async () => {
      await testHelpers.waitAndSetValue(findTextarea, 'Test comment from drawer');

      await testHelpers.waitAndClick(workItemsHelpers.findConfirmButton);

      await testHelpers.waitForAssertion(() => {
        expect(testHelpers.getText(workItemsHelpers.findIssuableComments())).toContain('1');
      });
    });
  });

  describe('when the work item has no dates', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeatures).noDates();
      await mountList();
      await workItemsHelpers.selectIssue();
    });

    it('shows None for both start and due date', async () => {
      await testHelpers.waitForAssertion(() => {
        expect(testHelpers.getText(workItemsHelpers.findStartDateValue())).toBe('None');
        expect(testHelpers.getText(workItemsHelpers.findDueDateValue())).toBe('None');
      });
    });
  });

  describe('with selected issue', () => {
    describe('when title is edited in the drawer', () => {
      const newTitle = 'New title';

      setupBeforeEach(async () => {
        await openDrawer();
        await testHelpers.waitAndClick(workItemsHelpers.findEditFormButton);
        await waitForElement(workItemsHelpers.findTitleInput);
      });

      it('shows the current title in the list', () => {
        expect(testHelpers.getText(workItemsHelpers.findIssuableTitleLink())).not.toBe(newTitle);
      });

      describe('when the new title is saved', () => {
        beforeEach(async () => {
          await testHelpers.waitAndSetValue(workItemsHelpers.findTitleInput, newTitle);

          workItemsHelpers
            .findDescriptionWrapper()
            .querySelector('form')
            .dispatchEvent(new Event('submit', { bubbles: true }));
        });

        it('updates work item title in the list', async () => {
          await testHelpers.waitForElementToBeNull(workItemsHelpers.findTitleInput);
          await testHelpers.waitForAssertion(() => {
            expect(testHelpers.getText(workItemsHelpers.findWorkItemTitle())).toBe(newTitle);
          });
          await testHelpers.waitForAssertion(() => {
            expect(testHelpers.getText(workItemsHelpers.findIssuableTitleLink())).toBe(newTitle);
          });
        });
      });
    });

    describe('when assignee is changed in the drawer', () => {
      setupBeforeEach(openWidget(workItemsHelpers.findAssigneesWidget));

      it('updates assignee in the list without refetching', async () => {
        await testHelpers.waitAndClick(workItemsHelpers.findUserListboxItem);
        await testHelpers.waitForAssertion(() => {
          expect(workItemsHelpers.findUserListboxItem().getAttribute('aria-selected')).toBe('true');
        });

        const baseline = snapshotRequests();

        workItemsHelpers.closeListbox(workItemsHelpers.findAssigneesWidget);

        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findAssigneesWidget())).toContain(
            workItemsHelpers.firstUser.name,
          );
          // The row lists every assignee, so look for the picked one among them.
          expect(
            workItemsHelpers.findAssigneeLinks().map((link) => link.getAttribute('href')),
          ).toContain(workItemsHelpers.firstUser.webPath);

          // Updating the assignee must update the cache in place and NOT trigger
          // a refetch of the whole work item list.
          expectGraphQLCalls(baseline, {
            expect: ['workItemUpdate'],
            forbid: FORBIDDEN_LIST_REFETCHES,
          });
        });
      });
    });

    describe('when the assignee is cleared in the drawer', () => {
      setupBeforeEach(openWidget(workItemsHelpers.findAssigneesWidget));

      it('unassigns the user', async () => {
        await testHelpers.waitAndClick(workItemsHelpers.findUserListboxItem);
        workItemsHelpers.closeListbox(workItemsHelpers.findAssigneesWidget);

        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findAssigneesWidget())).toContain(
            workItemsHelpers.firstUser.name,
          );
        });

        await workItemsHelpers.startEditing(workItemsHelpers.findAssigneesWidget);
        await testHelpers.waitAndClick(
          workItemsHelpers.findClearButton(workItemsHelpers.findAssigneesWidget),
        );

        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findAssigneesWidget())).not.toContain(
            workItemsHelpers.firstUser.name,
          );
          expect(testHelpers.getText(workItemsHelpers.findAssigneesWidget())).toContain('None');
        });
      });
    });

    describe('when a label is added in the drawer', () => {
      setupBeforeEach(openWidget(workItemsHelpers.findLabelsWidget));

      it('updates labels in the list', async () => {
        await testHelpers.waitAndClick(workItemsHelpers.findLabelListboxItem);
        await testHelpers.waitForAssertion(() => {
          expect(workItemsHelpers.findLabelListboxItem().getAttribute('aria-selected')).toBe(
            'true',
          );
        });

        workItemsHelpers.closeListbox(workItemsHelpers.findLabelsWidget);

        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findLabelsWidget())).toContain(
            workItemsHelpers.firstLabel.title,
          );
          expect(testHelpers.getText(workItemsHelpers.findIssueToEdit())).toContain(
            workItemsHelpers.firstLabel.title,
          );
        });
      });
    });

    describe('with the drawer open on a work item that is not confidential', () => {
      const toggleConfidentiality = async () => {
        const actionsButton = await testHelpers.waitForElement(
          workItemsHelpers.findActionsDropdown,
        );
        actionsButton.click();
        const confidentialityAction = await testHelpers.waitForElement(
          workItemsHelpers.findConfidentialityAction,
        );
        confidentialityAction.querySelector('button').click();
      };

      setupBeforeEach(openDrawer);

      it('shows no confidential badge or icon', () => {
        expect(workItemsHelpers.findConfidentialBadge()).toBe(null);
        expect(workItemsHelpers.findConfidentialIcon()).toBe(null);
      });

      describe('when confidentiality is turned on', () => {
        beforeEach(toggleConfidentiality);

        it('shows the confidential icon on the list', async () => {
          await testHelpers.waitForElement(workItemsHelpers.findConfidentialIcon);
        });

        it('badges the work item', async () => {
          await testHelpers.waitForElement(workItemsHelpers.findConfidentialBadge);
        });

        describe('when confidentiality is turned off again', () => {
          beforeEach(async () => {
            await testHelpers.waitForElement(workItemsHelpers.findConfidentialBadge);
            await toggleConfidentiality();
          });

          it('removes the badge and the list icon', async () => {
            await testHelpers.waitForElementToBeNull(workItemsHelpers.findConfidentialBadge);
            await testHelpers.waitForElementToBeNull(workItemsHelpers.findConfidentialIcon);
          });
        });
      });
    });

    describe('when the work item is closed from the drawer', () => {
      setupBeforeEach(openDrawer);

      beforeEach(async () => {
        const actionsButton = await testHelpers.waitForElement(
          workItemsHelpers.findActionsDropdown,
        );
        actionsButton.click();

        const closeItem = await testHelpers.waitForElement(
          workItemsHelpers.findCloseWorkItemAction,
        );
        closeItem.click();
      });

      it('shows the closed state and offers to reopen', async () => {
        // The dropdown stays open (`auto-close="false"`), so the same menu is asserted
        // against: its action flips from Close to Reopen once the state changes.
        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findWorkItemDetail())).toContain('Closed');
          expect(workItemsHelpers.findReopenWorkItemAction()).not.toBe(null);
          expect(workItemsHelpers.findCloseWorkItemAction()).toBe(null);
        });
      });
    });

    describe('when milestone is changed in the drawer', () => {
      setupBeforeEach(openWidget(workItemsHelpers.findMilestoneWidget));

      beforeEach(async () => {
        await testHelpers.waitAndClick(workItemsHelpers.findMilestoneListboxItem);
      });

      it('updates milestone in the list', async () => {
        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findMilestoneWidget())).toContain(
            workItemsHelpers.firstMilestone.title,
          );
          expect(testHelpers.getText(workItemsHelpers.findIssueToEdit())).toContain(
            workItemsHelpers.firstMilestone.title,
          );
        });
      });
    });

    describe('when milestones are searched in the drawer', () => {
      setupBeforeEach(openWidget(workItemsHelpers.findMilestoneWidget));

      it('sends the typed title to the query', async () => {
        const findSearch = () =>
          document
            .getElementById('contextual-panel-portal')
            .querySelector('input[placeholder="Search"]');
        await testHelpers.waitAndSetValue(findSearch, workItemsHelpers.firstMilestone.title);

        await testHelpers.waitForAssertion(() => {
          expect(lastRequestVariables('projectMilestones')).toMatchObject({
            title: workItemsHelpers.firstMilestone.title,
          });
        });
      });
    });

    describe('when the milestone is removed in the drawer', () => {
      setupBeforeEach(openWidget(workItemsHelpers.findMilestoneWidget));

      it('clears the milestone on the item and in the list', async () => {
        await testHelpers.waitAndClick(workItemsHelpers.findMilestoneListboxItem);

        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findMilestoneWidget())).toContain(
            workItemsHelpers.firstMilestone.title,
          );
        });

        await workItemsHelpers.startEditing(workItemsHelpers.findMilestoneWidget);
        await testHelpers.waitAndClick(
          workItemsHelpers.findClearButton(workItemsHelpers.findMilestoneWidget),
        );

        await testHelpers.waitForAssertion(() => {
          const widgetText = testHelpers.getText(workItemsHelpers.findMilestoneWidget());
          expect(widgetText).not.toContain(workItemsHelpers.firstMilestone.title);
          expect(widgetText).toContain('None');
          expect(testHelpers.getText(workItemsHelpers.findIssueToEdit())).not.toContain(
            workItemsHelpers.firstMilestone.title,
          );
        });
      });
    });

    describe('with the drawer open on a subscribed work item', () => {
      const expectSubscribed = (subscribed) =>
        testHelpers.waitForAssertion(() => {
          expect(workItemsHelpers.findSubscribeButton().dataset.subscribed).toBe(
            String(subscribed),
          );
        });

      setupBeforeEach(async () => {
        await openDrawer();
        await testHelpers.waitForElement(workItemsHelpers.findSubscribeButton);
      });

      it('shows notifications as on', async () => {
        await expectSubscribed(true);
      });

      describe('when notifications are turned off', () => {
        beforeEach(async () => {
          await expectSubscribed(true);
          await testHelpers.waitAndClick(workItemsHelpers.findSubscribeButton);
        });

        it('shows notifications as off and confirms it', async () => {
          await testHelpers.waitForAssertion(() => {
            expect(workItemsHelpers.findSubscribeButton().dataset.subscribed).toBe('false');
            expect(document.body.textContent).toContain('Notifications turned off.');
          });
        });

        describe('when notifications are turned on again', () => {
          beforeEach(async () => {
            await expectSubscribed(false);
            await testHelpers.waitAndClick(workItemsHelpers.findSubscribeButton);
          });

          it('shows notifications as on and confirms it', async () => {
            await testHelpers.waitForAssertion(() => {
              expect(workItemsHelpers.findSubscribeButton().dataset.subscribed).toBe('true');
              expect(document.body.textContent).toContain('Notifications turned on.');
            });
          });
        });
      });
    });

    const findStartInput = () =>
      document.getElementById('contextual-panel-portal').querySelector('#start-date-input');
    const findDueInput = () =>
      document.getElementById('contextual-panel-portal').querySelector('#due-date-input');
    // A same-month range collapses to "Nov 5 – 20, 2026", so build the row text the same way.
    // `formatRange` puts thin spaces around the dash, and `getText` makes them plain spaces.
    const rowDates = (start, due) => humanTimeframe(start, due).replace(/\s+/g, ' ');

    const openDateEditor = async () => {
      const datesWidget = await testHelpers.waitForElement(workItemsHelpers.findDatesWidget);
      testHelpers.within(datesWidget).queryByTestId('edit-button').click();
    };

    describe('when the date editor is opened', () => {
      setupBeforeEach(openDrawer);

      it('reveals both date pickers', async () => {
        await openDateEditor();

        await testHelpers.waitForAssertion(() => {
          expect(findStartInput()).not.toBe(null);
          expect(findDueInput()).not.toBe(null);
        });
      });
    });

    describe('when dates are changed in the drawer', () => {
      setupBeforeEach(openDrawer);

      // Start goes in first: the widget clamps each date against the other as it is typed.
      const applyDates = async ({ start, due }) => {
        await openDateEditor();
        await testHelpers.waitAndSetValue(findStartInput, start, 'change');
        await testHelpers.waitAndSetValue(findDueInput, due, 'change');
        await testHelpers.waitAndClick(workItemsHelpers.findApplyButton);
      };

      describe('when the due date is after the start date', () => {
        beforeEach(async () => {
          await applyDates({ start: '2020-12-01', due: '2020-12-02' });
        });

        it('shows both dates in the user preferred format', async () => {
          await testHelpers.waitForAssertion(() => {
            expect(testHelpers.getText(workItemsHelpers.findStartDateValue())).toBe('Dec 1, 2020');
            expect(testHelpers.getText(workItemsHelpers.findDueDateValue())).toBe('Dec 2, 2020');
          });
        });

        it('shows the new dates on the list row', async () => {
          await testHelpers.waitForAssertion(() => {
            expect(testHelpers.getText(workItemsHelpers.findIssuableDueDate())).toContain(
              rowDates(newDate('2020-12-01'), newDate('2020-12-02')),
            );
          });
        });
      });

      describe('when the due date is earlier than the start date', () => {
        beforeEach(async () => {
          await applyDates({ start: '2020-12-03', due: '2020-12-01' });
        });

        it('falls back to the start date', async () => {
          await testHelpers.waitForAssertion(() => {
            expect(testHelpers.getText(workItemsHelpers.findStartDateValue())).toBe('Dec 3, 2020');
            expect(testHelpers.getText(workItemsHelpers.findDueDateValue())).toBe('Dec 3, 2020');
          });
        });
      });
    });

    describe('when the work item has a due date', () => {
      setupBeforeEach(openDrawer);

      const { startDate, dueDate } =
        namespaceWorkItemFeaturesFixture.data.namespace.workItem.features.startAndDueDate;
      const SEEDED_DUE_DATE = newDate(dueDate).toLocaleDateString('en-US', {
        month: 'short',
        day: 'numeric',
      });
      const SEEDED_ROW_DATES = rowDates(newDate(startDate), newDate(dueDate));
      const findClearDueDateButton = () =>
        document
          .getElementById('contextual-panel-portal')
          .querySelector('[data-testid="due-date-picker"] [data-testid="clear-button"]');

      it('shows the due date on the item and in the list', async () => {
        await testHelpers.waitForAssertion(() => {
          expect(testHelpers.getText(workItemsHelpers.findDueDateValue())).toContain(
            SEEDED_DUE_DATE,
          );
          expect(testHelpers.getText(workItemsHelpers.findIssuableDueDate())).toContain(
            SEEDED_ROW_DATES,
          );
        });
      });

      describe('when the due date is cleared in the drawer', () => {
        beforeEach(async () => {
          await openDateEditor();
          await testHelpers.waitAndClick(findClearDueDateButton);
          await testHelpers.waitAndClick(workItemsHelpers.findApplyButton);
        });

        it('sends no due date and removes it from the item and the list', async () => {
          await testHelpers.waitForAssertion(() => {
            expect(
              lastRequestVariables('workItemUpdate').input.startAndDueDateWidget,
            ).toMatchObject({ dueDate: null });
            expect(testHelpers.getText(workItemsHelpers.findDueDateValue())).toBe('None');
            // The start date stays, so the row keeps its dates badge without the due date.
            expect(testHelpers.getText(workItemsHelpers.findIssuableDueDate())).toContain(
              rowDates(newDate(startDate), null),
            );
          });
        });
      });
    });
  });
}
