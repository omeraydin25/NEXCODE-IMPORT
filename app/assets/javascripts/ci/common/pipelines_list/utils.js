import { createAlert } from '~/alert';
import { formatNumber, s__ } from '~/locale';
import cancelPipelineMutation from '~/ci/pipeline_details/graphql/mutations/cancel_pipeline.mutation.graphql';
import retryPipelineMutation from '~/ci/pipeline_details/graphql/mutations/retry_pipeline.mutation.graphql';

const runPipelineMutation = async (apollo, { pipeline, mutation, mutationType, errorMessage }) => {
  try {
    const { data } = await apollo.mutate({
      mutation,
      variables: { id: pipeline.id },
      context: { featureCategory: 'continuous_integration' },
    });
    const [error] = data[mutationType]?.errors ?? [];

    if (error) {
      throw new Error(error);
    }

    return true;
  } catch (error) {
    createAlert({ message: errorMessage, captureError: true, error });
    return false;
  }
};

/**
 * Retries a pipeline. Shows an alert when it fails.
 *
 * @returns {Promise<Boolean>} whether the pipeline was retried
 */
export const retryPipeline = (apollo, pipeline) =>
  runPipelineMutation(apollo, {
    pipeline,
    mutation: retryPipelineMutation,
    mutationType: 'pipelineRetry',
    errorMessage: s__('Pipelines|The pipeline could not be retried.'),
  });

/**
 * Cancels a pipeline. Shows an alert when it fails.
 *
 * @returns {Promise<Boolean>} whether the pipeline was canceled
 */
export const cancelPipeline = (apollo, pipeline) =>
  runPipelineMutation(apollo, {
    pipeline,
    mutation: cancelPipelineMutation,
    mutationType: 'pipelineCancel',
    errorMessage: s__('Pipelines|The pipeline could not be canceled.'),
  });

/**
 * With a `limit`, formats the count like `limited_counter_with_delimiter`, which
 * renders those badges: `1,000+` above the limit, as `count(limit:)` returns limit + 1.
 * A count of 0 stays falsy, so the listener keeps the server badge.
 */
const formatPipelinesCount = (count, limit) => {
  if (!limit || !count) return count;

  return count > limit ? `${formatNumber(limit)}+` : formatNumber(count);
};

/**
 * Sends the pipeline count to the tab badge listener in
 * app/assets/javascripts/commit/pipelines/utils.js, which listens on an ancestor of `el`.
 */
export const dispatchPipelinesCount = (el, count, limit = null) => {
  const pipelineCount = formatPipelinesCount(count, limit);

  el?.dispatchEvent(
    new CustomEvent('update-pipelines-count', { detail: { pipelineCount }, bubbles: true }),
  );
};
