import { nextTick } from 'vue';
import setWindowLocation from 'helpers/set_window_location_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { WorkflowUtils } from 'ee/ai/duo_agentic_chat/utils/workflow_utils';
import { ChatMessageUtils } from 'ee/ai/shared/utils/chat_message_utils';
import * as WorkflowSocketUtils from 'ee/ai/duo_agentic_chat/websocket/workflow_utils';
import { createUserPrompt, EMPTY_USER_PROMPT } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import {
  DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
  DUO_WORKFLOW_STATUS_FAILED,
  DUO_WORKFLOW_STATUS_STOPPED,
  DUO_WORKFLOW_STATUS_RUNNING,
} from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import { RETRY_STATE } from 'ee/ai/duo_agentic_chat/constants';
import { EventsTracker } from 'ee/ai/duo_agentic_chat/observability/events_tracker';
import {
  useStateManagerSetup,
  MOCK_PROJECT_ID,
  MOCK_RESOURCE_ID,
  MOCK_WORKFLOW_ID,
  MOCK_USER_MESSAGE,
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
    actionSpies,
    createWorkflowMutationMock,
    workflowBranchesQueryMock,
    workflowMessageLineageQueryMock,
    findDuoChat,
    triggerStreamEvent,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper, store } = state);
  });

  describe('events handling', () => {
    beforeEach(() => {
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });
    });

    describe('@approve-tool', () => {
      beforeEach(() => {
        createComponent();
      });

      it('handles tool approval via chat component event and updates processing state through workflow', async () => {
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);

        findDuoChat().vm.$emit('approve-tool');
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(true);

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith({
          workflowId: '456',
          workflowDefinition: undefined,
          userPrompt: EMPTY_USER_PROMPT,
          approval: { approval: {} },
          additionalContext: [],
          agentConfig: null,
          flowConfig: null,
          metadata: null,
          clientCapabilities: ['incremental_streaming', 'web_search'],
          orbitEnabled: false,
          resumeCheckpointTs: null,
        });

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();

        const mockApprovalRequiredData = {
          requestID: 'request-id-approval-1',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  {
                    content: 'I need approval to execute this tool',
                    message_type: 'assistant',
                    tool_info: {
                      name: 'some_tool',
                      args: { param: 'value' },
                    },
                  },
                ],
              },
            },
            status: 'TOOL_CALL_APPROVAL_REQUIRED',
          },
        };

        triggerStreamEvent('message', {
          type: 'message',
          data: mockApprovalRequiredData,
        });
        await waitForPromises();
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);

        const mockCompletedData = {
          requestID: 'request-id-approval-2',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  {
                    content: 'Tool execution completed',
                    message_type: 'agent',
                  },
                ],
              },
            },
            status: 'completed',
          },
        };

        triggerStreamEvent('message', {
          type: 'message',
          data: mockCompletedData,
        });
        await waitForPromises();
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
      });

      it('calls EventsTracker.trackApproveTool with tool name from last message', async () => {
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        store.commit('ADD_MESSAGE', {
          message_type: 'request',
          role: 'assistant',
          requestId: 'req-tracking-1',
          tool_info: { name: 'some_tool', args: {} },
          content: 'Tool requires approval',
        });

        findDuoChat().vm.$emit('approve-tool');
        await nextTick();

        expect(EventsTracker.trackApproveTool).toHaveBeenCalledWith({
          toolName: 'some_tool',
        });
      });
    });

    describe('@deny-tool', () => {
      beforeEach(() => {
        createComponent();
      });

      it('handles tool denial via chat component event with message and updates processing state', async () => {
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        const denyMessage = 'I do not approve this action';

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);

        findDuoChat().vm.$emit('deny-tool', denyMessage);
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(true);

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith({
          workflowId: '456',
          workflowDefinition: undefined,
          userPrompt: EMPTY_USER_PROMPT,
          approval: {
            approval: undefined,
            rejection: { message: denyMessage },
          },
          additionalContext: [],
          agentConfig: null,
          flowConfig: null,
          metadata: null,
          clientCapabilities: ['incremental_streaming', 'web_search'],
          orbitEnabled: false,
          resumeCheckpointTs: null,
        });

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();

        const mockApprovalRequiredData = {
          requestID: 'request-id-denial-1',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  {
                    content: 'Tool approval was required',
                    message_type: 'assistant',
                    tool_info: {
                      name: 'some_tool',
                      args: { param: 'value' },
                    },
                  },
                ],
              },
            },
            status: 'TOOL_CALL_APPROVAL_REQUIRED',
          },
        };

        triggerStreamEvent('message', {
          type: 'message',
          data: mockApprovalRequiredData,
        });
        await waitForPromises();
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);

        const mockDenialProcessedData = {
          requestID: 'request-id-denial-2',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  {
                    content: 'Tool execution denied, proceeding with alternative approach',
                    message_type: 'agent',
                  },
                ],
              },
            },
            status: 'processing',
          },
        };

        triggerStreamEvent('message', {
          type: 'message',
          data: mockDenialProcessedData,
        });
        await waitForPromises();
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
      });

      it('handles tool denial via chat component event with event object and updates processing state', async () => {
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        const eventObject = { message: 'I do not approve this action' };

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);

        findDuoChat().vm.$emit('deny-tool', eventObject);
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(true);

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('calls EventsTracker.trackDenyTool with tool name from last message', async () => {
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        store.commit('ADD_MESSAGE', {
          message_type: 'request',
          role: 'assistant',
          requestId: 'req-tracking-2',
          tool_info: { name: 'some_tool', args: {} },
          content: 'Tool requires approval',
        });

        findDuoChat().vm.$emit('deny-tool', 'I do not approve');
        await nextTick();

        expect(EventsTracker.trackDenyTool).toHaveBeenCalledWith({
          toolName: 'some_tool',
        });
      });
    });

    describe('@retry-message', () => {
      const retryUserPrompt = 'What is GitLab?';
      const seedRetryMessages = (messages) => {
        messages.forEach((m) => store.commit('ADD_MESSAGE', m));
        // The component mount calls setMessages([]) via onNewChat, so reset
        // the spy after seeding so per-test assertions start from zero calls.
        actionSpies.addDuoChatMessage.mockClear();
        createWorkflowMutationMock.mockClear();
      };
      const baseRetryMessages = [
        { id: 'user-1', role: 'user', content: retryUserPrompt },
        { id: 'assistant-1', role: 'assistant', content: 'Original (failed) response' },
      ];

      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('forwards is-retry-enabled=true to the chat view', () => {
        expect(findDuoChat().props('isRetryEnabled')).toBe(true);
      });

      it('resubmits the preceding user prompt when retry-message is emitted', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            content: retryUserPrompt,
            role: 'user',
          }),
        );
        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({ goal: retryUserPrompt }),
        );
      });

      it('forks from the parent checkpoint of the resubmitted user message', async () => {
        seedRetryMessages([
          { ...baseRetryMessages[0], parent_ts: 'ts-parent-1' },
          baseRetryMessages[1],
        ]);
        WorkflowSocketUtils.buildStartRequest.mockClear();

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
          expect.objectContaining({
            userPrompt: createUserPrompt({ text: retryUserPrompt }),
            resumeCheckpointTs: 'ts-parent-1',
          }),
        );
      });

      it('re-reads the session for the parent checkpoint when the message has none', async () => {
        createComponent({
          data: { workflowId: MOCK_WORKFLOW_ID },
        });
        await waitForPromises();

        seedRetryMessages([
          { ...baseRetryMessages[0], message_id: 'user-msg-1' },
          baseRetryMessages[1],
        ]);
        WorkflowUtils.findParentTs.mockReturnValue('ts-parent-refetched');
        WorkflowSocketUtils.buildStartRequest.mockClear();

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(workflowMessageLineageQueryMock).toHaveBeenCalledWith({
          workflowId: MOCK_WORKFLOW_ID,
          before: null,
        });
        expect(WorkflowUtils.findParentTs).toHaveBeenCalledWith(expect.anything(), 'user-msg-1');
        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
          expect.objectContaining({
            userPrompt: createUserPrompt({ text: retryUserPrompt }),
            resumeCheckpointTs: 'ts-parent-refetched',
          }),
        );
      });

      it('tracks the retry click with attempt number 1 for a message with no prior alternatives', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(EventsTracker.trackRetryMessage).toHaveBeenCalledWith({ attemptNumber: 1 });
      });

      it('tracks the retry click with an incremented attempt number when the message already has alternatives', async () => {
        seedRetryMessages([
          { id: 'user-1', role: 'user', content: retryUserPrompt },
          {
            id: 'assistant-1',
            role: 'assistant',
            content: 'Original (failed) response',
            alternatives: [{ agent_responses: [{ message_id: 'alt-1' }] }],
          },
        ]);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(EventsTracker.trackRetryMessage).toHaveBeenCalledWith({ attemptNumber: 2 });
      });

      it('tracks retry success when the workflow responds with INPUT_REQUIRED after a retry', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        triggerStreamEvent('message', {
          type: 'message',
          data: {
            requestID: 'request-id-retry',
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [{ content: 'Retried response', message_type: 'agent' }],
                },
              },
              status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
            },
          },
        });
        await waitForPromises();

        expect(EventsTracker.trackRetrySucceeded).toHaveBeenCalledWith({ attemptNumber: 1 });
      });

      it('tracks retry failure when the workflow socket errors after a retry', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        triggerStreamEvent('error', { type: 'error', origin: 'decode', message: 'read failed' });

        expect(EventsTracker.trackRetryFailed).toHaveBeenCalledWith({ attemptNumber: 1 });
      });

      it('tracks retry failure when reconnection is exhausted during a retry', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        triggerStreamEvent('error', { type: 'error', reason: 'max_retries_exceeded' });

        expect(EventsTracker.trackRetryFailed).toHaveBeenCalledWith({ attemptNumber: 1 });
      });

      const terminalStatusCheckpoint = (status) => ({
        type: 'message',
        data: {
          requestID: 'request-id-retry',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [{ content: 'Agent failed', message_type: 'agent' }],
              },
            },
            status,
          },
        },
      });

      it.each([DUO_WORKFLOW_STATUS_FAILED, DUO_WORKFLOW_STATUS_STOPPED])(
        'tracks retry failure when the workflow streams a %s checkpoint after a retry',
        async (status) => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          triggerStreamEvent('message', terminalStatusCheckpoint(status));
          await waitForPromises();

          expect(EventsTracker.trackRetryFailed).toHaveBeenCalledWith({ attemptNumber: 1 });
        },
      );

      it('clears the pending retry on a failed checkpoint so a later turn is not misattributed', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        triggerStreamEvent('message', terminalStatusCheckpoint(DUO_WORKFLOW_STATUS_FAILED));
        await waitForPromises();

        triggerStreamEvent('message', {
          type: 'message',
          data: {
            requestID: 'request-id-followup',
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [{ content: 'Recovered response', message_type: 'agent' }],
                },
              },
              status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
            },
          },
        });
        await waitForPromises();

        expect(EventsTracker.trackRetrySucceeded).not.toHaveBeenCalled();
      });

      it.each([
        ['policy violation', { code: 1008, reason: 'Insufficient credits: quota exceeded' }],
        ['try again later', { code: 1013 }],
        ['abnormal', { code: 1006 }],
      ])('tracks retry failure when a %s close ends a pending retry', async (_, closeEvent) => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        triggerStreamEvent('close', { type: 'close', ...closeEvent });
        await waitForPromises();

        expect(EventsTracker.trackRetryFailed).toHaveBeenCalledWith({ attemptNumber: 1 });
      });

      it('does not attribute an unrelated error to a pending retry', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        // Errors from outside the conversation turn (background queries, thread
        // list refresh, etc.) route through onError but must not resolve the retry.
        wrapper.vm.onError(new Error('unrelated background failure'));

        expect(EventsTracker.trackRetryFailed).not.toHaveBeenCalled();

        triggerStreamEvent('message', {
          type: 'message',
          data: {
            requestID: 'request-id-retry',
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [{ content: 'Retried response', message_type: 'agent' }],
                },
              },
              status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
            },
          },
        });
        await waitForPromises();

        expect(EventsTracker.trackRetrySucceeded).toHaveBeenCalledWith({ attemptNumber: 1 });
      });

      it('does not attribute a later turn outcome to a retry that was cancelled', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        findDuoChat().vm.$emit('chat-cancel');
        await waitForPromises();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: 'unrelated follow-up question' }),
        );
        await waitForPromises();

        triggerStreamEvent('message', {
          type: 'message',
          data: {
            requestID: 'request-id-post-cancel',
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [{ content: 'Follow-up response', message_type: 'agent' }],
                },
              },
              status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
            },
          },
        });
        await waitForPromises();

        expect(EventsTracker.trackRetrySucceeded).not.toHaveBeenCalled();
        expect(EventsTracker.trackRetryFailed).not.toHaveBeenCalled();
      });

      it('walks past intervening non-user messages to find the most recent user prompt', async () => {
        seedRetryMessages([
          { id: 'user-0', role: 'user', content: 'first prompt' },
          { id: 'assistant-0', role: 'assistant', content: 'first reply' },
          { id: 'user-1', role: 'user', content: retryUserPrompt },
          { id: 'tool-1', role: 'tool', content: 'some tool output' },
          { id: 'assistant-1', role: 'assistant', content: 'failed reply' },
        ]);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            content: retryUserPrompt,
            role: 'user',
          }),
        );
      });

      it('is a no-op when no preceding user message exists', async () => {
        seedRetryMessages([{ id: 'assistant-only', role: 'assistant', content: 'orphan reply' }]);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-only' });
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
      });

      it('is a no-op when the message id is unknown', async () => {
        seedRetryMessages(baseRetryMessages);

        findDuoChat().vm.$emit('retry-message', { id: 'does-not-exist' });
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
      });

      it('is a no-op when all preceding user messages are clarification answers', async () => {
        // When all user messages before the target are clarification answers (JSON payloads),
        // the retry should no-op to avoid resubmitting invalid prompts.
        const clarificationAnswerContent = JSON.stringify({
          message_sub_type: 'clarification_answer',
          selected_option: 'option-1',
          message_id: 'orphan-tool-id',
        });

        seedRetryMessages([
          { id: 'user-1', role: 'user', content: clarificationAnswerContent },
          { id: 'assistant-1', role: 'assistant', content: 'failed reply' },
        ]);

        findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
      });

      it('is a no-op when target message is not an assistant message', async () => {
        seedRetryMessages([
          { id: 'user-0', role: 'user', content: 'first prompt' },
          { id: 'user-1', role: 'user', content: 'second prompt' },
        ]);

        findDuoChat().vm.$emit('retry-message', { id: 'user-1' });
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
      });

      describe('additional context', () => {
        const PAGE_A = '/group/project/-/issues/1';
        const PAGE_B = '/group/project/-/merge_requests/2';

        const userMessage = (id, pagePath) => ({
          id,
          requestId: id,
          role: 'user',
          message_type: 'user',
          content: retryUserPrompt,
          additional_context: [{ id: 'page-context', metadata: { pagePath, projectPath: '' } }],
        });
        const assistantMessage = (id) => ({
          id,
          requestId: id,
          role: 'assistant',
          message_type: 'agent',
          content: 'A response',
        });
        const findInjectedPageContext = () => {
          const [{ additionalContext }] = WorkflowSocketUtils.buildStartRequest.mock.calls.at(-1);
          return additionalContext.filter((item) => item.id === 'page-context');
        };
        // Ends the turn so the next retry is not rejected as one already in flight.
        const endTurn = async () => {
          triggerStreamEvent('close', { type: 'close', code: 1000 });
          await waitForPromises();
        };

        // Turn 1 injected page A's context and turn 2 injected page B's. Retrying
        // turn 2 discards it, so the branch the fork replays ends at page A.
        beforeEach(() => {
          seedRetryMessages([
            userMessage('user-1', PAGE_A),
            assistantMessage('assistant-1'),
            userMessage('user-2', PAGE_B),
            assistantMessage('assistant-2'),
          ]);
          WorkflowSocketUtils.buildStartRequest.mockClear();
        });

        afterEach(() => {
          setWindowLocation('http://test.host/');
        });

        describe('when only the discarded attempt carried the current page', () => {
          beforeEach(async () => {
            setWindowLocation(PAGE_B);

            findDuoChat().vm.$emit('retry-message', { id: 'assistant-2' });
            await waitForPromises();
          });

          it('sends the page context again', () => {
            expect(findInjectedPageContext()).toHaveLength(1);
          });
        });

        describe('when a surviving turn already carried the current page', () => {
          beforeEach(async () => {
            setWindowLocation(PAGE_A);

            findDuoChat().vm.$emit('retry-message', { id: 'assistant-2' });
            await waitForPromises();
          });

          it('sends no page context', () => {
            expect(findInjectedPageContext()).toHaveLength(0);
          });
        });

        describe('when the same turn is retried again from another page', () => {
          beforeEach(async () => {
            setWindowLocation(PAGE_B);
            findDuoChat().vm.$emit('retry-message', { id: 'assistant-2' });
            await waitForPromises();
            await endTurn();

            setWindowLocation(PAGE_A);
            findDuoChat().vm.$emit('retry-message', { id: 'assistant-2' });
            await waitForPromises();
          });

          it('stays anchored to the surviving turn and sends no page context', () => {
            expect(findInjectedPageContext()).toHaveLength(0);
          });
        });
      });

      describe('when a retry fails', () => {
        it('forwards retryStates with the message pending while the retry is in flight', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          expect(findDuoChat().props('retryStates')).toEqual({
            'assistant-1': RETRY_STATE.PENDING,
          });
        });

        it('sets retryStates to failed instead of appending a new error message', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          triggerStreamEvent('error', {
            type: 'error',
            origin: 'decode',
            message: 'read failed',
          });
          await waitForPromises();

          expect(findDuoChat().props('retryStates')).toEqual({
            'assistant-1': RETRY_STATE.FAILED,
          });
          // Scoped to this wrapper's own messages (rather than the shared
          // addDuoChatMessage spy) since other specs in this file mount
          // additional component instances that share the same spy.
          expect(findDuoChat().props('messages')).not.toContainEqual(
            expect.objectContaining({ errors: expect.anything() }),
          );
        });

        it('clears the pending retry state so the retry button stops loading', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();
          expect(findDuoChat().props('retryStates')).toEqual({
            'assistant-1': RETRY_STATE.PENDING,
          });

          triggerStreamEvent('error', {
            type: 'error',
            origin: 'decode',
            message: 'read failed',
          });
          await waitForPromises();

          expect(findDuoChat().props('retryStates')).not.toEqual({
            'assistant-1': RETRY_STATE.PENDING,
          });
        });

        it('clears a previous failed retry state when the same message is retried again', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();
          triggerStreamEvent('error', {
            type: 'error',
            origin: 'decode',
            message: 'read failed',
          });
          await waitForPromises();
          expect(findDuoChat().props('retryStates')).toEqual({
            'assistant-1': RETRY_STATE.FAILED,
          });

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await nextTick();

          expect(findDuoChat().props('retryStates')).not.toEqual({
            'assistant-1': RETRY_STATE.FAILED,
          });
        });

        it('sets retryStates to failed when the socket closes abnormally without a prior error event', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          triggerStreamEvent('close', { type: 'close', code: 1006 });
          await waitForPromises();

          expect(findDuoChat().props('retryStates')).toEqual({
            'assistant-1': RETRY_STATE.FAILED,
          });
        });

        it('does not mark the retry as failed on a normal (code 1000) close', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          triggerStreamEvent('close', { type: 'close', code: 1000 });
          await waitForPromises();

          expect(findDuoChat().props('retryStates')).toEqual({});
        });

        it('clears the failed retry state when the chat is cancelled', async () => {
          seedRetryMessages(baseRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();
          triggerStreamEvent('close', { type: 'close', code: 1006 });
          await waitForPromises();

          findDuoChat().vm.$emit('chat-cancel');
          await waitForPromises();

          expect(findDuoChat().props('retryStates')).toEqual({});
        });
      });

      describe('when the last prompt was a slash command', () => {
        const compactPrompt = {
          id: 'user-2',
          requestId: 'req-2',
          role: 'user',
          content: '/compact',
        };

        it('forwards is-retry-enabled=false to the chat view', async () => {
          seedRetryMessages([...baseRetryMessages, compactPrompt]);
          await nextTick();

          expect(findDuoChat().props('isRetryEnabled')).toBe(false);
        });

        it('does not resubmit when retry-message is emitted', async () => {
          seedRetryMessages([...baseRetryMessages, compactPrompt]);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        });

        it('re-enables retry once an ordinary prompt follows the command', async () => {
          seedRetryMessages([
            ...baseRetryMessages,
            compactPrompt,
            { id: 'user-3', requestId: 'req-3', role: 'user', content: 'A new prompt' },
            {
              id: 'assistant-3',
              requestId: 'req-3',
              role: 'assistant',
              content: 'A new response',
            },
          ]);
          await nextTick();

          expect(findDuoChat().props('isRetryEnabled')).toBe(true);
        });
      });

      describe('when the last prompt carried attachments', () => {
        const attachmentRetryMessages = [
          {
            ...baseRetryMessages[0],
            additional_context: [{ category: 'attachments', content: '{}', metadata: '{}' }],
          },
          baseRetryMessages[1],
        ];

        it('forwards the disabled reason to the chat view', async () => {
          seedRetryMessages(attachmentRetryMessages);
          await nextTick();

          expect(findDuoChat().props('isRetryEnabled')).toBe(true);
          expect(findDuoChat().props('retryDisabledReason')).toBe(
            "Retry isn't available for messages with attachments.",
          );
        });

        it('does not resubmit when retry-message is emitted', async () => {
          seedRetryMessages(attachmentRetryMessages);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        });

        it('forwards no disabled reason for a text-only prompt', async () => {
          seedRetryMessages(baseRetryMessages);
          await nextTick();

          expect(findDuoChat().props('retryDisabledReason')).toBe('');
        });
      });

      describe('when the conversation was compacted after the last prompt', () => {
        const compactionMessage = {
          id: 'compaction-1',
          role: 'tool',
          message_type: 'tool',
          message_sub_type: 'compaction',
          content: 'Summarized 2 messages',
          tool_info: { args: { messages_summarized: 2 } },
        };

        it('forwards is-retry-enabled=false to the chat view', async () => {
          seedRetryMessages([...baseRetryMessages, compactionMessage]);
          await nextTick();

          expect(findDuoChat().props('isRetryEnabled')).toBe(false);
        });

        it('does not resubmit when retry-message is emitted', async () => {
          seedRetryMessages([...baseRetryMessages, compactionMessage]);

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();

          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        });

        it('stays disabled when the compaction ran mid-turn, between the prompt and the response', async () => {
          // The distinct requestId stops ADD_MESSAGE from splicing the response
          // in right after its prompt, which would push the compaction last.
          seedRetryMessages([
            baseRetryMessages[0],
            compactionMessage,
            { ...baseRetryMessages[1], requestId: 'req-response' },
          ]);
          await nextTick();

          expect(findDuoChat().props('isRetryEnabled')).toBe(false);
        });

        it('re-enables retry once a new prompt follows the compaction', async () => {
          seedRetryMessages([
            ...baseRetryMessages,
            compactionMessage,
            { id: 'user-2', requestId: 'req-2', role: 'user', content: 'A new prompt' },
            {
              id: 'assistant-2',
              requestId: 'req-2',
              role: 'assistant',
              content: 'A new response',
            },
          ]);
          await nextTick();

          expect(findDuoChat().props('isRetryEnabled')).toBe(true);
        });
      });
    });

    describe('@select-alternative', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('passes selectedAlternatives prop to the chat view', () => {
        expect(findDuoChat().props('selectedAlternatives')).toEqual({});
      });

      it('updates selectedAlternatives when select-alternative is emitted', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 1 });
        await nextTick();

        expect(findDuoChat().props('selectedAlternatives')).toEqual({ 'msg-1': 1 });
      });

      it('tracks navigation when select-alternative is emitted', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 1 });
        await nextTick();

        expect(EventsTracker.trackNavigateRetryAlternative).toHaveBeenCalledWith({ index: 1 });
      });

      it('does not track when the same index is re-selected', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 1 });
        await nextTick();
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 1 });
        await nextTick();

        expect(EventsTracker.trackNavigateRetryAlternative).toHaveBeenCalledTimes(1);
      });

      it('does not track selecting index 0 when nothing was selected before', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 0 });
        await nextTick();

        expect(EventsTracker.trackNavigateRetryAlternative).not.toHaveBeenCalled();
        expect(findDuoChat().props('selectedAlternatives')).toEqual({});
      });

      it('ignores a non-numeric index', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 'some text' });
        await nextTick();

        expect(EventsTracker.trackNavigateRetryAlternative).not.toHaveBeenCalled();
        expect(findDuoChat().props('selectedAlternatives')).toEqual({});
      });

      it('tracks multiple message selections independently', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 1 });
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-2', index: 2 });
        await nextTick();

        expect(findDuoChat().props('selectedAlternatives')).toEqual({
          'msg-1': 1,
          'msg-2': 2,
        });
      });

      it('updates existing selection when same messageId is selected again', async () => {
        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 1 });
        await nextTick();

        findDuoChat().vm.$emit('select-alternative', { messageId: 'msg-1', index: 0 });
        await nextTick();

        expect(findDuoChat().props('selectedAlternatives')).toEqual({ 'msg-1': 0 });
      });

      describe('while a retry is in flight', () => {
        beforeEach(async () => {
          createComponent();
          await waitForPromises();

          [
            { id: 'user-1', role: 'user', content: 'What is GitLab?' },
            { id: 'assistant-1', role: 'assistant', content: 'Original (failed) response' },
          ].forEach((m) => store.commit('ADD_MESSAGE', m));

          findDuoChat().vm.$emit('retry-message', { id: 'assistant-1' });
          await waitForPromises();
        });

        it('ignores alternative navigation until the retry settles', async () => {
          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-1', index: 1 });
          await waitForPromises();

          expect(EventsTracker.trackNavigateRetryAlternative).not.toHaveBeenCalled();
          expect(findDuoChat().props('selectedAlternatives')).toEqual({});
        });
      });

      describe('lazily fetching alternative branches', () => {
        const seedMessages = (messages) => {
          messages.forEach((m) => store.commit('ADD_MESSAGE', m));
        };

        it('fetches branches before selecting a not-yet-loaded historical alternative', async () => {
          seedMessages([
            {
              id: 'user-1',
              role: 'user',
              content: 'What is GitLab?',
              alternative_count: 1,
              thread_ts: 'ts-1',
            },
            { id: 'assistant-1', role: 'assistant', content: 'GitLab is a DevSecOps platform.' },
          ]);
          workflowBranchesQueryMock.mockResolvedValue({
            data: {
              duoWorkflowBranches: [{ forkThreadTs: 'ts-fork', messages: [] }],
            },
          });

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-1', index: 1 });
          await waitForPromises();

          expect(workflowBranchesQueryMock).toHaveBeenCalledWith(
            expect.objectContaining({ threadTs: 'ts-1' }),
          );
          expect(findDuoChat().props('selectedAlternatives')).toEqual({ 'assistant-1': 1 });
        });

        it('tracks navigation before the branch fetch resolves', async () => {
          seedMessages([
            {
              id: 'user-1',
              role: 'user',
              content: 'What is GitLab?',
              alternative_count: 1,
              thread_ts: 'ts-1',
            },
            { id: 'assistant-1', role: 'assistant', content: 'GitLab is a DevSecOps platform.' },
          ]);
          workflowBranchesQueryMock.mockReturnValue(new Promise(() => {}));

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-1', index: 1 });
          await waitForPromises();

          expect(EventsTracker.trackNavigateRetryAlternative).toHaveBeenCalledWith({ index: 1 });
          expect(findDuoChat().props('selectedAlternatives')).toEqual({});
        });

        it('does not fetch branches when selecting an alternative from a live retry in this session', async () => {
          seedMessages([
            { id: 'user-1', role: 'user', content: 'What is GitLab?' },
            { id: 'assistant-1', role: 'assistant', content: 'First (failed) answer' },
            { id: 'user-2', role: 'user', content: 'What is GitLab?', is_retry: true },
            { id: 'assistant-2', role: 'assistant', content: 'Second answer' },
          ]);

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-2', index: 1 });
          await waitForPromises();

          expect(workflowBranchesQueryMock).not.toHaveBeenCalled();
          expect(findDuoChat().props('selectedAlternatives')).toEqual({ 'assistant-2': 1 });
        });
      });

      // Regression coverage for https://gitlab.com/gitlab-org/gitlab/-/issues/593010:
      // a follow-up sent while viewing a non-canonical alternative must fork onto
      // that branch (via its forkThreadTs) instead of always continuing the newest one.
      describe('resuming from the selected alternative on the next follow-up', () => {
        const seedMessages = (messages) => {
          messages.forEach((m) => store.commit('ADD_MESSAGE', m));
        };

        // duoWorkflowBranches messages are written into the Apollo cache, which
        // requires every field the query selects (get_workflow_branches.query.graphql)
        // to be present, even ones this spec does not otherwise care about.
        const mockBranchMessage = (overrides = {}) => ({
          content: '',
          messageType: null,
          messageSubType: null,
          status: null,
          toolInfo: null,
          timestamp: null,
          correlationId: null,
          messageId: null,
          role: null,
          threadTs: null,
          parentTs: null,
          alternativeCount: null,
          additionalContext: null,
          ...overrides,
        });

        it('leaves resumeCheckpointTs unset when the canonical (index 0) response is selected', async () => {
          seedMessages([
            {
              id: 'user-1',
              message_id: 'user-1',
              role: 'user',
              content: 'What is GitLab?',
              alternative_count: 1,
              thread_ts: 'ts-1',
            },
            {
              id: 'assistant-1',
              message_id: 'assistant-1',
              role: 'assistant',
              content: 'GitLab is a DevSecOps platform.',
            },
          ]);

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up' }));
          await waitForPromises();

          expect(workflowBranchesQueryMock).not.toHaveBeenCalled();
          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ resumeCheckpointTs: null }),
          );
        });

        it('resumes from the forkThreadTs of a selected historical alternative', async () => {
          // Reflects transformBranchesToAlternatives' real shape closely enough to carry
          // message_id through, so the fetched branch can be matched by it below.
          ChatMessageUtils.normalizeDuoMessages.mockImplementation((msgs) =>
            msgs.map((m) => ({ ...m, message_id: m.messageId })),
          );
          ChatMessageUtils.transformChatMessages.mockImplementation((msgs) =>
            msgs.map((m) => ({ ...m, id: m.message_id })),
          );
          seedMessages([
            {
              id: 'user-1',
              message_id: 'user-1',
              role: 'user',
              content: 'What is GitLab?',
              alternative_count: 1,
              thread_ts: 'ts-1',
            },
            {
              id: 'assistant-1',
              message_id: 'assistant-1',
              role: 'assistant',
              content: 'GitLab is a DevSecOps platform.',
            },
          ]);
          workflowBranchesQueryMock.mockResolvedValue({
            data: {
              duoWorkflowBranches: [
                {
                  forkThreadTs: 'ts-fork-hist',
                  messages: [
                    mockBranchMessage({
                      messageId: 'user-0',
                      role: 'user',
                      content: 'Old question',
                    }),
                  ],
                },
              ],
            },
          });

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-1', index: 1 });
          await waitForPromises();

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up' }));
          await waitForPromises();

          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ resumeCheckpointTs: 'ts-fork-hist' }),
          );
        });

        it('resumes from the forkThreadTs of a selected live-retry alternative, re-reading the session for a branch anchor when the group was never reloaded', async () => {
          wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
          // ADD_MESSAGE dedupes same-role messages sharing a requestId (undefined counts as
          // shared), so each turn needs a distinct one or the mutation collapses the first
          // attempt into the second instead of appending it as a separate turn.
          seedMessages([
            {
              id: 'user-1',
              message_id: 'user-1',
              requestId: 'req-user-1',
              role: 'user',
              content: 'What is GitLab?',
            },
            {
              id: 'assistant-1',
              message_id: 'assistant-1',
              requestId: 'req-assistant-1',
              role: 'assistant',
              content: 'First (failed) answer',
            },
            {
              id: 'user-2',
              message_id: 'user-2',
              requestId: 'req-user-2',
              role: 'user',
              content: 'What is GitLab?',
              is_retry: true,
            },
            {
              id: 'assistant-2',
              message_id: 'assistant-2',
              requestId: 'req-assistant-2',
              role: 'assistant',
              content: 'Second answer',
            },
          ]);
          // Neither turn carries thread_ts (never reloaded via GraphQL this session), so
          // resolveAnchorThreadTs must re-read the session for the canonical turn's *user*
          // message thread_ts (not the assistant terminator's) before it can fetch that
          // group's sibling branches: the terminator's own checkpoint can be several steps
          // past the user message and shares a different, sibling-less chat-log parent.
          ChatMessageUtils.normalizeDuoMessages.mockReturnValue([
            { message_id: 'user-2', thread_ts: 'ts-canonical' },
          ]);
          workflowBranchesQueryMock.mockResolvedValue({
            data: {
              duoWorkflowBranches: [
                {
                  forkThreadTs: 'ts-fork-live',
                  messages: [
                    mockBranchMessage({
                      messageId: 'user-1',
                      role: 'user',
                      content: 'What is GitLab?',
                    }),
                  ],
                },
              ],
            },
          });

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-2', index: 1 });
          await waitForPromises();

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up' }));
          await waitForPromises();

          expect(workflowBranchesQueryMock).toHaveBeenCalledWith(
            expect.objectContaining({ threadTs: 'ts-canonical' }),
          );
          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ resumeCheckpointTs: 'ts-fork-live' }),
          );
        });

        // duoWorkflowBranches only accepts an anchor on the session's current branch.
        // After reopening a thread (attempt A, reconstructed with its thread_ts) and
        // retrying live (attempt B), A's checkpoint is on a sibling branch and the
        // server rejects it. The fetch must anchor on B's thread_ts, re-read from the
        // session since a locally sent B carries none, so that selecting A still
        // resolves A's forkThreadTs rather than silently continuing B.
        it('anchors on the displayed live retry, not the reloaded attempt a retry forked past', async () => {
          wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
          seedMessages([
            {
              id: 'user-A',
              message_id: 'user-A',
              requestId: 'req-user-A',
              role: 'user',
              content: 'What is GitLab?',
              thread_ts: 'ts-A',
              timestamp: '2026-05-19T10:00:01.000Z',
            },
            {
              id: 'assistant-A',
              message_id: 'assistant-A',
              requestId: 'req-assistant-A',
              role: 'assistant',
              content: 'First answer',
            },
            {
              id: 'user-B',
              message_id: 'user-B',
              requestId: 'req-user-B',
              role: 'user',
              content: 'What is GitLab?',
              is_retry: true,
            },
            {
              id: 'assistant-B',
              message_id: 'assistant-B',
              requestId: 'req-assistant-B',
              role: 'assistant',
              content: 'Retry answer',
            },
          ]);
          // The session re-read yields B's thread_ts, which is on the current branch.
          ChatMessageUtils.normalizeDuoMessages.mockReturnValue([
            { message_id: 'user-B', thread_ts: 'ts-B' },
          ]);
          // Mirror the server: `ts-A` is off the current branch and is rejected.
          workflowBranchesQueryMock.mockImplementation(({ threadTs }) => {
            if (threadTs !== 'ts-B') {
              return Promise.reject(
                new Error(`thread_ts ${threadTs} is not on the current branch`),
              );
            }
            return Promise.resolve({
              data: {
                duoWorkflowBranches: [
                  {
                    forkThreadTs: 'ts-fork-A',
                    messages: [
                      mockBranchMessage({
                        messageId: 'user-A',
                        role: 'user',
                        content: 'What is GitLab?',
                      }),
                    ],
                  },
                ],
              },
            });
          });

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-B', index: 1 });
          await waitForPromises();

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up' }));
          await waitForPromises();

          expect(workflowBranchesQueryMock).not.toHaveBeenCalledWith(
            expect.objectContaining({ threadTs: 'ts-A' }),
          );
          expect(workflowBranchesQueryMock).toHaveBeenCalledWith(
            expect.objectContaining({ threadTs: 'ts-B' }),
          );
          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ resumeCheckpointTs: 'ts-fork-A' }),
          );
        });

        // `alternatives` stays stamped on a retried turn's terminator for the life of
        // the transcript, so only the last turn's selection may steer the next send.
        // Otherwise a stale pager position on turn 1 forks the follow-up there and
        // every turn since is dropped from what the agent resumes.
        it('ignores a selection left on an earlier turn once a later turn has happened', async () => {
          // Carry message_id through the fetched branch, so the selected alternative
          // really is resolvable and the null below comes from scoping, not a miss.
          ChatMessageUtils.normalizeDuoMessages.mockImplementation((msgs) =>
            msgs.map((m) => ({ ...m, message_id: m.messageId })),
          );
          ChatMessageUtils.transformChatMessages.mockImplementation((msgs) =>
            msgs.map((m) => ({ ...m, id: m.message_id })),
          );
          seedMessages([
            {
              id: 'user-1',
              message_id: 'user-1',
              requestId: 'req-user-1',
              role: 'user',
              content: 'What is GitLab?',
              alternative_count: 1,
              thread_ts: 'ts-1',
            },
            {
              id: 'assistant-1',
              message_id: 'assistant-1',
              requestId: 'req-assistant-1',
              role: 'assistant',
              content: 'GitLab is a DevSecOps platform.',
            },
            {
              id: 'user-2',
              message_id: 'user-2',
              requestId: 'req-user-2',
              role: 'user',
              content: 'And what is Duo?',
            },
            {
              id: 'assistant-2',
              message_id: 'assistant-2',
              requestId: 'req-assistant-2',
              role: 'assistant',
              content: 'Duo is the AI suite.',
            },
          ]);
          workflowBranchesQueryMock.mockResolvedValue({
            data: {
              duoWorkflowBranches: [
                {
                  forkThreadTs: 'ts-fork-stale',
                  messages: [
                    mockBranchMessage({
                      messageId: 'user-0',
                      role: 'user',
                      content: 'Old question',
                    }),
                  ],
                },
              ],
            },
          });

          findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-1', index: 1 });
          await waitForPromises();

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Follow-up' }));
          await waitForPromises();

          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ resumeCheckpointTs: null }),
          );
        });
      });
    });
  });

  describe('tool approval state management', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('keeps buttons disabled while tool is running after approval', async () => {
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      findDuoChat().vm.$emit('approve-tool');
      await nextTick();

      expect(findDuoChat().props('isToolApprovalProcessing')).toBe(true);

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

      expect(findDuoChat().props('isToolApprovalProcessing')).toBe(true);
    });

    it('re-enables buttons when tool finishes running', async () => {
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
              channel_values: { ui_chat_log: [{ content: 'Done', message_type: 'agent' }] },
            },
            status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
          },
        },
      });
      await waitForPromises();
      await nextTick();

      expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
    });
  });
});
