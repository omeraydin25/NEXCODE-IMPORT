import { waitFor } from '@testing-library/vue';
import { HttpResponse } from 'msw';
import { server } from 'ee_jest/integration/server';
import { respondToGlqlPanels } from 'ee_jest/integration/analytics_dashboards/handlers';
import { getText, waitForAssertion, within } from 'ee_jest/integration/helpers/test_helpers';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import {
  DAP_IMPACT_SEARCH,
  DAP_IMPACT_SLUG,
  DAP_IMPACT_VIEWS,
  findFailedPanelStates,
  findPanel,
  mountAnalyticsDashboard,
  panelTitles,
  unloadedPanels,
} from './test_setup';

// Tables and bar lists show trends in their own columns, so only stat tiles have a badge.
const trendStatTitles = (viewIndex) =>
  DAP_IMPACT_VIEWS[viewIndex].panels
    .filter(
      (panel) =>
        panel.visualization?.options?.showTrends &&
        /^display: stat$/m.test(panel.visualization.data.query.glql),
    )
    .map(({ title }) => title);

// Opening a view through the URL boots it directly, so each view boots on the setup budget.
const bootView = async (index) => {
  mountAnalyticsDashboard(DAP_IMPACT_SLUG, { search: `${DAP_IMPACT_SEARCH}&view=${index}` });

  await waitFor(() => {
    expect(unloadedPanels(panelTitles(index))).toEqual([]);
  });
};

const expectNoFailedPanels = (titles) =>
  titles.forEach((title) =>
    expect([title, findFailedPanelStates(findPanel(title))]).toEqual([title, []]),
  );

describe('DAP Impact dashboard panels', () => {
  let captureException;

  beforeEach(() => {
    captureException = jest.spyOn(Sentry, 'captureException');
  });

  describe('on the Overview view', () => {
    setupBeforeEach(() => bootView(0));

    // Seeded by ee/spec/frontend/fixtures/analytics_dashboards_integration.rb.
    it.each`
      title                   | value  | trend
      ${'Active projects'}    | ${'2'} | ${'100%'}
      ${'Active users'}       | ${'2'} | ${'100%'}
      ${'Completed sessions'} | ${'2'} | ${'100%'}
      ${'Credits consumed'}   | ${'8'} | ${'700%'}
    `(
      'shows $value for $title, $trend up on the previous period',
      async ({ title, value, trend }) => {
        await waitForAssertion(() => {
          expect(getText(findPanel(title))).toContain(`${value} ${trend} vs prior`);
        });
      },
    );
  });

  describe.each(DAP_IMPACT_VIEWS.map(({ title }, index) => ({ title, index })))(
    'the $title view',
    ({ index }) => {
      setupBeforeEach(() => bootView(index));

      it('compares every trend tile against the previous period', () => {
        trendStatTitles(index).forEach((title) => {
          const badge = within(findPanel(title)).queryByTestId('meta-badge');

          expect([title, badge && getText(badge)]).toEqual([
            title,
            expect.stringMatching(/^(.+ vs prior|New)$/),
          ]);
        });
      });

      it('renders without a failed panel', () => {
        expectNoFailedPanels(panelTitles(index));

        expect(captureException).not.toHaveBeenCalled();
      });
    },
  );

  describe('on the Adoption view', () => {
    const ADOPTION_INDEX = DAP_IMPACT_VIEWS.findIndex(({ title }) => title === 'Adoption');

    setupBeforeEach(() => bootView(ADOPTION_INDEX));

    // The description comes from the dashboard YAML; the fixture has no user who did not return.
    it('shows abandonment as a single stat of users who did not return', () => {
      const panel = findPanel('Abandonment');

      expect(within(panel).queryByTestId('bar-list-chart')).toBeNull();
      expect(getText(panel)).toContain(
        'Users active on one day in the previous period who did not return',
      );
    });

    it('places projects directly under the group in the no-subgroup row', () => {
      const rows = within(findPanel('Group and project comparison'))
        .getAllByRole('row')
        .slice(1)
        .map(getText);

      expect(rows).toEqual([
        expect.stringMatching(/^Not in a subgroup .*DAP Impact group \/ Dap-alpha/),
        expect.stringMatching(/^Not in a subgroup .*DAP Impact group \/ Dap-beta/),
      ]);
    });
  });
});

describe('DAP Impact dashboard panels when queries fail', () => {
  const OVERVIEW_TITLES = panelTitles(0);

  // Booting means the panels that do not fail have finished loading.
  const bootWithFailing = async (failedTitles, response) => {
    server.use(respondToGlqlPanels(failedTitles, response));
    mountAnalyticsDashboard(DAP_IMPACT_SLUG, { search: DAP_IMPACT_SEARCH });

    const otherTitles = OVERVIEW_TITLES.filter((title) => !failedTitles.includes(title));
    await waitFor(() => {
      expect(unloadedPanels(otherTitles)).toEqual([]);
    });
  };

  const expectOnlyFailed = async (failedTitles, state) => {
    const otherTitles = OVERVIEW_TITLES.filter((title) => !failedTitles.includes(title));

    await waitFor(() => {
      failedTitles.forEach((title) =>
        expect([title, findFailedPanelStates(findPanel(title))]).toEqual([title, [state]]),
      );
    });
    expectNoFailedPanels(otherTitles);
  };

  describe('when a panel query fails', () => {
    setupBeforeEach(() =>
      bootWithFailing(['Completed sessions'], () => new HttpResponse(null, { status: 500 })),
    );

    it('shows an error on the failing panel and loads the rest', async () => {
      await expectOnlyFailed(['Completed sessions'], 'error');
    });
  });

  describe('when the user cannot read credits', () => {
    const CREDITS_TITLES = ['Credits consumed', 'Where credits went'];

    setupBeforeEach(() =>
      bootWithFailing(CREDITS_TITLES, () =>
        HttpResponse.json({
          data: null,
          errors: [
            {
              message: 'You are not authorized to read credits',
              extensions: { code: 'AGGREGATION_NOT_AUTHORIZED' },
            },
          ],
        }),
      ),
    );

    it('shows no access on the credits panels', async () => {
      await expectOnlyFailed(CREDITS_TITLES, 'no-access');
    });
  });
});
