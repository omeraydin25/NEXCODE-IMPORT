<script>
import { GlLink, GlSprintf, GlAlert } from '@gitlab/ui';

import { createAlert } from '~/alert';
import Api from '~/api';
import { helpPagePath } from '~/helpers/help_page_helper';
import PipelinesList from '~/ci/common/pipelines_list/pipelines_list.vue';
import {
  cancelPipeline as requestPipelineCancel,
  dispatchPipelinesCount,
  retryPipeline as requestPipelineRetry,
} from '~/ci/common/pipelines_list/utils';
import RunPipelineButton from '~/ci/common/run_pipeline_button.vue';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import { __ } from '~/locale';

import { getIdFromGraphQLId, setupQueryPollingByVisibility } from '~/graphql_shared/utils';
import { HTTP_STATUS_UNAUTHORIZED } from '~/lib/utils/http_status';
import { PIPELINES_PER_PAGE } from '~/ci/pipelines_page/constants';
import { PIPELINE_ALIVE_STATUSES } from '~/ci/constants';
import { createSubscriptionsCollection } from '~/ci/utils';
import { MAX_RENDERED_DOWNSTREAM_PIPELINES } from '~/ci/pipeline_mini_graph/constants';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';

import getMergeRequestSinglePipeline from '../graphql/queries/get_merge_request_single_pipeline.query.graphql';
import getMergeRequestPipelines from '../graphql/queries/get_merge_request_pipelines.query.graphql';
import getPipelinesDownstream from '../graphql/queries/get_pipelines_downstream.query.graphql';
import getPipelineCreationRequests from '../graphql/queries/get_pipeline_creation_requests.query.graphql';

import mrPipelineStatusesUpdatedSubscription from '../graphql/subscriptions/mr_pipeline_statuses_updated.subscription.graphql';
import downstreamPipelineStatusUpdatedSubscription from '../graphql/subscriptions/downstream_pipeline_status_updated.subscription.graphql';
import pipelineCreationRequestsUpdatedSubscription from '../graphql/subscriptions/pipeline_creation_requests_updated.subscription.graphql';

import {
  dismissedCreationAlertsStorageKey,
  hasAlertableFailureCountIncreased,
  nextDismissedCreationRequestIds,
} from '../utils';
import {
  MR_PIPELINE_TYPE_DETACHED,
  MR_PIPELINE_TYPE_MERGED_RESULT,
  MR_PIPELINE_TYPE_MERGE_TRAIN,
} from '../constants';
import ForkPipelineWarningModal from './fork_pipeline_warning_modal.vue';

const POLL_INTERVAL_MS = 60 * 1000;

