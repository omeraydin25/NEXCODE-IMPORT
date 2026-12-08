import { nextTick } from 'vue';
import { captureExceptionForDuoChat } from 'ee/ai/duo_agentic_chat/observability/sentry_utils';
import { getInstanceSlots, mountExtended } from 'helpers/vue_test_utils_helper';
import { ignoreConsoleMessages } from 'helpers/console_watcher';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import { renderGFM } from '~/behaviors/markdown/render_gfm';
import AgenticModeToggle from 'ee/ai/duo_agentic_chat/components/agentic_mode_toggle.vue';
import TurnProgress from 'ee/ai/duo_agentic_chat/components/turn_progress.vue';
import DuoAgenticChatHeader from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_header.vue';
import DuoAgenticChatStateManager from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager.vue';
import DuoAgenticChatView from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_view.vue';
import ActiveTrialOrSubscriptionEmptyState from 'ee/ai/duo_agentic_chat/components/active_trial_or_subscription_empty_state.vue';
import { ChatMessageUtils } from 'ee/ai/shared/utils/chat_message_utils';
import { runMessageTransformers } from 'ee/ai/duo_agentic_chat/transformers/index';
import { loadThreadSnapshot } from 'ee/ai/duo_agentic_chat/utils/chat_thread_snapshot';
import {
  loadWebSearchPreference,
  saveWebSearchPreference,
} from 'ee/ai/duo_agentic_chat/utils/web_search_preference';
import {
  DUO_CHAT_TOOL_COMPLETED_EVENT,
  DUO_CHAT_TOOL_FAILURE_EVENT,
  DUO_CHAT_TOOL_REQUESTED_EVENT,
  subscribeToEvent,
} from 'ee/ai/duo_agentic_chat/events/event_hub';
import { getSessionStorageValue, saveSessionStorageValue } from '~/lib/utils/local_storage';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import {
  DUO_CURRENT_WORKFLOW_STORAGE_KEY,
  DUO_WORKFLOW_CHAT_DEFINITION,
  DUO_WORKFLOW_NEW_CHAT_DEFINITION,
} from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import { getCookie } from '~/lib/utils/common_utils';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import {
  FEEDBACK_TRACKING_EVENT,
  TRIGGER_SOURCE_WEB_CHAT,
  TRIGGER_SOURCE_WEB_UI,
} from 'ee/ai/duo_agentic_chat/constants';
import { EventsTracker } from 'ee/ai/duo_agentic_chat/observability/events_tracker';
import { DuoChatPluginRegistry } from 'ee/ai/duo_agentic_chat/services/plugin_registry';
import { MOCK_FETCHED_FOUNDATIONAL_AGENT } from '../mock_data';
import {
  useStateManagerSetup,
  MOCK_PROJECT_ID,
  MOCK_NAMESPACE_ID,
  MOCK_RESOURCE_ID,
  MOCK_WORKFLOW_ID,
  MOCK_USER_MESSAGE,
  MOCK_QUESTION_CATEGORIES,
  MOCK_CONTEXT_PRESETS_RESPONSE,
  MOCK_UPDATE_WEB_SEARCH_MUTATION_RESPONSE,
  MOCK_WORKFLOW_EVENTS_RESPONSE,
  MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE,
  MOCK_TRANSFORMED_MESSAGES,
} from './duo_agentic_chat_state_manager_setup';

jest.mock('~/behaviors/markdown/render_gfm', () => {
  const actual = jest.requireActual('~/behaviors/markdown/render_gfm');
  return { ...actual, renderGFM: jest.fn() };
});

jest.mock('ee/ai/duo_agentic_chat/observability/sentry_utils');

jest.mock('ee/ai/shared/utils/agent_catalog_utils', () => ({
  ...jest.requireActual('ee/ai/shared/utils/agent_catalog_utils'),
  catalogAgentsFromResponse: jest.fn(
    jest.requireActual('ee/ai/shared/utils/agent_catalog_utils').catalogAgentsFromResponse,
  ),
}));

jest.mock('ee/ai/duo_agentic_chat/websocket/workflow_stream_factory', () => {
  const stream = {
    connect: jest.fn(),
    disconnect: jest.fn(),
    send: jest.fn(),
    subscribe: jest.fn().mockImplementation(() => ({ dispose: jest.fn() })),
    getStatus: jest.fn().mockReturnValue({ connected: false, bufferedCount: 0, workflowId: null }),
    terminate: jest.fn(),
    retry: jest.fn(),
  };

  // Derived from the mocked status rather than stubbed separately, so a test
  // says who owns the socket in one place and the two cannot disagree.
  stream.isFor = jest.fn((workflowId) => {
    const owner = stream.getStatus().workflowId;

    return owner != null && workflowId != null && String(owner) === String(workflowId);
  });

  return { workflowStreamFactory: { getWorkflowStream: jest.fn().mockReturnValue(stream) } };
});

jest.mock('ee/ai/duo_agentic_chat/events/event_hub', () => ({
  ...jest.requireActual('ee/ai/duo_agentic_chat/events/event_hub'),
  initDuoAgenticChatEventHub: jest.fn().mockReturnValue({ dispose: jest.fn() }),
  subscribeToEvent: jest.fn(() => ({ dispose: jest.fn() })),
}));

jest.mock('yaml');

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  refreshCurrentPage: jest.fn(),
}));

jest.mock('ee/ai/shared/utils/chat_message_utils', () => ({
  ChatMessageUtils: {
    transformChatMessages: jest.fn(),
    normalizeDuoMessages: jest.fn(),
  },
}));

jest.mock('ee/ai/duo_agentic_chat/utils/workflow_utils', () => ({
  WorkflowUtils: {
    parseWorkflowData: jest.fn(),
    findParentTs: jest.fn(),
    // Real implementation so thread reloads exercise snapshot reconciliation end to end.
    reconcileLoadedMessages: jest.requireActual('ee/ai/duo_agentic_chat/utils/workflow_utils')
      .WorkflowUtils.reconcileLoadedMessages,
  },
}));

jest.mock('ee/ai/shared/utils/chat_model_selection_utils', () => ({
  getCurrentModel: jest.fn(),
  getDefaultModel: jest.fn(),
  getModel: jest.fn(),
  saveModel: jest.fn(),
  isModelSelectionDisabled: jest.fn(),
}));

jest.mock('ee/ai/duo_agentic_chat/utils/chat_thread_snapshot', () => ({
  saveThreadSnapshot: jest.fn(),
  loadThreadSnapshot: jest.fn(),
  clearThreadSnapshot: jest.fn(),
}));

// Partial: isWebSearchAvailable stays real so the flag/group gate is exercised here
// rather than stubbed out.
jest.mock('ee/ai/duo_agentic_chat/utils/web_search_preference', () => ({
  ...jest.requireActual('ee/ai/duo_agentic_chat/utils/web_search_preference'),
  loadWebSearchPreference: jest.fn(),
  saveWebSearchPreference: jest.fn(),
}));

