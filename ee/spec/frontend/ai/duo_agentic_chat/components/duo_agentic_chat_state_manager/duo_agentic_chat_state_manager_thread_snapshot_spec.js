import { nextTick } from 'vue';
import { getInstanceSlots } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { duoChatGlobalState } from 'ee/ai/state';
import DuoAgenticChatStateManager from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager.vue';
import NoBillingForbiddenEmptyState from 'ee/ai/duo_agentic_chat/components/no_billing_forbidden_empty_state.vue';
import { WorkflowUtils } from 'ee/ai/duo_agentic_chat/utils/workflow_utils';
import { ChatMessageUtils } from 'ee/ai/shared/utils/chat_message_utils';
import { runMessageTransformers } from 'ee/ai/duo_agentic_chat/transformers/index';
import * as WorkflowSocketUtils from 'ee/ai/duo_agentic_chat/websocket/workflow_utils';
import {
  loadThreadSnapshot,
  clearThreadSnapshot,
} from 'ee/ai/duo_agentic_chat/utils/chat_thread_snapshot';
import { initDuoAgenticChatEventHub } from 'ee/ai/duo_agentic_chat/events/event_hub';
import { getSessionStorageValue } from '~/lib/utils/local_storage';
import { DUO_WORKFLOW_STATUS_RUNNING, DUO_WORKFLOW_NEW_CHAT_DEFINITION } from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import {
  MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE,
  MOCK_FETCHED_FOUNDATIONAL_AGENT,
} from '../mock_data';
import {
  useStateManagerSetup,
  MOCK_WORKFLOW_ID,
  MOCK_WORKFLOW_EVENTS_RESPONSE,
  MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE,
  MOCK_WORKFLOW_EVENTS_EMPTY_RESPONSE,
  MOCK_WORKFLOW_EVENTS_RESPONSE_WITH_FOUNDATIONAL_AGENT,
  MOCK_TRANSFORMED_MESSAGES,
  MOCK_UTILS_SETUP,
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
    workflowEventsQueryMock,
    creditsAvailableQueryMock,
    findDuoChat,
    snapshotMessages,
    threadSnapshotWithMessages,
    threadSnapshotEmpty,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper, store } = state);
  });

  describe('with duo_chat_lazy_load_messages', () => {
    const node = (id) => ({
      __typename: 'DuoMessage',
      content: id,
      messageType: 'agent',
      messageSubType: null,
      status: null,
      toolInfo: null,
      timestamp: null,
      correlationId: null,
      messageId: id,
      role: 'assistant',
      threadTs: null,
      parentTs: null,
      alternativeCount: 0,
      additionalContext: [],
    });
    const pageResponse = (ids, pageInfo) => {
      const [workflow] = MOCK_WORKFLOW_EVENTS_RESPONSE.duoWorkflowWorkflows.nodes;
      const { duoMessages, ...checkpoint } = workflow.latestCheckpoint;

      return {
        duoWorkflowWorkflows: {
          nodes: [
            {
              ...workflow,
              latestCheckpoint: {
                ...checkpoint,
                messages: {
                  __typename: 'DuoMessageConnection',
                  nodes: ids.map((id) => node(id)),
                  pageInfo: { __typename: 'PageInfo', ...pageInfo },
                },
              },
            },
          ],
        },
      };
    };
    const newestPage = pageResponse(['m3', 'm4'], {
      startCursor: 'cursor-3',
      hasPreviousPage: true,
    });
    const olderPage = pageResponse(['m1', 'm2'], {
      startCursor: 'cursor-1',
      hasPreviousPage: false,
    });

    beforeEach(() => {
      workflowEventsQueryMock.mockImplementation(({ before }) =>
        Promise.resolve({ data: before ? olderPage : newestPage }),
      );
      WorkflowUtils.parseWorkflowData.mockImplementation(
        (data) => data.duoWorkflowWorkflows.nodes[0].latestCheckpoint,
      );
      ChatMessageUtils.normalizeDuoMessages.mockImplementation((list) =>
        list.map(({ messageId, content }) => ({ message_id: messageId, content })),
      );
      ChatMessageUtils.transformChatMessages.mockImplementation((list) =>
        list.map((msg) => ({
          ...msg,
          id: msg.message_id,
          requestId: msg.message_id,
          role: 'assistant',
          message_type: 'agent',
        })),
      );
      getSessionStorageValue.mockReturnValue({
        exists: true,
        value: { workflowId: MOCK_WORKFLOW_ID },
      });

      createComponent({ provide: { glFeatures: { duoChatLazyLoadMessages: true } } });
      return waitForPromises();
    });

    afterEach(() => {
      workflowStreamFactory
        .getWorkflowStream()
        .getStatus.mockReturnValue({ connected: false, bufferedCount: 0, workflowId: null });
    });

    it('reads only the newest page when the thread opens', () => {
      expect(workflowEventsQueryMock).toHaveBeenCalledWith(
        expect.objectContaining({ paged: true, before: null }),
      );
      expect(findDuoChat().props('hasOlderMessages')).toBe(true);
    });

    it('prepends the older page when the view asks for it', async () => {
      findDuoChat().vm.$emit('load-older-messages');
      await waitForPromises();

      expect(workflowEventsQueryMock).toHaveBeenLastCalledWith(
        expect.objectContaining({ paged: true, before: 'cursor-3' }),
      );
      const [, prepended] = actionSpies.setMessages.mock.calls.at(-1);
      expect(prepended.map(({ id }) => id)).toEqual(['m1', 'm2', 'm3', 'm4']);
      expect(findDuoChat().props('hasOlderMessages')).toBe(false);
      expect(findDuoChat().props('isLoadingOlderMessages')).toBe(false);
    });

    it('drops an older page that lands after the user switched threads', async () => {
      findDuoChat().vm.$emit('load-older-messages');
      wrapper.vm.clearActiveWorkflow();
      await waitForPromises();

      expect(actionSpies.setMessages).toHaveBeenLastCalledWith(expect.anything(), []);
    });

    it('drops an older page that lands after the panel closes while a reply streams', async () => {
      let resolvePage;
      workflowEventsQueryMock.mockImplementation(({ before }) =>
        before
          ? new Promise((resolve) => {
              resolvePage = () => resolve({ data: olderPage });
            })
          : Promise.resolve({ data: newestPage }),
      );
      findDuoChat().vm.$emit('load-older-messages');
      await waitForPromises();

      // This thread's reply is still streaming, so destroying keeps the transcript.
      workflowStreamFactory
        .getWorkflowStream()
        .getStatus.mockReturnValue({ connected: true, bufferedCount: 0, workflowId: '456' });
      wrapper.destroy();
      actionSpies.setMessages.mockClear();

      resolvePage();
      await waitForPromises();

      expect(actionSpies.setMessages).not.toHaveBeenCalled();
    });

    it('keeps the cursor when a page fails, so the next request retries it', async () => {
      workflowEventsQueryMock.mockImplementation(({ before }) =>
        before ? Promise.reject(new Error('page failed')) : Promise.resolve({ data: newestPage }),
      );
      findDuoChat().vm.$emit('load-older-messages');
      await waitForPromises();

      expect(findDuoChat().props('hasOlderMessages')).toBe(true);
      expect(findDuoChat().props('isLoadingOlderMessages')).toBe(false);

      workflowEventsQueryMock.mockImplementation(({ before }) =>
        Promise.resolve({ data: before ? olderPage : newestPage }),
      );
      findDuoChat().vm.$emit('load-older-messages');
      await waitForPromises();

      const [, prepended] = actionSpies.setMessages.mock.calls.at(-1);
      expect(prepended.map(({ id }) => id)).toEqual(['m1', 'm2', 'm3', 'm4']);
    });

    it('asks for one older page at a time', async () => {
      findDuoChat().vm.$emit('load-older-messages');
      findDuoChat().vm.$emit('load-older-messages');
      await waitForPromises();

      const pageRequests = workflowEventsQueryMock.mock.calls.filter(([{ before }]) => before);
      expect(pageRequests).toHaveLength(1);
    });
  });

  describe('Chat snapshot caching', () => {
    beforeEach(() => {
      MOCK_UTILS_SETUP();
      jest.clearAllMocks();
    });

    describe('hydrateActiveWorkflow', () => {
      describe('when cached messages exist', () => {
        beforeEach(() => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });
          createComponent();
        });

        it('loads cached messages once the workflow status is confirmed active', async () => {
          await waitForPromises();
          expect(loadThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
          expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), snapshotMessages);
        });

        it('updates with fresh messages from API after cache is loaded', async () => {
          await waitForPromises();

          // First call: cached messages
          expect(actionSpies.setMessages).toHaveBeenNthCalledWith(
            1,
            expect.anything(),
            snapshotMessages,
          );

          // Second call: fresh messages from API
          expect(actionSpies.setMessages).toHaveBeenNthCalledWith(
            2,
            expect.anything(),
            MOCK_TRANSFORMED_MESSAGES,
          );
        });
      });

      // The cached messages are painted before the checkpoint query says whether the
      // thread is still active, and the credits query resolves inside that window and
      // would otherwise re-enable the input on an archived thread.
      describe('while a cached snapshot is painted and the workflow is unconfirmed', () => {
        let resolveCheckpoint;

        beforeEach(async () => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          workflowEventsQueryMock.mockReturnValue(
            new Promise((resolve) => {
              resolveCheckpoint = resolve;
            }),
          );

          createComponent();
          await waitForPromises();
        });

        // Settles the hydration the examples deliberately leave in flight, so a
        // component stuck mid-hydration does not resume during a later example.
        afterEach(async () => {
          resolveCheckpoint({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });
          await waitForPromises();
        });

        it('paints the cached messages', () => {
          expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), snapshotMessages);
        });

        it('locks the prompt', () => {
          expect(findDuoChat().props('isChatAvailable')).toBe(false);
        });

        it('does not explain the lock, which is transient', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: true });
          expect(findDuoChat().props('error')).toBe('');
        });

        it('unlocks the prompt once the workflow comes back active', async () => {
          resolveCheckpoint({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });
          await waitForPromises();

          expect(findDuoChat().props('isChatAvailable')).toBe(true);
        });

        it('leaves the prompt locked when the workflow comes back archived', async () => {
          resolveCheckpoint({ data: MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE });
          await waitForPromises();

          expect(findDuoChat().props('chatState')).toMatchObject({
            isEnabled: false,
            reason: expect.stringContaining('archived'),
          });
        });
      });

      describe('when no cached messages exist', () => {
        beforeEach(() => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotEmpty);

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          createComponent();
        });

        it('does not set messages from cache', async () => {
          await waitForPromises();

          expect(loadThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
          // Only called once with API data, not with cache
          expect(actionSpies.setMessages).toHaveBeenCalledTimes(1);
          expect(actionSpies.setMessages).toHaveBeenCalledWith(
            expect.anything(),
            MOCK_TRANSFORMED_MESSAGES,
          );
        });

        it('still fetches messages from API', async () => {
          await waitForPromises();
          expect(workflowEventsQueryMock).toHaveBeenCalled();
        });
      });

      describe('when the snapshot continues past the reloaded checkpoint', () => {
        const checkpointMessages = [
          { role: 'user', content: 'Question', message_id: 'm1', requestId: 'r1' },
          { role: 'assistant', content: 'Persisted answer', message_id: 'm2', requestId: 'r2' },
        ];
        const streamedTailMessage = {
          role: 'assistant',
          content: 'Streamed answer the checkpoint has not persisted yet',
          message_id: 'm3',
          requestId: 'r3',
        };

        beforeEach(() => {
          loadThreadSnapshot.mockReturnValue({
            v: 1,
            convoId: '456',
            messages: [...checkpointMessages, streamedTailMessage],
          });
          ChatMessageUtils.transformChatMessages.mockReturnValue(checkpointMessages);

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });
          createComponent();
        });

        it('keeps the streamed tail instead of dropping it for the checkpoint', async () => {
          await waitForPromises();

          expect(findDuoChat().props('messages')).toEqual([
            ...checkpointMessages,
            streamedTailMessage,
          ]);
        });
      });

      describe('when the reloaded workflow has failed', () => {
        beforeEach(() => {
          WorkflowUtils.parseWorkflowData.mockReturnValue({
            workflowGoal: '',
            workflowStatus: 'FAILED',
            errors: null,
            duoMessages: [],
          });

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });
          createComponent();
        });

        it('shows the incomplete-response error banner', async () => {
          await waitForPromises();

          expect(findDuoChat().props('error')).toBe(
            "GitLab Duo couldn't complete this response. Recent messages might be missing or incomplete. Try sending your message again.",
          );
        });
      });

      describe('when active workflow thread is archived', () => {
        beforeEach(async () => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          workflowEventsQueryMock.mockResolvedValue({
            data: MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE,
          });

          createComponent();
          await waitForPromises();
        });

        it('shows archived empty state instead of loading thread', () => {
          const duoChat = findDuoChat();
          const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

          expect(customEmptyState).toBeDefined();
        });

        it('disables chat input', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({
            isEnabled: false,
            reason: expect.stringContaining('archived'),
          });
        });

        it('does not display the thread messages', () => {
          expect(findDuoChat().props('messages')).toEqual([]);
        });

        it('clears the stored snapshot so a stale cache is not painted later', () => {
          expect(clearThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
        });
      });

      describe('when the persisted workflow no longer exists', () => {
        beforeEach(async () => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          workflowEventsQueryMock.mockResolvedValue({
            data: MOCK_WORKFLOW_EVENTS_EMPTY_RESPONSE,
          });

          createComponent();
          await waitForPromises();
        });

        it('clears the stored snapshot', () => {
          expect(clearThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
        });

        it('surfaces the deleted-chat error', () => {
          expect(wrapper.vm.showErrorBannerMessage).toBe('This chat was deleted.');
        });
      });

      describe('when server reports credits exhausted', () => {
        beforeEach(async () => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotEmpty);

          creditsAvailableQueryMock.mockResolvedValue({
            data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
          });

          ChatMessageUtils.transformChatMessages.mockReturnValue([]);
          WorkflowUtils.parseWorkflowData.mockReturnValue({
            checkpoint: { channel_values: { ui_chat_log: [] } },
          });

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          createComponent();

          await waitForPromises();
        });

        it('disables chat due to credit exhaustion', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({
            isEnabled: false,
            reason: '',
          });
        });

        it('resets loading, waiting, and processing state', async () => {
          wrapper.vm.isLoading = true;
          wrapper.vm.isWaitingOnPrompt = true;
          wrapper.vm.isProcessingMessage = true;

          wrapper.vm.setOutOfCredits();
          await nextTick();

          expect(wrapper.vm.isLoading).toBe(false);
          expect(wrapper.vm.isWaitingOnPrompt).toBe(false);
          expect(wrapper.vm.isProcessingMessage).toBe(false);
        });
      });

      describe('when server reports billing forbidden', () => {
        beforeEach(async () => {
          loadThreadSnapshot.mockReturnValue(threadSnapshotEmpty);

          creditsAvailableQueryMock.mockResolvedValue({
            data: {
              gitlabCreditsAvailable: false,
              gitlabCreditsUnavailableReason: 'USAGE_BILLING_FORBIDDEN',
            },
          });

          ChatMessageUtils.transformChatMessages.mockReturnValue([]);
          WorkflowUtils.parseWorkflowData.mockReturnValue({
            checkpoint: { channel_values: { ui_chat_log: [] } },
          });

          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          duoChatGlobalState.isAgenticChatShown = true;

          createComponent();

          await waitForPromises();
        });

        it('disables chat with billing forbidden message', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({
            isEnabled: false,
            reason: expect.stringContaining('contact your administrator'),
          });
        });

        it('does not offer classic Chat when it is not available', () => {
          expect(
            wrapper.findComponent(NoBillingForbiddenEmptyState).props('isClassicAvailable'),
          ).toBe(false);
        });

        describe('when classic Chat is available', () => {
          beforeEach(async () => {
            createComponent({
              provide: {
                chatConfiguration: {
                  title: 'GitLab Duo Agentic Chat',
                  defaultProps: {
                    defaultNamespaceSelected: true,
                    isClassicAvailable: true,
                  },
                },
              },
            });

            await waitForPromises();
          });

          it('offers classic Chat in the billing forbidden empty state', () => {
            expect(
              wrapper.findComponent(NoBillingForbiddenEmptyState).props('isClassicAvailable'),
            ).toBe(true);
          });

          it('switches to classic Chat when the empty state emits return-to-classic', async () => {
            wrapper.findComponent(NoBillingForbiddenEmptyState).vm.$emit('return-to-classic');
            await nextTick();

            expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
          });
        });
      });
    });

    describe('when workflow definition is agentic_chat/v1', () => {
      let onNewChatSpy;

      beforeEach(async () => {
        onNewChatSpy = jest.spyOn(DuoAgenticChatStateManager.methods, 'onNewChat');

        workflowEventsQueryMock.mockResolvedValue({
          data: {
            duoWorkflowWorkflows: {
              nodes: [
                {
                  id: 'workflow-1',
                  status: 'completed',
                  title: null,
                  aiCatalogItemVersionId: null,
                  workflowDefinition: DUO_WORKFLOW_NEW_CHAT_DEFINITION,
                  archived: false,
                  stalled: false,
                  webSearchEnabled: false,
                  fileAttachmentsAllowed: false,
                  latestCheckpoint: {
                    workflowGoal: '',
                    workflowStatus: 'completed',
                    errors: null,
                    duoMessages: [],
                  },
                },
              ],
            },
          },
        });

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent();
        await waitForPromises();
      });

      it('calls onNewChat instead of loading the thread', () => {
        expect(onNewChatSpy).toHaveBeenCalled();
      });
    });

    describe('setCurrentAgent action', () => {
      beforeEach(() => {
        actionSpies.setCurrentAgent.mockClear();
      });

      it('calls setCurrentAgent with catalog agent after loading thread', async () => {
        const mockCatalogAgent = {
          id: 'Agent 5',
          name: 'My Custom Agent',
          description: 'This is my custom agent',
          itemType: 'AGENT',
          foundational: false,
          latestVersion: { id: 'AgentVersion 5', versionName: '1.0.0' },
          pinnedItemVersionId: 'AgentVersion 5',
          pinnedItemVersion: { id: 'AgentVersion 5', versionName: '1.0.0' },
        };

        workflowEventsQueryMock.mockResolvedValue({
          data: {
            duoWorkflowWorkflows: {
              nodes: [
                {
                  id: 'workflow-1',
                  status: 'completed',
                  title: null,
                  aiCatalogItemVersionId: 'AgentVersion 5',
                  workflowDefinition: null,
                  archived: false,
                  stalled: false,
                  webSearchEnabled: false,
                  fileAttachmentsAllowed: false,
                  latestCheckpoint: null,
                },
              ],
            },
          },
        });

        ChatMessageUtils.transformChatMessages.mockReturnValue([]);
        WorkflowUtils.parseWorkflowData.mockReturnValue({
          workflowGoal: '',
          workflowStatus: 'completed',
          errors: null,
          duoMessages: [],
        });

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent({
          data: {
            catalogAgents: [mockCatalogAgent],
          },
        });

        await waitForPromises();

        expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(
          expect.anything(),
          mockCatalogAgent,
        );
      });

      it('calls setCurrentAgent with foundational agent after loading thread', async () => {
        workflowEventsQueryMock.mockResolvedValue({
          data: MOCK_WORKFLOW_EVENTS_RESPONSE_WITH_FOUNDATIONAL_AGENT,
        });

        ChatMessageUtils.transformChatMessages.mockReturnValue([]);
        WorkflowUtils.parseWorkflowData.mockReturnValue({
          checkpoint: { channel_values: { ui_chat_log: [] } },
          workflowStatus: 'completed',
        });

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent();

        await waitForPromises();

        expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            referenceWithVersion: MOCK_FETCHED_FOUNDATIONAL_AGENT.referenceWithVersion,
          }),
        );
      });

      it('calls setCurrentAgent(null) when no agent is associated with thread', async () => {
        workflowEventsQueryMock.mockResolvedValue({
          data: {
            duoWorkflowWorkflows: {
              nodes: [
                {
                  id: 'workflow-1',
                  status: 'completed',
                  title: null,
                  aiCatalogItemVersionId: '',
                  workflowDefinition: null,
                  archived: false,
                  stalled: false,
                  webSearchEnabled: false,
                  fileAttachmentsAllowed: false,
                  latestCheckpoint: null,
                },
              ],
            },
          },
        });

        ChatMessageUtils.transformChatMessages.mockReturnValue([]);
        WorkflowUtils.parseWorkflowData.mockReturnValue({
          workflowGoal: '',
          workflowStatus: 'completed',
          errors: null,
          duoMessages: [],
        });

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent();

        await waitForPromises();

        expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(expect.anything(), null);
      });
    });

    describe('reconnection with custom agent', () => {
      const MOCK_CUSTOM_AGENT_VERSION_ID = 'AgentVersion 5';

      afterEach(() => {
        workflowStreamFactory
          .getWorkflowStream()
          .getStatus.mockReturnValue({ connected: false, bufferedCount: 0, workflowId: null });
      });

      beforeEach(() => {
        actionSpies.setCurrentAgent.mockClear();

        workflowEventsQueryMock.mockResolvedValue({
          data: {
            duoWorkflowWorkflows: {
              nodes: [
                {
                  id: 'workflow-1',
                  status: 'running',
                  title: null,
                  aiCatalogItemVersionId: MOCK_CUSTOM_AGENT_VERSION_ID,
                  workflowDefinition: null,
                  archived: false,
                  stalled: false,
                  webSearchEnabled: false,
                  fileAttachmentsAllowed: false,
                  latestCheckpoint: {
                    workflowGoal: '',
                    workflowStatus: DUO_WORKFLOW_STATUS_RUNNING,
                    errors: null,
                    duoMessages: [],
                  },
                },
              ],
            },
          },
        });

        ChatMessageUtils.transformChatMessages.mockReturnValue([]);
        WorkflowUtils.parseWorkflowData.mockReturnValue({
          workflowGoal: '',
          workflowStatus: DUO_WORKFLOW_STATUS_RUNNING,
          errors: null,
          duoMessages: [],
        });
      });

      it('reconnects to a running custom agent workflow', async () => {
        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent({
          data: {
            catalogAgents: [
              {
                id: 'Agent 5',
                name: 'My Custom Agent',
                pinnedItemVersionId: MOCK_CUSTOM_AGENT_VERSION_ID,
              },
            ],
          },
        });

        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('sets aiCatalogItemVersionId before calling startWorkflow on reconnect', async () => {
        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent({
          data: {
            catalogAgents: [
              {
                id: 'Agent 5',
                name: 'My Custom Agent',
                pinnedItemVersionId: MOCK_CUSTOM_AGENT_VERSION_ID,
              },
            ],
          },
        });

        await waitForPromises();

        expect(wrapper.vm.aiCatalogItemVersionId).toBe(MOCK_CUSTOM_AGENT_VERSION_ID);
        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalled();
      });

      describe.each([
        ['is streaming', true],
        // Mid-reconnect the socket is gone but the turn is not, and
        // reconnecting here would cancel the pending retry and stop it.
        ['is mid-reconnect', false],
      ])('when another thread %s', (_, connected) => {
        beforeEach(async () => {
          workflowStreamFactory.getWorkflowStream().getStatus.mockReturnValue({
            connected,
            bufferedCount: 0,
            workflowId: '999',
          });
          getSessionStorageValue.mockReturnValue({
            exists: true,
            value: { workflowId: MOCK_WORKFLOW_ID },
          });

          createComponent();
          await waitForPromises();
        });

        it('does not reconnect, so that thread turn is not stopped', () => {
          expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
          expect(workflowStreamFactory.getWorkflowStream().disconnect).not.toHaveBeenCalled();
        });
      });

      it('does not reconnect when workflow status is not RUNNING', async () => {
        WorkflowUtils.parseWorkflowData.mockReturnValue({
          checkpoint: { channel_values: { ui_chat_log: [] } },
          workflowStatus: 'completed',
        });

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent({
          data: {
            catalogAgents: [
              {
                id: 'Agent 5',
                name: 'My Custom Agent',
                pinnedItemVersionId: MOCK_CUSTOM_AGENT_VERSION_ID,
              },
            ],
          },
        });

        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });

      it('does not reconnect when the stream already carries this thread turn', async () => {
        workflowStreamFactory
          .getWorkflowStream()
          .getStatus.mockReturnValue({ connected: true, bufferedCount: 0, workflowId: '456' });

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent({
          data: {
            catalogAgents: [
              {
                id: 'Agent 5',
                name: 'My Custom Agent',
                pinnedItemVersionId: MOCK_CUSTOM_AGENT_VERSION_ID,
              },
            ],
          },
        });

        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).not.toHaveBeenCalled();
      });
    });

    describe('connectToStream (isNewChat-driven init, additive stream adoption)', () => {
      const getStream = () => workflowStreamFactory.getWorkflowStream();

      afterEach(() => {
        getStream().getStatus.mockReturnValue({
          connected: false,
          bufferedCount: 0,
          workflowId: null,
        });
        getStream().disconnect.mockReset();
      });

      describe('opening a thread while its own reply is already streaming', () => {
        let hydrateActiveWorkflowSpy;

        beforeEach(async () => {
          // The stream reports the iid of MOCK_WORKFLOW_ID, so it is adoptable.
          getStream().getStatus.mockReturnValue({
            connected: true,
            bufferedCount: 0,
            workflowId: '456',
          });
          hydrateActiveWorkflowSpy = jest
            .spyOn(DuoAgenticChatStateManager.methods, 'hydrateActiveWorkflow')
            .mockResolvedValue();
          initDuoAgenticChatEventHub.mockClear();

          createComponent({
            data: { workflowId: MOCK_WORKFLOW_ID },
            initialState: {
              messages: [
                { message_id: 'm1', role: 'user' },
                { message_id: 'm2', role: 'assistant' },
              ],
            },
          });
          await waitForPromises();
        });

        it('still loads the thread, because init is unconditional', () => {
          expect(hydrateActiveWorkflowSpy).toHaveBeenCalled();
        });

        it('adopts the live reply on top by waiting on the prompt', () => {
          expect(wrapper.vm.isWaitingOnPrompt).toBe(true);
        });

        it('anchors the dedup marker to the last loaded message so chunks are not duplicated', () => {
          expect(wrapper.vm.lastProcessedMessageId).toBe('m2');
        });

        // The hub replays the surviving buffer too, so without the same anchor
        // every tool event of the turn so far would be tracked a second time.
        it('binds the tool event hub from the same marker', () => {
          expect(initDuoAgenticChatEventHub).toHaveBeenCalledWith(getStream(), {
            lastProcessedMessageId: 'm2',
          });
        });
      });

      describe('opening a thread while another thread reply is streaming', () => {
        let hydrateActiveWorkflowSpy;

        beforeEach(async () => {
          // The socket belongs to a different workflow than MOCK_WORKFLOW_ID.
          getStream().getStatus.mockReturnValue({
            connected: true,
            bufferedCount: 0,
            workflowId: '999',
          });
          getStream().disconnect.mockClear();
          getStream().subscribe.mockClear();
          hydrateActiveWorkflowSpy = jest
            .spyOn(DuoAgenticChatStateManager.methods, 'hydrateActiveWorkflow')
            .mockResolvedValue();

          createComponent({
            data: { workflowId: MOCK_WORKFLOW_ID },
            initialState: {
              messages: [{ message_id: 'm1', role: 'user' }],
            },
          });
          await waitForPromises();
        });

        it('hydrates the thread instead of adopting the foreign reply', () => {
          expect(hydrateActiveWorkflowSpy).toHaveBeenCalled();
          expect(wrapper.vm.isWaitingOnPrompt).toBe(false);
        });

        it('leaves the foreign stream connected so its turn keeps running', () => {
          expect(getStream().disconnect).not.toHaveBeenCalled();
        });

        it('does not subscribe, so foreign checkpoints cannot reach this transcript', () => {
          expect(getStream().subscribe).not.toHaveBeenCalled();
        });
      });

      // `connected` was the old gate, and it reads false for the few seconds
      // between a retryable close and its reconnect -- long enough for the user
      // to open another thread and have the reconnect splice into it.
      describe('opening a thread while another thread stream is mid-reconnect', () => {
        beforeEach(async () => {
          getStream().getStatus.mockReturnValue({
            connected: false,
            bufferedCount: 0,
            workflowId: '999',
          });
          getStream().subscribe.mockClear();
          initDuoAgenticChatEventHub.mockClear();
          jest
            .spyOn(DuoAgenticChatStateManager.methods, 'hydrateActiveWorkflow')
            .mockResolvedValue();

          createComponent({ data: { workflowId: MOCK_WORKFLOW_ID } });
          await waitForPromises();
        });

        it('does not subscribe, so the reconnect cannot reach this transcript', () => {
          expect(getStream().subscribe).not.toHaveBeenCalled();
        });

        it('does not bind the tool event hub to the other thread buffer', () => {
          expect(initDuoAgenticChatEventHub).not.toHaveBeenCalled();
        });
      });

      describe('opening a thread with no reply streaming', () => {
        beforeEach(async () => {
          getStream().getStatus.mockReturnValue({
            connected: false,
            bufferedCount: 0,
            workflowId: null,
          });
          jest
            .spyOn(DuoAgenticChatStateManager.methods, 'hydrateActiveWorkflow')
            .mockResolvedValue();

          createComponent({ data: { workflowId: MOCK_WORKFLOW_ID } });
          await waitForPromises();
        });

        it('does not show a phantom waiting state', () => {
          expect(wrapper.vm.isWaitingOnPrompt).toBe(false);
        });
      });

      describe('binding the tool event hub when mounted as a new chat', () => {
        // The event hub replays the stream buffer to every new subscriber, so
        // binding it here would re-fire the previous thread tool events.
        it('does not bind it to a previous thread still streaming', async () => {
          getStream().getStatus.mockReturnValue({
            connected: true,
            bufferedCount: 0,
            workflowId: '999',
          });
          initDuoAgenticChatEventHub.mockClear();

          createComponent({ isNewChat: true });
          await waitForPromises();

          expect(initDuoAgenticChatEventHub).not.toHaveBeenCalled();
        });
      });

      describe('mounting as a new chat while a previous reply is still streaming', () => {
        let onNewChatSpy;
        let hydrateActiveWorkflowSpy;

        beforeEach(async () => {
          getStream().getStatus.mockReturnValue({
            connected: true,
            bufferedCount: 0,
            workflowId: '999',
          });
          getStream().disconnect.mockClear();

          onNewChatSpy = jest.spyOn(DuoAgenticChatStateManager.methods, 'onNewChat');
          hydrateActiveWorkflowSpy = jest.spyOn(
            DuoAgenticChatStateManager.methods,
            'hydrateActiveWorkflow',
          );

          createComponent({ isNewChat: true });
          await waitForPromises();
        });

        it('starts a blank chat and does not hydrate', () => {
          expect(onNewChatSpy).toHaveBeenCalled();
          expect(hydrateActiveWorkflowSpy).not.toHaveBeenCalled();
        });

        it('does not adopt the previous thread reply', () => {
          expect(wrapper.vm.isWaitingOnPrompt).toBe(false);
        });

        it('leaves the previous reply socket open instead of stopping the turn', () => {
          expect(getStream().disconnect).not.toHaveBeenCalled();
        });
      });
    });

    describe('messages watcher', () => {
      it('has debounced watcher for messages', () => {
        createComponent();

        // Verify the watcher exists by checking component options
        const watchers = wrapper.vm.$options.watch;
        expect(watchers.messages).toBeDefined();
        expect(watchers.messages.deep).toBe(true);
      });
    });

    describe('default agent avatar on initial load', () => {
      it('passes the default foundational agent id and avatar to the chat view when no agent is selected', async () => {
        createComponent();
        await waitForPromises();

        const { id, avatarUrl } =
          MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE.data.aiFoundationalChatAgents.nodes[0];

        expect(findDuoChat().props('agentId')).toBe(id);
        expect(findDuoChat().props('agentAvatarUrl')).toBe(avatarUrl);
      });
    });

    describe('transformedMessages', () => {
      it('passes the transformer pipeline output to duo-agentic-chat-view', async () => {
        const rawMessages = [{ content: 'hello', role: 'user', requestId: 'r1' }];
        const transformedOutput = [
          { content: 'hello (transformed)', role: 'user', requestId: 'r1' },
        ];
        runMessageTransformers.mockReturnValue(transformedOutput);

        createComponent();
        await store.dispatch('setMessages', rawMessages);
        await nextTick();

        expect(runMessageTransformers).toHaveBeenCalledWith(rawMessages, expect.any(Array));
        expect(findDuoChat().props('messages')).toEqual(transformedOutput);
      });

      // The substitution itself is covered by the transformer's own spec. What matters
      // here is that the view gets it while `transformedMessages` stays unsubstituted,
      // since that is what the fork-point lookups read.
      it("hands the view the selected alternative's user message", async () => {
        const olderUser = { id: 'user-old', role: 'user', content: 'Same question' };
        const transformedOutput = [
          { id: 'user-new', role: 'user', content: 'Same question' },
          {
            id: 'assistant-1',
            role: 'assistant',
            content: 'A response',
            alternatives: [{ user_message: olderUser, agent_responses: [] }],
          },
        ];
        runMessageTransformers.mockReturnValue(transformedOutput);

        createComponent();
        await store.dispatch('setMessages', [{ content: 'Same question', role: 'user' }]);
        findDuoChat().vm.$emit('select-alternative', { messageId: 'assistant-1', index: 1 });
        await nextTick();

        expect(findDuoChat().props('messages')).toEqual([olderUser, transformedOutput[1]]);
        expect(wrapper.vm.transformedMessages).toEqual(transformedOutput);
      });
    });

    describe('integration scenarios', () => {
      it('loads cached messages on mount when available', async () => {
        loadThreadSnapshot.mockReturnValue(threadSnapshotWithMessages);

        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });

        createComponent();
        await waitForPromises();

        // Cache was loaded
        expect(loadThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
        // Messages were set from cache
        expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), snapshotMessages);
      });

      it('does not clear cache when starting new conversation', () => {
        createComponent();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        wrapper.vm.onNewChat();

        // Cache was cleared for the workflow
        expect(clearThreadSnapshot).not.toHaveBeenCalled();
        // Messages were reset
        expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), []);
      });
    });
  });
});
