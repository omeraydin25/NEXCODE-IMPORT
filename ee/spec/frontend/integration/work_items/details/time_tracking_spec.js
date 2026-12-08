import updateWorkItemTimeTracking from 'test_fixtures/graphql/work_items/integration/update_work_item_time_tracking.mutation.graphql.json';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { resetTimeTrackingState } from 'ee_jest/integration/work_items/handlers';
import {
  createWorkItemNote,
  workItemTimeTrackingFeatures,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

// The accessibility scan of the modals stays in Capybara, in
// 'work items time tracking accessibility'.
describe('Work item time tracking widget', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  // The handler keeps what the mutations set, so each test starts from the recorded fixture.
  beforeEach(() => {
    resetTimeTrackingState();
  });

  const findTimeTrackingWidget = () => workItemsHelpers.findInDrawer('work-item-time-tracking');
  const expectWidgetText = (...texts) =>
    testHelpers.waitForAssertion(() => {
      const text = testHelpers.getText(findTimeTrackingWidget());
      texts.forEach((expected) => expect(text).toContain(expected));
    });

  describe('when the user edits time tracking in the widget', () => {
    const findInWidget = (testId) => () => {
      const widget = findTimeTrackingWidget();
      return widget ? testHelpers.within(widget).queryByTestId(testId) : null;
    };
    const findAddEstimateButton = findInWidget('add-estimate-button');
    const findSetEstimateButton = findInWidget('set-estimate-button');
    const findAddTimeEntryButton = findInWidget('add-time-entry-button');
    const findViewTimeSpentButton = findInWidget('view-time-spent-button');
    const findProgressBar = () =>
      findTimeTrackingWidget()?.querySelector('[role="progressbar"]') ?? null;

    // The modals render outside the drawer, so they are found from the document. BModal ignores a
    // hide until its `show` class lands (see `waitForModalConfirm`), so a modal counts once shown.
    const findModal = (testId) => () => {
      const modal = testHelpers.screen.queryByTestId(testId);
      const isShown = Boolean(modal?.closest('.modal.show') || modal?.querySelector('.modal.show'));
      return isShown ? modal : null;
    };
    const findEstimateModal = findModal('set-time-estimate-modal');
    const findTimelogModal = findModal('create-timelog-modal');
    const findReportModal = findModal('time-tracking-report-modal');
    const findModalButton = (findModalElement, name) => () => {
      const modal = findModalElement();
      return modal ? testHelpers.within(modal).queryByRole('button', { name }) : null;
    };
    const findTimelogRow = (summary) =>
      findReportModal()
        ? (testHelpers.within(findReportModal()).queryByText(summary)?.closest('tr') ?? null)
        : null;
    const findDeleteTimelogButton = (summary) => () => {
      const row = findTimelogRow(summary);
      return row
        ? testHelpers.within(row).queryByRole('button', { name: 'Delete time spent' })
        : null;
    };

    const addEstimate = async (estimate) => {
      await testHelpers.waitAndClick(findAddEstimateButton);
      await testHelpers.waitAndSetValue(
        () => findEstimateModal()?.querySelector('#time-estimate') ?? null,
        estimate,
      );
      await testHelpers.waitAndClick(findModalButton(findEstimateModal, 'Save'));
      await testHelpers.waitForElement(findSetEstimateButton);
    };

    const addTimeEntry = async (timeSpent, summary = '') => {
      await testHelpers.waitAndClick(findAddTimeEntryButton);
      await testHelpers.waitAndSetValue(
        () => findTimelogModal()?.querySelector('#time-spent') ?? null,
        timeSpent,
      );
      await testHelpers.waitAndSetValue(
        () => findTimelogModal()?.querySelector('#summary') ?? null,
        summary,
      );
      await testHelpers.waitAndClick(findModalButton(findTimelogModal, 'Save'));
      await expectWidgetText('Spent');
    };

    setupBeforeEach(async () => {
      // The modals only close once their enter transition has run, which the stub skips.
      mountWorkItemsListApp({ router, stubs: { transition: false } });

      await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
      await workItemsHelpers.selectIssue();
      await testHelpers.waitForElement(findAddEstimateButton);
    });

    it('adds and removes an estimate', async () => {
      await addEstimate('5d');

      expect(testHelpers.getText(findSetEstimateButton())).toBe('5d');
      expect(testHelpers.getText(findTimeTrackingWidget())).toContain('Estimate 5d');

      await testHelpers.waitAndClick(findSetEstimateButton);
      await testHelpers.waitAndClick(findModalButton(findEstimateModal, 'Remove'));

      await testHelpers.waitForElementToBeNull(findSetEstimateButton);
      expect(findAddEstimateButton()).not.toBe(null);
      expect(testHelpers.getText(findTimeTrackingWidget())).not.toContain('Estimate');
    });

    // The handler records every timelog against the user in the recorded fixture.
    const [{ user: timelogUser }] =
      updateWorkItemTimeTracking.data.workItemUpdate.workItem.features.timeTracking.timelogs.nodes;

    it('adds time entries, lists them in the report and deletes one', async () => {
      await addTimeEntry('1d', 'First summary');
      await addTimeEntry('2d', 'Second summary');

      await testHelpers.waitForAssertion(() => {
        expect(testHelpers.getText(findViewTimeSpentButton())).toBe('3d');
      });

      await testHelpers.waitAndClick(findViewTimeSpentButton);
      await testHelpers.waitForAssertion(() => {
        expect(testHelpers.getText(findReportModal())).toContain('Time tracking report');
        [
          ['First summary', '1d'],
          ['Second summary', '2d'],
        ].forEach(([summary, timeSpent]) => {
          const row = findTimelogRow(summary);
          expect(testHelpers.within(row).queryByText(timeSpent)).not.toBe(null);
          expect(testHelpers.within(row).queryByText(timelogUser.name)).not.toBe(null);
        });
      });

      await testHelpers.waitAndClick(findDeleteTimelogButton('Second summary'));

      await testHelpers.waitForAssertion(() => {
        expect(testHelpers.getText(findViewTimeSpentButton())).toBe('1d');
        expect(testHelpers.getText(findReportModal())).not.toContain('Second summary');
      });
      expect(testHelpers.getText(findReportModal())).toContain('First summary');
    });

    it('shows the time spent against the estimate in the progress bar', async () => {
      await addEstimate('5d');
      await addTimeEntry('1d');

      await testHelpers.waitForAssertion(() => {
        expect(findProgressBar()?.getAttribute('aria-valuenow')).toBe('20');
      });
    });
  });

  // The widget loads through its own query, outside the work item query, so a
  // time-tracking quick action in a comment only shows up through a refetch.
  describe('when a comment applies a quick action', () => {
    const findCommentTextarea = () =>
      document.getElementById('contextual-panel-portal')?.querySelector('textarea') ?? null;

    const postComment = async (body) => {
      await testHelpers.waitAndSetValue(findCommentTextarea, body);
      await testHelpers.waitAndClick(workItemsHelpers.findConfirmButton);
    };

    // The empty state also renders while the query is loading, so boot on logged time
    // and wait for it: each test then asserts text the boot state does not show.
    setupBeforeEach(async () => {
      setQueryVariant(workItemTimeTrackingFeatures).withSpent();
      mountWorkItemsListApp({ router });
      await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
      await workItemsHelpers.selectIssue();
      await expectWidgetText('Spent 16d 1h');
    });

    describe.each`
      quickAction             | variant                   | expectedText
      ${'/estimate 3w 1d 2h'} | ${'withEstimateAndSpent'} | ${'Estimate 16d 2h'}
      ${'/remove_time_spent'} | ${'base'}                 | ${'Add an estimate or time spent'}
    `('when a comment applies $quickAction', ({ quickAction, variant, expectedText }) => {
      beforeEach(async () => {
        setQueryVariant(createWorkItemNote).quickActionApplied();
        setQueryVariant(workItemTimeTrackingFeatures)[variant]();

        await postComment(`Tracking time\n${quickAction}`);
      });

      it('refetches the widget and shows the new values', async () => {
        await expectWidgetText(expectedText);
      });
    });
  });
});