// Applies the pipeline for real (mirroring the module it replaces) so the transformers
// the state manager wires in still run, while keeping the call spy for pipeline assertions.
jest.mock('ee/ai/duo_agentic_chat/transformers/index', () => ({
  runMessageTransformers: jest.fn((messages, transformers) =>
    transformers.reduce((msgs, transformer) => transformer(msgs), messages),
  ),
}));

jest.mock('ee/ai/duo_agentic_chat/observability/events_tracker', () => ({
  EventsTracker: {
    updateContext: jest.fn(),
    trackApproveTool: jest.fn(),
    trackDenyTool: jest.fn(),
    trackClickThroughFlowWidget: jest.fn(),
    trackRetryMessage: jest.fn(),
    trackRetrySucceeded: jest.fn(),
    trackRetryFailed: jest.fn(),
    trackNavigateRetryAlternative: jest.fn(),
    trackSlashCommand: jest.fn(),
    observeClicks: jest.fn(() => jest.fn()),
    reset: jest.fn(),
  },
}));

jest.mock('~/lib/utils/common_utils', () => ({
  getCookie: jest.fn(),
}));

jest.mock('~/lib/utils/local_storage', () => ({
  getStorageValue: jest.fn(() => ({ exists: false })),
  saveStorageValue: jest.fn(),
  removeStorageValue: jest.fn(),
  getSessionStorageValue: jest.fn(() => ({ exists: false })),
  saveSessionStorageValue: jest.fn(),
  removeSessionStorageValue: jest.fn(),
}));

