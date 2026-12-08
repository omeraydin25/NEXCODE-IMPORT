<script>
import {
  createDuoChatEvent,
  DUO_CHAT_EVENT_SESSION_SHOW,
  DUO_CHAT_EVENT_TOOL_COMPLETED,
  DUO_CHAT_EVENT_TOOL_FAILED,
  DUO_CHAT_EVENT_TOOL_REQUESTED,
} from '@gitlab-mfe/context';
import {
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';
import { safeRouterPush } from 'ee/ai/duo_agents_platform/utils/router_utils';
import { CHAT_MODES, duoChatGlobalState } from 'ee/ai/state';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';
import DuoAgenticChatStateManager from './duo_agentic_chat_state_manager.vue';

// Declared, not passed as $attrs: in Vue 2, router-view-with-slot hands route props
// to the routed component as props, so undeclared ones would be dropped.
const { isNewChat, isAgenticMode, ...chatProps } = DuoAgenticChatStateManager.props;

// Connects the native chat to the panel router, the contract channel and the page's chat
// mode, the way duo_chat_mfe.vue does for the remote, so the chat itself knows none of them.
export default {
  name: 'DuoAgenticChatRouterBridge',
  components: {
    DuoAgenticChatStateManager,
  },
  mixins: [glSlotsMixin],
  inject: {
    duoChatChannel: {
      default: null,
    },
  },
  props: chatProps,
  emits: ['change-title', 'change-subtitle', 'session-id-changed', 'change-agentic-mode'],
  data() {
    return { duoChatGlobalState };
  },
  computed: {
    isNewChat() {
      return this.$route?.name === AGENTIC_CHAT_NEW_ROUTE;
    },
    isAgenticMode() {
      return this.duoChatGlobalState.chatMode === CHAT_MODES.AGENTIC;
    },
  },
  // In mounted, so the chat can take the commands the channel buffered before this.
  mounted() {
    this.disposeCommandSubscription = this.duoChatChannel?.onCommand((command) =>
      this.$refs.chat.dispatch(command),
    );
  },
  beforeUnmount() {
    this.disposeCommandSubscription?.();
  },
  methods: {
    navigateTo(name) {
      if (this.$route?.name === name) return;

      safeRouterPush(this.$router, { name }, { component: 'DuoAgenticChatRouterBridge' }).catch(
        () => {},
      );
    },
    onShowChat() {
      this.navigateTo(AGENTIC_CHAT_SHOW_ROUTE);
    },
    onShowHistory() {
      this.navigateTo(AGENTIC_CHAT_HISTORY_ROUTE);
    },
    emitEvent(type, payload) {
      this.duoChatChannel?.emit(createDuoChatEvent(type, payload));
    },
    onShowSession(id) {
      this.emitEvent(DUO_CHAT_EVENT_SESSION_SHOW, { id });
    },
    onToolRequested(payload) {
      this.emitEvent(DUO_CHAT_EVENT_TOOL_REQUESTED, payload);
    },
    onToolCompleted(payload) {
      this.emitEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, payload);
    },
    onToolFailed(payload) {
      this.emitEvent(DUO_CHAT_EVENT_TOOL_FAILED, payload);
    },
  },
};
</script>

<template>
  <duo-agentic-chat-state-manager
    ref="chat"
    v-bind="$props"
    :is-new-chat="isNewChat"
    :is-agentic-mode="isAgenticMode"
    @change-title="$emit('change-title', $event)"
    @change-subtitle="$emit('change-subtitle', $event)"
    @session-id-changed="$emit('session-id-changed', $event)"
    @show-chat="onShowChat"
    @show-history="onShowHistory"
    @change-agentic-mode="$emit('change-agentic-mode', $event)"
    @show-session="onShowSession"
    @tool-requested="onToolRequested"
    @tool-completed="onToolCompleted"
    @tool-failed="onToolFailed"
  >
    <template v-if="glSlots().header" #header><slot name="header" /></template>
  </duo-agentic-chat-state-manager>
</template>
