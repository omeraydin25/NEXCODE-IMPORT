import {
  capturedRequests,
  expectGraphQLCalls,
  snapshotRequests,
} from 'ee_jest/integration/core/operation_helpers';
import {
  getText,
  screen,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import stageRecordsVariants from './fixture_variants/stage_records';
import { groupValueStream } from './handlers';
import { mountValueStreamAnalytics, PAGES } from './test_setup';

const STAGE_TITLES = ['Overview', 'Issue', 'Code', 'Milestone Plan'];
const SUB_GROUP_STAGE_TITLES = ['Overview', 'Issue', 'Code', 'Sub group plan'];

const findPathNavigation = () => screen.queryByTestId('vsa-path-navigation');
const findPathButtons = () => [
  ...(findPathNavigation()?.querySelectorAll('.gl-path-button') ?? []),
];
const stageTitle = (button) =>
  [...button.childNodes]
    .filter((node) => node.nodeType === Node.TEXT_NODE)
    .map((node) => node.textContent)
    .join('')
    .trim();
const findStageTitles = () => findPathButtons().map((button) => stageTitle(button));
const findPathButton = (title) =>
  findPathButtons().find((button) => stageTitle(button) === title) ?? null;
const findStageMedians = () =>
  findPathButtons()
    .slice(1)
    .map((button) => getText(button.querySelector('span')));
const findProjectsFilter = () => {
  const container = screen.queryByTestId('vsa-filter-dropdowns-container');
  return container?.querySelector('.js-projects-dropdown-filter') ?? null;
};
const findProjectsToggle = () => {
  const filter = findProjectsFilter();
  return filter ? within(filter).queryByTestId('base-dropdown-toggle') : null;
};
const findDateRangeOption = (value) => screen.queryByTestId(`listbox-item-${value}`);
const findDateRangeToggle = () => screen.queryByTestId('selected-date-range');
const findDateRangeMenu = () => {
  const dropdown = screen.queryByTestId('vsa-predefined-date-ranges-dropdown');
  return dropdown ? within(dropdown).queryByTestId('base-dropdown-menu') : null;
};
// The custom toggle carries no `aria-expanded`, so this waits for the menu to show instead.
const openDateRangeDropdown = async () => {
  await waitAndClick(findDateRangeToggle);
  await waitForAssertion(() => {
    expect(findDateRangeMenu().classList).toContain('!gl-block');
  });
};
const findDateRangePicker = () => screen.queryByTestId('vsa-date-range-picker');
const findAggregatingWarning = () => screen.queryByTestId('vsa-aggregating-warning');
const findDateInput = (containerTestId) => {
  const container = screen.queryByTestId(containerTestId);
  return container ? within(container).queryByTestId('gl-datepicker-input') : null;
};
const findDashboardLink = () => {
  const container = screen.queryByTestId('vsd-link');
  return container?.querySelector('a') ?? null;
};
const findOverviewChart = () => screen.queryByTestId('vsa-duration-overview-chart');
const findStageChart = () => screen.queryByTestId('vsa-duration-chart');
const findStageTable = () => screen.queryByTestId('vsa-stage-table');
const findStageEvents = () => screen.queryAllByTestId('vsa-stage-event');

const mountAndWaitForStages = async (page) => {
  mountValueStreamAnalytics(page);

  await waitForAssertion(() => {
    expect(findPathButtons()).toHaveLength(STAGE_TITLES.length);
  });
};

const selectStage = async (title) => {
  const baseline = snapshotRequests();
  await waitAndClick(() => findPathButton(title));
  await waitForAssertion(() => {
    expectGraphQLCalls(baseline, { expect: ['stageRecords'], forbid: [] });
  });
};

describe('Group value stream analytics filters and data', () => {
  describe('with a group', () => {
    setupBeforeEach(async () => {
      await mountAndWaitForStages(PAGES.group);
      await waitForElement(findOverviewChart);
      await waitForElement(findDashboardLink);
    });

    it('shows the default list of stages', () => {
      expect(findStageTitles()).toEqual(STAGE_TITLES);
    });

    it('shows a median value for each stage', () => {
      expect(findStageMedians()).toEqual(['-', '-', '-']);
    });

    it('shows the projects filter', () => {
      expect(findProjectsFilter()).not.toBe(null);
    });

    it('shows the filter bar', () => {
      expect(screen.queryByTestId('vsa-filter-bar')).not.toBe(null);
    });

    describe('when the date range dropdown is opened', () => {
      beforeEach(async () => {
        await openDateRangeDropdown();
      });

      it('selects `Last 30 days`', () => {
        expect(findDateRangeOption('last_30_days').getAttribute('aria-selected')).toBe('true');
      });
    });

    it('does not show the date range picker', () => {
      expect(findDateRangePicker()).toBe(null);
    });

    it('shows a link to the group dashboard', () => {
      const link = findDashboardLink();

      expect(getText(link)).toBe('Value stream dashboard (DORA)');
      expect(link.getAttribute('href')).toBe(
        '/groups/vsa-group/-/analytics/dashboards/value_streams_dashboard',
      );
    });

    it('shows the duration overview chart on the overview stage', () => {
      expect(findOverviewChart()).not.toBe(null);
      expect(findStageChart()).toBe(null);
    });

    it('does not show the stage table on the overview stage', () => {
      expect(findStageTable()).toBe(null);
    });

    describe('when a stage is selected', () => {
      beforeEach(async () => {
        await selectStage('Issue');
      });

      it('shows the no data message in the stage chart', async () => {
        const chart = await waitForElement(findStageChart);

        expect(getText(chart)).toContain(
          'No data available Try adjusting the filters, or creating an issue or merge request to collect more data',
        );
      });
    });

    describe('when a stage with an event is selected', () => {
      beforeEach(async () => {
        setQueryVariant(stageRecordsVariants).withEvent();
        await selectStage('Issue');
      });

      it('shows the stage table', async () => {
        await waitForElement(findStageTable);

        expect(findStageEvents()).toHaveLength(1);
      });
    });

    describe('when a predefined date range is selected', () => {
      beforeEach(async () => {
        const baseline = snapshotRequests();
        await openDateRangeDropdown();
        await waitAndClick(() => findDateRangeOption('last_week'));
        await waitForAssertion(() => {
          expectGraphQLCalls(baseline, { expect: ['stageMedian'], forbid: [] });
        });
      });

      it('requests the stage medians for the selected date range', () => {
        expect(capturedRequests.stageMedian.at(-1).params).toMatchObject({
          created_after: '2020-06-29',
          created_before: '2020-07-06',
        });
      });
    });
  });

  describe('with a sub group', () => {
    setupBeforeEach(async () => {
      await mountAndWaitForStages(PAGES.subGroup);
      await waitForElement(findDashboardLink);
    });

    it('shows the stages of the sub group value stream', () => {
      expect(findStageTitles()).toEqual(SUB_GROUP_STAGE_TITLES);
    });

    it('shows a link to the sub group dashboard', () => {
      expect(findDashboardLink().getAttribute('href')).toBe(
        '/groups/vsa-group/vsa-sub-group/-/analytics/dashboards/value_streams_dashboard',
      );
    });
  });

  describe('with a value stream without an aggregation', () => {
    setupBeforeEach(async () => {
      mountValueStreamAnalytics(PAGES.groupWithoutAggregation);

      await waitForElement(findAggregatingWarning);
    });

    it('shows the aggregating status banner', () => {
      expect(getText(findAggregatingWarning())).toContain('Data is collecting and loading.');
      expect(getText(findAggregatingWarning())).toContain(groupValueStream.name);
    });
  });

  describe('with no value streams', () => {
    setupBeforeEach(async () => {
      mountValueStreamAnalytics(PAGES.emptyGroup);

      await waitForElement(() => screen.queryByTestId('vsa-empty-state'));
    });

    it('shows the empty state', () => {
      expect(getText(screen.queryByTestId('vsa-empty-state'))).toContain(
        'Custom value streams to measure your DevSecOps lifecycle',
      );
    });
  });

  describe('with created_after later than created_before', () => {
    setupBeforeEach(async () => {
      mountValueStreamAnalytics(PAGES.groupWithInvalidDates);

      await waitForElement(() => screen.queryByTestId('vsa-empty-state'));
    });

    it('shows the invalid date range message', () => {
      const text = getText(screen.queryByTestId('vsa-empty-state'));

      expect(text).toContain('Value Stream Analytics can help you determine your team’s velocity');
      expect(text).toContain(
        'Filter parameters are not valid. Make sure that the end date is after the start date.',
      );
    });
  });

  describe('with project_ids set', () => {
    setupBeforeEach(async () => {
      await mountAndWaitForStages(PAGES.groupWithProject);
    });

    it('shows the project in the projects dropdown', () => {
      expect(getText(findProjectsToggle())).toContain('Cool fun project');
    });
  });

  describe('with created_before and created_after set', () => {
    setupBeforeEach(async () => {
      await mountAndWaitForStages(PAGES.groupWithCustomDates);
    });

    describe('when the date range dropdown is opened', () => {
      beforeEach(async () => {
        await openDateRangeDropdown();
      });

      it('selects `Custom`', () => {
        expect(findDateRangeOption('custom').getAttribute('aria-selected')).toBe('true');
      });
    });

    it('shows the dates in the date range picker', () => {
      expect(findDateInput('daterange-picker-start-container').value).toBe('2020-05-07');
      expect(findDateInput('daterange-picker-end-container').value).toBe('2020-06-26');
    });
  });
});
