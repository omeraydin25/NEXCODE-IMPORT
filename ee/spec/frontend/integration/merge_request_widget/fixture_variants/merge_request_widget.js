import { mapValues, pickBy } from 'lodash-es';
import ready from 'test_fixtures/merge_request_widget/integration/ready.json';
import deployed from 'test_fixtures/merge_request_widget/integration/deployed.json';
import externalCi from 'test_fixtures/merge_request_widget/integration/external_ci.json';
import blockedPipeline from 'test_fixtures/merge_request_widget/integration/blocked_pipeline.json';
import pendingPipeline from 'test_fixtures/merge_request_widget/integration/pending_pipeline.json';
import createdPipeline from 'test_fixtures/merge_request_widget/integration/created_pipeline.json';
import mustSucceedWithoutCi from 'test_fixtures/merge_request_widget/integration/must_succeed_without_ci.json';
import autoMergeFailed from 'test_fixtures/merge_request_widget/integration/auto_merge_failed.json';
import fastForwardWithAutomaticRebase from 'test_fixtures/merge_request_widget/integration/fast_forward_with_automatic_rebase.json';
import fastForwardWithoutAutomaticRebase from 'test_fixtures/merge_request_widget/integration/fast_forward_without_automatic_rebase.json';
import forkMaintainer from 'test_fixtures/merge_request_widget/integration/fork_maintainer.json';
import forkDeveloper from 'test_fixtures/merge_request_widget/integration/fork_developer.json';
import merging from 'test_fixtures/merge_request_widget/integration/merging.json';
import signedOutHiddenPipeline from 'test_fixtures/merge_request_widget/integration/signed_out_hidden_pipeline.json';
import detachedPipeline from 'test_fixtures/merge_request_widget/integration/detached_pipeline.json';
import detachedPipelineFromFork from 'test_fixtures/merge_request_widget/integration/detached_pipeline_from_fork.json';
import mergedResultsPipeline from 'test_fixtures/merge_request_widget/integration/merged_results_pipeline.json';
import mergedResultsPipelineFromFork from 'test_fixtures/merge_request_widget/integration/merged_results_pipeline_from_fork.json';
import coverage from 'test_fixtures/merge_request_widget/integration/coverage.json';
import merged from 'test_fixtures/merge_request_widget/integration/merged.json';
import exposedArtifacts from 'test_fixtures/merge_request_widget/integration/exposed_artifacts.json';
import corruptedTestReport from 'test_fixtures/merge_request_widget/integration/corrupted_test_report.json';
import testReportFailures from 'test_fixtures/merge_request_widget/integration/test_report_failures.json';
import failedPipelineMustSucceed from 'test_fixtures/merge_request_widget/integration/failed_pipeline_must_succeed.json';
import canceledPipelineMustSucceed from 'test_fixtures/merge_request_widget/integration/canceled_pipeline_must_succeed.json';
import skippedPipelineMustSucceed from 'test_fixtures/merge_request_widget/integration/skipped_pipeline_must_succeed.json';
import successPipelineMustSucceed from 'test_fixtures/merge_request_widget/integration/success_pipeline_must_succeed.json';
import runningPipelineMustSucceed from 'test_fixtures/merge_request_widget/integration/running_pipeline_must_succeed.json';
import failedPipeline from 'test_fixtures/merge_request_widget/integration/failed_pipeline.json';
import {
  defineFixtureVariants,
  defineRestFixtureVariants,
} from 'ee_jest/integration/core/fixture_variant_schema';

export const RECORDINGS = {
  BASE: ready,
  DEPLOYED: deployed,
  EXTERNAL_CI: externalCi,
  BLOCKED_PIPELINE: blockedPipeline,
  PENDING_PIPELINE: pendingPipeline,
  CREATED_PIPELINE: createdPipeline,
  MUST_SUCCEED_WITHOUT_CI: mustSucceedWithoutCi,
  AUTO_MERGE_FAILED: autoMergeFailed,
  FAST_FORWARD_WITH_AUTOMATIC_REBASE: fastForwardWithAutomaticRebase,
  FAST_FORWARD_WITHOUT_AUTOMATIC_REBASE: fastForwardWithoutAutomaticRebase,
  FORK_MAINTAINER: forkMaintainer,
  FORK_DEVELOPER: forkDeveloper,
  MERGING: merging,
  SIGNED_OUT_HIDDEN_PIPELINE: signedOutHiddenPipeline,
  DETACHED_PIPELINE: detachedPipeline,
  DETACHED_PIPELINE_FROM_FORK: detachedPipelineFromFork,
  MERGED_RESULTS_PIPELINE: mergedResultsPipeline,
  MERGED_RESULTS_PIPELINE_FROM_FORK: mergedResultsPipelineFromFork,
  COVERAGE: coverage,
  MERGED: merged,
  EXPOSED_ARTIFACTS: exposedArtifacts,
  CORRUPTED_TEST_REPORT: corruptedTestReport,
  TEST_REPORT_FAILURES: testReportFailures,
  FAILED_PIPELINE_MUST_SUCCEED: failedPipelineMustSucceed,
  CANCELED_PIPELINE_MUST_SUCCEED: canceledPipelineMustSucceed,
  SKIPPED_PIPELINE_MUST_SUCCEED: skippedPipelineMustSucceed,
  SUCCESS_PIPELINE_MUST_SUCCEED: successPipelineMustSucceed,
  RUNNING_PIPELINE_MUST_SUCCEED: runningPipelineMustSucceed,
  FAILED_PIPELINE: failedPipeline,
};

// One recording per merge request state, because each state needs its own merge request.
// Each response in it is still its own variant, so a spec can switch one on its own.
const restVariants = (query, part) =>
  defineRestFixtureVariants({ query, variants: mapValues(RECORDINGS, part) });

// Only the recordings with a parsed report have its response; BASE is required but never served.
const reportVariants = (query, part) => {
  const variants = pickBy(mapValues(RECORDINGS, part));

  return defineRestFixtureVariants({
    query,
    variants: { BASE: Object.values(variants)[0], ...variants },
  });
};

export const REST_VARIANTS = {
  widget: restVariants('restMergeRequestWidget', 'widget'),
  cachedWidget: restVariants('restMergeRequestCachedWidget', 'cachedWidget'),
  environments: restVariants('restMergeRequestEnvironments', 'environments'),
  basic: restVariants('restMergeRequestBasic', 'basic'),
  testReports: reportVariants('restMergeRequestTestReports', 'testReports'),
  exposedArtifacts: reportVariants('restMergeRequestExposedArtifacts', 'exposedArtifacts'),
};

export const GRAPHQL_VARIANTS = mapValues(RECORDINGS.BASE.graphql, (response, query) =>
  defineFixtureVariants({
    query,
    variants: mapValues(RECORDINGS, ({ graphql }) => graphql[query]),
  }),
);
