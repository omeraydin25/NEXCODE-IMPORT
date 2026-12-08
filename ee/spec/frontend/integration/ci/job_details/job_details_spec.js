import {
  findToastMessages,
  getText,
  screen,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import restJobVariants from './fixture_variants/rest_job';
import {
  findActiveJob,
  findArtifactsHelpLink,
  findArtifactsLockedMessage,
  findArtifactsTimeline,
  findClusterLink,
  findDeploymentLink,
  findDownloadArtifactsButton,
  findEmptyState,
  findEmptyStateAction,
  findEnvironmentInfo,
  findEnvironmentLink,
  findEraseButton,
  findErasedBlock,
  findForwardDeploymentModalConfirm,
  findForwardDeploymentRetryButton,
  findJobLog,
  findJobName,
  findJobSidebar,
  findJobStatus,
  findKeepArtifactsButton,
  findLogLine,
  findNewIssueLink,
  findPipelineInfo,
  findPipelineInfoLink,
  findRawLogLink,
  findStageJobLinks,
  findTestSummaryLink,
  findTriggerRevealButton,
  findTriggerVariableKey,
  findTriggerVariableValue,
  mountJobDetails,
  PIPELINE_TEST_REPORT_URL,
  searchJobLog,
  TEST_REPORT_SUMMARY_URL,
  useErasedJob,
  useFailedJob,
  useFailedStage,
  useHtmlJobNameStage,
  useJob,
  useJobWithoutTrace,
  useNoTraceResponse,
  useParallelJob,
  useRetriedFailedStage,
} from './test_setup';

const expectMergeRequestAndSourceBranch = (mergeRequest) => {
  expect(getText(findPipelineInfo())).toContain(
    `for !${mergeRequest.iid} with ${mergeRequest.source_branch}`,
  );
  expect(findPipelineInfoLink('mr-link').getAttribute('href')).toBe(mergeRequest.path);
  expect(findPipelineInfoLink('source-branch-link').getAttribute('href')).toBe(
    mergeRequest.source_branch_path,
  );
};

const stageJobTitles = () => findStageJobLinks().map((link) => link.getAttribute('title'));

const mountJob = async (variantKey) => {
  const job = useJob(variantKey);
  mountJobDetails();
  await waitForElement(findJobName);

  return job;
};

const mountEnvironmentJob = async (variantKey) => {
  useJob(variantKey);
  mountJobDetails();
  await waitForElement(findJobName);
  await waitForElement(findEnvironmentInfo);
};

const environmentPath = (variantKey) =>
  restJobVariants[variantKey].deployment_status.environment.environment_path;

const NO_ACTIVE_RUNNERS =
  "This job is stuck because you don't have any active runners that can run this job.";
const NO_RUNNERS_ONLINE =
  "This job is stuck because the project doesn't have any runners online assigned to it.";
const WITH_TAGS = [
  'This job is stuck because no runner can pick it up. A runner must be online and not paused.',
  'Protected runners',
  "only pick up jobs for protected branches and tags. The runner must also have all of the job's tags:",
];

describe('Job details page', () => {
  describe('when the job succeeded with a job log', () => {
    beforeEach(async () => {
      mountJobDetails();
      await waitForElement(findLogLine);
    });

    it('shows the job name and the job log', async () => {
      const jobName = await waitForElement(findJobName);

      expect(getText(jobName)).toBe(restJobVariants.BASE.name);
      expect(findJobLog()).not.toBe(null);
    });

    // This test only covers the frontend's contract with rails-ujs for the erase action.
    // The backend tests the POST action in the 'POST erase' block of spec/controllers/projects/jobs_controller_spec.rb
    it('offers to erase the job log after confirmation', async () => {
      const eraseButton = await waitForElement(findEraseButton);

      expect(eraseButton.getAttribute('href')).toBe(restJobVariants.BASE.erase_path);
      expect(eraseButton.dataset.method).toBe('post');
      expect(eraseButton.dataset.confirm).toBe(
        'Are you sure you want to erase this job log and artifacts?',
      );
      expect(eraseButton.getAttribute('aria-label')).toBe('Erase job log and artifacts');
    });

    describe('job log search', () => {
      describe('when the search term matches log lines', () => {
        beforeEach(async () => {
          await searchJobLog('GroupsHelper');
        });

        it('shows the number of matches in a toast', async () => {
          await waitForAssertion(() => {
            expect(findToastMessages()).toContain('10 results found for GroupsHelper');
          });
        });
      });

      describe('when the search term matches nothing', () => {
        beforeEach(async () => {
          await searchJobLog('YouWontFindMe');
        });

        it('shows a no-results toast', async () => {
          await waitForAssertion(() => {
            expect(findToastMessages()).toContain('No search results found');
          });
        });
      });
    });
  });

  describe('when the job log has been erased', () => {
    beforeEach(async () => {
      useErasedJob();
      useNoTraceResponse();
      mountJobDetails();
      await waitForElement(findErasedBlock);
      await waitForElement(findJobName);
    });

    it('shows who erased the job', () => {
      const { username } = restJobVariants.ERASED.erased_by;

      expect(getText(findErasedBlock())).toContain(`Job has been erased by ${username}`);
      expect(getText(findEmptyState())).toContain('Job has been erased');
      expect(getText(findJobSidebar())).toContain('Erased');
    });

    it('offers no erase action, job log, or artifacts', () => {
      expect(findEraseButton()).toBe(null);
      expect(findJobLog()).toBe(null);
      expect(getText(findJobSidebar())).not.toContain('Job artifacts');
    });
  });

  describe('when the job has no job log', () => {
    beforeEach(() => {
      useJobWithoutTrace();
      useNoTraceResponse();
      mountJobDetails();
    });

    it('shows the missing trace empty state', async () => {
      const emptyState = await waitForElement(findEmptyState);

      expect(getText(emptyState)).toContain('This job does not have a trace.');
      expect(findJobLog()).toBe(null);
    });
  });

  describe('when the job is a parallel job with a test report', () => {
    beforeEach(() => {
      useParallelJob();
      mountJobDetails({ testReportSummaryUrl: TEST_REPORT_SUMMARY_URL });
    });

    it('links the test summary to the pipeline test report for the job group', async () => {
      const link = await waitForElement(findTestSummaryLink);

      expect(link.getAttribute('href')).toBe(`${PIPELINE_TEST_REPORT_URL}?job_name=rspec`);
    });
  });

  describe('when the job failed', () => {
    beforeEach(() => {
      useFailedJob();
      useFailedStage();
      mountJobDetails();
    });

    it('shows the failure reason in the stage jobs list', async () => {
      await waitForAssertion(() => {
        expect(stageJobTitles()).toContain('test - Failed - (unknown failure)');
      });
    });
  });

  describe('when a failed job in the stage was retried', () => {
    beforeEach(() => {
      useRetriedFailedStage();
      mountJobDetails();
    });

    it('shows the failure reason and the retried label', async () => {
      await waitForAssertion(() => {
        expect(stageJobTitles()).toContain('test - Failed - (unknown failure) (retried)');
      });
    });
  });

  describe('header and sidebar', () => {
    describe('when the job passed', () => {
      const job = restJobVariants.BASE;

      setupBeforeEach(async () => {
        await mountJob('BASE');
        await waitForElement(findEraseButton);
        await waitForElement(findActiveJob);
      });

      it('shows the status name', () => {
        expect(getText(findJobStatus())).toBe('Passed');
      });

      it("shows the commit's SHA and title", () => {
        expect(getText(findJobSidebar())).toContain(job.pipeline.commit.short_id);
        expect(getText(findJobSidebar())).toContain(job.pipeline.commit.title);
      });

      it('shows the active job', () => {
        expect(getText(findActiveJob())).toContain(job.name);
      });

      it('shows the pipeline ID and source branch', () => {
        expect(getText(findPipelineInfo())).toContain(
          `Pipeline #${job.pipeline.id} ${job.pipeline.details.status.text} for ${job.pipeline.ref.name}`,
        );
        expect(findPipelineInfoLink('source-ref-link').getAttribute('href')).toBe(
          job.pipeline.ref.path,
        );
      });

      it('shows the button linking to the raw job log', () => {
        expect(findRawLogLink().getAttribute('href')).toBe(job.raw_path);
      });

      it('does not show the New issue button', () => {
        expect(findNewIssueLink()).toBe(null);
      });
    });

    describe('when the job is in a merge request pipeline', () => {
      const { merge_request: mergeRequest } =
        restJobVariants.DETACHED_MERGE_REQUEST_PIPELINE.pipeline;

      setupBeforeEach(async () => {
        await mountJob('DETACHED_MERGE_REQUEST_PIPELINE');
        await waitForElement(findPipelineInfo);
      });

      it('shows the merge request IID and source branch', () => {
        expectMergeRequestAndSourceBranch(mergeRequest);
      });
    });

    describe('when the job is in a merged results pipeline', () => {
      const { merge_request: mergeRequest } = restJobVariants.MERGE_REQUEST_PIPELINE.pipeline;

      setupBeforeEach(async () => {
        await mountJob('MERGE_REQUEST_PIPELINE');
        await waitForElement(findPipelineInfo);
      });

      it('shows the merge request IID and source branch', () => {
        expectMergeRequestAndSourceBranch(mergeRequest);
      });

      it('shows the target branch', () => {
        expect(getText(findPipelineInfo())).toContain(`into ${mergeRequest.target_branch}`);
        expect(findPipelineInfoLink('target-branch-link').getAttribute('href')).toBe(
          mergeRequest.target_branch_path,
        );
      });
    });

    describe('when a job in the stage has HTML in its name', () => {
      setupBeforeEach(async () => {
        useHtmlJobNameStage();
        await mountJob('BASE');
        await waitForElement(() => findStageJobLinks()[0] ?? null);
      });

      it('shows the job name in the tooltip', () => {
        expect(findStageJobLinks()[0].getAttribute('title')).toBe(
          '<img src=x onerror=alert(document.domain)> - passed',
        );
      });
    });

    describe('when the job failed', () => {
      setupBeforeEach(async () => {
        await mountJob('FAILED');
        await waitForElement(findNewIssueLink);
      });

      it('shows the New issue button', () => {
        expect(findNewIssueLink().getAttribute('href')).toBe(restJobVariants.FAILED.new_issue_path);
      });
    });

    describe('when the job failed because of a forward deployment failure', () => {
      setupBeforeEach(async () => {
        await mountJob('FORWARD_DEPLOYMENT_FAILURE');
        await waitForElement(findForwardDeploymentRetryButton);
      });

      describe('when the retry button is clicked', () => {
        beforeEach(() => {
          findForwardDeploymentRetryButton().click();
        });

        it('shows a modal to warn the user', async () => {
          await waitForElement(findForwardDeploymentModalConfirm);

          expect(getText(document.querySelector('.modal-title'))).toBe(
            'Are you sure you want to retry this job?',
          );
        });
      });
    });

    describe('when the job is waiting for a resource', () => {
      const { illustration, action } = restJobVariants.WAITING_FOR_RESOURCE.status;

      setupBeforeEach(async () => {
        await mountJob('WAITING_FOR_RESOURCE');
        await waitForElement(findEmptyState);
      });

      it('shows the waiting for resource message', () => {
        expect(getText(findEmptyState())).toContain(illustration.title);
        expect(getText(findEmptyStateAction())).toBe('View job currently using resource');
        expect(findEmptyStateAction().getAttribute('href')).toBe(action.path);
      });
    });

    describe('job artifacts', () => {
      const mountArtifactsJob = async (variantKey) => {
        await mountJob(variantKey);
        await waitForElement(findArtifactsHelpLink);
      };

      describe('when the artifacts expire', () => {
        setupBeforeEach(async () => {
          await mountArtifactsJob('ARTIFACTS_EXPIRING');
        });

        it('shows the download button', () => {
          expect(findDownloadArtifactsButton().getAttribute('href')).toBe(
            restJobVariants.ARTIFACTS_EXPIRING.artifact.download_path,
          );
        });

        it('shows that the artifacts will be removed and the Keep button', () => {
          expect(getText(findArtifactsTimeline())).toContain('The artifacts will be removed');
          expect(findKeepArtifactsButton().getAttribute('href')).toBe(
            restJobVariants.ARTIFACTS_EXPIRING.artifact.keep_path,
          );
        });
      });

      describe('when the artifacts have no expiry date', () => {
        setupBeforeEach(async () => {
          await mountArtifactsJob('ARTIFACTS_WITHOUT_EXPIRY');
        });

        it('does not show the Keep button', () => {
          expect(findKeepArtifactsButton()).toBe(null);
        });
      });

      describe('when the user cannot update the job', () => {
        setupBeforeEach(async () => {
          await mountArtifactsJob('ARTIFACTS_EXPIRING_REPORTER');
        });

        it('does not show the Keep button', () => {
          expect(findKeepArtifactsButton()).toBe(null);
        });
      });

      describe('when the artifacts expired', () => {
        setupBeforeEach(async () => {
          await mountArtifactsJob('ARTIFACTS_EXPIRED');
        });

        it('shows that the artifacts were removed', () => {
          expect(getText(findArtifactsTimeline())).toContain('The artifacts were removed');
        });

        it('does not show the Keep button', () => {
          expect(findKeepArtifactsButton()).toBe(null);
        });
      });

      describe('when the artifacts expire and are locked', () => {
        setupBeforeEach(async () => {
          await mountArtifactsJob('ARTIFACTS_EXPIRING_LOCKED');
        });

        it('shows that the artifacts are kept and the Keep button', () => {
          expect(getText(findArtifactsLockedMessage())).toBe(
            'These artifacts are the latest. They will not be deleted (even if expired) until newer artifacts are available.',
          );
          expect(findKeepArtifactsButton().getAttribute('href')).toBe(
            restJobVariants.ARTIFACTS_EXPIRING_LOCKED.artifact.keep_path,
          );
        });
      });

      describe('when the artifacts expired and are locked', () => {
        setupBeforeEach(async () => {
          await mountArtifactsJob('ARTIFACTS_EXPIRED_LOCKED');
        });

        it('shows the Keep button', () => {
          expect(findKeepArtifactsButton().getAttribute('href')).toBe(
            restJobVariants.ARTIFACTS_EXPIRED_LOCKED.artifact.keep_path,
          );
        });

        it('does not show that the artifacts were removed', () => {
          expect(getText(findJobSidebar())).not.toContain('The artifacts were removed');
        });
      });
    });

    describe('trigger variables', () => {
      const mountTriggeredJob = async (variantKey) => {
        await mountJob(variantKey);
        await waitForElement(findTriggerVariableKey);
      };

      describe('when the user is a developer', () => {
        setupBeforeEach(async () => {
          await mountTriggeredJob('TRIGGERED_DEVELOPER');
        });

        it('shows hidden values without the Reveal values button', () => {
          expect(getText(findJobSidebar())).toContain('Trigger token');
          expect(getText(findJobSidebar())).toContain('Trigger variables');
          expect(getText(findTriggerVariableKey())).toBe('TRIGGER_KEY_1');
          expect(getText(findTriggerVariableValue())).toBe('••••••');
          expect(findTriggerRevealButton()).toBe(null);
        });
      });

      describe('when the user is a maintainer', () => {
        setupBeforeEach(async () => {
          await mountTriggeredJob('TRIGGERED_MAINTAINER');
        });

        it('shows hidden values with the Reveal values button', () => {
          expect(getText(findTriggerVariableValue())).toBe('••••••');
          expect(findTriggerRevealButton()).not.toBe(null);
        });

        describe('when the values are revealed', () => {
          beforeEach(() => {
            findTriggerRevealButton().click();
          });

          it('shows the variable values', async () => {
            await waitForAssertion(() => {
              expect(getText(findTriggerVariableValue())).toBe('TRIGGER_VALUE_1');
            });
          });
        });
      });
    });
  });

  describe('environment', () => {
    describe('when the job deployed to the environment', () => {
      setupBeforeEach(async () => {
        await mountEnvironmentJob('DEPLOYED');
      });

      it('shows the deployment message with a link to the environment', () => {
        expect(getText(findEnvironmentInfo())).toContain('This job is deployed to production');
        expect(findEnvironmentLink().getAttribute('href')).toBe(environmentPath('DEPLOYED'));
      });
    });

    describe('when the deployment used a cluster', () => {
      const { deployment_cluster: cluster } = restJobVariants.DEPLOYED_WITH_CLUSTER;

      setupBeforeEach(async () => {
        await mountEnvironmentJob('DEPLOYED_WITH_CLUSTER');
      });

      it('shows the name of the cluster with a link to it', () => {
        expect(getText(findEnvironmentInfo())).toContain(`using cluster ${cluster.name}`);
        expect(findClusterLink().getAttribute('href')).toBe(cluster.path);
      });
    });

    describe('when the user cannot view the cluster', () => {
      const { deployment_cluster: cluster } = restJobVariants.DEPLOYED_WITH_CLUSTER_REPORTER;

      setupBeforeEach(async () => {
        await mountEnvironmentJob('DEPLOYED_WITH_CLUSTER_REPORTER');
      });

      it('shows only the name of the cluster without a link', () => {
        expect(getText(findEnvironmentInfo())).toContain(`using cluster ${cluster.name}`);
        expect(findClusterLink()).toBe(null);
      });
    });

    describe('when the job failed to deploy', () => {
      setupBeforeEach(async () => {
        await mountEnvironmentJob('DEPLOYMENT_FAILED');
      });

      it('shows the failed deployment message with a link to the environment', () => {
        expect(getText(findEnvironmentInfo())).toContain(
          'The deployment of this job to production did not succeed.',
        );
        expect(findEnvironmentLink().getAttribute('href')).toBe(
          environmentPath('DEPLOYMENT_FAILED'),
        );
      });
    });

    describe('when the job is creating a deployment', () => {
      setupBeforeEach(async () => {
        await mountEnvironmentJob('DEPLOYING');
      });

      it('shows the deployment message with a link to the environment', () => {
        expect(getText(findEnvironmentInfo())).toContain(
          'This job is creating a deployment to production',
        );
        expect(findEnvironmentLink().getAttribute('href')).toBe(environmentPath('DEPLOYING'));
      });

      it('does not show the latest deployment', () => {
        expect(getText(findEnvironmentInfo())).not.toContain('latest deployment');
      });
    });

    describe('when the environment already has a deployment', () => {
      setupBeforeEach(async () => {
        await mountEnvironmentJob('DEPLOYING_WITH_LAST_DEPLOYMENT');
      });

      it('shows that the latest deployment will be overwritten', () => {
        expect(getText(findEnvironmentInfo())).toContain(
          'This job is creating a deployment to production',
        );
        expect(getText(findEnvironmentInfo())).toContain('latest deployment');
      });
    });

    describe('when the job stops the environment', () => {
      setupBeforeEach(async () => {
        await mountEnvironmentJob('STOPS_ENVIRONMENT');
      });

      it('shows that the job ran in the environment', () => {
        expect(getText(findEnvironmentInfo())).toBe('This job ran in production.');
      });
    });

    describe('when the deployment is out of date', () => {
      const { last_deployment: lastDeployment } =
        restJobVariants.OUTDATED_DEPLOYMENT.deployment_status.environment;

      setupBeforeEach(async () => {
        await mountEnvironmentJob('OUTDATED_DEPLOYMENT');
      });

      it('shows the out-of-date deployment message', () => {
        expect(getText(findEnvironmentInfo())).toBe(
          'This job is an out-of-date deployment to staging. View the most recent deployment.',
        );
      });

      it('shows links to the environment and the most recent deployment', () => {
        expect(findEnvironmentLink().getAttribute('href')).toBe(
          environmentPath('OUTDATED_DEPLOYMENT'),
        );
        expect(findDeploymentLink().getAttribute('href')).toBe(
          lastDeployment.deployable.build_path,
        );
      });
    });

    describe('when the most recent deployment has no job', () => {
      setupBeforeEach(async () => {
        await mountEnvironmentJob('OUTDATED_DEPLOYMENT_WITHOUT_DEPLOYABLE');
      });

      it('shows the most recent deployment link with a # href', () => {
        expect(findDeploymentLink().getAttribute('href')).toBe('#');
      });
    });
  });

  describe('empty states', () => {
    describe.each`
      variantKey                | jobState                    | messages
      ${'SCHEDULED'}            | ${'delayed'}                | ${['This is a delayed job to run in', 'This job will automatically run after its timer finishes.']}
      ${'CREATED'}              | ${'not triggered'}          | ${['This job has not been triggered yet', 'This job depends on upstream jobs that need to succeed in order for this job to be triggered']}
      ${'PENDING'}              | ${'pending'}                | ${['This job has not started yet', 'This job is in pending state and is waiting to be picked by a runner']}
      ${'CANCELED_WITHOUT_LOG'} | ${'canceled without a log'} | ${['This job has been canceled']}
      ${'SKIPPED'}              | ${'skipped'}                | ${['This job has been skipped']}
    `('when the job is $jobState', ({ variantKey, messages }) => {
      setupBeforeEach(async () => {
        await mountJob(variantKey);
        await waitForElement(findEmptyState);
      });

      it('shows the empty state for the job status', () => {
        messages.forEach((message) => {
          expect(getText(findEmptyState())).toContain(message);
        });
      });
    });

    describe('when the job was canceled with a log', () => {
      setupBeforeEach(async () => {
        await mountJob('CANCELED');
        await waitForElement(findLogLine);
      });

      it('shows the job log', () => {
        expect(getText(findJobLog())).toContain('Line 1 GroupsHelper');
      });
    });

    describe.each`
      variantKey                         | reason                                  | testId                           | messages
      ${'STUCK_PAUSED_RUNNER'}           | ${'no runners are active'}              | ${'job-stuck-no-active-runners'} | ${[NO_ACTIVE_RUNNERS]}
      ${'STUCK_OFFLINE_RUNNER'}          | ${'runners are offline'}                | ${'job-stuck-no-runners'}        | ${[NO_RUNNERS_ONLINE]}
      ${'STUCK_PAUSED_RUNNER_WITH_TAGS'} | ${'paused runners cannot run its tags'} | ${'job-stuck-with-tags'}         | ${WITH_TAGS}
    `('when the job is stuck because $reason', ({ variantKey, testId, messages }) => {
      const findStuckBlock = () => screen.queryByTestId(testId);

      setupBeforeEach(async () => {
        await mountJob(variantKey);
        await waitForElement(findStuckBlock);
      });

      it('shows the stuck message', () => {
        messages.forEach((message) => {
          expect(getText(findStuckBlock())).toContain(message);
        });
      });
    });
  });
});
