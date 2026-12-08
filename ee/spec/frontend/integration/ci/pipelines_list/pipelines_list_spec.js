import newPipelineFixture from 'test_fixtures/graphql/ci/pipelines_list/integration/get_single_pipeline.query.graphql.json';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { PIPELINES_PER_PAGE } from '~/ci/pipelines_page/constants';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  getText,
  pushSubscriptionData,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  waitForAppToSubscribe,
} from 'ee_jest/integration/helpers/test_helpers';
import stageJobsFixture from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipeline_stage_jobs.query.graphql.json';
import pipelinesVariants, { MANY_PAGES_PIPELINES_COUNT } from './fixture_variants/get_pipelines';
import pipelinesByIdsVariants from './fixture_variants/get_pipelines_by_ids';
import pipelinesCountVariants from './fixture_variants/get_all_pipelines_count';
import {
  findAlerts,
  findCiTemplates,
  findClearRunnerCachesButton,
  findJenkinsCard,
  findMoreActionsButton,
  findNextButton,
  findPipelineRow,
  findPipelineRows,
  findRowCancelButton,
  findRowDetachedBadge,
  findRowFailureBadge,
  findRowIdentifierLink,
  findRowMergeRequestLink,
  findRowRefLink,
  findRowRetryButton,
  findRowStageToggles,
  findRowStatus,
  findRowYamlBadge,
  findStageJobLink,
  findStageJobName,
  findStopModal,
  findStopModalConfirmButton,
  mountJenkinsPipelinesList,
  mountPipelinesList,
} from './test_setup';

const pipelineWithStatus = (status) =>
  pipelinesVariants.BASE.data.project.pipelines.nodes.find(
    ({ detailedStatus }) => detailedStatus.text === status,
  );

const variantPipelines = (variant) => variant.data.project.pipelines.nodes;

const pipelineWithEventType = (variant, eventType) =>
  variantPipelines(variant).find(
    ({ mergeRequestEventType }) => mergeRequestEventType === eventType,
  );

const [failedJob] = stageJobsFixture.data.ciPipelineStage.jobs.nodes;
const runningPipeline = pipelineWithStatus('Running');
const failedPipeline = pipelineWithStatus('Failed');
const newPipeline = newPipelineFixture.data.project.pipeline;

// Set the `getPipelinesByIds` variant before the push: the list refetches a listed pipeline during it.
const pushPipelineUpdate = (pipeline) =>
  pushSubscriptionData('pipelineStatusesUpdated', {
    ciPipelineStatusesUpdated: { id: pipeline.id },
  });

const waitForRowStatus = (pipeline, status) =>
  waitForAssertion(() => {
    expect(getText(findRowStatus(findPipelineRow(pipeline)))).toBe(status);
  });