export default {
  name: 'PipelinesTableWrapper',
  components: {
    ForkPipelineWarningModal,
    GlAlert,
    GlLink,
    GlSprintf,
    LocalStorageSync,
    PipelinesList,
    RunPipelineButton,
  },
  props: {
    canCreatePipelineInTargetProject: {
      type: Boolean,
      required: false,
      default: false,
    },
    sourceProjectFullPath: {
      type: String,
      required: false,
      default: '',
    },
    targetProjectFullPath: {
      type: String,
      required: false,
      default: '',
    },
    projectId: {
      type: String,
      required: false,
      default: '',
    },
    mergeRequestId: {
      type: Number,
      required: false,
      default: null,
    },
  },
  data() {
    return {
      hasError: false,
      hasLoadedPipelines: false,
      isCallingPostMergeRequestPipeline: false,
      isForkPipelineWarningVisible: false,
      pipelines: {
        mergeRequest: null,
        nodes: [],
        pageInfo: {},
        count: 0,
      },
      pagination: {
        first: PIPELINES_PER_PAGE,
        last: null,
        after: '',
        before: '',
      },
      forcedAliveParentIds: [],
      forcedAliveDownstreamIds: [],
      downstreamPipelines: {},
      pipelineCreationRequests: [],
      showCreationFailedAlert: false,
      dismissedCreationRequestIds: [],
      isCreatingPipeline: false,
      loaderTimeout: null,
      mergeRequestGid: null,

      pollingVisibilityCleanups: [],
    };
  },
  apollo: {
    pipelines: {
      query: getMergeRequestPipelines,
      context: {
        featureCategory: 'continuous_integration',
      },
      // Ensure we keep an updated state in long running tab sessions, in case subscriptions drop updates.
      pollInterval: POLL_INTERVAL_MS,
      variables() {
        return {
          fullPath: this.targetProjectFullPath,
          mergeRequestIid: String(this.mergeRequestId),
          first: this.pagination.first,
          last: this.pagination.last,
          after: this.pagination.after,
          before: this.pagination.before,
        };
      },
      update(data) {
        this.hasError = false;
        this.hasLoadedPipelines = true;

        const mrDetails = data?.project?.mergeRequest;
        const mergeRequest = mrDetails
          ? {
              id: mrDetails.id,
              iid: mrDetails.iid,
              title: mrDetails.title,
              webPath: mrDetails.webPath,
              sourceBranch: mrDetails.sourceBranch,
            }
          : null;

        return {
          mergeRequest,
          nodes: mrDetails?.pipelines?.nodes || [],
          pageInfo: mrDetails?.pipelines?.pageInfo || {},
          count: mrDetails?.pipelines?.count || 0,
        };
      },
      error() {
        this.hasError = true;
      },
    },
    downstreamPipelines: {
      query: getPipelinesDownstream,
      context: {
        featureCategory: 'continuous_integration',
      },
      // Ensure we keep an updated state in long running tab sessions, in case subscriptions drop updates.
      pollInterval: POLL_INTERVAL_MS,
      variables() {
        return {
          fullPath: this.targetProjectFullPath,
          mergeRequestIid: String(this.mergeRequestId),
          ids: this.displayedPipelineIds,
        };
      },
      skip() {
        return this.displayedPipelineIds.length === 0;
      },
      update(data) {
        const nodes = data?.project?.mergeRequest?.pipelines?.nodes || [];
        return nodes.reduce((acc, node) => {
          acc[node.id] = node.downstream;
          return acc;
        }, {});
      },
      error(error) {
        Sentry.captureException(error);
      },
    },
    pipelineCreationRequests: {
      query: getPipelineCreationRequests,
      context: {
        featureCategory: 'continuous_integration',
      },
      variables() {
        return {
          fullPath: this.targetProjectFullPath,
          mergeRequestIid: String(this.mergeRequestId),
        };
      },
      update(data) {
        if (data.project?.mergeRequest) {
          const { pipelineCreationRequests, id } = data.project.mergeRequest;
          this.mergeRequestGid = id;
          return pipelineCreationRequests;
        }
        return [];
      },
      subscribeToMore: {
        document: pipelineCreationRequestsUpdatedSubscription,
        variables() {
          return { mergeRequestId: this.mergeRequestGid };
        },
        skip() {
          return !this.mergeRequestGid;
        },
      },
    },
  },
  computed: {
    /**
     * SUCCEEDED pipeline-creation requests whose pipeline is newer than the newest one the
     * server has returned and is not already in the list. These are prepended optimistically
     * so a freshly-created pipeline shows immediately, before the connection query catches up.
     */
    newPipelines() {
      if (!this.hasLoadedPipelines) return [];

      const cacheNodes = this.pipelines.nodes;
      const existingIds = new Set(cacheNodes.map((pipeline) => pipeline.id));
      const newestId = cacheNodes[0] ? getIdFromGraphQLId(cacheNodes[0].id) : 0;

      return this.pipelineCreationRequests
        .filter(
          (request) =>
            request.status === 'SUCCEEDED' &&
            request.pipeline &&
            !existingIds.has(request.pipeline.id) &&
            getIdFromGraphQLId(request.pipeline.id) > newestId,
        )
        .map((request) => request.pipeline)
        .sort((a, b) => getIdFromGraphQLId(b.id) - getIdFromGraphQLId(a.id));
    },
    /**
     * Ids of every pipeline about to be displayed (connection nodes + optimistic new pipelines),
     * used to fetch their downstream data.
     */
    displayedPipelineIds() {
      return [...this.newPipelines, ...this.pipelines.nodes].map((pipeline) => pipeline.id);
    },
    displayedPipelinesWithDownstream() {
      const { mergeRequest } = this.pipelines;
      const seen = new Set();

      return [...this.newPipelines, ...this.pipelines.nodes].reduce((acc, pipeline) => {
        if (seen.has(pipeline.id)) return acc;
        seen.add(pipeline.id);

        const downstream = this.downstreamPipelines[pipeline.id];
        acc.push({
          ...pipeline,
          ...(mergeRequest && { mergeRequest }),
          ...(downstream && { downstream }),
        });
        return acc;
      }, []);
    },
    totalPipelineCount() {
      return this.pipelines.count + this.newPipelines.length;
    },
    hasPipelines() {
      return this.displayedPipelinesWithDownstream.length > 0;
    },
    isLoading() {
      return this.$apollo.queries.pipelines.loading;
    },
    latestPipeline() {
      return this.displayedPipelinesWithDownstream[0];
    },
    pageInfo() {
      return this.pipelines.pageInfo || {};
    },
    shouldRenderEmptyState() {
      return !this.hasPipelines && !(this.hasError && !this.isLoading);
    },
    /**
     * The "Run pipeline" button is rendered when the latest pipeline is a
     * merge request pipeline (detached, merged-results, or merge train).
     * When the latest pipeline is sourced from a push/branch, we hide the
     * button to avoid suggesting an action the project's CI config may not
     * support.
     *
     * @returns {Boolean}
     */
    canRenderPipelineButton() {
      return this.isLatestPipelineMergeRequestEventPipeline;
    },
    isForkMergeRequest() {
      return this.sourceProjectFullPath !== this.targetProjectFullPath;
    },
    isLatestPipelineCreatedInTargetProject() {
      return this.latestPipeline?.project?.fullPath === this.targetProjectFullPath;
    },
    shouldShowSecurityWarning() {
      return (
        this.canCreatePipelineInTargetProject &&
        this.isForkMergeRequest &&
        !this.isLatestPipelineCreatedInTargetProject
      );
    },
    /**
     * Checks if the latest pipeline is a merge request pipeline: detached,
     * merged-results, or merge train.
     *
     * @returns {Boolean}
     */
    isLatestPipelineMergeRequestEventPipeline() {
      const eventType = this.latestPipeline?.mergeRequestEventType;
      return (
        eventType === MR_PIPELINE_TYPE_DETACHED ||
        eventType === MR_PIPELINE_TYPE_MERGED_RESULT ||
        eventType === MR_PIPELINE_TYPE_MERGE_TRAIN
      );
    },
    aliveParentIds() {
      const ids = new Set([
        ...this.displayedPipelinesWithDownstream
          .filter((p) => PIPELINE_ALIVE_STATUSES.includes(p.detailedStatus?.name))
          .map((p) => p.id),
        ...this.forcedAliveParentIds,
      ]);
      return [...ids].sort();
    },
    aliveDownstreamIds() {
      const ids = new Set();
      for (const pipeline of this.displayedPipelinesWithDownstream) {
        const downstreamNodes = (pipeline.downstream?.nodes || []).slice(
          0,
          MAX_RENDERED_DOWNSTREAM_PIPELINES,
        );
        for (const downstream of downstreamNodes) {
          if (
            PIPELINE_ALIVE_STATUSES.includes(downstream.detailedStatus?.name) ||
            this.forcedAliveDownstreamIds.includes(downstream.id)
          ) {
            ids.add(downstream.id);
          }
        }
      }
      return [...ids];
    },
    hasInProgressCreationRequests() {
      return this.requestLengthByStatus(this.pipelineCreationRequests, 'IN_PROGRESS') > 0;
    },
    dismissedCreationAlertsStorageKey() {
      return dismissedCreationAlertsStorageKey(this.targetProjectFullPath, this.mergeRequestId);
    },
    showRunPipelineButtonLoader() {
      return this.isCallingPostMergeRequestPipeline || this.hasInProgressCreationRequests;
    },
  },
  watch: {
    totalPipelineCount(count) {
      dispatchPipelinesCount(this.$el, count);
    },
    pipelineCreationRequests: {
      handler(newRequests, oldRequests) {
        const hasInProgress = this.requestLengthByStatus(newRequests, 'IN_PROGRESS') > 0;

        if (hasInProgress) {
          this.startDebouncedPipelineLoader();
        } else {
          this.stopDebouncedPipelineLoader();
        }

        this.showCreationFailedAlert = hasAlertableFailureCountIncreased(
          oldRequests,
          newRequests,
          this.dismissedCreationRequestIds,
        );
      },
      deep: true,
      immediate: true,
    },
    aliveParentIds(ids) {
      this.parentSubscriptions.syncSubscriptions(ids, (pipelineId) => {
        const { unsubscribe } = this.$apollo.queries.pipelines.subscribeToMore({
          document: mrPipelineStatusesUpdatedSubscription,
          variables: { pipelineId },
          onError: (error) => {
            Sentry.captureException(error);
          },
        });
        return unsubscribe;
      });
    },
    aliveDownstreamIds(ids) {
      this.downstreamSubscriptions.syncSubscriptions(ids, (pipelineId) => {
        const { unsubscribe } = this.$apollo.queries.pipelines.subscribeToMore({
          document: downstreamPipelineStatusUpdatedSubscription,
          variables: { pipelineId },
          onError: (error) => {
            Sentry.captureException(error);
          },
        });
        return unsubscribe;
      });
    },
  },
  created() {
    this.parentSubscriptions = createSubscriptionsCollection();
    this.downstreamSubscriptions = createSubscriptionsCollection();
  },
  mounted() {
    this.pollingVisibilityCleanups.push(
      setupQueryPollingByVisibility(this.$apollo.queries.pipelines, POLL_INTERVAL_MS),
    );
    this.pollingVisibilityCleanups.push(
      setupQueryPollingByVisibility(this.$apollo.queries.downstreamPipelines, POLL_INTERVAL_MS),
    );
  },
  beforeUnmount() {
    clearTimeout(this.loaderTimeout);
    this.pollingVisibilityCleanups.forEach((cleanup) => cleanup?.());
    this.clearAllSubscriptions();
  },
  methods: {
    async cancelPipeline(pipeline) {
      if (await requestPipelineCancel(this.$apollo, pipeline))
        this.refetchSinglePipeline(pipeline.id);
    },
    async retryPipeline(pipeline) {
      this.forcedAliveParentIds = [...new Set([...this.forcedAliveParentIds, pipeline.id])];
      if (await requestPipelineRetry(this.$apollo, pipeline))
        this.refetchSinglePipeline(pipeline.id);
    },
    clearAllSubscriptions() {
      this.parentSubscriptions.unsubscribeAll();
      this.downstreamSubscriptions.unsubscribeAll();
    },
    /**
     * Refetch a single pipeline over the network. The result writes into the same normalized
     * Pipeline entity the connection references, so the rendered row updates without any manual
     * merge.
     */
    async refetchSinglePipeline(pipelineGid) {
      try {
        await this.$apollo.query({
          query: getMergeRequestSinglePipeline,
          variables: {
            fullPath: this.targetProjectFullPath,
            id: pipelineGid,
          },
          fetchPolicy: 'network-only',
          context: {
            featureCategory: 'continuous_integration',
          },
        });
      } catch (error) {
        Sentry.captureException(error);
      }
    },
    onJobActionExecuted(pipeline) {
      // Force-alive so the pipeline stays subscribed even if the refetched status is not
      // yet alive.
      this.forcedAliveParentIds = [...new Set([...this.forcedAliveParentIds, pipeline.id])];

      const downstreamIds = (pipeline.downstream?.nodes || [])
        .slice(0, MAX_RENDERED_DOWNSTREAM_PIPELINES)
        .map((d) => d.id);
      if (downstreamIds.length) {
        this.forcedAliveDownstreamIds = [
          ...new Set([...this.forcedAliveDownstreamIds, ...downstreamIds]),
        ];
      }
      this.refetchSinglePipeline(pipeline.id);
      // A job action (e.g. playing a manual bridge job) can create a new downstream pipeline,
      // so refresh the separately-fetched downstream data too.
      this.$apollo.queries.downstreamPipelines.refetch();
    },
    /**
     * When the user clicks on the "Run pipeline" button
     * we need to make a post request and
     * to update the table content once the request is finished.
     *
     * We are emitting an event through the eventHub using the old pattern
     * to make use of the code in mixins/pipelines.js that handles all the
     * table events
     *
     */

    async onClickRunPipeline() {
      if (this.isCallingPostMergeRequestPipeline) return;

      try {
        this.isCallingPostMergeRequestPipeline = true;
        this.startDebouncedPipelineLoader();

        await Api.postMergeRequestPipeline(this.projectId, {
          mergeRequestId: this.mergeRequestId,
        });
      } catch (e) {
        const unauthorized = e.response?.status === HTTP_STATUS_UNAUTHORIZED;
        let errorMessage = __(
          'An error occurred while trying to run a new pipeline for this merge request.',
        );

        if (unauthorized) {
          errorMessage = __('You do not have permission to run a pipeline on this branch.');
        }

        createAlert({
          message: errorMessage,
          primaryButton: {
            text: __('Learn more'),
            link: helpPagePath('ci/pipelines/merge_request_pipelines.md'),
          },
        });
      } finally {
        this.isCallingPostMergeRequestPipeline = false;
      }
    },
    tryRunPipeline() {
      if (!this.shouldShowSecurityWarning) {
        this.onClickRunPipeline();
      } else {
        this.isForkPipelineWarningVisible = true;
      }
    },
    nextPage() {
      this.forcedAliveParentIds = [];
      this.forcedAliveDownstreamIds = [];
      this.clearAllSubscriptions();
      this.pagination = {
        after: this.pageInfo?.endCursor || '',
        before: '',
        first: PIPELINES_PER_PAGE,
        last: null,
      };
    },

    prevPage() {
      this.forcedAliveParentIds = [];
      this.forcedAliveDownstreamIds = [];
      this.clearAllSubscriptions();
      this.pagination = {
        after: '',
        before: this.pageInfo?.startCursor || '',
        first: null,
        last: PIPELINES_PER_PAGE,
      };
    },

    dismissCreationFailedAlert() {
      this.dismissedCreationRequestIds = nextDismissedCreationRequestIds(
        this.pipelineCreationRequests,
        this.dismissedCreationRequestIds,
      );
      this.showCreationFailedAlert = false;
    },
    requestLengthByStatus(requests, status) {
      return requests.filter((r) => r.status === status).length;
    },
    startDebouncedPipelineLoader() {
      if (this.loaderTimeout) clearTimeout(this.loaderTimeout);
      this.loaderTimeout = setTimeout(() => {
        this.isCreatingPipeline = true;
      }, DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
    },
    stopDebouncedPipelineLoader() {
      if (this.loaderTimeout) {
        clearTimeout(this.loaderTimeout);
        this.loaderTimeout = null;
      }
      this.isCreatingPipeline = false;
    },
  },
  mrPipelinesDocsPath: helpPagePath('ci/pipelines/merge_request_pipelines.md', {
    anchor: 'prerequisites',
  }),
  userPermissionsDocsPath: helpPagePath('user/permissions.md', {
    anchor: 'project-cicd',
  }),
};
</script>
<template>
  <div class="content-list pipelines">
    <local-storage-sync
      v-model="dismissedCreationRequestIds"
      :storage-key="dismissedCreationAlertsStorageKey"
    />
    <gl-alert v-if="showCreationFailedAlert" variant="danger" @dismiss="dismissCreationFailedAlert">
      {{ s__('Pipeline|Pipeline creation failed. Please try again.') }}
    </gl-alert>
    <pipelines-list
      :pipelines="displayedPipelinesWithDownstream"
      :page-info="pageInfo"
      :is-loading="isLoading"
      :has-error="hasError"
      :is-creating-pipeline="isCreatingPipeline"
      @cancel-pipeline="cancelPipeline"
      @retry-pipeline="retryPipeline"
      @job-action-executed="onJobActionExecuted"
      @prev="prevPage"
      @next="nextPage"
    >
      <template #empty-state-description>
        <gl-sprintf
          :message="
            s__(
              `Pipeline|To run a merge request pipeline, the jobs in the CI/CD configuration file %{ciDocsLinkStart}must be configured%{ciDocsLinkEnd} to run in merge request pipelines
      and you must have %{permissionDocsLinkStart}sufficient permissions%{permissionDocsLinkEnd} in the source project.`,
            )
          "
        >
          <template #ciDocsLink="{ content }">
            <gl-link
              :href="$options.mrPipelinesDocsPath"
              target="_blank"
              data-testid="mr-pipelines-docs-link"
              >{{ content }}</gl-link
            >
          </template>
          <template #permissionDocsLink="{ content }">
            <gl-link
              :href="$options.userPermissionsDocsPath"
              target="_blank"
              data-testid="user-permissions-docs-link"
              >{{ content }}</gl-link
            >
          </template>
        </gl-sprintf>
      </template>

      <template #empty-state-actions>
        <div class="gl-align-middle">
          <run-pipeline-button
            variant="confirm"
            :is-loading="showRunPipelineButtonLoader"
            :merge-request-id="mergeRequestId"
            @run-pipeline="tryRunPipeline"
          />
        </div>
      </template>

      <template v-if="canRenderPipelineButton" #before-table>
        <div class="gl-flex gl-w-full gl-justify-end gl-px-4 gl-pt-3 @md/panel:gl-hidden">
          <run-pipeline-button
            class="gl-mb-3 gl-mt-3 gl-w-full @md/panel:gl-w-auto"
            :is-loading="showRunPipelineButtonLoader"
            :merge-request-id="mergeRequestId"
            @run-pipeline="tryRunPipeline"
          />
        </div>
      </template>

      <template v-if="canRenderPipelineButton" #table-header-actions>
        <run-pipeline-button
          :is-loading="showRunPipelineButtonLoader"
          :merge-request-id="mergeRequestId"
          @run-pipeline="tryRunPipeline"
        />
      </template>
    </pipelines-list>

    <fork-pipeline-warning-modal
      v-if="canRenderPipelineButton || shouldRenderEmptyState"
      v-model="isForkPipelineWarningVisible"
      @confirm="onClickRunPipeline"
    />
  </div>
</template>
