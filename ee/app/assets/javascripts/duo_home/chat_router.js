import Vue from 'vue';
import VueRouter from 'vue-router';
import { s__ } from '~/locale';
import DuoAgenticChatLight from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager_light.vue';
import {
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';

// Agentic routes only; session routes and persistence stay with the single global panel.
export const createDuoHomeChatRouter = (chatConfiguration) => {
  Vue.use(VueRouter);

  const { defaultProps = {} } = chatConfiguration;

  const agenticEmbedProps = {
    chatPromptPlaceholder: s__('DuoHome|What would you like to work on?'),
  };

  return new VueRouter({
    mode: 'abstract',
    routes: [
      {
        name: 'root',
        path: '',
        component: { render: () => null },
      },
      {
        name: AGENTIC_CHAT_SHOW_ROUTE,
        path: '/agentic-chat',
        component: DuoAgenticChatLight,
        props: { ...defaultProps, mode: 'active', ...agenticEmbedProps },
      },
      {
        name: AGENTIC_CHAT_NEW_ROUTE,
        path: '/agentic-chat/new',
        component: DuoAgenticChatLight,
        props: { ...defaultProps, mode: 'new', ...agenticEmbedProps },
      },
      {
        name: AGENTIC_CHAT_HISTORY_ROUTE,
        path: '/agentic-chat/history',
        component: DuoAgenticChatLight,
        props: { ...defaultProps, mode: 'history', ...agenticEmbedProps },
      },
    ],
  });
};
