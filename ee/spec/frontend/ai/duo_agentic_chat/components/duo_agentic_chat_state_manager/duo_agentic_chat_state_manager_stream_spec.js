import { nextTick } from 'vue';
import { captureExceptionForDuoChat } from 'ee/ai/duo_agentic_chat/observability/sentry_utils';
import waitForPromises from 'helpers/wait_for_promises';
import DuoAgenticChatHeader from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_header.vue';
import ThreadLoadErrorEmptyState from 'ee/ai/duo_agentic_chat/components/thread_load_error_empty_state.vue';
import ThreadLoadingEmptyState from 'ee/ai/duo_agentic_chat/components/thread_loading_empty_state.vue';
import {
  loadThreadSnapshot,
  clearThreadSnapshot,
} from 'ee/ai/duo_agentic_chat/utils/chat_thread_snapshot';
import { getSessionStorageValue } from '~/lib/utils/local_storage';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import {
  DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
  DUO_WORKFLOW_STATUS_TOOL_CALL_APPROVAL_REQUIRED,
  DUO_WORKFLOW_STATUS_RUNNING,
  DUO_WORKFLOW_STATUS_FINISHED,
} from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import { NO_RESOURCE_PERMISSIONS } from 'ee/ai/duo_agentic_chat/constants';
import {
  useStateManagerSetup,
  MOCK_WORKFLOW_ID,
  MOCK_USER_MESSAGE,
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

  const {
    actionSpies,
    flowStatusResponse,
    DEFAULT_FLOW_STATUS_RESPONSE,
    flowStatusQueryMock,
    workflowEventsQueryMock,
    findDuoChat,
    findConnectionErrorAlert,
    triggerStreamEvent,
    threadSnapshotWithMessages,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper } = state);
  });

  describe('Workflow deletion handling', () => {
    it('shows error when sending message to workflow deleted in different instance', async () => {
      createComponent({
        initialState: { messages: [{ role: 'user', content: 'test' }] },
        data: { isInititalLoad: false },
      });
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(wrapper.vm.workflowId).toBe(MOCK_WORKFLOW_ID);

      flowStatusQueryMock.mockRejectedValue({
        graphQLErrors: [
          { message: 'Workflow not found', extensions: { code: 'WORKFLOW_NOT_FOUND' } },
        ],
      });

      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up question' }));
      await waitForPromises();
      expect(findDuoChat().props('isChatAvailable')).toBe(false);
      expect(findDuoChat().props('error')).toBe('This chat was deleted.');
    });

    it('checks an existing thread still exists without re-reading its message history', async () => {
      createComponent({
        initialState: { messages: [{ role: 'user', content: 'test' }] },
        data: { isInititalLoad: false },
      });
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      workflowEventsQueryMock.mockClear();
      flowStatusQueryMock.mockClear();

      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up question' }));
      await waitForPromises();

      expect(flowStatusQueryMock).toHaveBeenCalledWith({ id: MOCK_WORKFLOW_ID });
      expect(workflowEventsQueryMock).not.toHaveBeenCalled();
    });

    it('shows the tailored permission message without wiping the transcript when sending into an existing thread hits a permission error', async () => {
      createComponent({
        initialState: { messages: [{ role: 'user', content: 'Earlier question' }] },
      });
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(wrapper.vm.workflowId).toBe(MOCK_WORKFLOW_ID);

      flowStatusQueryMock.mockRejectedValue({
        graphQLErrors: [{ message: 'Forbidden', extensions: { code: NO_RESOURCE_PERMISSIONS } }],
      });

      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up question' }));
      await waitForPromises();

      expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);
      expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({
          errors: [
            "I don't have access to that resource at the moment. Is there something else I can help you with?",
          ],
        }),
      );
      expect(captureExceptionForDuoChat).toHaveBeenCalled();
    });

    it('starts new chat when loading with deleted workflow after page reload', async () => {
      getSessionStorageValue.mockReturnValueOnce({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });

      workflowEventsQueryMock.mockRejectedValue({
        graphQLErrors: [
          { message: 'Workflow not found', extensions: { code: 'WORKFLOW_NOT_FOUND' } },
        ],
      });

      createComponent();
      await waitForPromises();

      expect(findDuoChat().props('messages')).toHaveLength(0);
    });

    it('shows error when navigating to deleted workflow from history in same instance', async () => {
      workflowEventsQueryMock.mockRejectedValue({
        graphQLErrors: [
          { message: 'Workflow not found', extensions: { code: 'WORKFLOW_NOT_FOUND' } },
        ],
      });

      createComponent({ data: { workflowId: MOCK_WORKFLOW_ID } });
      await waitForPromises();

      expect(findDuoChat().props('messages')).toHaveLength(0);
    });

    describe('when loading the active workflow fails with a generic (non-deletion) error', () => {
      const errorText = 'Network timeout occurred';
      const RETRY_DELAY_MS = 10000;

      it('shows a loading state while retrying, then a dedicated error state instead of a chat message', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent();
        await waitForPromises();

        expect(workflowEventsQueryMock).toHaveBeenCalledTimes(1);
        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);
        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);

        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(workflowEventsQueryMock).toHaveBeenCalledTimes(2);
        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);
        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);

        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(workflowEventsQueryMock).toHaveBeenCalledTimes(3);
        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(false);
        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(true);
        expect(actionSpies.addDuoChatMessage).not.toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({ errors: [`Error: ${errorText}`] }),
        );
        expect(captureExceptionForDuoChat).toHaveBeenCalledWith(
          expect.objectContaining({ message: errorText }),
        );
      });

      it('loads messages once a retry succeeds, hiding the loading state', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock
          .mockRejectedValueOnce(new Error(errorText))
          .mockResolvedValueOnce({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });

        createComponent();
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);

        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(workflowEventsQueryMock).toHaveBeenCalledTimes(2);
        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(false);
        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);
      });

      it('takes priority over a cached snapshot and the trial/subscription empty state', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent({ propsData: { trialActive: true } });
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);

        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(true);
      });

      it('retries loading the workflow when the user clicks retry', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent();
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(true);

        workflowEventsQueryMock.mockResolvedValueOnce({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });
        wrapper.findComponent(ThreadLoadErrorEmptyState).vm.$emit('retry-thread-load');
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);
      });

      it('clears the error state when starting a new chat', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent();
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(true);

        wrapper.findComponent(ThreadLoadErrorEmptyState).vm.$emit('new-chat');
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);
      });
    });

    it('clears the workflow thread snapshot when workflow is deleted', async () => {
      getSessionStorageValue.mockReturnValueOnce({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });

      workflowEventsQueryMock.mockRejectedValue({
        graphQLErrors: [
          { message: 'Workflow not found', extensions: { code: 'WORKFLOW_NOT_FOUND' } },
        ],
      });

      createComponent();
      await waitForPromises();

      expect(clearThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
    });

    it('shows the deleted-chat error immediately, without retrying, when a cached snapshot exists for a deleted workflow', async () => {
      getSessionStorageValue.mockReturnValueOnce({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });
      loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);
      workflowEventsQueryMock.mockRejectedValue({
        graphQLErrors: [
          { message: 'Workflow not found', extensions: { code: 'WORKFLOW_NOT_FOUND' } },
        ],
      });

      createComponent();
      await waitForPromises();

      expect(workflowEventsQueryMock).toHaveBeenCalledTimes(1);
      expect(findDuoChat().props('isChatAvailable')).toBe(false);
      expect(findDuoChat().props('error')).toBe('This chat was deleted.');
    });
  });

  describe('when socket connection terminates', () => {
    beforeEach(async () => {
      createComponent();
      wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
      wrapper.vm.workflowStatus = DUO_WORKFLOW_STATUS_RUNNING;

      // Trigger a workflow to create the WebSocket connection
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      // Queued after the send: its existence check reads getFlowStatus too.
      flowStatusQueryMock.mockResolvedValueOnce(flowStatusResponse(DUO_WORKFLOW_STATUS_RUNNING));
    });

    // The queued one-shot above survives an example that never polls, so drop whatever is
    // left of the queue rather than leaving the next example to consume it.
    afterEach(() => {
      flowStatusQueryMock.mockReset().mockResolvedValue(DEFAULT_FLOW_STATUS_RESPONSE);
    });

    describe.each`
      case                           | status                                             | locked
      ${'still attached elsewhere'}  | ${DUO_WORKFLOW_STATUS_TOOL_CALL_APPROVAL_REQUIRED} | ${true}
      ${'reported as finished'}      | ${DUO_WORKFLOW_STATUS_FINISHED}                    | ${false}
      ${'reported as something new'} | ${'SOME_NEW_STATUS'}                               | ${false}
    `('and the code is 1013 and the flow is $case', ({ status, locked }) => {
      beforeEach(async () => {
        // Answer the very first poll, so the outer one-shot cannot pre-empt this status.
        flowStatusQueryMock.mockReset().mockResolvedValue(flowStatusResponse(status));

        // Suppress expected vue-apollo error for workflowStatus query
        // triggered when isFlowLocked becomes true and starts polling
        const errSpy = jest.spyOn(console, 'error').mockImplementation(() => {});
        triggerStreamEvent('close', { type: 'close', code: 1013 });
        await waitForPromises();
        await nextTick();
        errSpy.mockRestore();
      });

      it('locks the chat only while another client still holds the flow', () => {
        expect(findDuoChat().props('isFlowLocked')).toBe(locked);
      });
    });

    describe('and the code is 1013 (close and try again)', () => {
      beforeEach(async () => {
        // Suppress expected vue-apollo error for workflowStatus query
        // triggered when isFlowLocked becomes true and starts polling
        const errSpy = jest.spyOn(console, 'error').mockImplementation(() => {});
        triggerStreamEvent('close', { type: 'close', code: 1013 });
        await waitForPromises();
        await nextTick();
        errSpy.mockRestore();
      });

      it('keeps the chat enabled and marks the flow as locked', () => {
        expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: true });
        expect(findDuoChat().props('isFlowLocked')).toBe(true);
      });

      it('starts polling for workflow status', () => {
        expect(flowStatusQueryMock).toHaveBeenCalledWith({
          id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/456',
        });
      });

      it('does not poll for workflow status when workflowId is null', async () => {
        flowStatusQueryMock.mockClear();

        // Simulate stale localStorage scenario: isFlowLocked is true but workflowId is null
        wrapper.vm.workflowId = null;
        await nextTick();

        jest.advanceTimersByTime(3000);
        await waitForPromises();

        expect(flowStatusQueryMock).not.toHaveBeenCalled();
      });
    });

    describe('and the code is 4400 (invalid request)', () => {
      const checkpointMissingClose = {
        type: 'close',
        code: 4400,
        reason: 'Checkpoint ts-gone was not found in this session.',
      };
      const invalidRequestError =
        'Could not process the last message. Send a new message to try again.';

      const findChatErrors = () =>
        actionSpies.addDuoChatMessage.mock.calls.flatMap(([, message]) => message.errors ?? []);

      beforeEach(() => {
        actionSpies.addDuoChatMessage.mockClear();
      });

      it.each([
        ['a missing resume checkpoint', checkpointMissingClose],
        ['any other rejection', { type: 'close', code: 4400, reason: 'Goal cannot be empty' }],
      ])('reports the same message for %s', async (_, closeEvent) => {
        triggerStreamEvent('close', closeEvent);
        await nextTick();

        expect(findChatErrors()).toEqual([invalidRequestError]);
      });

      it('reports the backend reason to Sentry rather than to the user', async () => {
        triggerStreamEvent('close', checkpointMissingClose);
        await nextTick();

        expect(captureExceptionForDuoChat).toHaveBeenCalledWith(
          expect.any(Error),
          expect.objectContaining({ extra: expect.objectContaining(checkpointMissingClose) }),
        );
        expect(findChatErrors()).not.toContain(checkpointMissingClose.reason);
      });

      // The failed-retry marker on its own reads as "try again", which fails identically.
      it('reports it even while a retry is in flight', async () => {
        wrapper.vm.retryingMessageId = 'message-1';

        triggerStreamEvent('close', checkpointMissingClose);
        await nextTick();

        expect(findChatErrors()).toEqual([invalidRequestError]);
      });
    });

    describe('and the code is 4403 (permission denied)', () => {
      const permissionDeniedClose = {
        type: 'close',
        code: 4403,
        reason: 'Workflow token is not authorized for the requested workflow',
      };
      const fallbackError = 'The workflow service denied this request.';

      const findChatErrors = () =>
        actionSpies.addDuoChatMessage.mock.calls.flatMap(([, message]) => message.errors ?? []);

      beforeEach(() => {
        actionSpies.addDuoChatMessage.mockClear();
      });

      // Unlike 4400, the service's reason here is fixed, non-sensitive text, so it is shown
      // to the user rather than hidden to Sentry.
      it("shows the service's reason to the user", async () => {
        triggerStreamEvent('close', permissionDeniedClose);
        await nextTick();

        expect(findChatErrors()).toEqual([permissionDeniedClose.reason]);
      });

      it('falls back to a generic message when the close carried no reason', async () => {
        triggerStreamEvent('close', { type: 'close', code: 4403, reason: '' });
        await nextTick();

        expect(findChatErrors()).toEqual([fallbackError]);
      });

      it('also reports the close to Sentry', async () => {
        triggerStreamEvent('close', permissionDeniedClose);
        await nextTick();

        expect(captureExceptionForDuoChat).toHaveBeenCalledWith(
          expect.any(Error),
          expect.objectContaining({ extra: expect.objectContaining(permissionDeniedClose) }),
        );
      });
    });

    describe('when status changes', () => {
      beforeEach(async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();
        // This send's existence check took the outer one-shot; queue it again for the lock poll.
        flowStatusQueryMock.mockResolvedValueOnce(flowStatusResponse(DUO_WORKFLOW_STATUS_RUNNING));

        triggerStreamEvent('close', { type: 'close', code: 1013 });
        await waitForPromises();
        await nextTick();
      });

      it('unlocks the flow when the status becomes available', async () => {
        expect(findDuoChat().props('isFlowLocked')).toBe(true);

        // Next poll will give us an updated status
        flowStatusQueryMock.mockResolvedValueOnce({
          data: {
            duoWorkflowWorkflows: {
              edges: [
                {
                  node: {
                    id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/456',
                    status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
                  },
                },
              ],
            },
          },
        });

        jest.advanceTimersByTime(3000);
        await waitForPromises();
        await nextTick();

        expect(findDuoChat().props('isFlowLocked')).toBe(false);
      });

      it('sends the next queued prompt once the flow unlocks and is idle', async () => {
        findDuoChat().vm.$emit('queue-chat-prompt', 'queued while locked');
        // A locked tab is not running a turn of its own.
        wrapper.vm.isWaitingOnPrompt = false;
        await nextTick();
        workflowStreamFactory.getWorkflowStream().connect.mockClear();

        flowStatusQueryMock.mockResolvedValueOnce({
          data: {
            duoWorkflowWorkflows: {
              edges: [
                {
                  node: {
                    id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/456',
                    status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
                  },
                },
              ],
            },
          },
        });

        jest.advanceTimersByTime(3000);
        await waitForPromises();
        await nextTick();
        await waitForPromises();

        expect(findDuoChat().props('queuedPrompts')).toHaveLength(0);
        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('hydrates the active thread to reconnect', async () => {
        workflowEventsQueryMock.mockClear();

        jest.advanceTimersByTime(3000);
        await waitForPromises();
        await nextTick();

        expect(workflowEventsQueryMock).toHaveBeenCalledWith({
          workflowId: MOCK_WORKFLOW_ID,
          paged: false,
        });
      });
    });
  });

  describe('when automatic reconnection is exhausted', () => {
    beforeEach(async () => {
      createComponent();
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();
    });

    it('does not render the connection error alert while the stream is healthy', () => {
      expect(findConnectionErrorAlert().exists()).toBe(false);
    });

    describe('once the stream reports max_retries_exceeded', () => {
      beforeEach(async () => {
        triggerStreamEvent('error', { type: 'error', reason: 'max_retries_exceeded' });
        await nextTick();
      });

      it('renders the connection error alert', () => {
        expect(findConnectionErrorAlert().exists()).toBe(true);
      });

      it('does not report the exhausted retries as a chat error', () => {
        expect(actionSpies.addDuoChatMessage).not.toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({ errors: expect.anything() }),
        );
        expect(captureExceptionForDuoChat).not.toHaveBeenCalled();
      });

      it('stops the loading and tool approval indicators', () => {
        expect(findDuoChat().props('isLoading')).toBe(false);
        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
      });

      it('disables the prompt and points the user at reconnecting', () => {
        expect(findDuoChat().props('chatState')).toEqual({
          isEnabled: false,
          reason: 'Reconnect to continue this conversation.',
        });
      });

      describe('and another message is sent anyway', () => {
        beforeEach(async () => {
          workflowStreamFactory.getWorkflowStream().connect.mockClear();
          actionSpies.addDuoChatMessage.mockClear();
          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: 'another question' }),
          );
          await waitForPromises();
          await nextTick();
        });

        it('does not start a new goal', () => {
          expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
        });

        it('does not add the message to the chat log', () => {
          expect(actionSpies.addDuoChatMessage).not.toHaveBeenCalled();
        });

        it('keeps the alert visible', () => {
          expect(findConnectionErrorAlert().exists()).toBe(true);
        });
      });

      it('still allows starting a new chat', async () => {
        findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: '/reset' }));
        await waitForPromises();
        await nextTick();

        expect(findConnectionErrorAlert().exists()).toBe(false);
        expect(findDuoChat().props('chatState')).toEqual({ isEnabled: true, reason: '' });
      });

      describe('and the user asks to reconnect', () => {
        beforeEach(async () => {
          findConnectionErrorAlert().vm.$emit('retry');
          await nextTick();
        });

        it('reconnects the stream', () => {
          expect(workflowStreamFactory.getWorkflowStream().retry).toHaveBeenCalled();
        });

        it('hides the alert and waits on the stream again', () => {
          expect(findConnectionErrorAlert().exists()).toBe(false);
          expect(findDuoChat().props('isLoading')).toBe(true);
        });

        it('re-enables the prompt', () => {
          expect(findDuoChat().props('chatState')).toEqual({ isEnabled: true, reason: '' });
        });
      });
    });

    it('reports any other stream error as a chat error', () => {
      triggerStreamEvent('error', { type: 'error', origin: 'decode', message: 'read failed' });

      expect(findConnectionErrorAlert().exists()).toBe(false);
      expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({
          errors: ['Error: Unable to connect to workflow service. Please try again.'],
        }),
      );
    });
  });

  describe('Socket cleanup', () => {
    it('clears state on component destroy when stream is not active', () => {
      createComponent();

      wrapper.destroy();

      expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), []);
    });

    it('emits "change-title" event in beforeUnmount hook', () => {
      expect(wrapper?.emitted('change-title')).toBeUndefined();

      // The header owner emits the clear as it unmounts, so it has to be real.
      // `stubs: { DuoAgenticChatHeader: false }` does not un-stub here.
      createComponent({ stubs: { DuoAgenticChatHeader } });

      let changeTitleEmitted = false;
      wrapper.vm.$on('change-title', () => {
        changeTitleEmitted = true;
      });

      wrapper.destroy();

      expect(changeTitleEmitted).toBe(true);
    });

    it('sets isProcessingToolApproval to false on socket close when not waiting for approval', async () => {
      createComponent();
      await waitForPromises();

      wrapper.vm.isProcessingToolApproval = true;
      wrapper.vm.workflowStatus = 'completed';
      wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

      wrapper.vm.startWorkflow({
        userPrompt: createUserPrompt({ text: 'test question' }),
        additionalContext: wrapper.vm.additionalContext,
      });

      expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();

      triggerStreamEvent('close', { type: 'close' });

      expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
      expect(findDuoChat().props('isLoading')).toBe(false);
    });

    it('keeps isProcessingToolApproval true on socket close when workflow is RUNNING', async () => {
      createComponent();
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      findDuoChat().vm.$emit('approve-tool');
      await nextTick();

      triggerStreamEvent('message', {
        type: 'message',
        data: {
          requestID: 'request-1',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [{ content: 'Running', message_type: 'agent' }],
              },
            },
            status: DUO_WORKFLOW_STATUS_RUNNING,
          },
        },
      });
      await waitForPromises();
      await nextTick();

      triggerStreamEvent('close', { type: 'close' });
      await nextTick();

      expect(findDuoChat().props('isToolApprovalProcessing')).toBe(true);
    });
  });
});
