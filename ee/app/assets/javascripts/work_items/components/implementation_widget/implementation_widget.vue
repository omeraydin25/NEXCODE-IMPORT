<script>
import Visibility from 'visibilityjs';
import { createAlert } from '~/alert';
import { HTTP_STATUS_NOT_FOUND } from '~/lib/utils/http_status';
import { s__ } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { STATE_CLOSED } from '~/work_items/constants';
import { findWorkplanWidget } from 'ee/work_items/utils';
import { workItemAgentSessionsQueryOptions } from 'ee/ai/shared/widgets/work_item_agent_sessions_query';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import { restartWorkflow } from 'ee/rest_api';
import workItemAiSessionBuildQuery from 'ee/work_items/graphql/work_item_ai_session_build.query.graphql';
import workItemAgentPlanQuery from 'ee/work_items/graphql/work_item_agent_plan.query.graphql';
import workItemAgentPlanReadinessFeedbackQuery from 'ee/work_items/graphql/work_item_agent_plan_readiness_feedback.query.graphql';
import workItemAgentPlanUpdatedSubscription from 'ee/work_items/graphql/work_item_agent_plan.subscription.graphql';
import WorkItemReadiness from './work_item_readiness.vue';
import WorkItemWorkplan from './work_item_workplan.vue';
import {
  clearReadinessUrl,
  parseReadinessUrlState,
  writeReadinessUrl,
} from './use_readiness_drawer_state';
import {
  ACTIVE_RUN_POLL_INTERVAL_MS,
  GENERATION_STATUS_NEEDS_INPUT,
  GENERATION_STATUSES_ACTIVE,
  READINESS_SCORE_STATUS_EVALUATED,
  READINESS_SCORE_STATUS_EVALUATING,
  READINESS_SCORE_STATUSES,
} from './constants';
import {
  canImplementBuild,
  getBuildStatus,
  getDeveloperSessions,
  getSessionsKey,
  isReadinessRelevant,
} from './utils';

