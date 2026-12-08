import { pick } from 'lodash-es';
import buildPassedFixture from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_merge_request_single_pipeline_build_passed.query.graphql.json';
import passedFixture from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_merge_request_single_pipeline_passed.query.graphql.json';
import downstreamPassedFixture from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipelines_downstream_passed.query.graphql.json';
import creationSucceededFixture from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipeline_creation_requests_succeeded.query.graphql.json';
import creationFailedFixture from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipeline_creation_requests_failed_user_initiated.query.graphql.json';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import {
  getText,
  pushSubscriptionData,
  screen,
  waitForAppToSubscribe,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import pipelinesVariants from './fixture_variants/get_merge_request_pipelines';
import {
  findCreationFailedAlert,
  findDownstreamPipelines,
  findEmptyState,
  findInPipelineRow,
  findPipelineRow,
  findPipelineRows,
  findRunPipelineButton,
  findDownstreamStatusIcon,
  findStageIcon,
  mountMergeRequestPipelinesTab,
} from './test_setup';

const [pipeline] = pipelinesVariants.BASE.data.project.mergeRequest.pipelines.nodes;
const [downstreamPassed] =
  downstreamPassedFixture.data.project.mergeRequest.pipelines.nodes[0].downstream.nodes;
const creationSucceeded = creationSucceededFixture.data.project.mergeRequest;
const [newPipelineRequest] = creationSucceeded.pipelineCreationRequests;

const pushPipelineUpdate = (fixture) =>
  pushSubscriptionData('mrPipelineStatusUpdated', {
    ciPipelineStatusUpdated: fixture.data.project.pipeline,
  });

const pushCreationRequests = (fixture) =>
  pushSubscriptionData('ciPipelineCreationRequestsUpdated', {
    ciPipelineCreationRequestsUpdated: fixture.data.project.mergeRequest,
  });

describe('Merge request pipelines tab', () => {
  describe('when the merge request has a branch pipeline', () => {
    setupBeforeEach(async () => {
      mountMergeRequestPipelinesTab();

      await waitForElement(findPipelineRow);
      await waitForElement(findDownstreamPipelines);
    });

    it('shows the pipeline with its status, mini graph and actions', () => {
      expect(getText(findInPipelineRow('ci-icon-text'))).toBe('Passed');
      expect(getText(findInPipelineRow('pipeline-url-link'))).toContain(
        `#${getIdFromGraphQLId(pipeline.id)}`,
      );
      expect(findInPipelineRow('pipeline-mini-graph')).not.toBe(null);
      expect(findInPipelineRow('pipelines-manual-actions-dropdown')).not.toBe(null);
      expect(findInPipelineRow('pipeline-multi-actions-dropdown')).not.toBe(null);
      expect(screen.queryByTestId('failed-jobs-card')).toBe(null);
    });

    it('hides the Run pipeline button', () => {
      expect(findRunPipelineButton()).toBe(null);
    });

    it('shows downstream pipelines and the counter in the mini graph', () => {
      const downstream = findDownstreamPipelines();

      expect(findInPipelineRow('downstream-arrow-icon')).not.toBe(null);
      expect(within(downstream).queryAllByTestId('pipeline-mini-graph-dropdown')).toHaveLength(3);
      expect(getText(within(downstream).queryByTestId('downstream-pipeline-counter'))).toBe('+1');
    });
  });

  describe('when the latest pipeline is a merged results pipeline', () => {
    setupBeforeEach(async () => {
      mountMergeRequestPipelinesTab('MERGED_RESULT');

      await waitForElement(findPipelineRow);
    });

    it('shows the Run pipeline button', () => {
      expect(getText(findRunPipelineButton())).toBe('Run pipeline');
    });
  });

  describe('when the merge request has no pipelines', () => {
    setupBeforeEach(async () => {
      mountMergeRequestPipelinesTab('EMPTY');

      await waitForElement(findEmptyState);
    });

    it('shows the empty state with the Run pipeline button', () => {
      expect(getText(findRunPipelineButton())).toBe('Run pipeline');
    });
  });

  describe('when the latest pipeline is running', () => {
    setupBeforeEach(async () => {
      mountMergeRequestPipelinesTab('RUNNING');

      await waitForElement(findDownstreamPipelines);
      await waitForAppToSubscribe('mrPipelineStatusUpdated');
      await waitForAppToSubscribe('downstreamPipelineStatusUpdated');
      await waitForAppToSubscribe('ciPipelineCreationRequestsUpdated');
    });

    describe('when the pipeline passes', () => {
      beforeEach(() => {
        pushPipelineUpdate(passedFixture);
      });

      it('updates the pipeline status', async () => {
        await waitForAssertion(() => {
          expect(getText(findInPipelineRow('ci-icon-text'))).toBe('Passed');
        });
      });
    });

    describe('when the build stage passes', () => {
      beforeEach(() => {
        pushPipelineUpdate(buildPassedFixture);
      });

      it('advances the stage icons', async () => {
        await waitForElement(() => findStageIcon('build', 'success'));

        expect(findStageIcon('test', 'pending')).not.toBe(null);
      });
    });

    describe('when the downstream pipeline passes', () => {
      beforeEach(() => {
        pushSubscriptionData('downstreamPipelineStatusUpdated', {
          ciPipelineStatusUpdated: pick(downstreamPassed, ['__typename', 'id', 'detailedStatus']),
        });
      });

      it('updates the downstream pipeline status', async () => {
        await waitForElement(() => findDownstreamStatusIcon('success'));
      });
    });

    describe('when a requested pipeline is created', () => {
      beforeEach(() => {
        pushCreationRequests(creationSucceededFixture);
      });

      it('adds the new pipeline row', async () => {
        await waitForAssertion(() => {
          expect(getText(findInPipelineRow('pipeline-url-link'))).toContain(
            `#${getIdFromGraphQLId(newPipelineRequest.pipeline.id)}`,
          );
        });

        expect(findPipelineRows()).toHaveLength(2);
      });
    });

    describe('when a requested pipeline fails to be created', () => {
      beforeEach(() => {
        pushCreationRequests(creationFailedFixture);
      });

      it('shows the failure alert', async () => {
        await waitForElement(findCreationFailedAlert);
      });
    });
  });
});
