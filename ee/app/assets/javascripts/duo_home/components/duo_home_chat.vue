<script>
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import createDefaultClient from '~/lib/graphql';
import { initVueApp, unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { GENIE_CHAT_MODEL_ROLES } from 'ee/ai/constants';
import { cacheConfig } from 'ee/ai/graphql';
import createStore from 'ee/ai/tanuki_bot/store';
import { CLEAN_MESSAGES } from 'ee/ai/tanuki_bot/store/mutation_types';
import { getChatPanelConfig, buildChatConfiguration } from 'ee/ai/utils/chat_panel_config';
import { createDuoHomeChatRouter } from '../chat_router';
import DuoHomeChatSurface from './duo_home_chat_surface.vue';

export default {
  name: 'DuoHomeChat',
  emits: ['chat-started', 'chat-cleared', 'chat-unavailable'],
  mounted() {
    // The panel's mount replaces #duo-chat-panel; read the parsed config from the shared cache.
    const config = getChatPanelConfig();

    if (!config) {
      this.$emit('chat-unavailable');
      return;
    }
    const { defaultProps } = config;
    // Agentic only: classic chat stays in the AI panel.
    const isChatUsable =
      !config.shouldShowBlockedState &&
      !defaultProps.isDuoDisabled &&
      defaultProps.isAgenticAvailable;

    if (!isChatUsable) {
      this.$emit('chat-unavailable');
      return;
    }

    try {
      this.mountChatApp(config);
    } catch (error) {
      Sentry.captureException(error);
      this.$emit('chat-unavailable');
    }
  },
  beforeUnmount() {
    this.unsubscribeChatStarted?.();
    this.unsubscribeChatCleared?.();
    unmountVueApp(this.chatApp);
    this.chatApp = null;
  },
  methods: {
    mountChatApp(config) {
      Vue.use(VueApollo);

      const chatConfiguration = buildChatConfiguration(config);
      const store = createStore();

      this.unsubscribeChatStarted = store.subscribeAction(({ type, payload }) => {
        if (type === 'addDuoChatMessage' && this.isUserChatMessage(payload)) {
          this.$emit('chat-started');
        }
      });

      // /new empties the thread in one action (it may clear and restore in the
      // same tick), so read the settled state once the action is done.
      this.unsubscribeChatCleared = store.subscribe(({ type }) => {
        if (type !== CLEAN_MESSAGES) return;
        queueMicrotask(() => {
          if (!store.state.messages.length) this.$emit('chat-cleared');
        });
      });

      // Not createApolloProvider(): it would subscribe to panel command events a second time.
      const apolloProvider = new VueApollo({
        defaultClient: createDefaultClient({}, { cacheConfig }),
      });

      this.chatApp = initVueApp({
        el: this.$refs.chatMount,
        name: 'DuoHomeChatApp',
        component: DuoHomeChatSurface,
        store,
        router: createDuoHomeChatRouter(chatConfiguration),
        apolloProvider,
        provide: {
          chatConfiguration,
          webSearchAllowedForGroup: config.webSearchAllowedForGroup,
        },
      });
    },
    // Roleless messages default to the user role in the store; error notices carry no content.
    isUserChatMessage(payload) {
      return (
        Boolean(payload?.content) &&
        !payload?.errors?.length &&
        (payload?.role || GENIE_CHAT_MODEL_ROLES.user).toLowerCase() === GENIE_CHAT_MODEL_ROLES.user
      );
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col" data-testid="duo-home-chat">
    <div ref="chatMount"></div>
  </div>
</template>
