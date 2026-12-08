import {
  createDuoChatChannel,
  createDuoChatEvent,
  DUO_CHAT_COMMAND_PROMPT_SEND,
  DUO_CHAT_EVENT_AGENTIC_MODE_CHANGED,
  DUO_CHAT_EVENT_HEADER_SUBTITLE_CHANGED,
  DUO_CHAT_EVENT_HEADER_TITLE_CHANGED,
  DUO_CHAT_EVENT_HISTORY_SHOW,
  DUO_CHAT_EVENT_SESSION_ID_CHANGED,
  DUO_CHAT_EVENT_SESSION_SHOW,
} from '@gitlab-mfe/context';
import Vue from 'vue';
// eslint-disable-next-line no-restricted-imports
import Vuex from 'vuex';
import { shallowMount } from '@vue/test-utils';
import waitForPromises from 'helpers/wait_for_promises';
import { loadMFEModule } from '~/mfe_loader';
import DuoChatMfe from 'ee/ai/duo_agentic_chat/components/duo_chat_mfe.vue';
import { DUO_CURRENT_WORKFLOW_STORAGE_KEY } from 'ee/ai/constants';
import { captureExceptionForDuoChat } from 'ee/ai/duo_agentic_chat/observability/sentry_utils';
// The namespace is for spying on onDuoChatEvent; the named imports are used directly.
import * as duoChatHost from 'ee/ai/duo_chat_host';
import { connectDuoChat, dispatchDuoChatCommand, setDuoChatContext } from 'ee/ai/duo_chat_host';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import {
  AGENTIC_CHAT_HISTORY_ROUTE,
  MFE_POC_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';
import { safeRouterPush } from 'ee/ai/duo_agents_platform/utils/router_utils';

const mockMount = jest.fn();
const mockUnmount = jest.fn();

jest.mock(
  '~/mfe_loader',
  () => ({
    loadMFEModule: jest.fn(() => Promise.resolve({ mount: mockMount, unmount: mockUnmount })),
    // <body>'s data-* attributes on a project page, with its numeric ids.
    buildGitLabContext: jest.fn(() => ({
      pageData: { page: 'projects:show', projectId: '7', namespaceId: '22' },
    })),
  }),
  { virtual: true },
);
jest.mock('ee/ai/events/panel', () => ({
  eventHub: { $emit: jest.fn() },
  SHOW_SESSION: 'showSession',
}));
jest.mock('ee/ai/duo_agents_platform/utils/router_utils', () => ({
  safeRouterPush: jest.fn(() => Promise.resolve()),
}));
jest.mock('ee/ai/duo_agentic_chat/observability/sentry_utils');

Vue.use(Vuex);

const realOnDuoChatEvent = duoChatHost.onDuoChatEvent;

describe('DuoChatMfe', () => {
  let wrapper;
  let router;
  let store;
  // The channel the remote's mount() resolves with, which the component connects.
  let chatChannel;
  let onChannelError;

  const createComponent = ({
    propsData = {},
    provide = {},
    currentAgent = null,
    listeners = {},
  } = {}) => {
    store = new Vuex.Store({
      state: { currentAgent },
      mutations: {
        setCurrentAgent(state, agent) {
          state.currentAgent = agent;
        },
      },
    });
    wrapper = shallowMount(DuoChatMfe, {
      store,
      propsData: { mfeServerOrigin: 'https://mfe.test/', ...propsData },
      provide,
      listeners,
      mocks: { $router: router },
    });
  };

  beforeEach(() => {
    router = { replace: jest.fn(() => Promise.resolve()) };
    onChannelError = jest.fn();
    chatChannel = createDuoChatChannel({ onError: onChannelError });
    mockMount.mockImplementation(() => Promise.resolve(chatChannel));
  });

  afterEach(() => {
    sessionStorage.clear();
    // duo_chat_host is a page singleton, so each component has to let go of it.
    wrapper?.destroy();
  });

  it("mounts the MFE with the panel's data, not the page's", async () => {
    createComponent({
      propsData: { projectId: 'gid://gitlab/Project/7' },
      provide: {
        webSearchAllowedForGroup: true,
        duoChatPanelData: { projectId: 'gid://gitlab/Project/7', trialActive: 'true' },
      },
    });
    await waitForPromises();

    expect(mockMount).toHaveBeenCalledWith(wrapper.element, {
      pageData: {
        projectId: 'gid://gitlab/Project/7',
        trialActive: 'true',
        duoChatView: 'chat',
        webSearchAllowedForGroup: 'true',
      },
    });
  });

  it("leaves out <body>'s numeric namespace id on a project page", async () => {
    createComponent({ propsData: { projectId: 'gid://gitlab/Project/7' } });
    await waitForPromises();

    expect(mockMount.mock.calls[0][1].pageData).not.toHaveProperty('namespaceId');
  });

  describe('with an agent picked in the panel', () => {
    const planner = { id: 'gid://gitlab/Ai::FoundationalChatAgent/planner', name: 'Planner' };

    it('passes the agent to a new chat as JSON', async () => {
      createComponent({ currentAgent: planner, propsData: { view: 'new' } });
      await wrapper.setProps({ view: 'chat' });
      await waitForPromises();

      expect(mockMount.mock.calls[0][1].pageData.currentAgent).toBe(
        '{"id":"gid://gitlab/Ai::FoundationalChatAgent/planner","name":"Planner"}',
      );
    });

    it('passes the agent to the chat view when there is no stored thread', async () => {
      createComponent({ currentAgent: planner });
      await waitForPromises();

      expect(JSON.parse(mockMount.mock.calls[0][1].pageData.currentAgent)).toEqual(planner);
    });

    it('passes no agent when opening the stored thread', async () => {
      sessionStorage.setItem(DUO_CURRENT_WORKFLOW_STORAGE_KEY, JSON.stringify({ workflowId: 72 }));
      createComponent({ currentAgent: planner });
      await waitForPromises();

      expect(mockMount.mock.calls[0][1].pageData).not.toHaveProperty('currentAgent');
    });

    it('passes the agent picked for the next new chat', async () => {
      createComponent({ currentAgent: planner });
      await waitForPromises();
      mockMount.mockClear();

      const chat = { id: 'gid://gitlab/Ai::FoundationalChatAgent/chat', name: 'GitLab Duo' };
      store.commit('setCurrentAgent', chat);
      await wrapper.setProps({ view: 'new' });
      await wrapper.setProps({ view: 'chat' });
      await waitForPromises();

      expect(JSON.parse(mockMount.mock.calls[0][1].pageData.currentAgent)).toEqual(chat);
    });
  });

  describe('on the new-chat route', () => {
    beforeEach(async () => {
      createComponent({ propsData: { view: 'new' } });
      await waitForPromises();
    });

    it('replaces the route with the chat route without mounting the MFE', () => {
      expect(router.replace).toHaveBeenCalledWith({ name: MFE_POC_ROUTE });
      expect(mockMount).not.toHaveBeenCalled();
    });

    it('mounts the chat view once the route changes', async () => {
      await wrapper.setProps({ view: 'chat' });
      await waitForPromises();

      expect(mockMount).toHaveBeenCalledWith(wrapper.element, {
        pageData: expect.objectContaining({ duoChatView: 'chat' }),
      });
    });
  });

  describe('when the view changes while the remote is still loading', () => {
    it('mounts only the latest load', async () => {
      const resolvers = [];
      const pendingLoad = () =>
        new Promise((resolve) => {
          resolvers.push(() => resolve({ mount: mockMount, unmount: mockUnmount }));
        });
      loadMFEModule.mockImplementationOnce(pendingLoad).mockImplementationOnce(pendingLoad);
      createComponent();
      await wrapper.setProps({ view: 'new' });
      await wrapper.setProps({ view: 'chat' });

      resolvers.forEach((resolve) => resolve());
      await waitForPromises();

      expect(loadMFEModule).toHaveBeenCalledTimes(2);
      expect(mockMount).toHaveBeenCalledTimes(1);
    });
  });

  describe('when the MFE fails', () => {
    const error = new Error('boom');
    const originalPublicPath = process.env.MFE_DUO_CHAT_PUBLIC_PATH;

    beforeEach(() => {
      jest.spyOn(console, 'error').mockImplementation(() => {});
    });

    afterEach(() => {
      if (originalPublicPath === undefined) {
        delete process.env.MFE_DUO_CHAT_PUBLIC_PATH;
      } else {
        process.env.MFE_DUO_CHAT_PUBLIC_PATH = originalPublicPath;
      }
    });

    it('reports a failed load to Sentry and shows it in the panel', async () => {
      loadMFEModule.mockRejectedValueOnce(error);
      createComponent();
      await waitForPromises();

      expect(captureExceptionForDuoChat).toHaveBeenCalledTimes(1);
      expect(captureExceptionForDuoChat).toHaveBeenCalledWith(error, {
        tags: { mfe: 'duo-chat', mfe_phase: 'load', mfe_version: 'dev-server' },
      });
      expect(wrapper.text()).toBe('MFE load failed: boom');
    });

    it('reports a failed mount to Sentry', async () => {
      mockMount.mockImplementationOnce(() => {
        throw error;
      });
      createComponent();
      await waitForPromises();

      expect(captureExceptionForDuoChat).toHaveBeenCalledWith(error, {
        tags: expect.objectContaining({ mfe_phase: 'mount' }),
      });
    });

    it("tags the bundled package's version in local mode", async () => {
      process.env.MFE_DUO_CHAT_PUBLIC_PATH = '/assets/webpack/mfes/duo-chat-1.2.3/';
      loadMFEModule.mockRejectedValueOnce(error);
      createComponent({ propsData: { mfeLocalMode: true } });
      await waitForPromises();

      expect(captureExceptionForDuoChat).toHaveBeenCalledWith(error, {
        tags: expect.objectContaining({ mfe_version: '1.2.3' }),
      });
    });

    it('reports nothing for a load that a newer one replaced', async () => {
      let rejectFirstLoad;
      loadMFEModule.mockImplementationOnce(
        () =>
          new Promise((resolve, reject) => {
            rejectFirstLoad = reject;
          }),
      );
      createComponent();
      await wrapper.setProps({ view: 'new' });
      await wrapper.setProps({ view: 'chat' });

      rejectFirstLoad(error);
      await waitForPromises();

      expect(captureExceptionForDuoChat).not.toHaveBeenCalled();
      expect(mockMount).toHaveBeenCalledTimes(1);
    });
  });

  describe('manifest URL', () => {
    const originalPublicPath = process.env.MFE_DUO_CHAT_PUBLIC_PATH;

    beforeEach(() => {
      process.env.MFE_DUO_CHAT_PUBLIC_PATH = '/assets/webpack/mfes/duo-chat-1.2.3/';
    });

    afterEach(() => {
      if (originalPublicPath === undefined) {
        delete process.env.MFE_DUO_CHAT_PUBLIC_PATH;
      } else {
        process.env.MFE_DUO_CHAT_PUBLIC_PATH = originalPublicPath;
      }
      window.gon = {};
    });

    it('loads the configured server origin', async () => {
      createComponent();
      await waitForPromises();

      expect(loadMFEModule).toHaveBeenCalledWith({
        remoteUrl: 'https://mfe.test/mf-manifest.json',
        scopeName: 'mfe_duo_chat',
        modulePath: './DuoChatApp',
        allowedOrigins: ['https://mfe.test'],
      });
    });

    it.each`
      relativeUrlRoot | path
      ${''}           | ${'/assets/webpack/mfes/duo-chat-1.2.3/mf-manifest.json'}
      ${'/gitlab'}    | ${'/gitlab/assets/webpack/mfes/duo-chat-1.2.3/mf-manifest.json'}
    `(
      'loads the bundled package in local mode with relative_url_root "$relativeUrlRoot"',
      async ({ relativeUrlRoot, path }) => {
        window.gon = { relative_url_root: relativeUrlRoot };
        createComponent({ propsData: { mfeLocalMode: true } });
        await waitForPromises();

        expect(loadMFEModule).toHaveBeenCalledWith({
          remoteUrl: `${window.location.origin}${path}`,
          scopeName: 'mfe_duo_chat',
          modulePath: './DuoChatApp',
          allowedOrigins: [],
        });
      },
    );
  });

  describe('the contract channel', () => {
    it('forwards the title and subtitle the chat reports to the panel header', async () => {
      createComponent();
      await waitForPromises();

      chatChannel.emit(createDuoChatEvent(DUO_CHAT_EVENT_HEADER_TITLE_CHANGED, { title: 'New' }));
      chatChannel.emit(
        createDuoChatEvent(DUO_CHAT_EVENT_HEADER_SUBTITLE_CHANGED, { subtitle: 'GitLab Duo' }),
      );

      expect(wrapper.emitted('change-title')).toEqual([['New']]);
      expect(wrapper.emitted('change-subtitle')).toEqual([['GitLab Duo']]);
    });

    it('forwards the session the chat moved into, for the panel header menu', async () => {
      createComponent();
      await waitForPromises();

      chatChannel.emit(createDuoChatEvent(DUO_CHAT_EVENT_SESSION_ID_CHANGED, { id: '456' }));

      expect(wrapper.emitted('session-id-changed')).toEqual([['456']]);
    });

    it('forwards the agentic toggle going off, which takes the panel off this route', async () => {
      createComponent();
      await waitForPromises();

      chatChannel.emit(createDuoChatEvent(DUO_CHAT_EVENT_AGENTIC_MODE_CHANGED, { enabled: false }));

      expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
    });

    it('opens the session the chat asks for, through duo_chat_host', async () => {
      // connectDuoChat forwards session.show itself, so this component does not.
      createComponent();
      await waitForPromises();

      chatChannel.emit(createDuoChatEvent(DUO_CHAT_EVENT_SESSION_SHOW, { id: 72 }));

      expect(eventHub.$emit).toHaveBeenCalledTimes(1);
      expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 72 });
    });

    it('goes to the native history list when the chat asks for it', async () => {
      createComponent();
      await waitForPromises();

      chatChannel.emit(createDuoChatEvent(DUO_CHAT_EVENT_HISTORY_SHOW));

      expect(safeRouterPush).toHaveBeenCalledWith(
        router,
        { name: AGENTIC_CHAT_HISTORY_ROUTE },
        { component: 'DuoChatMfe' },
      );
    });

    it('delivers a command a feature dispatched while the remote was loading', async () => {
      // The bug this fixes: nothing on the MFE route used to consume these.
      createComponent();
      dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'Explain this' });
      await waitForPromises();

      const received = [];
      chatChannel.onCommand((command) => received.push(command));

      expect(received).toEqual([
        expect.objectContaining({
          type: DUO_CHAT_COMMAND_PROMPT_SEND,
          payload: { prompt: 'Explain this' },
        }),
      ]);
    });

    it('holds what is dispatched while the remote is being replaced', async () => {
      createComponent();
      await waitForPromises();
      const replacement = createDuoChatChannel({ onError: onChannelError });
      mockMount.mockImplementation(() => Promise.resolve(replacement));

      await wrapper.setProps({ view: 'new' });
      await wrapper.setProps({ view: 'chat' });
      dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'While away' });
      await waitForPromises();

      const received = [];
      replacement.onCommand((command) => received.push(command));
      expect(received).toEqual([expect.objectContaining({ payload: { prompt: 'While away' } })]);
    });

    it('hands on what the page channel took while the remote was loading', async () => {
      // init_duo_panel.js connects the page channel at page load and nothing on this
      // route subscribes to it, so a command dispatched before the remote is ready
      // lands in its buffer rather than duo_chat_host's.
      const pageChannel = createDuoChatChannel({ onError: onChannelError });
      connectDuoChat(pageChannel);
      dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'Before the remote' });

      createComponent({ provide: { duoChatChannel: pageChannel } });
      await waitForPromises();

      const received = [];
      chatChannel.onCommand((command) => received.push(command));
      expect(received).toEqual([
        expect.objectContaining({ payload: { prompt: 'Before the remote' } }),
      ]);
    });

    it('does not let the page channel replay a context cleared since it connected', async () => {
      // Subscribing to drain also replays that channel's context map, which stops
      // updating once the remote connects. duo_chat_host owns the current value.
      const pageChannel = createDuoChatChannel({ onError: onChannelError });
      connectDuoChat(pageChannel);
      setDuoChatContext('dashboard_context', { panel: 'pipelines' });
      createComponent({ provide: { duoChatChannel: pageChannel } });
      await waitForPromises();

      setDuoChatContext('dashboard_context', null);
      const remount = createDuoChatChannel({ onError: onChannelError });
      mockMount.mockImplementation(() => Promise.resolve(remount));
      await wrapper.setProps({ view: 'new' });
      await wrapper.setProps({ view: 'chat' });
      await waitForPromises();

      const received = [];
      remount.onCommand((command) => received.push(command));
      expect(received).toEqual([]);
    });

    it('lets go of its duo_chat_host registrations once it is gone', async () => {
      // Vue drops an emit from a destroyed instance, so a leak is invisible from the
      // panel's side. What it does cost is a growing listener set in the page-wide
      // duo_chat_host, holding every destroyed instance, so assert the disposal itself.
      const disposers = [];
      jest.spyOn(duoChatHost, 'onDuoChatEvent').mockImplementation((type, listener) => {
        const dispose = jest.fn(realOnDuoChatEvent(type, listener));
        disposers.push(dispose);
        return dispose;
      });
      createComponent();
      await waitForPromises();

      wrapper.destroy();

      expect(disposers).toHaveLength(5);
      expect(disposers.every((dispose) => dispose.mock.calls.length === 1)).toBe(true);
    });
  });

  it('still runs a remote that is older than the contract', async () => {
    mockMount.mockImplementation(() => Promise.resolve(undefined));

    createComponent();
    await waitForPromises();

    expect(mockMount).toHaveBeenCalled();
    expect(wrapper.emitted('change-title')).toBeUndefined();
  });

  it('unmounts the MFE when destroyed', async () => {
    createComponent();
    await waitForPromises();
    const { element } = wrapper;

    wrapper.destroy();

    expect(mockUnmount).toHaveBeenCalledWith(element);
  });
});
