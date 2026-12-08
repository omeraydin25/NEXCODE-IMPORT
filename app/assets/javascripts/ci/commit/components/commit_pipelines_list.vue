<script>
import * as Sentry from '~/sentry/sentry_browser_wrapper';

import PipelinesList from '~/ci/common/pipelines_list/pipelines_list.vue';
import {
  cancelPipeline as requestPipelineCancel,
  dispatchPipelinesCount,
  retryPipeline as requestPipelineRetry,
} from '~/ci/common/pipelines_list/utils';
import { PIPELINES_PER_PAGE } from '~/ci/pipelines_page/constants';

import getCommitPipelines from '../graphql/queries/get_commit_pipelines.query.graphql';
import commitPipelineStatusesUpdatedSubscription from '../graphql/subscriptions/commit_pipeline_statuses_updated.subscription.graphql';

// Same limit as the server-rendered badge, which shows `<limit>+` above it.
const PIPELINES_COUNT_LIMIT = 1000;

export default {
  name: 'CommitPipelinesList',
  components: {
    PipelinesList,
  },
  props: {
    projectFullPath: {
      type: String,
      required: true,
    },
    commitSha: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      pipelines: {
        count: 0,
        nodes: [],
        pageInfo: {},
        projectId: '',
      },
      pipelinesError: false,
      page: 1,
      pagination: {
        first: PIPELINES_PER_PAGE,
        last: null,
        before: null,
        after: null,
      },
    };
  },
  apollo: {
    pipelines: {
      query: getCommitPipelines,
      variables() {
        return {
          fullPath: this.projectFullPath,
          sha: this.commitSha,
          first: this.pagination.first,
          last: this.pagination.last,
          before: this.pagination.before,
          after: this.pagination.after,
          countLimit: PIPELINES_COUNT_LIMIT,
        };
      },
      update(data) {
        this.pipelinesError = false;

        return {
          projectId: data?.project?.id || '',
          count: data?.project?.pipelines?.count || 0,
          nodes: data?.project?.pipelines?.nodes || [],
          pageInfo: data?.project?.pipelines?.pageInfo || {},
        };
      },
      error(err) {
        this.pipelinesError = true;
        Sentry.captureException(err);
      },
      subscribeToMore: {
        document: commitPipelineStatusesUpdatedSubscription,
        variables() {
          return {
            projectId: this.pipelines?.projectId,
            sha: this.commitSha,
          };
        },
        skip() {
          return !this.pipelines?.projectId;
        },
        updateQuery(previousData, { subscriptionData }) {
          const updated = subscriptionData.data.ciPipelineStatusesUpdated;
          const pipelines = previousData?.project?.pipelines;
          const nodes = pipelines?.nodes || [];
          const alreadyShown = nodes.some((node) => node.id === updated.id);

          if (alreadyShown || this.page > 1) {
            return previousData;
          }

          // Merge new pipeline into collection when on first page
          return {
            ...previousData,
            project: {
              ...previousData.project,
              pipelines: {
                ...pipelines,
                count: pipelines.count + 1,
                // Adds new pipeline at the top of the list
                nodes: [updated, ...nodes],
              },
            },
          };
        },
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.pipelines.loading;
    },
  },
  watch: {
    'pipelines.count': {
      handler(count) {
        dispatchPipelinesCount(this.$el, count, PIPELINES_COUNT_LIMIT);
      },
    },
  },
  methods: {
    retryPipeline(pipeline) {
      requestPipelineRetry(this.$apollo, pipeline);
    },
    cancelPipeline(pipeline) {
      requestPipelineCancel(this.$apollo, pipeline);
    },
    nextPage() {
      this.page += 1;

      this.pagination = {
        first: PIPELINES_PER_PAGE,
        last: null,
        before: null,
        after: this.pipelines?.pageInfo?.endCursor,
      };
    },
    prevPage() {
      this.page -= 1;

      if (this.page === 1) {
        // Returning to first page should reload the newest pipelines from scratch (no cursor):
        // Pipelines created while we were paginated appear at the top.
        this.pagination = {
          first: PIPELINES_PER_PAGE,
          last: null,
          before: null,
          after: null,
        };
      } else {
        this.pagination = {
          first: null,
          last: PIPELINES_PER_PAGE,
          before: this.pipelines?.pageInfo?.startCursor,
          after: null,
        };
      }
    },
  },
};
</script>
<template>
  <pipelines-list
    :pipelines="pipelines.nodes"
    :page-info="pipelines.pageInfo"
    :is-loading="isLoading"
    :has-error="pipelinesError"
    @cancel-pipeline="cancelPipeline"
    @retry-pipeline="retryPipeline"
    @next="nextPage"
    @prev="prevPage"
  />
</template>