describe('Pipelines list page', () => {
  describe('when the project has pipelines', () => {
    setupBeforeEach(async () => {
      mountPipelinesList();

      await waitForElement(() => findPipelineRow(runningPipeline));
      await waitForAppToSubscribe('pipelineStatusesUpdated');
    });

    it('shows a cancel button for the running pipeline', () => {
      const row = findPipelineRow(runningPipeline);

      expect(getText(findRowStatus(row))).toBe('Running');
      expect(findRowCancelButton(row)).not.toBe(null);
    });

    it('shows a retry button for the failed pipeline', () => {
      const row = findPipelineRow(failedPipeline);

      expect(getText(findRowStatus(row))).toBe('Failed');
      expect(findRowRetryButton(row)).not.toBe(null);
    });

    describe('when the running pipeline is canceled', () => {
      beforeEach(async () => {
        await waitAndClick(() => findRowCancelButton(findPipelineRow(runningPipeline)));
        await waitAndClick(findStopModalConfirmButton);
      });

      it('sends the cancel mutation for that pipeline', async () => {
        await waitForAssertion(() => {
          expect(lastRequestVariables('cancelPipelineMutation')).toEqual({
            id: runningPipeline.id,
          });
        });
      });

      describe('when the server broadcasts the new status', () => {
        beforeEach(() => {
          setQueryVariant(pipelinesByIdsVariants).afterCancel();
          pushPipelineUpdate(runningPipeline);
        });

        it('shows the pipeline as canceled', async () => {
          await waitForRowStatus(runningPipeline, 'Canceled');
          await waitForElement(() => findRowRetryButton(findPipelineRow(runningPipeline)));

          expect(findRowCancelButton(findPipelineRow(runningPipeline))).toBe(null);
        });
      });

      describe('when the runner cancels the pipeline gracefully', () => {
        beforeEach(() => {
          setQueryVariant(pipelinesByIdsVariants).afterGracefulCancel();
          pushPipelineUpdate(runningPipeline);
        });

        it('shows the pipeline as canceling', async () => {
          await waitForRowStatus(runningPipeline, 'Canceling');

          expect(findRowCancelButton(findPipelineRow(runningPipeline))).toBe(null);
        });
      });
    });

    describe('when a new pipeline arrives while the cancel modal is open', () => {
      beforeEach(async () => {
        await waitAndClick(() => findRowCancelButton(findPipelineRow(runningPipeline)));
        await waitForElement(findStopModal);

        pushPipelineUpdate(newPipeline);
      });

      it('shows the new pipeline first', async () => {
        await waitForAssertion(() => {
          expect(findPipelineRows()[0]).toBe(findPipelineRow(newPipeline));
        });
      });

      it('keeps the modal on the pipeline it was opened for', async () => {
        await waitForElement(() => findPipelineRow(newPipeline));

        expect(getText(findStopModal())).toContain(
          `Stop pipeline #${getIdFromGraphQLId(runningPipeline.id)}?`,
        );
      });
    });

    describe('when the failed pipeline is retried', () => {
      beforeEach(async () => {
        await waitAndClick(() => findRowRetryButton(findPipelineRow(failedPipeline)));
      });

      it('sends the retry mutation for that pipeline', async () => {
        await waitForAssertion(() => {
          expect(lastRequestVariables('retryPipelineMutation')).toEqual({ id: failedPipeline.id });
        });
      });

      describe('when the server broadcasts the new status', () => {
        beforeEach(() => {
          setQueryVariant(pipelinesByIdsVariants).afterRetry();
          pushPipelineUpdate(failedPipeline);
        });

        it('shows the pipeline as running', async () => {
          await waitForRowStatus(failedPipeline, 'Running');
          await waitForElement(() => findRowCancelButton(findPipelineRow(failedPipeline)));

          expect(findRowRetryButton(findPipelineRow(failedPipeline))).toBe(null);
        });
      });
    });
  });

  describe('when merge requests come from the same project', () => {
    const detachedPipeline = pipelineWithEventType(pipelinesVariants.MERGE_REQUESTS, 'DETACHED');
    const mergedResultsPipeline = pipelineWithEventType(
      pipelinesVariants.MERGE_REQUESTS,
      'MERGED_RESULT',
    );

    setupBeforeEach(async () => {
      setQueryVariant(pipelinesVariants).mergeRequests();
      mountPipelinesList();

      await waitForElement(() => findPipelineRow(detachedPipeline));
    });

    it('shows detached tag for the detached merge request pipeline', () => {
      expect(getText(findRowDetachedBadge(findPipelineRow(detachedPipeline)))).toBe(
        'merge request',
      );
    });

    it('does not show detached tag for the merged results pipeline', () => {
      expect(findRowDetachedBadge(findPipelineRow(mergedResultsPipeline))).toBe(null);
    });

    it.each`
      type                        | pipeline
      ${'detached merge request'} | ${detachedPipeline}
      ${'merged results'}         | ${mergedResultsPipeline}
    `(
      'shows the merge request link without the pipeline ref for the $type pipeline',
      ({ pipeline }) => {
        const row = findPipelineRow(pipeline);
        const link = findRowMergeRequestLink(row);

        expect(getText(link)).toBe(pipeline.mergeRequest.iid);
        expect(link.getAttribute('href')).toBe(pipeline.mergeRequest.webPath);
        expect(findRowRefLink(row)).toBe(null);
      },
    );
  });

  describe('when the merge request comes from a forked project', () => {
    const pipeline = pipelineWithEventType(pipelinesVariants.FORK_MERGE_REQUESTS, 'DETACHED');

    setupBeforeEach(async () => {
      setQueryVariant(pipelinesVariants).forkMergeRequests();
      mountPipelinesList();

      await waitForElement(() => findPipelineRow(pipeline));
    });

    it('links the pipeline to the merge request in the parent project', () => {
      expect(findRowMergeRequestLink(findPipelineRow(pipeline)).getAttribute('href')).toBe(
        pipeline.mergeRequest.webPath,
      );
    });
  });

  describe('when pipeline is a scheduled pipeline', () => {
    const [pipeline] = variantPipelines(pipelinesVariants.SCHEDULED);

    setupBeforeEach(async () => {
      setQueryVariant(pipelinesVariants).scheduled();
      mountPipelinesList();

      await waitForElement(() => findPipelineRow(pipeline));
    });

    it('shows the link of the pipeline schedule', () => {
      const link = findRowIdentifierLink(findPipelineRow(pipeline));

      expect(getText(link)).toBe(pipeline.pipelineSchedule.description);
      expect(link.getAttribute('href')).toBe(pipeline.pipelineSchedule.editPath);
    });
  });

  describe('when pipeline has configuration errors', () => {
    const [pipeline] = variantPipelines(pipelinesVariants.INVALID_CONFIG);

    setupBeforeEach(async () => {
      setQueryVariant(pipelinesVariants).invalidConfig();
      mountPipelinesList();

      await waitForElement(() => findPipelineRow(pipeline));
    });

    it('shows the yaml invalid badge', () => {
      expect(getText(findRowYamlBadge(findPipelineRow(pipeline)))).toBe('yaml invalid');
    });

    it('shows the error badge with the failure reason', () => {
      const badge = findRowFailureBadge(findPipelineRow(pipeline));

      expect(getText(badge)).toBe('error');
      expect(badge.getAttribute('title')).toBe(pipeline.failureReason);
    });
  });

  describe('with the mini pipeline graph', () => {
    let row;

    setupBeforeEach(async () => {
      mountPipelinesList();

      row = await waitForElement(() => findPipelineRow(failedPipeline));
    });

    it('shows a badge for each stage with its status', () => {
      const titles = findRowStageToggles(row).map(({ title }) => title);

      expect(titles).toEqual(['build: passed', 'test: failed']);
    });

    describe('when clicking a stage badge of a failed pipeline', () => {
      const failedStageIndex = failedPipeline.stages.nodes.findIndex(({ name }) => name === 'test');

      beforeEach(async () => {
        await waitAndClick(() => findRowStageToggles(row)[failedStageIndex] ?? null);
        await waitForElement(() => findStageJobName(row));
      });

      it('opens a dropdown with a link to the job', () => {
        const link = findStageJobLink(row, failedJob.name);

        expect(link.getAttribute('href')).toBe(failedJob.detailedStatus.detailsPath);
      });

      it('displays the failure reason', () => {
        const jobName = findStageJobName(row);

        expect(jobName.getAttribute('title')).toBe('Failed - (unknown failure)');
      });
    });
  });

  describe('when the pipelines data exceeds one page', () => {
    setupBeforeEach(async () => {
      setQueryVariant(pipelinesVariants).manyPages();
      mountPipelinesList();

      await waitForElement(findNextButton);
    });

    it('shows the first page of pipelines', () => {
      expect(findPipelineRows()).toHaveLength(PIPELINES_PER_PAGE);
    });

    describe('when the next page is requested', () => {
      beforeEach(async () => {
        await waitAndClick(findNextButton);
      });

      it('shows the second page of pipelines', async () => {
        await waitForAssertion(() => {
          expect(findPipelineRows()).toHaveLength(MANY_PAGES_PIPELINES_COUNT - PIPELINES_PER_PAGE);
        });
      });
    });
  });

  describe('when runner caches are cleared', () => {
    setupBeforeEach(async () => {
      mountPipelinesList();

      await waitForElement(findMoreActionsButton);
    });

    beforeEach(async () => {
      await waitAndClick(findMoreActionsButton);
      await waitAndClick(findClearRunnerCachesButton);
    });

    it('shows a success alert', async () => {
      await waitForAssertion(() => {
        expect(findAlerts()).toEqual(['Project cache successfully reset.']);
      });
    });
  });

  describe('when the project has a Jenkinsfile and no CI configuration', () => {
    setupBeforeEach(async () => {
      setQueryVariant(pipelinesVariants).empty();
      setQueryVariant(pipelinesCountVariants).empty();
      mountJenkinsPipelinesList();

      await waitForAssertion(() => {
        expect(findCiTemplates()).not.toHaveLength(0);
      });
    });

    it('shows the Jenkins migration card', () => {
      expect(findJenkinsCard()).not.toBe(null);
    });
  });
});
