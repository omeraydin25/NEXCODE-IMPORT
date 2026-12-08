import { createAlert } from '~/alert';
import {
  cancelPipeline,
  dispatchPipelinesCount,
  retryPipeline,
} from '~/ci/common/pipelines_list/utils';
import cancelPipelineMutation from '~/ci/pipeline_details/graphql/mutations/cancel_pipeline.mutation.graphql';
import retryPipelineMutation from '~/ci/pipeline_details/graphql/mutations/retry_pipeline.mutation.graphql';

jest.mock('~/alert');

const pipeline = { id: 'gid://gitlab/Ci::Pipeline/1' };

describe('pipelines list utils', () => {
  describe.each`
    action            | mutation                  | mutationType        | message
    ${retryPipeline}  | ${retryPipelineMutation}  | ${'pipelineRetry'}  | ${'The pipeline could not be retried.'}
    ${cancelPipeline} | ${cancelPipelineMutation} | ${'pipelineCancel'} | ${'The pipeline could not be canceled.'}
  `('$mutationType', ({ action, mutation, mutationType, message }) => {
    const createApollo = (mutate) => ({ mutate: jest.fn(mutate) });

    it('runs the mutation and resolves to true', async () => {
      const apollo = createApollo(() => ({ data: { [mutationType]: { errors: [] } } }));

      await expect(action(apollo, pipeline)).resolves.toBe(true);
      expect(apollo.mutate).toHaveBeenCalledWith(
        expect.objectContaining({ mutation, variables: { id: pipeline.id } }),
      );
      expect(createAlert).not.toHaveBeenCalled();
    });

    it('shows an alert and resolves to false when the mutation returns errors', async () => {
      const apollo = createApollo(() => ({ data: { [mutationType]: { errors: ['error'] } } }));

      await expect(action(apollo, pipeline)).resolves.toBe(false);
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message, captureError: true }),
      );
    });

    it('shows an alert and resolves to false when the request fails', async () => {
      const apollo = createApollo(() => Promise.reject(new Error('Network error')));

      await expect(action(apollo, pipeline)).resolves.toBe(false);
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message, captureError: true }),
      );
    });
  });

  describe('dispatchPipelinesCount', () => {
    let container;
    let el;
    let listener;

    beforeEach(() => {
      container = document.createElement('div');
      el = document.createElement('div');
      container.appendChild(el);
      listener = jest.fn();
      container.addEventListener('update-pipelines-count', listener);
    });

    it.each`
      count   | limit   | pipelineCount
      ${2}    | ${null} | ${2}
      ${1234} | ${null} | ${1234}
      ${0}    | ${1000} | ${0}
      ${2}    | ${2}    | ${'2'}
      ${3}    | ${2}    | ${'2+'}
      ${1000} | ${1000} | ${'1,000'}
      ${1001} | ${1000} | ${'1,000+'}
    `(
      'sends $pipelineCount for a count of $count with a limit of $limit',
      ({ count, limit, pipelineCount }) => {
        dispatchPipelinesCount(el, count, limit);

        expect(listener).toHaveBeenCalledTimes(1);
        expect(listener.mock.calls[0][0].detail).toEqual({ pipelineCount });
      },
    );

    it('does nothing without an element', () => {
      expect(() => dispatchPipelinesCount(null, 1)).not.toThrow();
    });
  });
});
