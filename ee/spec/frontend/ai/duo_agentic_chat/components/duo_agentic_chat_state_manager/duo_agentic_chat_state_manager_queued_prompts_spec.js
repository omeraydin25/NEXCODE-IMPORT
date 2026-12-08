import { DUO_CHAT_COMMAND_CONTEXT_SET, DUO_CHAT_COMMAND_INPUT_FOCUS } from '@gitlab-mfe/context';
import { nextTick } from 'vue';
import waitForPromises from 'helpers/wait_for_promises';
import * as WorkflowSocketUtils from 'ee/ai/duo_agentic_chat/websocket/workflow_utils';
import { getSessionStorageValue, saveSessionStorageValue } from '~/lib/utils/local_storage';
import PromptQueue from 'ee/ai/duo_agentic_chat/components/prompt_queue.vue';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import {
  GENIE_CHAT_RESET_MESSAGE,
  GENIE_CHAT_NEW_MESSAGE,
  DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
  DUO_WORKFLOW_STATUS_TOOL_CALL_APPROVAL_REQUIRED,
  DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY,
  DUO_WORKFLOW_STATUS_RUNNING,
  DUO_AGENTIC_CHAT_PENDING_USER_MESSAGE_ID,
} from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import { DUO_FOUNDATIONAL_AGENT_MOCK } from '../mock_data';
import {
  useStateManagerSetup,
  MOCK_PROJECT_ID,
  MOCK_RESOURCE_ID,
  MOCK_WORKFLOW_ID,
  MOCK_USER_MESSAGE,
  MOCK_CONTEXT_PRESETS_RESPONSE,
  MOCK_WORKFLOW_EVENTS_RESPONSE,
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
    sendCommand,
    sendPrompt,
    startChat,
    setContext,
    actionSpies,
    createWorkflowMutationMock,
    workflowEventsQueryMock,
    findDuoChat,
    findChatLoadingState,
    triggerStreamEvent,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper, store } = state);
  });

  describe('queued prompts', () => {
    const findPromptQueue = () => wrapper.findComponent(PromptQueue);
    const queuedPrompts = () => findDuoChat().props('queuedPrompts');
    // The only way a prompt gets queued for real: the composer submits while the
    // chat cannot take it, and the queue holds it until canSend says otherwise.
    const queuePrompt = async (text) => {
      findDuoChat().vm.$emit('queue-chat-prompt', createUserPrompt({ text }));
      await nextTick();
    };
    const queued = (text) => ({ id: expect.any(String), prompt: createUserPrompt({ text }) });

    beforeEach(async () => {
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });
      await waitForPromises();
      jest.clearAllMocks();
    });

    it('enqueues a prompt on queue-chat-prompt without sending it', async () => {
      wrapper.vm.isWaitingOnPrompt = true;
      await queuePrompt('queued text');

      expect(queuedPrompts()).toEqual([queued('queued text')]);
      expect(createWorkflowMutationMock).not.toHaveBeenCalled();
      expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
    });

    it('removes a single queued prompt on remove-queued-prompt', async () => {
      wrapper.vm.isWaitingOnPrompt = true;
      await queuePrompt('first');
      await queuePrompt('second');
      const [{ id }] = queuedPrompts();

      findDuoChat().vm.$emit('remove-queued-prompt', id);
      await nextTick();

      expect(queuedPrompts()).toEqual([queued('second')]);
    });

    it('clears the queue when the turn is cancelled', async () => {
      wrapper.vm.isWaitingOnPrompt = true;
      await queuePrompt('first');

      findDuoChat().vm.$emit('chat-cancel');
      await nextTick();

      expect(queuedPrompts()).toEqual([]);
    });

    // The gates the queue and the composer work from. They agree everywhere except
    // at a tool approval, asserted further down, and between them have to cover
    // every reason a prompt would be dropped rather than sent.
    describe('canSendPrompt', () => {
      it('is true once the chat is idle and interactive', () => {
        expect(findPromptQueue().props('canSend')).toBe(true);
      });

      it('hands the composer the same answer as the queue while the chat is idle', () => {
        expect(findDuoChat().props('canSendPrompt')).toBe(true);
      });

      it('is false for a turn the composer did not start, so the composer queues too', async () => {
        // Regression: the composer used to work this out from its own local
        // state, which only tracks turns it submitted itself, and so sent
        // straight into a turn started by a draining queued prompt.
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('queued text');

        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();

        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({ goal: 'queued text' }),
        );
        expect(findDuoChat().props('canSendPrompt')).toBe(false);
        expect(findPromptQueue().props('canSend')).toBe(false);
      });

      it.each`
        reason                       | state
        ${'a turn is running'}       | ${{ isWaitingOnPrompt: true }}
        ${'a tool call is running'}  | ${{ isProcessingToolApproval: true }}
        ${'the chat is unavailable'} | ${{ isChatAvailable: false }}
        ${'the thread is hydrating'} | ${{ isHydratingThread: true }}
        ${'the flow is locked'}      | ${{ isFlowLocked: true }}
        ${'a socket is attached'}    | ${{ isStreamOpen: true }}
        ${'a tool needs approval'}   | ${{ workflowStatus: DUO_WORKFLOW_STATUS_TOOL_CALL_APPROVAL_REQUIRED }}
      `('is false while $reason', async ({ state }) => {
        Object.assign(wrapper.vm, state);
        await nextTick();

        expect(findPromptQueue().props('canSend')).toBe(false);
      });

      it('is false while the chat state is disabled', async () => {
        wrapper.vm.setChatState({ isEnabled: false, reason: 'nope' });
        await nextTick();

        expect(findPromptQueue().props('canSend')).toBe(false);
      });
    });

    describe('draining on turn completion', () => {
      it('fires the next queued prompt when the turn completes', async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('queued text');

        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();

        expect(queuedPrompts()).toEqual([]);
        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({ goal: 'queued text' }),
        );
        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('does not fire when the queue is empty', async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await nextTick();

        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });

      it('does not fire while chat is unavailable, leaving the queue intact', async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('queued text');
        wrapper.vm.isChatAvailable = false;

        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();

        expect(queuedPrompts()).toEqual([queued('queued text')]);
        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });

      it('keeps draining when a queued prompt does not start a turn (e.g. a reset command)', async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt(GENIE_CHAT_RESET_MESSAGE);
        await queuePrompt('real prompt');

        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();

        // The reset ran and the real prompt still fired rather than stalling.
        expect(queuedPrompts()).toHaveLength(0);
        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({ goal: 'real prompt' }),
        );
      });

      // cleanupState() nulls workflowId before onNewChat decides to keep the queue,
      // so the prompts that survive are briefly unowned and depend on the id the
      // next turn creates to re-claim them.
      it('re-owns a carried-over queue once the new chat has a workflow', async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt(GENIE_CHAT_RESET_MESSAGE);
        await queuePrompt('first');
        await queuePrompt('second');

        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();

        // The reset started the new chat and 'first' gave it a workflow, so 'second'
        // is still queued and has to be stored against that workflow, not the
        // abandoned one and not as unowned.
        expect(queuedPrompts()).toEqual([queued('second')]);
        expect(saveSessionStorageValue).toHaveBeenCalledWith(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY, {
          workflowId: MOCK_WORKFLOW_ID,
          prompts: [queued('second')],
        });
      });

      // Regression: Workhorse holds an exclusive lock on the workflow for the life
      // of the socket and releases it just before closing, so a prompt sent between
      // the agent finishing and the socket closing came back rejected with 1013.
      describe('when the turn ends before the socket closes', () => {
        beforeEach(async () => {
          // A real first turn, so the socket the queue has to wait on is a real one.
          findDuoChat().vm.$emit('send-chat-prompt', 'first turn');
          await waitForPromises();
          triggerStreamEvent('open');
          await queuePrompt('queued text');

          workflowStreamFactory.getWorkflowStream().connect.mockClear();
          wrapper.vm.isWaitingOnPrompt = false;
          await waitForPromises();
        });

        it('holds the queued prompt', () => {
          expect(queuedPrompts()).toEqual([queued('queued text')]);
          expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
        });

        it('sends it once the socket closes', async () => {
          expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();

          triggerStreamEvent('close', { type: 'close', code: 1000 });
          await waitForPromises();

          expect(queuedPrompts()).toEqual([]);
          expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
        });
      });

      it('does not drain the queue while the component is being destroyed', async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('queued text');

        createWorkflowMutationMock.mockClear();
        workflowStreamFactory.getWorkflowStream().connect.mockClear();

        // beforeUnmount sets isWaitingOnPrompt = false.
        wrapper.destroy();
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });
    });

    // Regression: picking another thread from the history list unmounts the state
    // manager and mounts it again against that thread's workflow, restoring the queue
    // from sessionStorage on the way. Those prompts were typed in the thread the user
    // left, so they must not follow them into this one.
    describe('when mounted for a thread the prompts were not typed in', () => {
      const storedQueue = [{ id: 'q1', prompt: createUserPrompt({ text: 'from elsewhere' }) }];

      const mountWithStoredQueue = async (queueOwner) => {
        // The outer beforeEach already mounted one; it shares the stream singleton
        // these examples assert against, so it has to go before the next mount.
        wrapper.destroy();

        getSessionStorageValue.mockImplementation((key) =>
          key === DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY
            ? { exists: true, value: { workflowId: queueOwner, prompts: storedQueue } }
            : { exists: true, value: { workflowId: MOCK_WORKFLOW_ID } },
        );

        createComponent({
          propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
        });
        await waitForPromises();
      };

      it('drops a queue stored against another workflow', async () => {
        await mountWithStoredQueue('gid://gitlab/Ai::DuoWorkflows::Workflow/999');

        expect(queuedPrompts()).toEqual([]);
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });

      it('restores and fires a queue stored against the workflow it is showing', async () => {
        await mountWithStoredQueue(MOCK_WORKFLOW_ID);

        // Restored, then drained as soon as the hydrated thread turned out to be idle.
        expect(queuedPrompts()).toEqual([]);
        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });
    });

    // Regression: the queue outlived the thread it was typed in, so picking another
    // agent from the rail -- which starts a new chat by routing here -- fired the old
    // thread's prompts at it.
    describe('when a new chat replaces the thread the prompts were typed in', () => {
      beforeEach(async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('queued text');

        wrapper.setProps({ isNewChat: true });
        await waitForPromises();
      });

      it('drops the queue instead of firing it at the new chat', () => {
        expect(queuedPrompts()).toEqual([]);
        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });
    });

    // Regression: the carry-over exemption keyed off "the agent was reused", which a
    // hand-typed base command also satisfies. Sending at an approval gate made that
    // reachable, so /new started a blank chat and the old queue fired into it.
    describe('when the user types a base command with prompts still queued', () => {
      beforeEach(async () => {
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('queued text');
        wrapper.vm.isWaitingOnPrompt = false;

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: GENIE_CHAT_NEW_MESSAGE }),
        );
        await waitForPromises();
      });

      it('drops the queue rather than firing it at the chat the command starts', () => {
        expect(queuedPrompts()).toEqual([]);
        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });
    });

    describe('when a turn ends at a tool approval gate', () => {
      const pendingToolRequest = {
        content: 'May I run this command?',
        role: 'assistant',
        requestId: 'm1',
        message_type: 'request',
        tool_info: { name: 'run_command', args: { command: 'ls -la' } },
      };

      beforeEach(async () => {
        // A tool call can only be pending on a workflow that already exists.
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        wrapper.vm.isWaitingOnPrompt = true;
        await queuePrompt('then do this');
        await store.dispatch('setMessages', [pendingToolRequest]);

        // The chat agent reports TOOL_CALL_APPROVAL_REQUIRED, and the socket closing
        // on a non-RUNNING status ends the turn before the user has answered.
        wrapper.vm.workflowStatus = DUO_WORKFLOW_STATUS_TOOL_CALL_APPROVAL_REQUIRED;
        wrapper.vm.isWaitingOnPrompt = false;
        await waitForPromises();
      });

      it('holds the queue rather than cancelling the pending tool call', () => {
        expect(queuedPrompts()).toEqual([queued('then do this')]);
        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });

      // Regression: the approval gate was folded into the composer's gate as well,
      // so a prompt typed while the approval was up got queued behind it. Sending
      // one denies the tool call, and that is the user's way out of an approval they
      // do not want to answer -- but only for the prompt they are typing now.
      it('still lets the composer send', () => {
        expect(findDuoChat().props('canSendPrompt')).toBe(true);
      });

      describe('and the user submits another prompt instead of answering', () => {
        beforeEach(async () => {
          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'never mind' }));
          await waitForPromises();
        });

        it('sends it straight away', () => {
          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ userPrompt: createUserPrompt({ text: 'never mind' }) }),
          );
          expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
        });

        it('leaves the prompt queued before the approval where it was', () => {
          expect(queuedPrompts()).toEqual([queued('then do this')]);
        });
      });

      describe('once the approved tool call finishes', () => {
        beforeEach(async () => {
          findDuoChat().vm.$emit('approve-tool');
          await nextTick();
          workflowStreamFactory.getWorkflowStream().connect.mockClear();

          // The tool ran, so the workflow leaves the approval status.
          await store.dispatch('setMessages', [
            pendingToolRequest,
            { content: 'Done', role: 'assistant', requestId: 'm2', message_type: 'agent' },
          ]);
          wrapper.vm.workflowStatus = DUO_WORKFLOW_STATUS_RUNNING;
          await nextTick();

          wrapper.vm.workflowStatus = DUO_WORKFLOW_STATUS_INPUT_REQUIRED;
          await waitForPromises();
        });

        it('sends the queued prompt', () => {
          expect(queuedPrompts()).toEqual([]);
          expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
        });
      });
    });
  });

  describe('commands', () => {
    describe('from the channel', () => {
      beforeEach(() => {
        createComponent({
          propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
        });
      });

      describe('prompt.send', () => {
        it('starts a new chat and sends the prompt', async () => {
          const testQuestion = 'What is GitLab CI/CD?';

          sendPrompt(testQuestion);
          await waitForPromises();

          // Assert that onNewChat() side effects occurred
          expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), []);
          expect(findChatLoadingState().exists()).toBe(false);

          // Assert that onSendChatPrompt() side effects occurred
          expect(findDuoChat().props('isLoading')).toBe(true);
          expect(createWorkflowMutationMock).toHaveBeenCalledWith(
            expect.objectContaining({
              projectId: MOCK_PROJECT_ID,
              goal: testQuestion,
            }),
          );
          expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
          expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
            expect.any(Object),
            expect.objectContaining({
              content: testQuestion,
              role: 'user',
              requestId: DUO_AGENTIC_CHAT_PENDING_USER_MESSAGE_ID,
            }),
          );
        });
      });

      describe('input.focus', () => {
        it('focuses the chat input', async () => {
          await waitForPromises();
          const focusInput = jest.spyOn(wrapper.vm, 'focusInput');

          sendCommand(DUO_CHAT_COMMAND_INPUT_FOCUS);
          await waitForPromises();

          expect(focusInput).toHaveBeenCalled();
        });
      });

      describe('context.set', () => {
        it('neither starts a chat nor sends a prompt', async () => {
          await waitForPromises();
          actionSpies.setMessages.mockClear();
          createWorkflowMutationMock.mockClear();

          sendCommand(DUO_CHAT_COMMAND_CONTEXT_SET, {
            category: 'dashboard_context',
            content: '{"dashboard":"overview"}',
          });
          await waitForPromises();

          expect(actionSpies.setMessages).not.toHaveBeenCalled();
          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        });
      });

      describe('chat.start', () => {
        it('resets the thread but does not send a prompt or create a workflow', async () => {
          startChat({ agent: { name: 'Permissions Assistant' } });
          await waitForPromises();

          // onNewChat() side effects should have run
          expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), []);

          // onSendChatPrompt() should NOT have been called
          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
          expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
        });

        it('passes currentWelcomeMessage to WebAgenticDuoChat as emptyStateTitle', async () => {
          const welcomeMessage = 'Tell me what you need.';
          startChat({ agent: { name: DUO_FOUNDATIONAL_AGENT_MOCK.name }, welcomeMessage });
          await waitForPromises();

          expect(findDuoChat().props('emptyStateTitle')).toBe(welcomeMessage);
        });

        it('passes the predefined prompts and their tracking labels to WebAgenticDuoChat', async () => {
          startChat({
            agent: { name: DUO_FOUNDATIONAL_AGENT_MOCK.name },
            predefinedPrompts: [
              { text: 'How do I fork?', trackingLabel: 'fork' },
              { text: 'What is a pipeline?' },
            ],
          });
          await waitForPromises();

          expect(findDuoChat().props('predefinedPrompts')).toEqual([
            'How do I fork?',
            'What is a pipeline?',
          ]);
          expect(findDuoChat().props('predefinedPromptTrackingLabels')).toEqual([
            'fork',
            undefined,
          ]);
        });

        it('clears welcomeMessage and predefinedPrompts when onNewChat is called again', async () => {
          startChat({
            agent: { name: 'Permissions Assistant' },
            welcomeMessage: 'Hello!',
            predefinedPrompts: [{ text: 'Prompt A' }],
          });
          await waitForPromises();

          await wrapper.vm.onNewChat();

          expect(findDuoChat().props('emptyStateTitle')).toBeNull();
          expect(findDuoChat().props('predefinedPrompts')).toEqual(
            MOCK_CONTEXT_PRESETS_RESPONSE.data.aiChatContextPresets.questions,
          );
        });

        it('does not send command-scoped context once onNewChat is called again', async () => {
          const formContextEnvelope = {
            category: 'form_context',
            content: '{"form_id":"ask-duo-pat"}',
            metadata: '{}',
          };
          startChat({
            agent: { name: 'Permissions Assistant' },
            additionalContext: [formContextEnvelope],
          });
          await waitForPromises();

          await wrapper.vm.onNewChat();

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
          const { additionalContext } = call[0];

          expect(additionalContext.filter((c) => c.category === 'form_context')).toHaveLength(0);
        });
      });
    });
  });

  describe('command processing', () => {
    it('runs a command dispatched before its view is ready once it is', async () => {
      createComponent({ propsData: { projectId: MOCK_PROJECT_ID } });
      sendPrompt('Sent before the view is ready');

      expect(createWorkflowMutationMock).not.toHaveBeenCalled();

      await waitForPromises();

      expect(createWorkflowMutationMock).toHaveBeenCalledWith(
        expect.objectContaining({ goal: 'Sent before the view is ready' }),
      );
    });

    it('applies context.set before the commands still waiting ahead of it', async () => {
      let resolveThread = null;
      workflowEventsQueryMock.mockReturnValue(
        new Promise((resolve) => {
          resolveThread = resolve;
        }),
      );
      getSessionStorageValue.mockReturnValue({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });
      await nextTick();

      sendPrompt('Waiting for the thread', { id: DUO_FOUNDATIONAL_AGENT_MOCK.id });
      setContext('permissions_form_context', { namespace: ['read_project'] });
      resolveThread({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });
      await waitForPromises();

      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          additionalContext: expect.arrayContaining([
            expect.objectContaining({
              category: 'permissions_form_context',
              content: JSON.stringify({ namespace: ['read_project'] }),
            }),
          ]),
        }),
      );
    });

    it('waits for the thread to load before running commands', async () => {
      let resolvePromise = null;
      const pendingPromise = new Promise((resolve) => {
        resolvePromise = resolve;
      });
      workflowEventsQueryMock.mockReturnValue(pendingPromise);

      getSessionStorageValue.mockReturnValue({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await nextTick();

      const testQuestion = 'What is GitLab CI/CD?';

      sendPrompt(testQuestion);

      await nextTick();

      expect(createWorkflowMutationMock).not.toHaveBeenCalled();

      resolvePromise({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });

      await waitForPromises();

      await nextTick();

      // Commands should be processed after hydration completes
      expect(createWorkflowMutationMock).toHaveBeenCalledWith(
        expect.objectContaining({
          goal: testQuestion,
        }),
      );
    });
  });
});
