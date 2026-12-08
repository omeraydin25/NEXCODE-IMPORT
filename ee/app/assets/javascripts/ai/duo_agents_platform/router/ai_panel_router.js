import Vue from 'vue';
import VueRouter from 'vue-router';
import { s__, __ } from '~/locale';
import NestedRouteApp from '~/vue_shared/spa/components/router_view.vue';
import { duoChatGlobalState, CHAT_MODES } from 'ee/ai/state';
import { removeSessionStorageValue } from '~/lib/utils/local_storage';
import {
  eventHub,
  SHOW_SESSION,
  SHOW_SESSIONS,
  SHOW_NEW_CHAT,
  SHOW_CHAT,
} from 'ee/ai/events/panel';
import { DUO_CURRENT_WORKFLOW_STORAGE_KEY } from 'ee/ai/constants';
import { SIDE_PANEL_ROUTE_CONTEXT } from 'ee/ai/duo_agents_platform/constants';
import DuoAgenticChatRouterBridge from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_router_bridge.vue';
import DuoAgenticChatBlockedStateView from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_blocked_state_view.vue';
import DuoAgenticChatHistoryView from 'ee/ai/duo_chat_history/components/duo_agentic_chat_history_view.vue';
import DuoChatMfe from 'ee/ai/duo_agentic_chat/components/duo_chat_mfe.vue';
import DuoChat from 'ee/ai/tanuki_bot/components/duo_chat_state_manager.vue';
import AgentsPlatformShow from '../pages/show/duo_agents_platform_show.vue';
import AgentSessionSelection from '../panel/agent_session_selection.vue';
import {
  getStorageKey,
  restoreLastRoute,
  saveRouteState,
  setupNavigationGuards,
  trackTabRoutes,
} from '../utils/navigation_state';
import { safeRouterPush } from '../utils/router_utils';
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  AGENTS_PLATFORM_SHOW_ROUTE,
  AGENTS_PLATFORM_SELECTION_ROUTE,
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
  AGENTIC_CHAT_BLOCKED_ROUTE,
  CLASSIC_CHAT_HISTORY_ROUTE,
  CLASSIC_CHAT_NEW_ROUTE,
  CLASSIC_CHAT_SHOW_ROUTE,
  CLOSED_ROUTE,
  MAX_HISTORY_STACK_SIZE,
  MFE_POC_ROUTE,
  MFE_POC_NEW_ROUTE,
} from './constants';
import { getMfePocRedirect, getNamespaceIndexComponent } from './utils';

Vue.use(VueRouter);

// Sets up panel-level event hub subscriptions for routing intents.
// Returns a teardown function that removes both listeners — callers must
// invoke it when the router is being discarded so the module-level
// `eventHub` does not leak handlers across re-mounts (HMR, integration
// tests, future SPA navigation that re-runs `initDuoPanel`).
const setupRouterPanelEvents = (router, isAgenticAvailable) => {
  const onShowSession = async ({ id }) => {
    await safeRouterPush(
      router,
      { name: AGENTS_PLATFORM_SHOW_ROUTE, params: { id } },
      { component: 'AiPanelRouter' },
    );
  };

  // The ids go in a param, not the query: the saved history stack keeps only params.
  const onShowSessions = async ({ ids, commitSha }) => {
    const params = { ids: ids.join(','), ...(commitSha && { commitSha }) };
    await safeRouterPush(
      router,
      { name: AGENTS_PLATFORM_SELECTION_ROUTE, params },
      { component: 'AiPanelRouter' },
    );
  };

  const onShowNewChat = async () => {
    const isAgenticMode = isAgenticAvailable && duoChatGlobalState.chatMode === CHAT_MODES.AGENTIC;
    const routeName = isAgenticMode ? AGENTIC_CHAT_NEW_ROUTE : CLASSIC_CHAT_NEW_ROUTE;
    await safeRouterPush(router, { name: routeName }, { component: 'AiPanelRouter' });
  };

  // A chat already on screen takes the command itself, so it is left alone.
  const onShowChat = async () => {
    const isChatShown = [
      AGENTIC_CHAT_SHOW_ROUTE,
      AGENTIC_CHAT_NEW_ROUTE,
      MFE_POC_ROUTE,
      MFE_POC_NEW_ROUTE,
    ].includes(router.currentRoute.name);
    if (isChatShown) return;

    await onShowNewChat();
  };

  eventHub.$on(SHOW_SESSION, onShowSession);
  eventHub.$on(SHOW_SESSIONS, onShowSessions);
  eventHub.$on(SHOW_NEW_CHAT, onShowNewChat);
  eventHub.$on(SHOW_CHAT, onShowChat);

  return () => {
    eventHub.$off(SHOW_SESSION, onShowSession);
    eventHub.$off(SHOW_SESSIONS, onShowSessions);
    eventHub.$off(SHOW_NEW_CHAT, onShowNewChat);
    eventHub.$off(SHOW_CHAT, onShowChat);
  };
};

