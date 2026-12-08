import { http, HttpResponse } from 'msw';
import environmentsIndexPage from 'test_fixtures/environments/integration/environments_index.html';
import environmentsIndexReporterPage from 'test_fixtures/environments/integration/environments_index_reporter.html';
import productionPage from 'test_fixtures/environments/integration/environment_production.html';
import firstPage from 'test_fixtures/environments/integration/rest_environments_page_1.json';
import secondPage from 'test_fixtures/environments/integration/rest_environments_page_2.json';
import setWindowLocation from 'helpers/set_window_location_helper';
import { server } from 'ee_jest/integration/server';
import {
  getText,
  recordedDataset,
  registerBootstrappedApp,
  screen,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import initEnvironments from '~/environments';
import { apolloProvider as createApolloProvider } from '~/environments/graphql/client';
import { initHeader, initPage } from '~/environments/mount_show';
import { ENVIRONMENTS_PATH } from './handlers';

const APP_SELECTOR = '#environments-table';
const PER_PAGE = 3;

export const { newEnvironmentPath: NEW_ENVIRONMENT_PATH } = recordedDataset(
  environmentsIndexPage,
  APP_SELECTOR,
);

export function mountEnvironments({ scope, asReporter = false } = {}) {
  const page = asReporter ? environmentsIndexReporterPage : environmentsIndexPage;
  const dataset = recordedDataset(page, APP_SELECTOR);
  setWindowLocation(`/${dataset.projectPath}/-/environments${scope ? `?scope=${scope}` : ''}`);

  const el = document.createElement('div');
  el.id = APP_SELECTOR.slice(1);
  Object.assign(el.dataset, dataset);
  document.body.appendChild(el);

  return registerBootstrappedApp(initEnvironments(el));
}

// The list reads its pagination from headers, which a recorded body does not keep.
export const useTwoPagesOfEnvironments = () => {
  server.use(
    http.get(ENVIRONMENTS_PATH, ({ request }) => {
      const page = Number(new URL(request.url).searchParams.get('page') ?? 1);
      const total = firstPage.environments.length + secondPage.environments.length;

      return HttpResponse.json(page === 2 ? secondPage : firstPage, {
        headers: {
          'X-Page': String(page),
          'X-Per-Page': String(PER_PAGE),
          'X-Total': String(total),
          'X-Total-Pages': String(Math.ceil(total / PER_PAGE)),
          'X-Next-Page': page === 2 ? '' : '2',
          'X-Prev-Page': page === 2 ? '1' : '',
        },
      });
    }),
  );
};

export const findEnvironmentRows = () => screen.queryAllByTestId('environment-item');

export const findEnvironmentLink = (row) => within(row).queryByTestId('environment-name-link');

export const findEnvironmentRow = (name) =>
  findEnvironmentRows().find((row) => getText(findEnvironmentLink(row)) === name) ?? null;

export const findTabs = () => screen.queryAllByRole('tab');

export const findEmptyState = () => screen.queryByTestId('gl-empty-state-content');

export const findNewEnvironmentButton = () => screen.queryByTestId('new-environment-button');

export const findEnableReviewAppButton = () => screen.queryByTestId('enable-review-button');

export const findNewEnvironmentAction = () =>
  screen.queryByRole('link', { name: 'New environment' });

export const findFolderLink = (name) =>
  screen.queryByRole('link', { name: new RegExp(`^${name} \\d+$`) });

export const findDeploymentsEmptyState = (row) =>
  within(row).queryByTestId('deployments-empty-state');

export const findLatestDeployment = (row) => within(row).queryByTestId('latest-deployment-content');

export const findUpcomingDeployment = (row) =>
  within(row).queryByTestId('upcoming-deployment-content');

export const findDeploymentSha = (deployment) =>
  within(deployment).queryByTestId('deployment-commit-sha');

export const findDeploymentCommit = (deployment) =>
  within(deployment).queryByTestId('deployment-commit');

export const findDeploymentTriggerer = (deployment) =>
  within(deployment).queryByTestId('deployment-triggerer');

export const findActionsButton = (row) => within(row).queryByTestId('environment-actions-button');

export const findManualActions = (row) => within(row).queryAllByTestId('manual-action-link');

export const findMoreActionsButton = (row) =>
  within(row).queryByRole('button', { name: 'More actions' });

export const findTerminalButton = (row) => within(row).queryByTestId('environment-terminal-button');

export const findStopButton = (row) => within(row).queryByTestId('stop-environment-button');

// The stop modal renders outside the row, and opens before the environment to stop is set,
// so only return its message once it shows that environment.
export const findStopMessage = (name) => {
  const message = screen.queryByTestId('stop-environment-message');

  return message?.closest('.modal.show') && getText(message).includes(name) ? message : null;
};

export const findExternalUrlButton = (row) =>
  within(row).queryByRole('link', { name: 'Open live environment' });

export const findNextPageButton = () => screen.queryByTestId('gl-pagination-next');

export const findActivePageItem = () =>
  screen
    .queryAllByTestId('gl-pagination-item')
    .find((item) => item.getAttribute('aria-current') === 'page') ?? null;

const DETAILS_SELECTOR = '#environments-detail-view';
const DETAILS_TESTID = 'environment-details-view';
const INITIAL_LOCAL_STATE = createApolloProvider().defaultClient.cache.extract();

export function mountEnvironmentDetails(page = productionPage) {
  // The harness removes the apps' roots, not the wrapper that holds their data.
  screen.queryByTestId(DETAILS_TESTID)?.remove();

  const dataset = recordedDataset(page, DETAILS_SELECTOR);
  setWindowLocation(JSON.parse(dataset.details).base_path);

  const container = document.createElement('div');
  container.id = DETAILS_SELECTOR.slice(1);
  Object.assign(container.dataset, dataset, { testid: DETAILS_TESTID });
  container.innerHTML =
    '<div id="environments-detail-view-header"></div><div id="environment_details_page"></div>';
  document.body.appendChild(container);

  const header = registerBootstrappedApp(initHeader());
  // The page keeps one Apollo client for its lifetime and writes its local state when the
  // module loads. The harness clears that client between tests, so write the state back
  // before the page reads it.
  header.$apolloProvider.defaultClient.cache.restore(INITIAL_LOCAL_STATE);

  return initPage().then(registerBootstrappedApp);
}

export const findAutoStopInfo = () => screen.queryByTestId('auto-stops-at');

export const findHeaderExternalUrlButton = () => screen.queryByTestId('external-url-button');

export const findHeaderStopButton = () => screen.queryByTestId('stop-button');

const findDeploymentHistoryTab = () =>
  screen.queryAllByRole('tab').find((tab) => getText(tab).startsWith('Deployment history')) ?? null;

// Every tab renders its content, so only look in the deployment history panel while it is active.
const findDeploymentHistoryPanel = () => {
  const tab = findDeploymentHistoryTab();

  return tab?.getAttribute('aria-selected') === 'true'
    ? document.getElementById(tab.getAttribute('aria-controls'))
    : null;
};

export const findDeploymentRows = () => {
  const panel = findDeploymentHistoryPanel();

  return panel
    ? within(panel)
        .queryAllByTestId('deployment-id')
        .map((id) => id.closest('tr'))
    : [];
};

export const findDeploymentRow = (iid) =>
  findDeploymentRows().find((row) => getText(within(row).queryByTestId('deployment-id')) === iid) ??
  null;

export const findDeploymentJobLink = (row, name) => within(row).queryByRole('link', { name });

export const findDeploymentCommitSha = (row) => within(row).queryByTestId('commit-sha');

export const findRollbackButton = (row) =>
  within(row).queryByRole('button', { name: /^(Re-deploy to environment|Rollback environment)$/ });

export const findDeploymentHistoryEmptyState = () => {
  const panel = findDeploymentHistoryPanel();

  return panel ? within(panel).queryByTestId('gl-empty-state-content') : null;
};

export const findRollbackItem = (row) => within(row).queryByTestId('environment-rollback-button');

export const findEnvironmentAlert = (row) => within(row).queryByTestId('alert');

export const findEnvironmentAlertLink = (alert) => within(alert).queryByTestId('alert-link');
