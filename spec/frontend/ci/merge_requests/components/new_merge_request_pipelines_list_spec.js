import { GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { createMockSubscription } from 'mock-apollo-client';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { createAlert } from '~/alert';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import NewMergeRequestPipelinesList from '~/ci/merge_requests/components/new_merge_request_pipelines_list.vue';
import PipelinesList from '~/ci/common/pipelines_list/pipelines_list.vue';
import PipelinesTable from '~/ci/common/pipelines_table.vue';
import PipelinesEmptyState from '~/ci/common/empty_state/pipelines_empty_state.vue';
import PipelinesErrorState from '~/ci/common/empty_state/pipelines_error_state.vue';
import { PIPELINES_PER_PAGE } from '~/ci/pipelines_page/constants';
import getNewMergeRequestPipelines from '~/ci/merge_requests/graphql/queries/get_new_merge_request_pipelines.query.graphql';
import retryPipelineMutation from '~/ci/pipeline_details/graphql/mutations/retry_pipeline.mutation.graphql';
import cancelPipelineMutation from '~/ci/pipeline_details/graphql/mutations/cancel_pipeline.mutation.graphql';
import downstreamPipelineStatusUpdatedSubscription from '~/ci/merge_requests/graphql/subscriptions/downstream_pipeline_status_updated.subscription.graphql';
import mrPipelineStatusesUpdatedSubscription from '~/ci/merge_requests/graphql/subscriptions/mr_pipeline_statuses_updated.subscription.graphql';
import newMergeRequestPipelineStatusesUpdatedSubscription from '~/ci/merge_requests/graphql/subscriptions/new_merge_request_pipeline_statuses_updated.subscription.graphql';
import {
  generateMockDownstreamPipeline,
  generateMockPipeline,
  generateNewMRPipelinesResponse,
} from '../mock_data';

jest.mock('~/alert');

Vue.use(VueApollo);

const defaultProps = {
  sourceProjectFullPath: 'fork/project',
  targetProjectFullPath: 'group/project',
  sourceBranch: 'feature',
  sourceSha: 'abc123',
  targetBranch: 'main',
  pipelinesCountLimit: 100,
};

const mutationResponse = (mutationType, errors = []) => ({
  data: { [mutationType]: { errors, __typename: 'PipelineRetryPayload' } },
});

describe('NewMergeRequestPipelinesList', () => {
  let wrapper;
  let pipelinesHandler;
  let retryHandler;
  let cancelHandler;
  let pipelineSubscriptionHandler;
  let downstreamSubscriptionHandler;
  let headCommitSubscriptionHandler;
  let headCommitSubscription;

  const createComponent = ({ props = {} } = {}) => {
    const apolloProvider = createMockApollo([
      [getNewMergeRequestPipelines, pipelinesHandler],
      [retryPipelineMutation, retryHandler],
      [cancelPipelineMutation, cancelHandler],
    ]);
    apolloProvider.defaultClient.setRequestHandler(
      mrPipelineStatusesUpdatedSubscription,
      pipelineSubscriptionHandler,
    );
    apolloProvider.defaultClient.setRequestHandler(
      downstreamPipelineStatusUpdatedSubscription,
      downstreamSubscriptionHandler,
    );
    apolloProvider.defaultClient.setRequestHandler(
      newMergeRequestPipelineStatusesUpdatedSubscription,
      headCommitSubscriptionHandler,
    );

    wrapper = shallowMountExtended(NewMergeRequestPipelinesList, {
      stubs: { PipelinesList },
      propsData: { ...defaultProps, ...props },
      apolloProvider,
    });
  };

  const findTable = () => wrapper.findComponent(PipelinesTable);
  const findLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const findEmptyState = () => wrapper.findComponent(PipelinesEmptyState);
  const findErrorState = () => wrapper.findComponent(PipelinesErrorState);
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);

  beforeEach(() => {
    pipelinesHandler = jest.fn().mockResolvedValue(generateNewMRPipelinesResponse({ count: 2 }));
    retryHandler = jest.fn().mockResolvedValue(mutationResponse('pipelineRetry'));
    cancelHandler = jest.fn().mockResolvedValue(mutationResponse('pipelineCancel'));
    pipelineSubscriptionHandler = jest.fn(() => createMockSubscription());
    downstreamSubscriptionHandler = jest.fn(() => createMockSubscription());
    headCommitSubscriptionHandler = jest.fn(() => {
      headCommitSubscription = createMockSubscription();
      return headCommitSubscription;
    });
  });

  describe('live updates', () => {
    it('subscribes to each running pipeline and its running downstream pipelines', async () => {
      const response = generateNewMRPipelinesResponse({ count: 2, status: 'RUNNING' });
      response.data.project.newMergeRequestPipelines.nodes[0].downstream = {
        count: 2,
        nodes: [
          generateMockDownstreamPipeline({ id: '100', status: 'RUNNING' }),
          generateMockDownstreamPipeline({ id: '101', status: 'SUCCESS' }),
        ],
        __typename: 'PipelineConnection',
      };
      pipelinesHandler.mockResolvedValue(response);

      createComponent();
      await waitForPromises();

      expect(pipelineSubscriptionHandler.mock.calls.map(([vars]) => vars.pipelineId)).toEqual([
        'gid://gitlab/Ci::Pipeline/1',
        'gid://gitlab/Ci::Pipeline/2',
      ]);
      expect(downstreamSubscriptionHandler).toHaveBeenCalledTimes(1);
      expect(downstreamSubscriptionHandler).toHaveBeenCalledWith({
        pipelineId: 'gid://gitlab/Ci::Pipeline/100',
      });
    });

    it('does not subscribe to finished pipelines', async () => {
      createComponent();
      await waitForPromises();

      expect(pipelineSubscriptionHandler).not.toHaveBeenCalled();
    });

    it('subscribes to pipelines of the head commit in the source project', async () => {
      createComponent();
      await waitForPromises();

      expect(headCommitSubscriptionHandler).toHaveBeenCalledWith({
        projectFullPath: 'fork/project',
        sha: 'abc123',
      });
    });

    it('does not subscribe to the head commit without a SHA', async () => {
      createComponent({ props: { sourceSha: '' } });
      await waitForPromises();

      expect(headCommitSubscriptionHandler).not.toHaveBeenCalled();
    });

    describe('when a pipeline that is not listed changes on the head commit', () => {
      const branchPipeline = (attrs = {}) => ({
        ...generateMockPipeline({ id: '999' }),
        type: 'branch',
        ref: 'feature',
        source: 'push',
        ...attrs,
      });

      const sendPipeline = async (pipeline) => {
        headCommitSubscription.next({ data: { ciPipelineStatusesUpdated: pipeline } });
        await waitForPromises();
      };

      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('loads the list again for a branch pipeline of the source branch', async () => {
        await sendPipeline(branchPipeline());

        expect(pipelinesHandler).toHaveBeenCalledTimes(2);
      });

      it.each`
        description                   | attrs
        ${'a tag pipeline'}           | ${{ type: 'tag', ref: 'v1.0' }}
        ${'a merge request pipeline'} | ${{ type: 'merge_request', source: 'merge_request_event' }}
        ${'a child pipeline'}         | ${{ source: 'parent_pipeline' }}
        ${'another branch'}           | ${{ ref: 'other' }}
      `('does not load the list again for $description', async ({ attrs }) => {
        await sendPipeline(branchPipeline(attrs));

        expect(pipelinesHandler).toHaveBeenCalledTimes(1);
      });

      it('does not load the list again when another page is shown', async () => {
        pipelinesHandler.mockResolvedValue(
          generateNewMRPipelinesResponse({ count: 2, pageInfo: { hasPreviousPage: true } }),
        );
        findPagination().vm.$emit('next');
        await waitForPromises();

        await sendPipeline(branchPipeline());

        expect(pipelinesHandler).toHaveBeenCalledTimes(2);
      });

      it('loads the list again after paging back to the first page', async () => {
        pipelinesHandler.mockResolvedValueOnce(
          generateNewMRPipelinesResponse({ count: 2, pageInfo: { hasPreviousPage: true } }),
        );
        findPagination().vm.$emit('next');
        await waitForPromises();
        findPagination().vm.$emit('prev');
        await waitForPromises();

        await sendPipeline(branchPipeline());

        expect(pipelinesHandler).toHaveBeenCalledTimes(4);
        expect(pipelinesHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({ first: PIPELINES_PER_PAGE, last: null, before: null }),
        );
      });
    });

    it('does not load the list again when a listed pipeline changes', async () => {
      createComponent();
      await waitForPromises();

      headCommitSubscription.next({
        data: {
          ciPipelineStatusesUpdated: {
            ...generateMockPipeline({ id: '1' }),
            type: 'branch',
            ref: 'feature',
            source: 'push',
          },
        },
      });
      await waitForPromises();

      expect(pipelinesHandler).toHaveBeenCalledTimes(1);
    });
  });

  it('shows the loading icon while loading', () => {
    createComponent();

    expect(findLoadingIcon().exists()).toBe(true);
    expect(findTable().exists()).toBe(false);
  });

  describe('when the query succeeds', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('loads the pipelines of the unsaved merge request from the source project', () => {
      expect(pipelinesHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          fullPath: 'fork/project',
          sourceBranch: 'feature',
          targetBranch: 'main',
          targetProjectPath: 'group/project',
          countLimit: 100,
        }),
      );
    });

    it('renders the pipelines', () => {
      expect(findTable().props('pipelines')).toHaveLength(2);
      expect(findEmptyState().exists()).toBe(false);
      expect(findErrorState().exists()).toBe(false);
    });

    it('loads the next page', async () => {
      findPagination().vm.$emit('next');
      await waitForPromises();

      expect(pipelinesHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ first: 15, after: 'eyJpZCI6IjY3NSJ9' }),
      );
    });

    it('refetches the pipelines after a job action', async () => {
      findTable().vm.$emit('job-action-executed');
      await waitForPromises();

      expect(pipelinesHandler).toHaveBeenCalledTimes(2);
    });
  });

  it('sends null for the optional target arguments when they are not set', async () => {
    createComponent({ props: { targetBranch: '', targetProjectFullPath: '' } });
    await waitForPromises();

    expect(pipelinesHandler).toHaveBeenCalledWith(
      expect.objectContaining({ targetBranch: null, targetProjectPath: null }),
    );
  });

  it('does not render pagination when there is only one page', async () => {
    pipelinesHandler.mockResolvedValue(
      generateNewMRPipelinesResponse({ count: 2, pageInfo: { hasNextPage: false } }),
    );
    createComponent();
    await waitForPromises();

    expect(findPagination().exists()).toBe(false);
  });

  it('renders the empty state when there are no pipelines', async () => {
    pipelinesHandler.mockResolvedValue(generateNewMRPipelinesResponse({ count: 0 }));
    createComponent();
    await waitForPromises();

    expect(findEmptyState().props('title')).toBe('There are currently no pipelines.');
    expect(findTable().exists()).toBe(false);
  });

  it('renders the error state when the query fails', async () => {
    pipelinesHandler.mockRejectedValue(new Error('GraphQL error'));
    createComponent();
    await waitForPromises();

    expect(findErrorState().exists()).toBe(true);
    expect(findTable().exists()).toBe(false);
  });

  describe.each`
    event                | mutationType        | getHandler             | message
    ${'retry-pipeline'}  | ${'pipelineRetry'}  | ${() => retryHandler}  | ${'The pipeline could not be retried.'}
    ${'cancel-pipeline'} | ${'pipelineCancel'} | ${() => cancelHandler} | ${'The pipeline could not be canceled.'}
  `('when the table emits $event', ({ event, mutationType, getHandler, message }) => {
    const pipeline = { id: 'gid://gitlab/Ci::Pipeline/1' };

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('runs the mutation and refetches the pipelines', async () => {
      findTable().vm.$emit(event, pipeline);
      await waitForPromises();

      expect(getHandler()).toHaveBeenCalledWith({ id: pipeline.id });
      expect(pipelinesHandler).toHaveBeenCalledTimes(2);
    });

    it('shows an alert when the mutation returns errors', async () => {
      getHandler().mockResolvedValue(mutationResponse(mutationType, ['error']));

      findTable().vm.$emit(event, pipeline);
      await waitForPromises();

      expect(createAlert).toHaveBeenCalledWith({
        message,
        captureError: true,
        error: new Error('error'),
      });
      expect(pipelinesHandler).toHaveBeenCalledTimes(1);
    });

    it('shows an alert when the request fails', async () => {
      const error = new Error('Network error');
      getHandler().mockRejectedValue(error);

      findTable().vm.$emit(event, pipeline);
      await waitForPromises();

      expect(createAlert).toHaveBeenCalledWith({
        message,
        captureError: true,
        error: expect.any(Error),
      });
      expect(pipelinesHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe('badge count', () => {
    // The API returns limit + 1 when there are more pipelines than the limit.
    it.each`
      pipelinesCountLimit | count | badge
      ${1}                | ${2}  | ${'1+'}
      ${2}                | ${2}  | ${'2'}
    `(
      'sends $badge for a count of $count with a limit of $pipelinesCountLimit',
      async ({ pipelinesCountLimit, count, badge }) => {
        pipelinesHandler.mockResolvedValue(generateNewMRPipelinesResponse({ count }));
        const container = document.createElement('div');
        document.body.appendChild(container);
        const listener = jest.fn();
        container.addEventListener('update-pipelines-count', listener);

        try {
          createComponent({ props: { pipelinesCountLimit } });
          container.appendChild(wrapper.vm.$el);
          await waitForPromises();

          expect(listener).toHaveBeenCalledTimes(1);
          expect(listener.mock.calls[0][0].detail.pipelineCount).toBe(badge);
        } finally {
          container.remove();
        }
      },
    );
  });
});