export default {
  name: 'ImplementationWidget',
  components: {
    WorkItemReadiness,
    WorkItemWorkplan,
  },
  mixins: [glFeatureFlagsMixin()],
  props: {
    workItem: {
      type: Object,
      required: true,
    },
    canUpdate: {
      type: Boolean,
      required: false,
      default: false,
    },
    workItemWebUrl: {
      type: String,
      required: false,
      default: '',
    },
    isInDrawer: {
      type: Boolean,
      required: false,
      default: false,
    },
    isPanelOpen: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['request-panel'],
  expose: ['refetchWorkplan', 'focusWorkplanContinueOnceShown'],
  data() {
    return {
      workplan: null,
      isRunActive: false,
      isFlowActionPending: false,
      isReadinessDrawerOpen: false,
      isReadinessRequestedByUrl: !this.isInDrawer && parseReadinessUrlState(),
      readinessScoreFeedbackHtml: null,
      hasFeedbackError: false,
      isFeedbackStale: false,
      agentSessions: [],
      hasLoadedSessions: false,
      isRefetchingSessions: false,
      isRetryingImplementation: false,
      unrestartableSessionIds: [],
      buildAiSession: null,
      hasBuildError: false,
      isBuildStale: false,
    };
  },
  apollo: {
    agentSessions: {
      ...workItemAgentSessionsQueryOptions(),
      result({ error, errors }) {
        if (!error && !errors?.length) this.hasLoadedSessions = true;
      },
      error(error) {
        Sentry.captureException(error);
      },
      // The response holds only `features.aiSession`, so an overwriting refetch would drop
      // the other features of the cached work item, such as the workplan.
      refetchWritePolicy: 'merge',
    },
    buildAiSession: {
      query: workItemAiSessionBuildQuery,
      variables() {
        return {
          id: this.workItemId,
        };
      },
      update(data) {
        return data?.workItem?.features?.aiSession ?? {};
      },
      result({ error, errors }) {
        if (!error && !errors?.length) {
          this.hasBuildError = false;
          this.isBuildStale = false;
        }
      },
      error(error) {
        this.hasBuildError = true;
        Sentry.captureException(error);
      },
      refetchWritePolicy: 'merge',
      fetchPolicy: 'network-only',
      nextFetchPolicy: 'cache-first',
    },
    workplan: {
      query: workItemAgentPlanQuery,
      variables() {
        return this.workplanVariables;
      },
      update(data) {
        return findWorkplanWidget(data?.workItem) || null;
      },
      error(error) {
        createAlert({
          message: s__(
            'WorkItem|Something went wrong when fetching the workplan. Please refresh this page.',
          ),
          captureError: true,
          error,
        });
      },
      subscribeToMore: {
        document: workItemAgentPlanUpdatedSubscription,
        variables() {
          return this.workplanVariables;
        },
      },
      pollInterval() {
        return this.shouldPollPlan ? ACTIVE_RUN_POLL_INTERVAL_MS : 0;
      },
      // A refetch overwrites by default, which drops every other widget the work item has
      // cached and refetches the whole work item. Merging keeps them, as polling already does.
      refetchWritePolicy: 'merge',
    },
    // Fetched by its own query so opening the drawer never changes the variables of the
    // polled `workplan` query above. vue-apollo rebuilds a query whose variables change,
    // and the rebuilt query loses its `pollInterval`.
    readinessScoreFeedbackHtml: {
      query: workItemAgentPlanReadinessFeedbackQuery,
      variables() {
        return {
          id: this.workItemId,
        };
      },
      skip() {
        return !this.isReadinessDrawerOpen;
      },
      update(data) {
        return findWorkplanWidget(data?.workItem)?.readinessScoreFeedbackHtml ?? null;
      },
      watchLoading(isLoading) {
        if (isLoading) {
          this.hasFeedbackError = false;
          this.isFeedbackStale = false;
        }
      },
      result({ loading, error, errors }) {
        if (!loading && !error && !errors?.length) {
          this.hasFeedbackError = false;
          this.refreshStaleFeedback();
        }
      },
      error(error) {
        this.hasFeedbackError = true;
        Sentry.captureException(error);
      },
      refetchWritePolicy: 'merge',
    },
  },
  computed: {
    workItemId() {
      return this.workItem.id;
    },
    isWorkItemClosed() {
      return this.workItem.state === STATE_CLOSED;
    },
    workplanVariables() {
      return {
        id: this.workItemId,
      };
    },
    isGenerationActive() {
      return GENERATION_STATUSES_ACTIVE.includes(this.workplan?.generationStatus);
    },
    isAwaitingInput() {
      return (
        this.workplan?.generationStatus === GENERATION_STATUS_NEEDS_INPUT &&
        !this.isFlowActionPending
      );
    },
    shouldPollPlan() {
      return (
        !this.isAwaitingInput &&
        (this.isRunActive ||
          this.isGenerationActive ||
          this.readinessScoreStatus === READINESS_SCORE_STATUS_EVALUATING)
      );
    },
    isLoadingPlan() {
      return this.$apollo.queries.workplan.loading && !this.workplan;
    },
    isLoadingFeedback() {
      return this.isReadinessDrawerOpen && this.$apollo.queries.readinessScoreFeedbackHtml.loading;
    },
    readinessScore() {
      return this.workplan?.readinessScore ?? null;
    },
    isReadinessRelevant() {
      return this.hasBuildError || isReadinessRelevant(this.build);
    },
    hasScore() {
      return Number.isFinite(this.readinessScore);
    },
    readinessScoreStatus() {
      return (
        this.workplan?.readinessScoreStatus ??
        (this.hasScore ? READINESS_SCORE_STATUS_EVALUATED : null)
      );
    },
    showReadiness() {
      if (!this.isReadinessRelevant) return false;
      if (this.isRunActive && this.readinessScoreStatus !== READINESS_SCORE_STATUS_EVALUATING) {
        return false;
      }
      if (this.readinessScoreStatus === READINESS_SCORE_STATUS_EVALUATED) return this.hasScore;

      return (
        READINESS_SCORE_STATUSES.includes(this.readinessScoreStatus) &&
        Boolean(this.workplan?.hasContent)
      );
    },
    isScoreShown() {
      return this.showReadiness && this.readinessScoreStatus === READINESS_SCORE_STATUS_EVALUATED;
    },
    feedbackSource() {
      return { score: this.readinessScore, isGenerationActive: this.isGenerationActive };
    },
    developerSessions() {
      return getDeveloperSessions(this.agentSessions);
    },
    developerSessionsKey() {
      return getSessionsKey(this.developerSessions);
    },
    loadedDeveloperSessionsKey() {
      return this.hasLoadedSessions ? this.developerSessionsKey : null;
    },
    buildStatus() {
      return getBuildStatus({
        aiSession: this.buildAiSession,
        sessions: this.agentSessions,
        hasError: this.hasBuildError,
      });
    },
    build() {
      const { build } = this.buildStatus;

      return {
        ...build,
        canRestart:
          build.canRestart &&
          Boolean(this.glFeatures.dapSessionRestarts) &&
          !this.unrestartableSessionIds.includes(build.sessionId),
      };
    },
    canImplement() {
      return (
        !this.isRefetchingSessions &&
        !this.isBuildStale &&
        canImplementBuild({
          workItemState: this.workItem.state,
          build: this.build,
          isLoading: this.buildStatus.isLoading,
        })
      );
    },
  },
  watch: {
    loadedDeveloperSessionsKey(_, previousKey) {
      if (previousKey === null) return;

      this.isBuildStale = true;
      this.refetchBuild();
    },
    isScoreShown: {
      immediate: true,
      handler(isShown) {
        if (!isShown) {
          this.isReadinessDrawerOpen = false;
        } else if (this.isReadinessRequestedByUrl) {
          this.isReadinessDrawerOpen = true;
          this.isReadinessRequestedByUrl = false;
        }
      },
    },
    feedbackSource(current, previous) {
      const hasScoreChanged = previous.score !== null && current.score !== previous.score;
      const hasRunFinished = previous.isGenerationActive && !current.isGenerationActive;

      if (hasScoreChanged || hasRunFinished) {
        this.markFeedbackStale();
      }
    },
  },
  created() {
    this.visibilityId = Visibility.change(this.refetchBuildOnVisible);
    if (!this.isInDrawer) {
      window.addEventListener('popstate', this.syncReadinessFromUrl);
    }
  },
  beforeUnmount() {
    window.removeEventListener('popstate', this.syncReadinessFromUrl);
    if (this.visibilityId) {
      Visibility.unbind(this.visibilityId);
    }
  },
  methods: {
    openReadinessDrawer() {
      this.isReadinessDrawerOpen = true;
      if (!this.isInDrawer) writeReadinessUrl();
    },
    closeReadinessDrawer() {
      this.isReadinessDrawerOpen = false;
      this.isReadinessRequestedByUrl = false;
      if (!this.isInDrawer) clearReadinessUrl();
    },
    toggleReadinessDrawer() {
      if (this.isReadinessDrawerOpen) {
        this.closeReadinessDrawer();
      } else {
        this.openReadinessDrawer();
      }
    },
    syncReadinessFromUrl() {
      const isRequested = parseReadinessUrlState();

      this.isReadinessDrawerOpen = isRequested && this.isScoreShown;
      this.isReadinessRequestedByUrl = isRequested && !this.isScoreShown;
    },
    async retryImplementation() {
      this.isRetryingImplementation = true;

      try {
        const { data } = await restartWorkflow(this.build.sessionId);

        this.refetchAgentSessions();
        eventHub.$emit(SHOW_SESSION, { id: data.id });
      } catch (error) {
        // Sessions from before the AI Catalog item was recorded can never restart.
        const isUnrestartable = error.response?.status === HTTP_STATUS_NOT_FOUND;

        if (isUnrestartable) {
          this.unrestartableSessionIds = [...this.unrestartableSessionIds, this.build.sessionId];
        }

        createAlert({
          message: isUnrestartable
            ? s__(
                'AgentPlan|This implementation cannot be restarted. Select Implement to start a new one.',
              )
            : s__('AgentPlan|Could not restart the implementation. Try again.'),
          captureError: true,
          error,
        });
      } finally {
        this.isRetryingImplementation = false;
      }
    },
    // A new session reaches the Sessions widget only when its status changes, which can take
    // minutes, so fetch it now and keep Implement hidden until it arrives.
    refetchAgentSessions() {
      this.isRefetchingSessions = true;
      Promise.all([
        this.$apollo.queries.agentSessions.refetch(),
        this.$apollo.queries.buildAiSession.refetch(),
      ])
        .catch(() => {})
        .finally(() => {
          this.isRefetchingSessions = false;
        });
    },
    refetchBuildOnVisible() {
      if (!Visibility.hidden() && this.developerSessions.length) {
        this.refetchBuild();
      }
    },
    refetchBuild() {
      this.$apollo.queries.buildAiSession.refetch().catch(() => {});
    },
    refetchWorkplan() {
      this.$apollo.queries.workplan.refetch().catch(() => {});
    },
    focusWorkplanContinueOnceShown() {
      this.$refs.workplan?.focusContinueOnceShown();
    },
    refetchFeedback() {
      this.hasFeedbackError = false;
      this.isFeedbackStale = false;
      this.$apollo.queries.readinessScoreFeedbackHtml.refetch().catch(() => {});
    },
    markFeedbackStale() {
      this.isFeedbackStale = true;
      if (!this.$apollo.queries.readinessScoreFeedbackHtml.skip) {
        this.refreshStaleFeedback();
      }
    },
    refreshStaleFeedback() {
      if (this.isFeedbackStale && !this.$apollo.queries.readinessScoreFeedbackHtml.loading) {
        this.refetchFeedback();
      }
    },
  },
};
</script>

<template>
  <div
    class="gl-flex gl-flex-col gl-gap-6 gl-py-6 md:gl-flex-row md:gl-flex-wrap md:gl-items-center md:gl-gap-8"
  >
    <work-item-workplan
      ref="workplan"
      class="gl-shrink-0"
      :work-item="workItem"
      :workplan="workplan"
      :is-loading="isLoadingPlan"
      :can-update="canUpdate"
      :work-item-web-url="workItemWebUrl"
      :is-in-drawer="isInDrawer"
      :is-panel-open="isPanelOpen"
      :can-implement="canImplement"
      :can-run-workplan="!isWorkItemClosed"
      :build="build"
      :is-retrying-implementation="isRetryingImplementation || isRefetchingSessions"
      @request-panel="$emit('request-panel', $event)"
      @refetch-plan="refetchWorkplan"
      @run-active="isRunActive = $event"
      @implementation-started="refetchAgentSessions"
      @retry-build="refetchBuild"
      @retry-implementation="retryImplementation"
      @action-pending="isFlowActionPending = $event"
    />
    <work-item-readiness
      v-if="showReadiness && !isLoadingPlan"
      :work-item-id="workItemId"
      :status="readinessScoreStatus"
      :can-regenerate="canUpdate && !isWorkItemClosed"
      :score="readinessScore"
      :is-drawer-open="isReadinessDrawerOpen"
      :feedback-html="readinessScoreFeedbackHtml"
      :is-loading="isLoadingFeedback"
      :has-error="hasFeedbackError"
      @retry="refetchFeedback"
      @toggle="toggleReadinessDrawer"
      @close="closeReadinessDrawer"
    />
  </div>
</template>
