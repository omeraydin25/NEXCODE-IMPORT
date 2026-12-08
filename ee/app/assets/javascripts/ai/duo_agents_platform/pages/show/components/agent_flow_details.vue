<script>
import { GlAlert, GlDrawer } from '@gitlab/ui';
import { PanelBreakpointInstance } from '~/panel_breakpoint_instance';
import { getContentWrapperHeight } from '~/lib/utils/dom_utils';
import { DRAWER_Z_INDEX } from '~/lib/utils/constants';
import infoToggleStatesQuery from 'ee/ai/graphql/get_ai_panel_info_toggle_states.query.graphql';
import {
  AGENT_PLATFORM_STATUS_FAILED,
  SESSION_QUEUED_PROMPTS_STORAGE_KEY,
  SIDE_PANEL_SESSION_QUEUED_PROMPTS_STORAGE_KEY,
} from 'ee/ai/duo_agents_platform/constants';
import { toggleInfoToggle } from 'ee/ai/graphql';
import DuoChatScrollRegion from 'ee/ai/duo_agentic_chat/components/duo_chat_scroll_region.vue';
import {
  isReadOnlyWebSession,
  isReadOnlyWebSessionAwaitingUser,
  readOnlyWebSessionBannerText,
} from '../../../panel/read_only_sessions';
import NoCreditsBanner from '../../../components/common/no_credits_banner.vue';
import UsageBillingForbiddenBanner from '../../../components/common/usage_billing_forbidden_banner.vue';
import AgentFlowHeader from './agent_flow_header.vue';
import AgentFlowDetailsPanel from './agent_flow_details_panel.vue';
import AgentFlowDetailsOverlay from './agent_flow_details_overlay.vue';
import AgentTodos from './agent_todos.vue';
import AgentActivityLogs from './agent_activity_logs.vue';
import AgentFlowErrorAlert from './agent_flow_error_alert.vue';
import AgentFlowLinkedItems from './agent_flow_linked_items.vue';
import AgentSessionFollowUp from './agent_session_follow_up.vue';

