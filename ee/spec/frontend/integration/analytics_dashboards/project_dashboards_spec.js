import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  getText,
  screen,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { projectUsageOverview as usageOverviewVariants } from './fixture_variants';
import {
  PAGES,
  findDashboard,
  findDashboardListItems,
  findPanel,
  findWithinPanel,
  mountProjectAnalyticsDashboards,
} from './project_test_setup';

const NO_RESULTS = 'No results match your query or filter.';

const USAGE_PANELS = [
  'namespace-metadata',
  'issues-count',
  'merge-requests-count',
  'pipelines-count',
];
const DORA_STATS = [
  {
    testId: 'deployment-frequency-average',
    title: 'Deployment frequency average',
    value: '0 /day',
  },
  { testId: 'change-failure-rate', title: 'Change failure rate', value: '0.0 %' },
  {
    testId: 'time-to-restore-service-median',
    title: 'Time to restore service median',
    value: '0.0 days',
  },
  {
    testId: 'lead-time-for-changes-median',
    title: 'Lead time for changes median',
    value: '0.0 days',
  },
];
const DORA_CHARTS = [
  { testId: 'deployment-frequency-over-time', title: 'Deployment frequency over time' },
  { testId: 'change-failure-rate-over-time', title: 'Change failure rate over time' },
  { testId: 'time-to-restore-service-over-time', title: 'Time to restore service over time' },
  { testId: 'lead-time-for-changes-over-time', title: 'Lead time for changes over time' },
];

const findAggregationWarning = () =>
  screen.queryByTestId('vsd-background-aggregation-disabled-warning');
const panelText = (testId) => getText(findPanel(testId));
const statValue = (testId) =>
  ['displayValue', 'unit']
    .map((innerTestId) => findWithinPanel(testId, innerTestId))
    .filter(Boolean)
    .map((element) => getText(element))
    .join(' ');
const waitForPanelsToLoad = (testIds) =>
  waitForAssertion(() =>
    testIds.forEach((testId) => expect(findWithinPanel(testId, 'panel-title-text')).not.toBe(null)),
  );