describe('Duo Agentic Chat State Manager', () => {
  let wrapper;
  let store;

  const {
    sendPrompt,
    actionSpies,
    docsUrlHost,
    contextPresetsQueryHandlerMock,
    availableModelsQueryHandlerMock,
    configuredAgentsQueryMock,
    createWorkflowMutationMock,
    updateWebSearchMutationMock,
    workflowEventsQueryMock,
    creditsAvailableQueryMock,
    findDuoChat,
    findPromptInputActions,
    findChatLoadingState,
    threadSnapshotWithMessages,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper, store } = state);
  });

  describe('clearActiveWorkflow', () => {
    it('clears the thread and resets lastProcessedMessageId', async () => {
      createComponent({
        data: {
          lastProcessedMessageId: 'message-5',
        },
      });
      await waitForPromises();

      wrapper.vm.clearActiveWorkflow();
      expect(findDuoChat().props('messages')).toEqual([]);
      expect(wrapper.vm.lastProcessedMessageId).toBe(null);
    });

    it('clears selectedAlternatives so stale selections do not leak into a new thread', async () => {
      createComponent({
        data: {
          selectedAlternatives: { 'msg-1': 1 },
        },
      });
      await waitForPromises();

      wrapper.vm.clearActiveWorkflow();
      expect(wrapper.vm.selectedAlternatives).toEqual({});
    });
  });

  describe('beforeUnmount', () => {
    it('clears the active thread when destroyed', () => {
      createComponent();

      const clearActiveWorkflowSpy = jest.spyOn(wrapper.vm, 'clearActiveWorkflow');
      wrapper.destroy();

      // Verify clearActiveWorkflow was called (which resets lastProcessedMessageId)
      expect(clearActiveWorkflowSpy).toHaveBeenCalled();
    });

    describe('while a stream is still connected', () => {
      const mockStreamStatus = (workflowId) => {
        workflowStreamFactory
          .getWorkflowStream()
          .getStatus.mockReturnValue({ connected: true, bufferedCount: 0, workflowId });
      };

      beforeEach(() => {
        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
      });

      afterEach(() => {
        workflowStreamFactory
          .getWorkflowStream()
          .getStatus.mockReturnValue({ connected: false, bufferedCount: 0, workflowId: null });
      });

      it('keeps the transcript when the stream carries this thread reply, so a remount can adopt it', () => {
        mockStreamStatus('456');
        createComponent();

        const clearActiveWorkflowSpy = jest.spyOn(wrapper.vm, 'clearActiveWorkflow');
        wrapper.destroy();

        expect(clearActiveWorkflowSpy).not.toHaveBeenCalled();
      });

      // The old predicate also required `connected`, so switching tabs while
      // this thread own socket was still opening wiped the pending message.
      it('keeps the transcript while this thread own stream is not yet open', () => {
        workflowStreamFactory
          .getWorkflowStream()
          .getStatus.mockReturnValue({ connected: false, bufferedCount: 0, workflowId: '456' });
        createComponent();

        const clearActiveWorkflowSpy = jest.spyOn(wrapper.vm, 'clearActiveWorkflow');
        wrapper.destroy();

        expect(clearActiveWorkflowSpy).not.toHaveBeenCalled();
      });

      it('clears the transcript when the stream belongs to another thread', () => {
        mockStreamStatus('999');
        createComponent();

        const clearActiveWorkflowSpy = jest.spyOn(wrapper.vm, 'clearActiveWorkflow');
        wrapper.destroy();

        expect(clearActiveWorkflowSpy).toHaveBeenCalled();
      });
    });

    it('resets the tracker context when destroyed', () => {
      createComponent();

      const resetSpy = jest.spyOn(EventsTracker, 'reset');
      wrapper.destroy();

      expect(resetSpy).toHaveBeenCalled();
    });
  });

  describe('provide', () => {
    // The real DuoChatMessage from duo-ui injects renderGFM and calls it
    // after rendering, which is what hydrates GLQL/Mermaid code blocks
    // into live views. If the state manager stops providing renderGFM, the
    // inject falls back to a duo-ui stub and the hydrate pipeline never runs.
    it('hydrates assistant chat messages via renderGFM', async () => {
      renderGFM.mockClear();
      createComponent({ mountFn: mountExtended });
      await waitForPromises();

      store.dispatch('addDuoChatMessage', {
        role: 'assistant',
        content: 'hello',
        status: 'success',
      });
      await waitForPromises();

      expect(renderGFM).toHaveBeenCalled();
    });

    it('provides showDuoChatSession, which emits show-session', () => {
      createComponent({
        stubs: {
          DuoAgenticChatView: stubComponent(DuoAgenticChatView, {
            inject: ['showDuoChatSession'],
          }),
        },
      });

      findDuoChat().vm.showDuoChatSession(326);

      expect(wrapper.emitted('show-session')).toEqual([[326]]);
    });
  });

  describe('tool events', () => {
    // The message observers subscribe first; the re-emitting handler is the latest one.
    const fireHubEvent = (event, payload) =>
      subscribeToEvent.mock.calls.findLast(([subscribedEvent]) => subscribedEvent === event)[1](
        payload,
      );

    it.each`
      hubEvent                         | emit
      ${DUO_CHAT_TOOL_REQUESTED_EVENT} | ${'tool-requested'}
      ${DUO_CHAT_TOOL_COMPLETED_EVENT} | ${'tool-completed'}
      ${DUO_CHAT_TOOL_FAILURE_EVENT}   | ${'tool-failed'}
    `('emits $emit for $hubEvent', ({ hubEvent, emit }) => {
      createComponent();
      const payload = { messageId: 'msg-1', name: 'update_form' };

      fireHubEvent(hubEvent, payload);

      expect(wrapper.emitted(emit)).toEqual([[payload]]);
    });

    it('stops listening on destroy', () => {
      createComponent();
      const subscriptions = subscribeToEvent.mock.results.map(({ value }) => value);

      wrapper.destroy();

      subscriptions.forEach(({ dispose }) => expect(dispose).toHaveBeenCalled());
    });
  });

  describe('rendering', () => {
    describe('when Duo Chat is shown', () => {
      beforeEach(() => {
        createComponent({
          propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
        });
        createComponent();
      });

      it('renders the AgenticDuoChat component', () => {
        expect(findDuoChat().exists()).toBe(true);
      });

      it('does not render the loading state if we have an active thread with a snapshot', async () => {
        loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);
        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        let resolvePromise = null;
        const pendingPromise = new Promise((resolve) => {
          resolvePromise = resolve;
        });
        workflowEventsQueryMock.mockReturnValueOnce(pendingPromise);

        createComponent();
        await waitForPromises();

        expect(findChatLoadingState().exists()).toBe(false);
        resolvePromise('');
      });

      it('does not render the loading state when isLoading is true but messages exist', async () => {
        // Set up initial messages
        const existingMessages = [
          { role: 'user', content: 'Hello', requestId: '1' },
          { role: 'assistant', content: 'Hi there!', requestId: '2' },
        ];

        createComponent({
          initialState: {
            messages: existingMessages,
          },
          data: {
            isLoading: true,
          },
        });

        await nextTick();

        // Loading state should not be shown because messages exist
        expect(findChatLoadingState().exists()).toBe(false);
        expect(findDuoChat().exists()).toBe(true);
      });

      it('passes isToolApprovalProcessing prop to AgenticDuoChat component', () => {
        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
      });

      it('calls the context presets GraphQL query', () => {
        expect(contextPresetsQueryHandlerMock).toHaveBeenCalledWith({
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
          namespaceId: null,
          url: 'http://test.host/',
          questionCount: 4,
          foundationalAgentReference: null,
        });
      });

      it('refetches the context presets with the reference of the selected agent', async () => {
        // The agent picker lives in the trial/subscription empty state, so render
        // it and drive the refetch through its `new-chat` event rather than the
        // component's internals.
        createComponent({ propsData: { trialActive: true } });

        await wrapper.findComponent(ActiveTrialOrSubscriptionEmptyState).vm.$emit('new-chat', {
          id: 'gid://gitlab/Ai::FoundationalChatAgent/security_analyst_agent-v1',
          name: 'Security Analyst',
          reference: 'security_analyst_agent',
          referenceWithVersion: 'security_analyst_agent/v1',
          foundational: true,
        });
        await waitForPromises();

        expect(contextPresetsQueryHandlerMock).toHaveBeenCalledWith(
          expect.objectContaining({ foundationalAgentReference: 'security_analyst_agent' }),
        );
      });

      it('passes context presets to WebAgenticDuoChat component as predefinedPrompts', async () => {
        await waitForPromises();
        expect(findDuoChat().props('predefinedPrompts')).toEqual(
          MOCK_CONTEXT_PRESETS_RESPONSE.data.aiChatContextPresets.questions,
        );
      });

      describe('duoChatContext', () => {
        // Prop-drilled down to the slash-command menu, which is several components below
        // and behind a slot.
        it('hands the chat view the ids a plugin needs to scope itself', () => {
          createComponent({
            propsData: {
              projectId: 'gid://gitlab/Project/1',
              projectPath: 'group/project',
              namespaceId: 'gid://gitlab/Group/1',
              resourceId: 'gid://gitlab/WorkItem/1',
              isHandRaiseLeadAvailable: true,
            },
          });

          // The slash-command menu reloads whenever this object changes identity, so it
          // holds the ids only: chat state travels as duoChatState instead.
          expect(findDuoChat().props('duoChatContext')).toEqual({
            projectId: 'gid://gitlab/Project/1',
            projectPath: 'group/project',
            namespaceId: 'gid://gitlab/Group/1',
            resourceId: 'gid://gitlab/WorkItem/1',
          });
        });
      });

      describe('transformedMessages', () => {
        const appendedMessage = { id: 'from-a-plugin', role: 'assistant', message_type: 'agent' };

        // Asserts the pipeline the state manager hands to runMessageTransformers.
        // Applying it is the capability's own spec.
        const pipeline = () => runMessageTransformers.mock.calls.at(-1)[1];

        it('appends transformers contributed by plugins after the built-in ones', () => {
          const duoChatPluginRegistry = new DuoChatPluginRegistry();
          duoChatPluginRegistry.registerPlugin({
            name: 'a_plugin',
            messageTransformers: [
              { transformMessages: (messages) => [...messages, appendedMessage] },
            ],
          });
          createComponent({ provide: { duoChatPluginRegistry } });

          // Second to last, since the alternatives transformer always closes the pipeline.
          expect(pipeline().at(-2)([])).toEqual([appendedMessage]);
        });

        it('passes only the built-in transformers when no plugin contributes one', () => {
          createComponent();

          expect(pipeline()).toEqual([
            expect.any(Function),
            expect.any(Function),
            expect.any(Function),
          ]);
        });
      });

      // TurnProgress decides what to report; its own spec covers that. What matters
      // here is that it is handed the inputs it needs to decide correctly.
      describe('turnProgress wiring', () => {
        const findTurnProgress = () => wrapper.findComponent(TurnProgress);

        it('reports nothing while no turn is in flight', () => {
          createComponent();

          expect(findTurnProgress().props('isLoading')).toBe(false);
        });

        describe('once a prompt is in flight', () => {
          beforeEach(async () => {
            createComponent({ data: { isInititalLoad: false } });
            await waitForPromises();

            findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: '/compact' }));
            await waitForPromises();
          });

          it('marks the turn as live', () => {
            expect(findTurnProgress().props('isLoading')).toBe(true);
          });

          // TurnProgress reads the prompt to tell a compaction apart from any other
          // turn, so it has to arrive. That this is the *raw* log rather than the
          // transcript the plugin strips it from is proven end-to-end in
          // integration/ai_duo_panel/duo_agentic_chat/compaction_spec.js -- the
          // transformers are a pass-through here, so the two are indistinguishable.
          it('hands over the log including the prompt just sent', () => {
            expect(findTurnProgress().props('messages')).toContainEqual(
              expect.objectContaining({ content: '/compact', role: 'user' }),
            );
          });

          it('stops marking the turn as live once it is cancelled', async () => {
            findDuoChat().vm.$emit('chat-cancel');
            await waitForPromises();

            expect(findTurnProgress().props('isLoading')).toBe(false);
          });
        });
      });

      describe('messageRenderers', () => {
        const pluginWidget = {
          matchMessage: (message) => message.message_sub_type === 'from_a_plugin',
          component: { name: 'PluginWidget' },
        };

        it('passes the widgets contributed by registered plugins', () => {
          const duoChatPluginRegistry = new DuoChatPluginRegistry();
          duoChatPluginRegistry.registerPlugin({
            name: 'a_plugin',
            messageWidgets: [pluginWidget],
          });
          createComponent({ provide: { duoChatPluginRegistry } });

          expect(findDuoChat().props('messageRenderers')).toEqual([pluginWidget]);
        });

        it('passes no renderers when no plugin is registered', () => {
          expect(findDuoChat().props('messageRenderers')).toEqual([]);
        });

        // A plugin descriptor is module-level, so the resolver is the only place the
        // chat's own state can reach a widget's props.
        it('resolves widget defaultProps against the chat context', () => {
          const duoChatPluginRegistry = new DuoChatPluginRegistry();
          duoChatPluginRegistry.registerPlugin({
            name: 'a_plugin',
            messageWidgets: [
              { ...pluginWidget, defaultProps: (message, _dir, dependencies) => dependencies },
            ],
          });
          createComponent({
            propsData: {
              projectId: MOCK_PROJECT_ID,
              isHandRaiseLeadAvailable: true,
              canBuyAddon: true,
              tierUpgradePath: '/-/subscriptions/new',
            },
            provide: { duoChatPluginRegistry },
          });

          const [{ defaultProps }] = findDuoChat().props('messageRenderers');

          expect(defaultProps({}, '/work/dir')).toMatchObject({
            duoChatContext: expect.objectContaining({ projectId: MOCK_PROJECT_ID }),
            duoChatState: {
              canBuyAddon: true,
              tierUpgradePath: '/-/subscriptions/new',
              isHandRaiseLeadAvailable: true,
            },
          });
        });
      });
    });
  });

  describe('chat mode on mount', () => {
    let hydrateActiveWorkflowSpy;
    let onNewChatSpy;

    beforeEach(() => {
      hydrateActiveWorkflowSpy = jest.spyOn(
        DuoAgenticChatStateManager.methods,
        'hydrateActiveWorkflow',
      );
      onNewChatSpy = jest.spyOn(DuoAgenticChatStateManager.methods, 'onNewChat');
    });

    describe('when mounted as a new chat', () => {
      beforeEach(async () => {
        createComponent({
          isNewChat: true,
          data: { workflowId: MOCK_WORKFLOW_ID },
        });
        await waitForPromises();
      });

      it('starts a new chat even when a stored workflow exists', () => {
        expect(onNewChatSpy).toHaveBeenCalled();
        expect(hydrateActiveWorkflowSpy).not.toHaveBeenCalled();
      });
    });

    describe('when there is no active thread', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('loads the new chat', () => {
        expect(onNewChatSpy).toHaveBeenCalled();
      });

      it('does not hydrate the active thread', () => {
        expect(hydrateActiveWorkflowSpy).not.toHaveBeenCalled();
      });

      it('does not display old thread messages', () => {
        expect(findDuoChat().props('messages')).toEqual([]);
      });
    });

    describe('when there is an active thread', () => {
      beforeEach(async () => {
        ChatMessageUtils.transformChatMessages.mockReturnValue(MOCK_TRANSFORMED_MESSAGES);
        createComponent({
          data: {
            workflowId: MOCK_WORKFLOW_ID,
          },
        });
        await waitForPromises();
      });

      it('hydrates the active thread', () => {
        expect(hydrateActiveWorkflowSpy).toHaveBeenCalled();
      });

      it('does not load a new chat', () => {
        expect(onNewChatSpy).not.toHaveBeenCalled();
      });

      it('sets the last processed message id based on the thread messages', () => {
        expect(wrapper.vm.lastProcessedMessageId).toBe(
          MOCK_TRANSFORMED_MESSAGES[MOCK_TRANSFORMED_MESSAGES.length - 1].message_id,
        );
      });
    });
  });

  describe('workflowId watcher', () => {
    beforeEach(async () => {
      createComponent();

      await waitForPromises();
    });

    it('stores workflowId and active thread when workflowId changes', async () => {
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(saveSessionStorageValue).toHaveBeenCalledWith(DUO_CURRENT_WORKFLOW_STORAGE_KEY, {
        workflowId: MOCK_WORKFLOW_ID,
      });
    });

    it('emits session-id-changed when workflowId changes', async () => {
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      // Mounting reports no session first, so the panel starts from nothing rather
      // than from whatever the previous chat left there.
      expect(wrapper.emitted('session-id-changed')).toEqual([[null], ['456']]);
    });

    it('reports no session once the chat leaves one', async () => {
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      wrapper.vm.workflowId = null;
      await nextTick();

      expect(wrapper.emitted('session-id-changed').at(-1)).toEqual([null]);
    });
  });

  describe('isNewChat watcher', () => {
    let onNewChatSpy;
    let hydrateActiveWorkflowSpy;

    beforeEach(async () => {
      hydrateActiveWorkflowSpy = jest.spyOn(
        DuoAgenticChatStateManager.methods,
        'hydrateActiveWorkflow',
      );
      onNewChatSpy = jest.spyOn(DuoAgenticChatStateManager.methods, 'onNewChat');

      createComponent();
      await waitForPromises();
      hydrateActiveWorkflowSpy.mockClear();
      onNewChatSpy.mockClear();
    });

    it('starts a new chat when isNewChat turns true', async () => {
      await wrapper.setProps({ isNewChat: true });

      expect(onNewChatSpy).toHaveBeenCalledTimes(1);
      expect(hydrateActiveWorkflowSpy).not.toHaveBeenCalled();
    });

    it('does not re-initialize when isNewChat turns false', async () => {
      await wrapper.setProps({ isNewChat: true });
      onNewChatSpy.mockClear();

      await wrapper.setProps({ isNewChat: false });

      expect(onNewChatSpy).not.toHaveBeenCalled();
      expect(hydrateActiveWorkflowSpy).not.toHaveBeenCalled();
    });

    it('emits show-chat when the new chat starts', async () => {
      const emittedOnMount = wrapper.emitted('show-chat')?.length ?? 0;

      await wrapper.setProps({ isNewChat: true });

      expect(wrapper.emitted('show-chat')).toHaveLength(emittedOnMount + 1);
    });
  });

  describe('Error conditions', () => {
    const errorText = 'Failed to fetch resources';

    it('handles errors from the context presets query', async () => {
      contextPresetsQueryHandlerMock.mockRejectedValueOnce(new Error(errorText));
      createComponent();
      await waitForPromises();

      expect(findDuoChat().exists()).toBe(true);
      expect(findDuoChat().props('predefinedPrompts')).toEqual([]);
    });

    it('does not surface a context presets failure as a chat message', async () => {
      contextPresetsQueryHandlerMock.mockRejectedValueOnce(new Error(errorText));
      createComponent();
      await waitForPromises();

      expect(findDuoChat().props('messages')).toEqual([]);
    });

    it('handles workflow creation errors', async () => {
      createWorkflowMutationMock.mockRejectedValue(new Error(errorText));
      createComponent();
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({
          errors: [`Error: ${errorText}`],
        }),
      );
    });
  });

  describe('onNewChat', () => {
    it.each`
      referenceWithVersion
      ${DUO_WORKFLOW_CHAT_DEFINITION}
      ${DUO_WORKFLOW_NEW_CHAT_DEFINITION}
    `(
      'clears selectedFoundationalAgent when referenceWithVersion is $referenceWithVersion',
      async ({ referenceWithVersion }) => {
        createComponent();
        await waitForPromises();

        wrapper.vm.selectedFoundationalAgent = { referenceWithVersion };

        await wrapper.vm.onNewChat();
        await nextTick();

        expect(wrapper.vm.selectedFoundationalAgent).toBeNull();
      },
    );
  });

  describe('toggle position based on isAgenticMode', () => {
    const findAgenticModeToggle = () => wrapper.findComponent(AgenticModeToggle);

    beforeEach(() => {
      jest.clearAllMocks();
    });

    it('shows toggle as checked when in agentic mode', () => {
      createComponent({
        propsData: { forceAgenticModeForCoreDuoUsers: false, isAgenticMode: true },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              isClassicAvailable: true,
            },
          },
        },
      });

      expect(findAgenticModeToggle().props('value')).toBe(true);
    });

    it('shows toggle as unchecked when in classic mode', () => {
      createComponent({
        propsData: { forceAgenticModeForCoreDuoUsers: false, isAgenticMode: false },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              isClassicAvailable: true,
            },
          },
        },
      });

      expect(findAgenticModeToggle().props('value')).toBe(false);
    });
  });

  describe('onBackToList', () => {
    beforeEach(() => {
      createComponent();
    });

    it('emits show-history', async () => {
      await waitForPromises();

      wrapper.vm.onBackToList();

      expect(wrapper.emitted('show-history')).toHaveLength(1);
    });

    it('clears the active thread', async () => {
      const clearActiveWorkflowSpy = jest.spyOn(wrapper.vm, 'clearActiveWorkflow');

      wrapper.vm.onBackToList();
      await nextTick();

      expect(clearActiveWorkflowSpy).toHaveBeenCalled();
    });

    it('clears inactive thread state when going back to list', async () => {
      getSessionStorageValue.mockReturnValue({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });
      workflowEventsQueryMock.mockResolvedValue({ data: MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE });
      createComponent();
      await waitForPromises();

      expect(getInstanceSlots(findDuoChat().vm)['custom-empty-state']({})).toBeDefined();

      wrapper.vm.onBackToList();
      await nextTick();

      expect(getInstanceSlots(findDuoChat().vm)['custom-empty-state']).toBeUndefined();
    });
  });

  describe('web search', () => {
    beforeEach(() => {
      createComponent();
    });

    describe('@web-search-toggled', () => {
      it('calls updateWebSearchMutation when workflowId exists', async () => {
        createComponent();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        findPromptInputActions().vm.$emit('update:web-search-enabled', true);
        await waitForPromises();

        expect(updateWebSearchMutationMock).toHaveBeenCalledWith({
          workflowId: MOCK_WORKFLOW_ID,
          webSearchEnabled: true,
        });
      });

      it('does not call mutation when workflowId is not set', async () => {
        createComponent();

        findPromptInputActions().vm.$emit('update:web-search-enabled', true);
        await waitForPromises();

        expect(updateWebSearchMutationMock).not.toHaveBeenCalled();
      });

      // The flow service reads web_search_enabled off the workflow record when the
      // turn starts, so the turn must not outrun the write.
      it('does not start the turn until the preference write has landed', async () => {
        createComponent();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        workflowStreamFactory.getWorkflowStream().connect.mockClear();

        let resolveUpdate;
        updateWebSearchMutationMock.mockReturnValueOnce(
          new Promise((resolve) => {
            resolveUpdate = resolve;
          }),
        );

        findPromptInputActions().vm.$emit('update:web-search-enabled', true);
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();

        resolveUpdate(MOCK_UPDATE_WEB_SEARCH_MUTATION_RESPONSE);
        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('keeps the toggled value when the mutation succeeds', async () => {
        createComponent();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        findPromptInputActions().vm.$emit('update:web-search-enabled', true);
        await waitForPromises();

        expect(wrapper.vm.webSearchEnabled).toBe(true);
      });

      it('persists rapid toggles in click order', async () => {
        createComponent();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        findPromptInputActions().vm.$emit('update:web-search-enabled', true);
        findPromptInputActions().vm.$emit('update:web-search-enabled', false);
        await waitForPromises();

        expect(updateWebSearchMutationMock.mock.calls.map(([variables]) => variables)).toEqual([
          { workflowId: MOCK_WORKFLOW_ID, webSearchEnabled: true },
          { workflowId: MOCK_WORKFLOW_ID, webSearchEnabled: false },
        ]);
      });

      describe.each`
        description         | mockFailure
        ${'rejects'}        | ${() => updateWebSearchMutationMock.mockRejectedValueOnce(new Error('mutation failed'))}
        ${'returns errors'} | ${() => updateWebSearchMutationMock.mockResolvedValueOnce({ data: { updateDuoWorkflowWebSearch: { workflow: null, errors: ['Workflow not found'] } } })}
      `('when the mutation $description', ({ mockFailure }) => {
        // Switch web search on successfully first, so the failing click below has a
        // non-default value to fall back to.
        beforeEach(async () => {
          createComponent();
          wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

          findPromptInputActions().vm.$emit('update:web-search-enabled', true);
          await waitForPromises();

          mockFailure();
        });

        it('restores the value the user saw before the click', async () => {
          findPromptInputActions().vm.$emit('update:web-search-enabled', false);
          await waitForPromises();

          expect(wrapper.vm.webSearchEnabled).toBe(true);
        });

        // The stored preference has to track what the toggle displays, or the next
        // new thread would start from a value the user never ended up selecting.
        it('rolls the stored preference back too', async () => {
          findPromptInputActions().vm.$emit('update:web-search-enabled', false);
          await waitForPromises();

          expect(saveWebSearchPreference).toHaveBeenLastCalledWith(true);
        });

        it('reports the failure to Sentry without adding a message to the conversation', async () => {
          actionSpies.addDuoChatMessage.mockClear();

          findPromptInputActions().vm.$emit('update:web-search-enabled', false);
          await waitForPromises();

          expect(captureExceptionForDuoChat).toHaveBeenCalled();
          expect(actionSpies.addDuoChatMessage).not.toHaveBeenCalled();
        });

        it('leaves the newly selected thread alone when the user switches threads mid-flight', async () => {
          findPromptInputActions().vm.$emit('update:web-search-enabled', false);
          wrapper.vm.workflowId = 'gid://gitlab/Ai::DuoWorkflows::Workflow/999';
          await waitForPromises();

          expect(wrapper.vm.webSearchEnabled).toBe(false);
        });
      });
    });

    describe('file attachments for the open session', () => {
      const [MOCK_WORKFLOW_NODE] = MOCK_WORKFLOW_EVENTS_RESPONSE.duoWorkflowWorkflows.nodes;
      const loadWorkflowWith = async (node) => {
        workflowEventsQueryMock.mockResolvedValueOnce({
          data: { duoWorkflowWorkflows: { nodes: [{ ...MOCK_WORKFLOW_NODE, ...node }] } },
        });
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        await wrapper.vm.loadActiveWorkflow();
      };

      it('is undecided before a session is loaded', () => {
        expect(wrapper.vm.fileAttachmentsSession.allowed).toBeNull();
      });

      it.each`
        fileAttachmentsAllowed | expected
        ${true}                | ${true}
        ${false}               | ${false}
        ${null}                | ${false}
      `(
        'is $expected when the workflow record has $fileAttachmentsAllowed',
        async ({ fileAttachmentsAllowed, expected }) => {
          await loadWorkflowWith({ fileAttachmentsAllowed });

          expect(wrapper.vm.fileAttachmentsSession.allowed).toBe(expected);
        },
      );

      it('is undecided again when a new chat starts', async () => {
        await loadWorkflowWith({ fileAttachmentsAllowed: true });

        await wrapper.vm.onNewChat();

        expect(wrapper.vm.fileAttachmentsSession.allowed).toBeNull();
      });
    });

    describe('restoring the web search preference', () => {
      const [MOCK_WORKFLOW_NODE] = MOCK_WORKFLOW_EVENTS_RESPONSE.duoWorkflowWorkflows.nodes;
      const workflowEventsResponseWith = (webSearchEnabled) => ({
        data: {
          duoWorkflowWorkflows: {
            nodes: [{ ...MOCK_WORKFLOW_NODE, webSearchEnabled }],
          },
        },
      });

      it('applies the value stored on the workflow record', async () => {
        workflowEventsQueryMock.mockResolvedValueOnce(workflowEventsResponseWith(true));
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        await wrapper.vm.loadActiveWorkflow();
        await nextTick();

        expect(findPromptInputActions().props('webSearchEnabled')).toBe(true);
      });

      it('ignores a response for a thread the user has already navigated away from', async () => {
        let resolveWorkflowEvents;
        workflowEventsQueryMock.mockReturnValueOnce(
          new Promise((resolve) => {
            resolveWorkflowEvents = resolve;
          }),
        );
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        const loaded = wrapper.vm.loadActiveWorkflow();
        wrapper.vm.workflowId = 'gid://gitlab/Ai::DuoWorkflows::Workflow/999';
        resolveWorkflowEvents(workflowEventsResponseWith(true));
        await loaded;

        expect(wrapper.vm.webSearchEnabled).toBe(false);
      });

      // A thread with no workflow record yet has nothing to read the toggle back
      // from, so the stored preference stands in for it.
      describe('from localStorage', () => {
        const webSearchAvailable = {
          glFeatures: { dapWebSearch: true },
          webSearchAllowedForGroup: true,
        };

        it('starts a thread from the stored preference', () => {
          loadWebSearchPreference.mockReturnValue(true);
          createComponent({ provide: webSearchAvailable });

          expect(wrapper.vm.webSearchEnabled).toBe(true);
        });

        it.each`
          scenario                               | provide
          ${'the group has not allowed it'}      | ${{ glFeatures: { dapWebSearch: true }, webSearchAllowedForGroup: false }}
          ${'the feature flag is off'}           | ${{ glFeatures: { dapWebSearch: false }, webSearchAllowedForGroup: true }}
          ${'the mount provides no gate at all'} | ${{}}
        `('is ignored when $scenario', ({ provide }) => {
          loadWebSearchPreference.mockReturnValue(true);
          createComponent({ provide });

          expect(wrapper.vm.webSearchEnabled).toBe(false);
        });

        it('is applied again when a new chat starts', async () => {
          loadWebSearchPreference.mockReturnValue(true);
          createComponent({ provide: webSearchAvailable });
          wrapper.vm.webSearchEnabled = false;

          await wrapper.vm.onNewChat();

          expect(wrapper.vm.webSearchEnabled).toBe(true);
        });

        it('loses to the workflow record when an existing thread is opened', async () => {
          loadWebSearchPreference.mockReturnValue(true);
          createComponent({ provide: webSearchAvailable });
          workflowEventsQueryMock.mockResolvedValueOnce(workflowEventsResponseWith(false));
          wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

          await wrapper.vm.loadActiveWorkflow();

          expect(wrapper.vm.webSearchEnabled).toBe(false);
        });

        it('is written on every toggle, with or without a workflow', () => {
          createComponent({ provide: webSearchAvailable });

          findPromptInputActions().vm.$emit('update:web-search-enabled', true);

          expect(saveWebSearchPreference).toHaveBeenCalledWith(true);
        });
      });
    });
  });

  describe('Agentic Toggle', () => {
    const findAgenticModeToggle = () => wrapper.findComponent(AgenticModeToggle);

    beforeEach(() => {
      jest.clearAllMocks();
      createComponent({
        propsData: { forceAgenticModeForCoreDuoUsers: false, isAgenticMode: false },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              isClassicAvailable: true,
            },
          },
        },
      });
    });

    it('emits change-agentic-mode with the toggle value when the toggle changes', async () => {
      const toggle = findAgenticModeToggle();

      // Toggle directly controls agentic mode - false means agentic mode is disabled
      toggle.vm.$emit('change', false);
      await nextTick();

      expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
    });

    it('is enabled by default', () => {
      expect(findAgenticModeToggle().props('disabled')).toBe(false);
    });

    it('is disabled when the selected thread is archived', async () => {
      getSessionStorageValue.mockReturnValue({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });
      workflowEventsQueryMock.mockResolvedValue({ data: MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE });
      createComponent({
        propsData: { forceAgenticModeForCoreDuoUsers: false },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              isClassicAvailable: true,
              defaultNamespaceSelected: true,
            },
          },
        },
      });
      await waitForPromises();

      expect(findAgenticModeToggle().props('disabled')).toBe(true);
    });

    it.each([false, true])(
      'when forceAgenticModeForCoreDuoUsers is %s',
      (forceAgenticModeForCoreDuoUsers) => {
        createComponent({
          propsData: { forceAgenticModeForCoreDuoUsers },
          provide: {
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              defaultProps: {
                isClassicAvailable: true,
              },
            },
          },
        });
        expect(findAgenticModeToggle().exists()).toBe(!forceAgenticModeForCoreDuoUsers);
      },
    );
  });

  describe('prompt input actions', () => {
    it.each([true, false])(
      'renders the input actions in the textarea toolbar when newModelSelection is %s',
      async (newModelSelection) => {
        createComponent({ provide: { glFeatures: { newModelSelection } } });
        await waitForPromises();

        expect(findPromptInputActions().exists()).toBe(true);
        expect(findPromptInputActions().props('webSearchEnabled')).toBe(false);
      },
    );

    it('disables the input actions while chat is disabled', async () => {
      creditsAvailableQueryMock.mockResolvedValue({
        data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
      });
      createComponent();
      await waitForPromises();

      expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: false });
      expect(findPromptInputActions().props('disabled')).toBe(true);
    });

    // Reaches the toolbar through the same slot scope that carries `dispatchAction`.
    it('forwards goal availability from the composer slot scope', async () => {
      createComponent();
      await waitForPromises();

      expect(findPromptInputActions().props('goalAvailable')).toBe(false);
    });
  });

  describe('when duoChatRedesign feature flag is enabled', () => {
    const findAgenticChatHeader = () => wrapper.findComponent(DuoAgenticChatHeader);

    const createComponentWithRedesign = ({ ...options } = {}) => {
      createComponent({
        provide: { glFeatures: { duoChatRedesign: true } },
        ...options,
      });
    };

    describe('single header', () => {
      beforeEach(async () => {
        createComponentWithRedesign();
        await waitForPromises();
      });

      it('turns the single header on', () => {
        expect(findAgenticChatHeader().props('singleHeader')).toBe(true);
      });

      it('takes the orbit preference back from the header', async () => {
        expect(findAgenticChatHeader().props('orbitEnabled')).toBe(false);

        findAgenticChatHeader().vm.$emit('change', true);
        await nextTick();

        expect(findAgenticChatHeader().props('orbitEnabled')).toBe(true);
      });

      it('does not provide the subheader slot to the chat view', () => {
        expect(findDuoChat().vm.$scopedSlots.subheader).toBeUndefined();
      });

      it('leaves the chat view header off, so only its alerts render', () => {
        expect(findDuoChat().props('showHeader')).toBe(false);
      });

      it('hands the header owner no thread title for a fresh chat', () => {
        expect(findAgenticChatHeader().props('threadTitle')).toBe(null);
      });

      it('hands the header owner the goal once the first prompt creates the thread', async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: 'Summarize this project' }),
        );
        await waitForPromises();

        expect(findAgenticChatHeader().props('threadTitle')).toBe('Summarize this project');
      });

      it.each(['change-title', 'change-subtitle'])('forwards %s from the header owner', (event) => {
        findAgenticChatHeader().vm.$emit(event, 'Anything');

        expect(wrapper.emitted(event).at(-1)).toEqual(['Anything']);
      });
    });

    describe('with a custom agent selected', () => {
      beforeEach(async () => {
        createComponentWithRedesign({
          initialState: {
            currentAgent: { id: 'gid://gitlab/Ai::Catalog::Item/5', name: 'Security Analyst' },
          },
        });
        await waitForPromises();
      });

      it('hands the agent to the header owner', () => {
        expect(findAgenticChatHeader().props('currentAgent')).toMatchObject({
          name: 'Security Analyst',
        });
      });
    });

    describe('empty state props', () => {
      beforeEach(async () => {
        createComponentWithRedesign();
        await waitForPromises();
      });

      it('passes the question categories from the context presets to the view', () => {
        expect(findDuoChat().props('promptCategories')).toEqual(MOCK_QUESTION_CATEGORIES);
      });

      it('passes no prompt overrides by default', () => {
        expect(findDuoChat().props('overridePrompts')).toBe(null);
      });

      it('reports no trial or subscription', () => {
        expect(findDuoChat().props('hasTrialOrSubscription')).toBe(false);
      });
    });

    describe('with an active trial', () => {
      beforeEach(async () => {
        createComponentWithRedesign({ propsData: { trialActive: true, isTrial: true } });
        await waitForPromises();
      });

      it('does not provide the trial/subscription custom empty state', () => {
        expect(getInstanceSlots(findDuoChat().vm)['custom-empty-state']).toBeUndefined();
      });

      it('reports the trial to the view', () => {
        expect(findDuoChat().props('hasTrialOrSubscription')).toBe(true);
      });
    });

    describe('when the flag is disabled', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('provides the subheader slot to the chat view', () => {
        expect(findDuoChat().vm.$scopedSlots.subheader).toBeDefined();
      });

      it('shows the chat view header', () => {
        expect(findDuoChat().props('showHeader')).toBe(true);
      });

      it('does not hand the header owner a thread title when the first prompt creates the thread', async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: 'Summarize this project' }),
        );
        await waitForPromises();

        expect(findAgenticChatHeader().props('threadTitle')).toBe(null);
      });

      it('still mounts the header owner, with the single header off', () => {
        expect(findAgenticChatHeader().props('singleHeader')).toBe(false);
      });
    });
  });

  describe('dynamicTitle', () => {
    it('passes the base title when no custom agent is selected', async () => {
      createComponent();
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe('GitLab Duo');
    });

    it('passes the agent name as title when a custom agent is selected', async () => {
      const mockCatalogAgent = {
        id: 'Agent 5',
        name: 'My Custom Agent',
        description: 'This is my custom agent',
        pinnedItemVersionId: 'AgentVersion 5',
      };

      createComponent({
        propsData: {
          mode: 'default',
        },
        data: {
          aiCatalogItemVersionId: 'AgentVersion 5',
          catalogAgents: [mockCatalogAgent],
        },
        initialState: {
          currentAgent: mockCatalogAgent,
        },
      });
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe('My Custom Agent');
    });

    it('passes the agent name as title when a foundational agent is selected', async () => {
      createComponent({
        initialState: {
          currentAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT,
        },
      });

      await wrapper.vm.onNewChat(MOCK_FETCHED_FOUNDATIONAL_AGENT);
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe(MOCK_FETCHED_FOUNDATIONAL_AGENT.name);
    });

    it('uses currentAgent from Vuex store for title when available', async () => {
      const mockAgent = {
        id: 'Agent 123',
        name: 'Store Agent Name',
      };

      createComponent({
        initialState: {
          currentAgent: mockAgent,
        },
      });
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe('Store Agent Name');
    });

    it('falls back to duoChatTitle when currentAgent is null in store', async () => {
      createComponent({
        initialState: {
          currentAgent: null,
        },
      });
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe('GitLab Duo');
    });
  });

  describe('initialization and layout', () => {
    beforeEach(() => {
      createComponent({
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            isClassicAvailable: true,
            defaultProps: {},
          },
          activeTabData: {
            props: {
              isClassicAvailable: true,
            },
          },
        },
      });
    });

    it('shows header', () => {
      expect(findDuoChat().props('showHeader')).toBe(true);
    });

    it('does not set up window resize listeners on mount', () => {
      const addEventListenerSpy = jest.spyOn(window, 'addEventListener');
      createComponent({
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            isClassicAvailable: true,
            defaultProps: {},
          },
          activeTabData: {
            props: {
              isClassicAvailable: true,
            },
          },
        },
      });

      const resizeCalls = addEventListenerSpy.mock.calls.filter(([event]) => event === 'resize');
      expect(resizeCalls).toHaveLength(0);
      addEventListenerSpy.mockRestore();
    });

    it('does not try to clean up resize listeners on destroy', () => {
      const removeEventListenerSpy = jest.spyOn(window, 'removeEventListener');
      wrapper.destroy();

      const resizeCalls = removeEventListenerSpy.mock.calls.filter(([event]) => event === 'resize');
      expect(resizeCalls).toHaveLength(0);
      removeEventListenerSpy.mockRestore();
    });

    it('emits change-agentic-mode when toggling classic mode', async () => {
      getCookie.mockReturnValue('false');

      // Recreate component to show Classic toggle
      createComponent({
        propsData: { forceAgenticModeForCoreDuoUsers: false },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              isClassicAvailable: true,
            },
          },
          activeTabData: {
            props: {
              isClassicAvailable: true,
            },
          },
        },
      });

      const findAgenticModeToggle = () => wrapper.findComponent(AgenticModeToggle);

      // Toggle directly controls agentic mode - false means agentic mode is disabled
      findAgenticModeToggle().vm.$emit('change', false);
      await nextTick();

      expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
    });

    describe('Apollo queries', () => {
      beforeEach(async () => {
        createComponent({
          propsData: {
            userModelSelectionEnabled: true,
            rootNamespaceId: MOCK_NAMESPACE_ID,
          },
          provide: {
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              isClassicAvailable: true,
              defaultProps: {},
            },
            activeTabData: {
              props: {
                isClassicAvailable: true,
              },
            },
          },
        });
        await waitForPromises();
      });

      it('runs contextPresets GraphQL query on mount', () => {
        expect(contextPresetsQueryHandlerMock).toHaveBeenCalled();
      });

      it('runs availableModels GraphQL query on mount', () => {
        expect(availableModelsQueryHandlerMock).toHaveBeenCalled();
      });

      it('runs catalogAgents GraphQL query on mount', () => {
        expect(configuredAgentsQueryMock).toHaveBeenCalled();
      });
    });
  });

  describe('trackBinaryFeedbackEvent', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    it('calls trackEvent with correct parameters when track-feedback is emitted', async () => {
      getSessionStorageValue.mockReturnValueOnce({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });
      createComponent();
      await waitForPromises();

      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      const feedbackEvent = { feedbackType: 'thumbs_up', feedbackReason: 'accurate' };
      findDuoChat().vm.$emit('track-feedback', feedbackEvent);

      expect(trackEventSpy).toHaveBeenCalledWith(
        FEEDBACK_TRACKING_EVENT,
        expect.objectContaining({
          label: 'thumbs_up',
          value: 456,
          property: 'accurate',
        }),
        undefined,
      );
    });
  });

  describe('computedTrustedUrls', () => {
    beforeEach(() => {
      window.gon = {};
    });

    afterEach(() => {
      delete window.gon;
    });

    it('includes default trusted URLs (gitlab.com and docs URL)', () => {
      createComponent();
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(trustedUrls).toContain('gitlab.com');
      expect(trustedUrls).toContain(docsUrlHost);
    });

    it('includes instance hostname from gon.gitlab_url when available', () => {
      window.gon.gitlab_url = 'https://gitlab.example.com';
      createComponent();
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(trustedUrls).toContain('gitlab.example.com');
    });

    it('does not include instance hostname when gon.gitlab_url is not set', () => {
      createComponent();
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(trustedUrls).not.toContain('my-gitlab.example.com');
    });

    it('includes additional URLs passed as props', () => {
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
          trustedUrls: ['custom1.example.com', 'custom2.example.com'],
        },
      });
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(trustedUrls).toContain('custom1.example.com');
      expect(trustedUrls).toContain('custom2.example.com');
    });

    it('removes duplicate URLs', () => {
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
          trustedUrls: ['gitlab.com', `https://${docsUrlHost}`],
        },
      });
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      const gitlabComCount = trustedUrls.filter((url) => url === 'gitlab.com').length;
      const docsUrlCount = trustedUrls.filter((url) => url === docsUrlHost).length;

      expect(gitlabComCount).toBe(1);
      expect(docsUrlCount).toBe(1);
    });

    it('returns an array of unique hostnames', () => {
      window.gon.gitlab_url = 'https://my-gitlab.example.com';
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
          trustedUrls: ['https://custom.example.com'],
        },
      });
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(Array.isArray(trustedUrls)).toBe(true);
      expect(new Set(trustedUrls).size).toBe(trustedUrls.length);
    });

    it('handles empty trustedUrls prop gracefully', () => {
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
          trustedUrls: [],
        },
      });
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(trustedUrls).toContain('gitlab.com');
      expect(trustedUrls).toContain(docsUrlHost);
    });

    it('handles null trustedUrls prop gracefully', () => {
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
          trustedUrls: null,
        },
      });
      const trustedUrls = wrapper.vm.computedTrustedUrls;

      expect(trustedUrls).toContain('gitlab.com');
      expect(trustedUrls).toContain(docsUrlHost);
    });
  });

  describe('triggerSource', () => {
    it('is set to web_chat when user sends a prompt', async () => {
      createComponent();
      await waitForPromises();

      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'some question' }));

      findDuoChat().vm.$emit('approve-tool');
      await nextTick();

      expect(EventsTracker.updateContext).toHaveBeenCalledWith(
        expect.objectContaining({ triggerSource: TRIGGER_SOURCE_WEB_CHAT }),
      );
    });

    it('is set to web_ui when processing commands and passed to tracked events', async () => {
      createComponent();
      await waitForPromises();

      sendPrompt('Deploy my app');
      await nextTick();
      await waitForPromises();

      findDuoChat().vm.$emit('approve-tool');
      await nextTick();

      expect(EventsTracker.updateContext).toHaveBeenCalledWith(
        expect.objectContaining({ triggerSource: TRIGGER_SOURCE_WEB_UI }),
      );
    });
  });

  describe('errorCaptured', () => {
    ignoreConsoleMessages([
      /^\[Vue warn\]: Error in mounted hook: "Error: child component exploded"/,
      /^Error: child component exploded/,
    ]);

    it('reports the error and component info to Sentry', () => {
      const error = new Error('child component exploded');

      try {
        createComponent({
          stubs: {
            DuoAgenticChatView: stubComponent(DuoAgenticChatView, {
              mounted() {
                throw error;
              },
            }),
          },
        });
      } catch {
        expect(captureExceptionForDuoChat).toHaveBeenCalledWith(error, {
          extra: { info: 'mounted hook', component: 'DuoAgenticChatView' },
        });
      }
    });
  });
});
