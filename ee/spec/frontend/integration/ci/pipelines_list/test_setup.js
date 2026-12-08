import pipelinesListPage from 'test_fixtures/ci/pipelines_list/integration/pipelines_list.html';
import jenkinsPipelinesListPage from 'test_fixtures/ci/pipelines_list/integration/pipelines_list_jenkins.html';
import setWindowLocation from 'helpers/set_window_location_helper';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import {
  createPaneledPage,
  findButtonByText,
  getText,
  recordedDataset,
  registerBootstrappedApp,
  screen,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { initPipelinesIndex } from '~/ci/pipeline_details/pipelines_index';

const APP_SELECTOR = '#pipelines-list-vue';
const PAGE_TESTID = 'pipelines-list-page';

const mount = (page) => {
  const dataset = recordedDataset(page, APP_SELECTOR);
  setWindowLocation(`/${dataset.fullPath}/-/pipelines`);

  const pageEl = createPaneledPage(PAGE_TESTID, `<div id="${APP_SELECTOR.slice(1)}"></div>`);
  Object.assign(pageEl.querySelector(APP_SELECTOR).dataset, dataset);

  return registerBootstrappedApp(initPipelinesIndex(APP_SELECTOR));
};

export const mountPipelinesList = () => mount(pipelinesListPage);

export const mountJenkinsPipelinesList = () => mount(jenkinsPipelinesListPage);

export const findPipelineRows = () => screen.queryAllByTestId('pipeline-table-row');

export const findPipelineRow = (pipeline) =>
  findPipelineRows().find(
    (row) =>
      getText(within(row).queryByTestId('pipeline-url-link')).split(' ')[0] ===
      `#${getIdFromGraphQLId(pipeline.id)}`,
  ) ?? null;

export const findRowStatus = (row) => within(row).queryByTestId('ci-icon-text');

export const findRowMergeRequestLink = (row) => within(row).queryByTestId('merge-request-ref');

export const findRowRefLink = (row) => within(row).queryByTestId('commit-ref-name');

export const findRowIdentifierLink = (row) => within(row).queryByTestId('pipeline-identifier-link');

export const findRowDetachedBadge = (row) => within(row).queryByTestId('pipeline-url-detached');

export const findRowYamlBadge = (row) => within(row).queryByTestId('pipeline-url-yaml');

export const findRowFailureBadge = (row) => within(row).queryByTestId('pipeline-url-failure');

export const findRowStageToggles = (row) =>
  within(row).queryAllByTestId('pipeline-mini-graph-dropdown-toggle');

export const findStageJobName = (row) => within(row).queryByTestId('job-name');

export const findStageJobLink = (row, name) =>
  within(row).queryByRole('link', { name: new RegExp(name) });

export const findRowCancelButton = (row) => within(row).queryByTestId('pipelines-cancel-button');

export const findRowRetryButton = (row) => within(row).queryByTestId('pipelines-retry-button');

// BModal swallows clicks until it adds `show`, so only return the modal once it is there.
export const findStopModal = () =>
  screen.queryByTestId('pipeline-stop-modal')?.querySelector('.modal.show') ?? null;

export const findStopModalConfirmButton = () => {
  const modal = findStopModal();

  return modal ? findButtonByText('Stop pipeline', modal) : null;
};

export const findNextButton = () => screen.queryByTestId('nextButton');

export const findMoreActionsButton = () => {
  const dropdown = screen.queryByTestId('pipelines-more-actions-dropdown');

  return dropdown ? within(dropdown).queryByTestId('base-dropdown-toggle') : null;
};

export const findClearRunnerCachesButton = () => screen.queryByTestId('clear-cache-button');

// `createAlert` renders into the `.flash-container` the harness provides.
export const findAlerts = () =>
  [...document.querySelectorAll('.flash-container .gl-alert')].map((alert) =>
    getText(alert.querySelector('.gl-alert-body')),
  );

export const findJenkinsCard = () => screen.queryByTestId('jenkins-migration-card');

export const findCiTemplates = () => screen.queryAllByTestId('template-name');