describe('Project analytics dashboards', () => {
  describe('dashboard list', () => {
    setupBeforeEach(async () => {
      mountProjectAnalyticsDashboards();
      await waitForElement(() => findDashboardListItems()[0] ?? null);
    });

    it('shows the dashboards list', () => {
      expect(getText(screen.queryByTestId('page-heading'))).toBe('Analytics dashboards');
    });

    it('lists the value stream dashboard first, created by GitLab', () => {
      const [vsd] = findDashboardListItems();

      expect(getText(vsd)).toContain('Value stream dashboard');
      expect(within(vsd).queryByTestId('dashboard-by-gitlab')).not.toBe(null);
    });
  });

  describe('value streams dashboard', () => {
    setupBeforeEach(async () => {
      mountProjectAnalyticsDashboards({ slug: 'value_streams_dashboard' });
      await waitForElement(findAggregationWarning);
    });

    it('renders as an analytics dashboard', () => {
      expect(findDashboard()).not.toBe(null);
      expect(findDashboardListItems()).toEqual([]);
      expect(getText(findDashboard())).toContain('Value stream dashboard');
    });

    it('shows that background aggregation is not enabled', () => {
      expect(getText(findAggregationWarning())).toContain('Background aggregation not enabled');
      expect(getText(findAggregationWarning())).toContain(
        'To see usage overview, you must enable background aggregation.',
      );
    });

    it('does not render the DORA performers score panel', () => {
      expect(findPanel('vsd-lifecycle-metrics-table')).not.toBe(null);
      expect(findPanel('dora-performers-score')).toBe(null);
    });
  });

  describe.each`
    description                                       | page                     | variant       | values                         | hasAggregationWarning
    ${'without background aggregation, with data'}    | ${PAGES.default}         | ${'withData'} | ${['1,500', '1,000', '2,000']} | ${true}
    ${'without background aggregation, without data'} | ${PAGES.default}         | ${'base'}     | ${['-', '-', '-']}             | ${true}
    ${'with background aggregation, with data'}       | ${PAGES.withAggregation} | ${'withData'} | ${['1,500', '1,000', '2,000']} | ${false}
    ${'with background aggregation, without data'}    | ${PAGES.withAggregation} | ${'base'}     | ${['0', '0', '0']}             | ${false}
  `('usage overview $description', ({ page, variant, values, hasAggregationWarning }) => {
    setupBeforeEach(async () => {
      setQueryVariant(usageOverviewVariants)[variant]();
      mountProjectAnalyticsDashboards({ page, slug: 'value_streams_dashboard' });
      await waitForPanelsToLoad(USAGE_PANELS);
    });

    it('shows the background aggregation warning only when aggregation is disabled', () => {
      expect(Boolean(findAggregationWarning())).toBe(hasAggregationWarning);
    });

    it('renders the namespace metadata panel', () => {
      expect(panelText('namespace-metadata')).toContain(
        'Usage overview for the vsd project project',
      );
    });

    it.each`
      testId                    | name                | index
      ${'issues-count'}         | ${'Issues'}         | ${0}
      ${'merge-requests-count'} | ${'Merge requests'} | ${1}
      ${'pipelines-count'}      | ${'Pipelines'}      | ${2}
    `('renders the $name count', ({ testId, name, index }) => {
      expect(panelText(testId)).toContain(name);
      expect(statValue(testId)).toBe(values[index]);
    });
  });

  describe('DORA metrics dashboard without data', () => {
    setupBeforeEach(async () => {
      mountProjectAnalyticsDashboards({ slug: 'dora_metrics' });
      await waitForPanelsToLoad([...DORA_STATS, ...DORA_CHARTS].map(({ testId }) => testId));
    });

    it('renders as an analytics dashboard', () => {
      expect(findDashboardListItems()).toEqual([]);
      expect(getText(findDashboard())).toContain('DORA metrics analytics');
      expect(getText(findDashboard())).toContain(
        'View current DORA metric performance and historical trends to analyze DevOps efficiency over time.',
      );
      expect(getText(screen.queryByTestId('dashboard-filters-date-range'))).toContain(
        'Last 180 days',
      );
    });

    it.each(DORA_STATS)('renders $title with zero values', ({ testId, title, value }) => {
      expect(panelText(testId)).toContain(title);
      expect(panelText(testId)).toContain('Last 180 days');
      expect(statValue(testId)).toBe(value);
    });

    it.each(DORA_CHARTS)('renders $title with an empty state', ({ testId, title }) => {
      expect(panelText(testId)).toContain(title);
      expect(panelText(testId)).toContain(NO_RESULTS);
    });
  });

  describe('merge request analytics dashboard without data', () => {
    setupBeforeEach(async () => {
      mountProjectAnalyticsDashboards({ slug: 'merge_request_analytics' });
      await waitForPanelsToLoad([
        'mean-time-to-merge',
        'merge-requests-over-time',
        'merge-requests-throughput-table',
      ]);
    });

    it('renders as an analytics dashboard', () => {
      expect(findDashboardListItems()).toEqual([]);
      expect(getText(findDashboard())).toContain('Merge request analytics');
      expect(getText(findDashboard())).toContain(
        'Get insights into your merge request lifecycle and view trends over time.',
      );
      expect(screen.queryByTestId('dashboard-filters-date-range')).not.toBe(null);
      expect(screen.queryByTestId('dashboard-filters-filtered-search')).not.toBe(null);
    });

    it('renders no mean time to merge', () => {
      expect(panelText('mean-time-to-merge')).toContain('Mean time to merge');
      expect(statValue('mean-time-to-merge')).toBe('- days');
    });

    it('renders the throughput panel with an empty state', () => {
      expect(panelText('merge-requests-over-time')).toContain('Throughput');
      expect(panelText('merge-requests-over-time')).toContain(NO_RESULTS);
    });

    it('renders the merge requests panel with an empty state', () => {
      expect(panelText('merge-requests-throughput-table')).toContain('Merge Requests');
      expect(panelText('merge-requests-throughput-table')).toContain(NO_RESULTS);
    });
  });
});