export default {
  name: 'AgentFlowDetails',
  components: {
    AgentFlowHeader,
    AgentFlowDetailsPanel,
    AgentFlowDetailsOverlay,
    AgentTodos,
    AgentActivityLogs,
    AgentFlowErrorAlert,
    AgentFlowLinkedItems,
    AgentSessionFollowUp,
    DuoChatScrollRegion,
    NoCreditsBanner,
    UsageBillingForbiddenBanner,
    GlAlert,
    GlDrawer,
  },
  inject: {
    isSidePanelView: { default: false },
    creditsAvailable: { default: true },
    billingForbidden: { default: false },
  },
  props: {
    isLoading: {
      required: true,
      type: Boolean,
    },
    status: {
      required: true,
      type: String,
    },
    sourceType: {
      required: false,
      type: String,
      default: '',
    },
    humanStatus: {
      required: true,
      type: String,
    },
    agentFlowDefinition: {
      required: true,
      type: String,
    },
    agentName: {
      type: String,
      required: false,
      default: '',
    },
    modelName: {
      type: String,
      required: false,
      default: '',
    },
    modelIdentifier: {
      type: String,
      required: false,
      default: '',
    },
    flowVersion: {
      type: String,
      required: false,
      default: '',
    },
    aiCatalogItemPath: {
      type: String,
      required: false,
      default: '',
    },
    title: {
      required: true,
      type: String,
    },
    duoMessages: {
      type: Array,
      required: true,
    },
    hasOlderMessages: {
      type: Boolean,
      required: false,
      default: false,
    },
    isLoadingOlderMessages: {
      type: Boolean,
      required: false,
      default: false,
    },
    selectedKinds: {
      type: Array,
      required: false,
      default: () => [],
    },
    searchTerm: {
      type: String,
      required: false,
      default: '',
    },
    latestTodoMessage: {
      type: Object,
      required: false,
      default: null,
    },
    allExecutorUrls: {
      type: Array,
      required: false,
      default: () => [],
    },
    createdAt: {
      type: String,
      required: true,
    },
    updatedAt: {
      type: String,
      required: true,
    },
    project: {
      type: Object,
      required: true,
    },
    user: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    workflowId: {
      type: String,
      required: true,
    },
    canUpdateWorkflow: {
      type: Boolean,
      required: true,
    },
    canRestartWorkflow: {
      type: Boolean,
      required: false,
      default: false,
    },
    isRetrying: {
      type: Boolean,
      required: false,
      default: false,
    },
    canSendMessage: {
      type: Boolean,
      required: false,
      default: false,
    },
    isStartingTurn: {
      type: Boolean,
      required: false,
      default: false,
    },
    followUpNotice: {
      type: String,
      required: false,
      default: null,
    },
    sessionUpdateCount: {
      type: Number,
      required: false,
      default: 0,
    },
    restartedAs: {
      type: Object,
      required: false,
      default: null,
    },
    summary: {
      type: String,
      required: false,
      default: '',
    },
    failureCause: {
      type: String,
      required: false,
      default: '',
    },
    workItem: {
      type: Object,
      required: false,
      default: null,
    },
    mergeRequest: {
      type: Object,
      required: false,
      default: null,
    },
    workItemLinks: {
      type: Array,
      required: false,
      default: () => [],
    },
    mergeRequestLinks: {
      type: Array,
      required: false,
      default: () => [],
    },
    noteLinks: {
      type: Array,
      required: false,
      default: () => [],
    },
    pipelineLinks: {
      type: Array,
      required: false,
      default: () => [],
    },
    workflowLinks: {
      type: Array,
      required: false,
      default: () => [],
    },
    triggerSource: {
      type: String,
      required: false,
      default: '',
    },
    flowTrigger: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: [
    'cancel-session',
    'retry-session',
    'load-older-messages',
    'kinds-change',
    'search-change',
    'message-sent',
  ],
  apollo: {
    infoToggleStates: {
      query: infoToggleStatesQuery,
      result({ data }) {
        this.infoToggleStates = data?.infoToggleStates ?? {};
      },
    },
  },
  data() {
    return {
      infoToggleStates: {},
      isErrorDismissed: false,
      isWideLayout: PanelBreakpointInstance.isDesktop(),
      isDetailsExpanded: PanelBreakpointInstance.isDesktop(),
      detailsOpener: null,
      drawerHeaderHeight: getContentWrapperHeight(),
    };
  },
  computed: {
    detailsDrawerId() {
      return `session-details-info-drawer-${this.workflowId}`;
    },
    // The side panel scrolls the conversation the way web chat does, so it opens at the
    // newest message and a sent reply stays in view above the pinned reply box.
    contentColumn() {
      if (this.isSidePanelView) {
        return {
          is: 'duo-chat-scroll-region',
          attrs: {
            lastMessage: this.duoMessages.at(-1) ?? null,
            contentClass: '!gl-max-w-none !gl-px-0 gl-flex gl-flex-col gl-gap-5 gl-pt-5',
          },
        };
      }

      return {
        is: 'div',
        attrs: { class: 'gl-flex gl-min-h-0 gl-min-w-0 gl-grow gl-flex-col gl-gap-5 gl-pt-5' },
      };
    },
    showFollowUp() {
      return this.canSendMessage && !this.isLoading;
    },
    followUpProps() {
      return {
        workflowId: this.workflowId,
        status: this.status,
        sessionUpdateCount: this.sessionUpdateCount,
        // The side panel and the page can show different sessions at once.
        storageKey: this.isSidePanelView
          ? SIDE_PANEL_SESSION_QUEUED_PROMPTS_STORAGE_KEY
          : SESSION_QUEUED_PROMPTS_STORAGE_KEY,
      };
    },
    isPageView() {
      return !this.isSidePanelView;
    },
    isDetailsDrawer() {
      return this.isPageView && !this.isWideLayout;
    },
    isInfoVisible() {
      return this.infoToggleStates[`ai_panel:${this.workflowId}`] ?? false;
    },
    detailsOverlayProps() {
      return {
        isLoading: this.isLoading,
        workflowId: this.workflowId,
        agentFlowDefinition: this.agentFlowDefinition,
        flowVersion: this.flowVersion,
        aiCatalogItemPath: this.aiCatalogItemPath,
        allExecutorUrls: this.allExecutorUrls,
        agentName: this.agentName,
        modelName: this.modelName,
        modelIdentifier: this.modelIdentifier,
        isReadOnlySession: this.isReadOnlySession,
      };
    },
    detailsPanelProps() {
      return {
        isLoading: this.isLoading,
        agentFlowDefinition: this.agentFlowDefinition,
        aiCatalogItemPath: this.aiCatalogItemPath,
        flowVersion: this.flowVersion,
        agentName: this.agentName,
        modelName: this.modelName,
        modelIdentifier: this.modelIdentifier,
        createdAt: this.createdAt,
        project: this.project,
        updatedAt: this.updatedAt,
        allExecutorUrls: this.allExecutorUrls,
        user: this.user,
        sessionId: this.workflowId,
        isReadOnlySession: this.isReadOnlySession,
      };
    },
    session() {
      return { sourceType: this.sourceType, status: this.status };
    },
    isReadOnlySession() {
      return isReadOnlyWebSession(this.session);
    },
    showReadOnlyBanner() {
      return isReadOnlyWebSessionAwaitingUser(this.session);
    },
    readOnlyBannerText() {
      return readOnlyWebSessionBannerText(this.session);
    },
    hasDuoMessages() {
      return (
        this.selectedKinds.length > 0 ||
        this.searchTerm.trim().length > 0 ||
        this.duoMessages.length > 0
      );
    },
    todoMessages() {
      return this.latestTodoMessage ? [this.latestTodoMessage] : [];
    },
    sessionFailed() {
      return this.status === AGENT_PLATFORM_STATUS_FAILED;
    },
    isBillingForbidden() {
      return !this.creditsAvailable && this.billingForbidden;
    },
    showErrorAlert() {
      return this.sessionFailed && !this.isErrorDismissed && !this.isBillingForbidden;
    },
  },
  DRAWER_Z_INDEX,
  mounted() {
    if (this.isPageView) {
      PanelBreakpointInstance.addBreakpointListener(this.syncDetailsToLayout);
    }
  },
  beforeUnmount() {
    if (this.isPageView) {
      PanelBreakpointInstance.removeBreakpointListener(this.syncDetailsToLayout);
    }
  },
  methods: {
    dismissError() {
      this.isErrorDismissed = true;
    },
    toggleInfoOverlay() {
      toggleInfoToggle(this.workflowId, 'ai_panel');
    },
    toggleDetails() {
      if (!this.isDetailsExpanded) {
        this.detailsOpener = document.activeElement;
      }
      this.isDetailsExpanded = !this.isDetailsExpanded;
    },
    closeDetailsDrawer() {
      this.isDetailsExpanded = false;
      this.$nextTick(() => this.detailsOpener?.focus());
    },
    syncDetailsToLayout() {
      const isWideLayout = PanelBreakpointInstance.isDesktop();
      if (isWideLayout !== this.isWideLayout) {
        this.isDetailsExpanded = isWideLayout;
      }
      this.isWideLayout = isWideLayout;
    },
  },
};
</script>
<template>
  <div :class="{ 'gl-flex gl-h-full gl-flex-col': isSidePanelView }">
    <agent-flow-header
      :is-loading="isLoading"
      :title="title"
      :is-side-panel-view="isSidePanelView"
      :status="status"
      :source-type="sourceType"
      :human-status="humanStatus"
      :created-at="createdAt"
      :updated-at="updatedAt"
      :project="project"
      :user="user"
      :can-update-workflow="canUpdateWorkflow"
      :can-restart-workflow="canRestartWorkflow"
      :is-retrying="isRetrying"
      :show-details-toggle="isDetailsDrawer"
      :details-expanded="isDetailsExpanded"
      :details-drawer-id="detailsDrawerId"
      :restarted-as="restartedAs"
      @cancel-session="$emit('cancel-session')"
      @retry-session="$emit('retry-session')"
      @toggle-details="toggleDetails"
    />
    <usage-billing-forbidden-banner v-if="isBillingForbidden" />
    <no-credits-banner v-else-if="!creditsAvailable" />
    <gl-alert
      v-if="showReadOnlyBanner"
      :title="s__('DuoAgentPlatform|Read-only on the web')"
      :dismissible="false"
      variant="info"
      class="gl-mt-3"
      data-testid="read-only-session-banner"
    >
      {{ readOnlyBannerText }}
    </gl-alert>
    <agent-flow-error-alert
      v-if="showErrorAlert"
      :has-messages="hasDuoMessages"
      :error-summary="summary"
      :failure-cause="failureCause"
      @dismiss="dismissError"
    />
    <div
      class="gl-flex"
      :class="{
        'gl-min-h-0 gl-grow gl-flex-col gl-px-[--container-padding-x]': isSidePanelView,
        'gl-flex-row gl-justify-between gl-gap-7': isPageView,
      }"
      data-testid="agent-flow-details-wrapper"
    >
      <!-- The scroll region renders its content in a transition group, so every child needs
           a key and an element root. -->
      <component :is="contentColumn.is" v-bind="contentColumn.attrs">
        <div key="overview" class="gl-flex gl-flex-col gl-gap-5">
          <agent-todos
            :duo-messages="todoMessages"
            :status="status"
            :is-side-panel-view="isSidePanelView"
          />
          <agent-flow-linked-items
            :work-item-links="workItemLinks"
            :merge-request-links="mergeRequestLinks"
            :note-links="noteLinks"
            :pipeline-links="pipelineLinks"
            :workflow-links="workflowLinks"
            :trigger-source="triggerSource"
            :flow-trigger="flowTrigger"
            :work-item="workItem"
            :merge-request="mergeRequest"
          />
        </div>
        <agent-activity-logs
          key="activity"
          :class="{ 'gl-overflow-auto': isPageView }"
          :is-starting-turn="isStartingTurn"
          :is-loading="isLoading"
          :duo-messages="duoMessages"
          :has-older-messages="hasOlderMessages"
          :is-loading-older-messages="isLoadingOlderMessages"
          :selected-kinds="selectedKinds"
          :search-term="searchTerm"
          :created-at="createdAt"
          :status="status"
          :source-type="sourceType"
          :updated-at="updatedAt"
          :user="user"
          @load-older-messages="$emit('load-older-messages')"
          @kinds-change="$emit('kinds-change', $event)"
          @search-change="$emit('search-change', $event)"
        />
        <agent-session-follow-up
          v-if="showFollowUp && isPageView"
          key="follow-up"
          class="gl-sticky gl-bottom-0 gl-z-2 gl-bg-default gl-pb-5 gl-pt-3"
          v-bind="followUpProps"
          @sent="$emit('message-sent', $event)"
        />
        <p
          v-else-if="!showFollowUp && followUpNotice && !isLoading"
          key="follow-up-notice"
          class="gl-mb-5 gl-text-subtle"
          data-testid="follow-up-notice"
        >
          {{ followUpNotice }}
        </p>
      </component>
      <agent-flow-details-panel
        v-if="!isSidePanelView && !isDetailsDrawer"
        class="gl-mt-3 gl-pt-3"
        :class="{ 'gl-min-w-37': isPageView }"
        data-testid="session-details-rail"
        v-bind="detailsPanelProps"
      />
    </div>
    <gl-drawer
      v-if="isDetailsDrawer"
      :id="detailsDrawerId"
      :open="isDetailsExpanded"
      :header-height="drawerHeaderHeight"
      :z-index="$options.DRAWER_Z_INDEX"
      variant="sidebar"
      header-sticky
      :aria-label="s__('DuoAgentPlatform|Session details')"
      class="gl-max-w-37 !gl-rounded-none"
      data-testid="session-details-info-drawer"
      @close="closeDetailsDrawer"
    >
      <template #title>
        <div>
          <h2 class="gl-sr-only">{{ s__('DuoAgentPlatform|Session details') }}</h2>
        </div>
      </template>
      <agent-flow-details-panel v-bind="detailsPanelProps" />
    </gl-drawer>
    <div
      v-if="isSidePanelView"
      class="gl-relative gl-z-2 gl-shrink-0 gl-bg-default"
      data-testid="side-panel-footer"
    >
      <agent-session-follow-up
        v-if="showFollowUp"
        class="gl-border-t gl-px-[--container-padding-x] gl-pt-3"
        v-bind="followUpProps"
        @sent="$emit('message-sent', $event)"
      />
      <agent-flow-details-overlay
        :visible="isInfoVisible"
        v-bind="detailsOverlayProps"
        @toggle="toggleInfoOverlay"
      />
    </div>
  </div>
</template>
