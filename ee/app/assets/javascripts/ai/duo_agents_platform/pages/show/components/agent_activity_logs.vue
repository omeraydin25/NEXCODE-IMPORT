<script>
import { GlButton, GlSkeletonLoader } from '@gitlab/ui';
import {
  DuoAnimatedLoadingText,
  DuoChatContextConversation as DuoChatConversation,
  MESSAGE_MODEL_ROLES,
} from '@gitlab/duo-ui';
import { DUO_WORKFLOW_STATUS_RUNNING, i18n } from 'ee/ai/constants';
import { WORKFLOW_TERMINAL_STATUSES } from 'ee/ai/duo_agents_platform/constants';
import { ChatMessageUtils } from 'ee/ai/shared/utils/chat_message_utils';
import AgentFlowEmptyState from 'ee/ai/duo_agents_platform/components/common/agent_flow_empty_state.vue';
import MessageApprovalRequest from 'ee/ai/duo_agents_platform/components/common/message_approval_request.vue';
import MessageTodoChecklist from 'ee/ai/duo_agents_platform/components/common/message_todo_checklist.vue';
import { parseToolInfo } from 'ee/ai/duo_agents_platform/icon_utils';
import { s__ } from '~/locale';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  isApprovalPendingReadOnlyWebSession,
  isReadOnlyWebSession,
  readOnlyWebSessionApproveHint,
} from '../../../panel/read_only_sessions';
import AgentActivityLogsToolbar from './agent_activity_logs_toolbar.vue';

// Duo Workflow Service stores the goal of non-chat flows as the first ui_chat_log entry:
// a tool message without tool_info, prefixed by one of these strings.
// eslint-disable-next-line @gitlab/require-i18n-strings -- matched against backend output, never displayed
const GOAL_PREFIXES = ['Starting Flow: ', 'Starting workflow with goal: '];

const isGoalMessage = (msg, index) =>
  index === 0 && msg.message_type === MESSAGE_MODEL_ROLES.tool && !msg.tool_info;

const stripGoalPrefix = (content) => {
  const prefix = GOAL_PREFIXES.find((p) => content?.startsWith(p));
  return prefix ? content.slice(prefix.length) : content;
};

