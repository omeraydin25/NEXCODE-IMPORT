import job from 'test_fixtures/graphql/ci/job_details/integration/job.json';
import jobErased from 'test_fixtures/graphql/ci/job_details/integration/job_erased.json';
import jobNoTrace from 'test_fixtures/graphql/ci/job_details/integration/job_no_trace.json';
import jobParallel from 'test_fixtures/graphql/ci/job_details/integration/job_parallel.json';
import jobFailed from 'test_fixtures/graphql/ci/job_details/integration/job_failed.json';
import jobManual from 'test_fixtures/graphql/ci/job_details/integration/job_manual.json';
import jobManualWithInputs from 'test_fixtures/graphql/ci/job_details/integration/job_manual_with_inputs.json';
import jobWaitingForResource from 'test_fixtures/graphql/ci/job_details/integration/job_waiting_for_resource.json';
import jobForwardDeploymentFailure from 'test_fixtures/graphql/ci/job_details/integration/job_forward_deployment_failure.json';
import jobDetachedMergeRequestPipeline from 'test_fixtures/graphql/ci/job_details/integration/job_detached_merge_request_pipeline.json';
import jobMergeRequestPipeline from 'test_fixtures/graphql/ci/job_details/integration/job_merge_request_pipeline.json';
import jobScheduled from 'test_fixtures/graphql/ci/job_details/integration/job_scheduled.json';
import jobCreated from 'test_fixtures/graphql/ci/job_details/integration/job_created.json';
import jobPending from 'test_fixtures/graphql/ci/job_details/integration/job_pending.json';
import jobCanceled from 'test_fixtures/graphql/ci/job_details/integration/job_canceled.json';
import jobCanceledWithoutLog from 'test_fixtures/graphql/ci/job_details/integration/job_canceled_without_log.json';
import jobSkipped from 'test_fixtures/graphql/ci/job_details/integration/job_skipped.json';
import jobStuckPausedRunner from 'test_fixtures/graphql/ci/job_details/integration/job_stuck_paused_runner.json';
import jobStuckPausedRunnerWithTags from 'test_fixtures/graphql/ci/job_details/integration/job_stuck_paused_runner_with_tags.json';
import jobStuckOfflineRunner from 'test_fixtures/graphql/ci/job_details/integration/job_stuck_offline_runner.json';
import jobArtifactsExpiring from 'test_fixtures/graphql/ci/job_details/integration/job_artifacts_expiring.json';
import jobArtifactsWithoutExpiry from 'test_fixtures/graphql/ci/job_details/integration/job_artifacts_without_expiry.json';
import jobArtifactsExpiringReporter from 'test_fixtures/graphql/ci/job_details/integration/job_artifacts_expiring_reporter.json';
import jobArtifactsExpiringLocked from 'test_fixtures/graphql/ci/job_details/integration/job_artifacts_expiring_locked.json';
import jobArtifactsExpired from 'test_fixtures/graphql/ci/job_details/integration/job_artifacts_expired.json';
import jobArtifactsExpiredLocked from 'test_fixtures/graphql/ci/job_details/integration/job_artifacts_expired_locked.json';
import jobTriggeredDeveloper from 'test_fixtures/graphql/ci/job_details/integration/job_triggered_developer.json';
import jobTriggeredMaintainer from 'test_fixtures/graphql/ci/job_details/integration/job_triggered_maintainer.json';
import jobDeployed from 'test_fixtures/graphql/ci/job_details/integration/job_deployed.json';
import jobDeployedWithCluster from 'test_fixtures/graphql/ci/job_details/integration/job_deployed_with_cluster.json';
import jobDeployedWithClusterReporter from 'test_fixtures/graphql/ci/job_details/integration/job_deployed_with_cluster_reporter.json';
import jobDeploymentFailed from 'test_fixtures/graphql/ci/job_details/integration/job_deployment_failed.json';
import jobDeploying from 'test_fixtures/graphql/ci/job_details/integration/job_deploying.json';
import jobDeployingWithLastDeployment from 'test_fixtures/graphql/ci/job_details/integration/job_deploying_with_last_deployment.json';
import jobStopsEnvironment from 'test_fixtures/graphql/ci/job_details/integration/job_stops_environment.json';
import jobOutdatedDeployment from 'test_fixtures/graphql/ci/job_details/integration/job_outdated_deployment.json';
import jobOutdatedDeploymentWithoutDeployable from 'test_fixtures/graphql/ci/job_details/integration/job_outdated_deployment_without_deployable.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'restJob',
  variants: {
    BASE: job,
    ERASED: jobErased,
    NO_TRACE: jobNoTrace,
    PARALLEL: jobParallel,
    FAILED: jobFailed,
    MANUAL: jobManual,
    MANUAL_WITH_INPUTS: jobManualWithInputs,
    WAITING_FOR_RESOURCE: jobWaitingForResource,
    FORWARD_DEPLOYMENT_FAILURE: jobForwardDeploymentFailure,
    DETACHED_MERGE_REQUEST_PIPELINE: jobDetachedMergeRequestPipeline,
    MERGE_REQUEST_PIPELINE: jobMergeRequestPipeline,
    SCHEDULED: jobScheduled,
    CREATED: jobCreated,
    PENDING: jobPending,
    CANCELED: jobCanceled,
    CANCELED_WITHOUT_LOG: jobCanceledWithoutLog,
    SKIPPED: jobSkipped,
    STUCK_PAUSED_RUNNER: jobStuckPausedRunner,
    STUCK_PAUSED_RUNNER_WITH_TAGS: jobStuckPausedRunnerWithTags,
    STUCK_OFFLINE_RUNNER: jobStuckOfflineRunner,
    ARTIFACTS_EXPIRING: jobArtifactsExpiring,
    ARTIFACTS_WITHOUT_EXPIRY: jobArtifactsWithoutExpiry,
    ARTIFACTS_EXPIRING_REPORTER: jobArtifactsExpiringReporter,
    ARTIFACTS_EXPIRING_LOCKED: jobArtifactsExpiringLocked,
    ARTIFACTS_EXPIRED: jobArtifactsExpired,
    ARTIFACTS_EXPIRED_LOCKED: jobArtifactsExpiredLocked,
    TRIGGERED_DEVELOPER: jobTriggeredDeveloper,
    TRIGGERED_MAINTAINER: jobTriggeredMaintainer,
    DEPLOYED: jobDeployed,
    DEPLOYED_WITH_CLUSTER: jobDeployedWithCluster,
    DEPLOYED_WITH_CLUSTER_REPORTER: jobDeployedWithClusterReporter,
    DEPLOYMENT_FAILED: jobDeploymentFailed,
    DEPLOYING: jobDeploying,
    DEPLOYING_WITH_LAST_DEPLOYMENT: jobDeployingWithLastDeployment,
    STOPS_ENVIRONMENT: jobStopsEnvironment,
    OUTDATED_DEPLOYMENT: jobOutdatedDeployment,
    OUTDATED_DEPLOYMENT_WITHOUT_DEPLOYABLE: jobOutdatedDeploymentWithoutDeployable,
  },
});