export const createRouter = (base, namespace, chatConfiguration) => {
  const { defaultProps = {} } = chatConfiguration;

  // The MFE POC replaces agentic chat. A route record redirect, unlike next({ name })
  // in a guard, doesn't reject router.push in vue-router 3.
  const mfePocRedirect = (routeName) => {
    const target = chatConfiguration.isMfePocEnabled ? getMfePocRedirect(routeName) : null;
    return target ? { redirect: { name: target } } : {};
  };

  const router = new VueRouter({
    base,
    mode: 'abstract',
    routes: [
      {
        name: 'root',
        path: '',
        component: { render: () => null },
      },
      {
        name: CLOSED_ROUTE,
        path: '/closed',
        component: { render: () => null },
      },
      {
        name: AGENTIC_CHAT_SHOW_ROUTE,
        path: '/agentic-chat',
        ...mfePocRedirect(AGENTIC_CHAT_SHOW_ROUTE),
        component: DuoAgenticChatRouterBridge,
        props: { ...defaultProps },
        meta: {
          text: s__('DuoAgentsPlatform|Chat'),
          title: chatConfiguration.agenticTitle,
        },
      },
      {
        name: AGENTIC_CHAT_NEW_ROUTE,
        path: '/agentic-chat/new',
        ...mfePocRedirect(AGENTIC_CHAT_NEW_ROUTE),
        component: DuoAgenticChatRouterBridge,
        props: { ...defaultProps },
        meta: {
          text: s__('DuoAgentsPlatform|Chat'),
          title: chatConfiguration.agenticTitle,
        },
      },
      {
        name: AGENTIC_CHAT_HISTORY_ROUTE,
        path: '/agentic-chat/history',
        component: DuoAgenticChatHistoryView,
        meta: { title: __('History') },
      },
      {
        name: AGENTIC_CHAT_BLOCKED_ROUTE,
        path: '/agentic-chat/blocked',
        ...mfePocRedirect(AGENTIC_CHAT_BLOCKED_ROUTE),
        component: DuoAgenticChatBlockedStateView,
        props: { ...defaultProps, mode: 'chat' },
        meta: { text: s__('DuoAgentsPlatform|Chat'), title: chatConfiguration.agenticTitle },
      },
      {
        name: CLASSIC_CHAT_SHOW_ROUTE,
        // Optional numeric id restores the open conversation across a reload.
        // Constrained to digits so it cannot swallow the /new route below.
        path: '/classic-chat/:id(\\d+)?',
        component: DuoChat,
        props: { ...defaultProps, mode: 'chat' },
        meta: {
          text: s__('DuoAgentsPlatform|Chat'),
          title: chatConfiguration.classicTitle,
        },
      },
      {
        name: CLASSIC_CHAT_NEW_ROUTE,
        path: '/classic-chat/new',
        component: DuoChat,
        props: { ...defaultProps, mode: 'new' },
        meta: {
          text: s__('DuoAgentsPlatform|Chat'),
          title: chatConfiguration.classicTitle,
        },
      },
      {
        name: CLASSIC_CHAT_HISTORY_ROUTE,
        path: '/classic-chat/history',
        component: DuoChat,
        props: { ...defaultProps, mode: 'history' },
        meta: { title: __('History') },
      },

      {
        name: MFE_POC_ROUTE,
        path: '/mfe-poc',
        component: DuoChatMfe,
        props: { view: 'chat' },
        // Fallback title only — the MFE reports the conversation title (the
        // truncated first message) via a change-title event once it loads.
        meta: { title: chatConfiguration.classicTitle },
      },
      {
        name: MFE_POC_NEW_ROUTE,
        path: '/mfe-poc/new',
        component: DuoChatMfe,
        props: { view: 'new' },
        meta: { title: chatConfiguration.classicTitle },
      },

      {
        component: NestedRouteApp,
        path: '/agent-sessions',
        meta: {
          text: s__('DuoAgentsPlatform|Sessions'),
          title: __('Sessions'),
        },
        children: [
          {
            name: AGENTS_PLATFORM_INDEX_ROUTE,
            path: '',
            component: getNamespaceIndexComponent(namespace),
          },
          {
            name: AGENTS_PLATFORM_SHOW_ROUTE,
            path: ':id(\\d+)',
            component: AgentsPlatformShow,
            beforeEnter(to, _from, next) {
              saveRouteState(to, getStorageKey(SIDE_PANEL_ROUTE_CONTEXT));
              next();
            },
          },
          {
            name: AGENTS_PLATFORM_SELECTION_ROUTE,
            path: 'selection/:ids/:commitSha?',
            component: AgentSessionSelection,
          },
        ],
      },
    ],
  });

  // Set up navigation guards for session state persistence (enabled for side panels)
  setupNavigationGuards({
    router,
    context: SIDE_PANEL_ROUTE_CONTEXT,
  });

  // Mirrors the abstract history, whose position vue-router 4 (Vue 3 compat) keeps private.
  // vue-router 4 also calls `afterEach` for failed navigations, such as the duplicated
  // initial one the compat router starts with.
  const navigationHistory = { stack: [], index: -1 };
  let isGoingBack = false;
  router.afterEach((to, _from, failure) => {
    const wasGoingBack = isGoingBack;
    isGoingBack = false;
    if (failure) return;
    if (wasGoingBack) {
      navigationHistory.index -= 1;
      return;
    }

    const { stack } = navigationHistory;
    if (stack[navigationHistory.index]?.path === to.path) return;

    stack.length = navigationHistory.index + 1;
    stack.push({ name: to.name, params: to.params, path: to.path });
    if (stack.length > MAX_HISTORY_STACK_SIZE) stack.shift();
    navigationHistory.index = stack.length - 1;
  });
  router.navigationHistory = navigationHistory;
  router.canGoBack = () => navigationHistory.index > 0;

  const { back } = router;
  router.back = () => {
    if (!router.canGoBack()) return;
    isGoingBack = true;
    back.call(router);
  };

  // Track routes for AI panel tab navigation
  router.beforeEach((to, _from, next) => {
    if ([AGENTIC_CHAT_NEW_ROUTE, CLASSIC_CHAT_NEW_ROUTE, MFE_POC_NEW_ROUTE].includes(to.name)) {
      removeSessionStorageValue(DUO_CURRENT_WORKFLOW_STORAGE_KEY);
    }
    trackTabRoutes(to);
    next();
  });

  const isAgenticAvailable = defaultProps.isAgenticAvailable ?? false;

  // Attach a teardown so the panel can dispose event-hub listeners when it
  // unmounts. Without this, `eventHub.$on` accumulates handlers across
  // re-mounts and `SHOW_NEW_CHAT` would push routes N times.
  router.cleanupEventListeners = setupRouterPanelEvents(router, isAgenticAvailable);

  // Fire-and-forget so `createRouter` stays synchronous. Safe because
  // the `<router-view>` is gated on `isPanelOpen`, which only becomes
  // truthy once the route resolves.
  restoreLastRoute(router, {
    context: SIDE_PANEL_ROUTE_CONTEXT,
    defaultRoute: chatConfiguration.autoExpand ? undefined : CLOSED_ROUTE,
    blockedRoute: AGENTIC_CHAT_BLOCKED_ROUTE,
    isAgenticAvailable,
    shouldShowBlockedState: defaultProps.shouldShowBlockedState,
    autoExpand: chatConfiguration.autoExpand,
  });

  return router;
};