export default {
  name: 'AgentActivityLogs',
  components: {
    DuoAnimatedLoadingText,
    DuoChatConversation,
    GlButton,
    GlSkeletonLoader,
    AgentFlowEmptyState,
    AgentActivityLogsToolbar,
  },
  mixins: [glFeatureFlagsMixin()],
  provide() {
    return {
      markdownClass: 'md',
    };
  },
  props: {
    createdAt: {
      type: String,
      required: true,
    },
    isStartingTurn: {
      type: Boolean,
      required: false,
      default: false,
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
    isLoading: {
      type: Boolean,
      required: true,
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
    status: {
      required: true,
      type: String,
    },
    sourceType: {
      type: String,
      required: false,
      default: '',
    },
    updatedAt: {
      type: String,
      required: true,
    },
    user: {
      type: Object,
      required: false,
      default: () => ({}),
    },
  },
  emits: ['load-older-messages', 'kinds-change', 'search-change'],
  computed: {
    hasLogs() {
      return this.duoMessages && this.duoMessages.length > 0;
    },
    isFilteringKinds() {
      return this.selectedKinds.length > 0;
    },
    hasSearchTerm() {
      return this.searchTerm.trim().length > 0;
    },
    isFiltering() {
      return this.isFilteringKinds || this.hasSearchTerm;
    },
    showToolbar() {
      return Boolean(
        this.glFeatures.sessionDetailsEnhancements && (this.hasLogs || this.isFiltering),
      );
    },
    // Before the first message, the empty state already says the job is starting.
    showWorkingIndicator() {
      return this.hasLogs && (this.isStartingTurn || this.status === DUO_WORKFLOW_STATUS_RUNNING);
    },
    // Same words the comment bar under the triggering note uses while a session starts.
    workingMessages() {
      return this.isStartingTurn ? [s__('DuoAgentPlatform|%{name} is getting started')] : [];
    },
    showNoFilteredMessages() {
      return this.isFiltering && !this.hasLogs;
    },
    noFilteredMessagesText() {
      return this.hasSearchTerm
        ? s__('DuoAgentPlatform|No activity matches your search.')
        : s__('DuoAgentPlatform|No activity of the selected types.');
    },
    chatMessages() {
      if (!this.hasLogs) {
        return [];
      }

      const normalized = ChatMessageUtils.normalizeDuoMessages(this.duoMessages);
      const transformed = ChatMessageUtils.transformChatMessages(normalized);

      const isTerminal = WORKFLOW_TERMINAL_STATUSES.includes(this.status);
      const toolNames = transformed.map((msg) => parseToolInfo(msg.tool_info)?.name);
      const latestTodoIndex = toolNames.lastIndexOf('todo_write');

      const messages = transformed.map((msg, index) => {
        if (!this.hasOlderMessages && isGoalMessage(msg, index)) {
          return {
            ...msg,
            role: MESSAGE_MODEL_ROLES.user,
            message_type: MESSAGE_MODEL_ROLES.user,
            content: stripGoalPrefix(msg.content),
          };
        }

        const message = {
          ...msg,
          // Keep original message_type as role instead of 'assistant' so messages
          // route through MessageMap (which uses our messageRenderers) rather than
          // the assistant-bubble path that shows copy buttons.
          role: msg.role === 'assistant' ? msg.message_type : msg.role,
        };

        // Don't show the in_progress spinner on old todo lists, or once the session ends
        if (toolNames[index] === 'todo_write') {
          message.todoFinished = isTerminal || index !== latestTodoIndex;
        }

        return message;
      });

      // Mark the last request message so the approval renderer knows to show buttons
      const lastRequest = messages.findLast(
        (msg) => msg.message_type === MESSAGE_MODEL_ROLES.request,
      );
      if (lastRequest) {
        lastRequest.isLastMessage = true;

        const session = { sourceType: this.sourceType, status: this.status };
        if (isReadOnlyWebSession(session)) {
          lastRequest.isReadOnly = true;
          if (isApprovalPendingReadOnlyWebSession(session)) {
            lastRequest.readOnlyApproveHint = readOnlyWebSessionApproveHint(session);
          }
        }
      }

      return messages;
    },
  },
  watch: {
    hasOlderMessages(hasOlderMessages) {
      const button = this.$refs.loadOlderMessagesButton?.$el;
      if (hasOlderMessages || !button?.contains(document.activeElement)) return;

      this.$nextTick(() => this.$refs.activityLog?.focus());
    },
  },
  messageRenderers: [
    {
      component: MessageApprovalRequest,
      matchMessage: (message) => message.message_type === MESSAGE_MODEL_ROLES.request,
    },
    {
      component: MessageTodoChecklist,
      matchMessage: (message) => parseToolInfo(message?.tool_info)?.name === 'todo_write',
    },
  ],
  gitlabDuo: i18n.GITLAB_DUO,
};
</script>
<template>
  <div class="gl-h-full">
    <div class="gl-relative gl-flex gl-flex-col gl-overflow-x-hidden gl-pb-5">
      <div ref="activityLog" tabindex="-1" data-testid="activity-log">
        <agent-activity-logs-toolbar
          v-if="showToolbar"
          class="gl-mb-4"
          :selected-kinds="selectedKinds"
          :search-term="searchTerm"
          @kinds-change="$emit('kinds-change', $event)"
          @search-change="$emit('search-change', $event)"
        />
        <template v-if="isLoading">
          <gl-skeleton-loader class="gl-ml-4" />
          <gl-skeleton-loader class="gl-ml-4 gl-mt-4" />
        </template>
        <template v-else>
          <p
            v-if="showNoFilteredMessages"
            class="gl-my-5 gl-text-center gl-text-subtle"
            data-testid="no-filtered-messages"
          >
            {{ noFilteredMessagesText }}
          </p>
          <agent-flow-empty-state
            v-else-if="!hasOlderMessages"
            :created-at="createdAt"
            :has-logs="hasLogs"
            :updated-at="updatedAt"
            :status="status"
            :user="user"
          />
          <div v-if="hasLogs && hasOlderMessages" class="gl-mb-4 gl-rounded-base gl-bg-subtle">
            <gl-button
              ref="loadOlderMessagesButton"
              block
              category="tertiary"
              :loading="isLoadingOlderMessages"
              data-testid="load-older-messages-button"
              @click="$emit('load-older-messages')"
            >
              {{ s__('DuoAgentPlatform|Load earlier messages') }}
            </gl-button>
          </div>
          <duo-chat-conversation
            v-if="hasLogs"
            :messages="chatMessages"
            :message-renderers="$options.messageRenderers"
            :show-delimiter="false"
            :with-feedback="false"
            :enable-code-insertion="false"
            data-testid="session-chat-bubbles"
          />
          <duo-animated-loading-text
            v-if="showWorkingIndicator"
            class="gl-mt-5"
            :name="$options.gitlabDuo"
            :messages="workingMessages"
            :autorotate="false"
            data-testid="session-working-indicator"
          />
        </template>
      </div>
    </div>
  </div>
</template>
