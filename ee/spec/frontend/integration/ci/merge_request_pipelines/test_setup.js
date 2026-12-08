import Vue from 'vue';
import VueApollo from 'vue-apollo';
import basePage from 'test_fixtures/ci/merge_request_pipelines/integration/page.html';
import baseWidgetData from 'test_fixtures/ci/merge_request_pipelines/integration/page_widget.json';
import emptyPage from 'test_fixtures/ci/merge_request_pipelines/integration/page_empty.html';
import emptyWidgetData from 'test_fixtures/ci/merge_request_pipelines/integration/page_empty_widget.json';
import mergedResultPage from 'test_fixtures/ci/merge_request_pipelines/integration/page_merged_result.html';
import mergedResultWidgetData from 'test_fixtures/ci/merge_request_pipelines/integration/page_merged_result_widget.json';
import runningPage from 'test_fixtures/ci/merge_request_pipelines/integration/page_running.html';
import runningWidgetData from 'test_fixtures/ci/merge_request_pipelines/integration/page_running_widget.json';
import createDefaultClient from '~/lib/graphql';
import PipelinesTableWrapper from '~/ci/merge_requests/components/pipelines_table_wrapper.vue';
import { activateVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  fullMount,
  recordedDataset,
  screen,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import pipelinesVariants from './fixture_variants/get_merge_request_pipelines';
import downstreamVariants from './fixture_variants/get_pipelines_downstream';
import creationRequestsVariants from './fixture_variants/get_pipeline_creation_requests';

Vue.use(VueApollo);

const PAGES = {
  BASE: { page: basePage, mrWidgetData: baseWidgetData },
  EMPTY: { page: emptyPage, mrWidgetData: emptyWidgetData },
  MERGED_RESULT: { page: mergedResultPage, mrWidgetData: mergedResultWidgetData },
  RUNNING: {
    page: runningPage,
    mrWidgetData: runningWidgetData,
    downstream: 'RUNNING',
    creationRequests: 'RUNNING',
  },
};

// Mirrors mountPipelines in app/assets/javascripts/merge_request_tabs.js.
export function mountMergeRequestPipelinesTab(variant = 'BASE') {
  const { page, mrWidgetData, downstream = 'BASE', creationRequests = 'BASE' } = PAGES[variant];

  activateVariant(pipelinesVariants.query, variant);
  activateVariant(downstreamVariants.query, downstream);
  activateVariant(creationRequestsVariants.query, creationRequests);

  const dataset = recordedDataset(page, '#commit-pipeline-table-view');

  return fullMount(PipelinesTableWrapper, {
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    provide: {
      newPipelinePath: dataset.newPipelinePath,
      graphqlPath: dataset.graphqlPath,
      useFailedJobsWidget: true,
      mergeRequestPath: mrWidgetData.merge_request_path
        ? `${gon.gitlab_url}${mrWidgetData.merge_request_path}`
        : null,
    },
    propsData: {
      canCreatePipelineInTargetProject: Boolean(mrWidgetData.can_create_pipeline_in_target_project),
      sourceProjectFullPath: mrWidgetData.source_project_full_path || '',
      targetProjectFullPath: mrWidgetData.target_project_full_path || '',
      projectId: dataset.projectId,
      mergeRequestId: mrWidgetData.iid,
    },
  });
}

export const findPipelineRows = () => screen.queryAllByTestId('pipeline-table-row');

export const findPipelineRow = () => findPipelineRows()[0] ?? null;

export const findInPipelineRow = (testId) => {
  const row = findPipelineRow();

  return row ? within(row).queryByTestId(testId) : null;
};

export const findDownstreamPipelines = () => findInPipelineRow('pipeline-mini-graph-downstream');

const findStatusIcon = (container, status) =>
  container ? within(container).queryByTestId(`status_${status}_borderless-icon`) : null;

const findStage = (name) => {
  const row = findPipelineRow();

  return row ? within(row).queryByLabelText(`View Stage: ${name}`) : null;
};

export const findStageIcon = (name, status) => findStatusIcon(findStage(name), status);

export const findDownstreamStatusIcon = (status) =>
  findStatusIcon(findDownstreamPipelines(), status);

export const findCreationFailedAlert = () =>
  screen.queryByText('Pipeline creation failed. Please try again.');

export const findRunPipelineButton = () =>
  screen.queryAllByTestId('run-mr-pipeline-button')[0] ?? null;

export const findEmptyState = () => screen.queryByText('There are currently no pipelines.');
