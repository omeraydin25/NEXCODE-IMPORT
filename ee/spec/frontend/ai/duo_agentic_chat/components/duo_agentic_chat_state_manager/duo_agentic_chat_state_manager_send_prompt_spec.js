import { nextTick } from 'vue';
import { captureExceptionForDuoChat } from 'ee/ai/duo_agentic_chat/observability/sentry_utils';
import { getInstanceSlots } from 'helpers/vue_test_utils_helper';
import Api from 'ee/api';
import waitForPromises from 'helpers/wait_for_promises';
import { SystemContextManager } from 'ee/ai/duo_agentic_chat/context/system_context_manager';
import * as WorkflowSocketUtils from 'ee/ai/duo_agentic_chat/websocket/workflow_utils';
import { getSessionStorageValue } from '~/lib/utils/local_storage';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import {
  GENIE_CHAT_RESET_MESSAGE,
  GENIE_CHAT_CLEAR_MESSAGE,
  GENIE_CHAT_NEW_MESSAGE,
  DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
  DUO_AGENTIC_CHAT_PENDING_USER_MESSAGE_ID,
} from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { CHAT_TRACKING_EVENT } from 'ee/ai/duo_agentic_chat/constants';
import { EventsTracker } from 'ee/ai/duo_agentic_chat/observability/events_tracker';
import {
  MOCK_GITLAB_DEFAULT_MODEL_ITEM,
  MOCK_FETCHED_FOUNDATIONAL_AGENT,
  DUO_CHAT_AGENT_MOCK,
  DUO_FOUNDATIONAL_AGENT_MOCK,
} from '../mock_data';
import {
  useStateManagerSetup,
  MOCK_PROJECT_ID,
  MOCK_NAMESPACE_ID,
  MOCK_RESOURCE_ID,
  MOCK_WORKFLOW_ID,
  MOCK_USER_MESSAGE,
  MOCK_WORKFLOW_EVENTS_RESPONSE,
  MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE,
  MOCK_TRANSFORMED_MESSAGES,
  orbitContextEnvelope,
  expectedAdditionalContext,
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
    startChat,
    setContext,
    actionSpies,
    createWorkflowMutationMock,
    workflowEventsQueryMock,
    findDuoChat,
    findPromptInputActions,
    findChatLoadingState,
    triggerStreamEvent,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper } = state);
  });

  describe('events handling', () => {
    beforeEach(() => {
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });
    });

    describe('@send-chat-prompt', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      it.each([GENIE_CHAT_NEW_MESSAGE, GENIE_CHAT_RESET_MESSAGE, GENIE_CHAT_CLEAR_MESSAGE])(
        'resets chat state when "%s" command is sent',
        async (command) => {
          createComponent();
          wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: command }));
          await nextTick();

          expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), []);
          expect(findChatLoadingState().exists()).toBe(false);
          expect(findDuoChat().props('isLoading')).toBe(false);
        },
      );

      describe('a flow command in the prompt', () => {
        const SCAN = {
          value: '/flow:security-scan',
          label: 'Security Scan',
          startOnly: true,
          consumerId: 42,
        };

        const send = async (text, slashCommands = [SCAN]) => {
          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text, slashCommands }));
          await waitForPromises();
        };

        const sentContext = () =>
          WorkflowSocketUtils.buildStartRequest.mock.calls.at(-1)[0].additionalContext;

        it('asks the service to start the flow, alongside the usual context', async () => {
          await send('/flow:security-scan check the auth module');

          expect(sentContext()).toEqual([
            ...expectedAdditionalContext,
            expect.objectContaining({ category: 'duo_chat_command' }),
          ]);
        });

        it('sends nothing extra for a prompt that invokes no command', async () => {
          await send('what does this project do?', []);

          expect(sentContext()).toEqual(expectedAdditionalContext);
        });
      });

      describe('slash command tracking', () => {
        const NEW_CHAT = { value: GENIE_CHAT_NEW_MESSAGE, startOnly: true };

        const send = async (prompt) => {
          createComponent();
          findDuoChat().vm.$emit('send-chat-prompt', prompt);
          await waitForPromises();
        };

        it('tracks the command a prompt invoked', async () => {
          await send(
            createUserPrompt({
              text: '/goal keep the pipeline green',
              goalFlow: { consumerId: 42, goal: 'keep the pipeline green' },
            }),
          );

          expect(EventsTracker.trackSlashCommand).toHaveBeenCalledTimes(1);
          expect(EventsTracker.trackSlashCommand).toHaveBeenCalledWith({ commandName: '/goal' });
        });

        // Tracked ahead of the new-chat branch, which returns before a turn is sent.
        it('tracks a new-chat command, which never reaches the flow service', async () => {
          await send(createUserPrompt({ text: GENIE_CHAT_NEW_MESSAGE, slashCommands: [NEW_CHAT] }));

          expect(EventsTracker.trackSlashCommand).toHaveBeenCalledWith({
            commandName: GENIE_CHAT_NEW_MESSAGE,
          });
        });

        it('tracks nothing for a prompt that invokes no command', async () => {
          await send(createUserPrompt({ text: 'what does this project do?' }));

          expect(EventsTracker.trackSlashCommand).not.toHaveBeenCalled();
        });
      });

      it.each([GENIE_CHAT_NEW_MESSAGE, GENIE_CHAT_RESET_MESSAGE, GENIE_CHAT_CLEAR_MESSAGE])(
        'stops this thread own turn when "%s" is sent, rather than orphaning it',
        async (command) => {
          const stream = workflowStreamFactory.getWorkflowStream();
          stream.getStatus.mockReturnValue({
            connected: true,
            bufferedCount: 0,
            workflowId: '456',
          });
          createComponent();
          wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
          stream.disconnect.mockClear();

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: command }));
          await nextTick();

          expect(stream.disconnect).toHaveBeenCalled();

          stream.getStatus.mockReturnValue({
            connected: false,
            bufferedCount: 0,
            workflowId: null,
          });
        },
      );

      it('leaves another thread turn running when a new-chat command is sent', async () => {
        const stream = workflowStreamFactory.getWorkflowStream();
        stream.getStatus.mockReturnValue({ connected: true, bufferedCount: 0, workflowId: '999' });
        createComponent();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        stream.disconnect.mockClear();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: GENIE_CHAT_RESET_MESSAGE }),
        );
        await nextTick();

        expect(stream.disconnect).not.toHaveBeenCalled();

        stream.getStatus.mockReturnValue({ connected: false, bufferedCount: 0, workflowId: null });
      });

      it('creates a new workflow when sending a prompt for the first time with projectId', async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({
            projectId: MOCK_PROJECT_ID,
            goal: MOCK_USER_MESSAGE.content,
          }),
        );

        expect(WorkflowSocketUtils.buildWebsocketUrl).toHaveBeenCalledWith({
          rootNamespaceId: null,
          namespaceId: null,
          projectId: MOCK_PROJECT_ID,
          userModelSelectionEnabled: false,
          currentModel: MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          defaultModel: MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          aiCatalogItemVersionId: '',
          workflowDefinition: undefined,
          workflowId: '456',
        });

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalledWith(
          '/api/v4/ai/duo_workflows/ws',
          expect.any(Object),
        );

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith({
          workflowId: '456',
          workflowDefinition: undefined,
          userPrompt: createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          approval: {},
          additionalContext: expectedAdditionalContext,
          agentConfig: null,
          flowConfig: null,
          metadata: null,
          clientCapabilities: ['incremental_streaming', 'web_search'],
          orbitEnabled: false,
          resumeCheckpointTs: null,
        });

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            content: MOCK_USER_MESSAGE.content,
            role: 'user',
            requestId: DUO_AGENTIC_CHAT_PENDING_USER_MESSAGE_ID,
          }),
        );
      });

      it.each([true, false])(
        'creates the workflow with the web search preference the user selected (%s)',
        async (webSearchEnabled) => {
          findPromptInputActions().vm.$emit('update:web-search-enabled', webSearchEnabled);
          await waitForPromises();

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(createWorkflowMutationMock).toHaveBeenCalledWith(
            expect.objectContaining({ webSearchEnabled }),
          );
        },
      );

      it('includes orbit_context envelope with orbit_enabled: true when a foundational agent is selected and orbitEnabled is true', async () => {
        createComponent({
          data: { orbitEnabled: true, selectedFoundationalAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
          initialState: { currentAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
        });

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
          expect.objectContaining({
            additionalContext: expect.arrayContaining([
              {
                category: 'orbit_context',
                content: JSON.stringify({ orbit_enabled: true }),
                metadata: '{}',
              },
            ]),
          }),
        );
      });

      it('does not include orbit_context envelope when no foundational agent is selected', async () => {
        createComponent({ data: { orbitEnabled: true } });

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
        const { additionalContext } = call[0];

        expect(additionalContext.filter((c) => c.category === 'orbit_context')).toHaveLength(0);
      });

      it('replaces a caller-supplied orbit_context envelope with the authoritative value when a foundational agent is selected', async () => {
        createComponent({
          data: { orbitEnabled: true, selectedFoundationalAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
          initialState: { currentAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
        });
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        wrapper.vm.startWorkflow({
          userPrompt: createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          approval: {},
          additionalContext: [orbitContextEnvelope(false)],
        });
        await waitForPromises();

        const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
        const { additionalContext } = call[0];
        const orbitEnvelopes = additionalContext.filter((c) => c.category === 'orbit_context');

        expect(orbitEnvelopes).toHaveLength(1);
        expect(orbitEnvelopes[0].content).toBe(JSON.stringify({ orbit_enabled: true }));
      });

      it('includes the additional context of a chat.start command', async () => {
        const formContextEnvelope = {
          category: 'form_context',
          content: JSON.stringify({ form_id: 'ask-duo-pat' }),
          metadata: '{}',
        };
        startChat({
          agent: { name: DUO_FOUNDATIONAL_AGENT_MOCK.name },
          additionalContext: [formContextEnvelope],
        });
        await waitForPromises();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
        const { additionalContext } = call[0];

        expect(additionalContext).toEqual(expect.arrayContaining([formContextEnvelope]));
      });

      it('commandAdditionalContext takes precedence over caller-supplied envelopes with the same category', async () => {
        const sessionFormContext = {
          category: 'form_context',
          content: JSON.stringify({ form_id: 'session-form' }),
          metadata: '{}',
        };
        const perMessageFormContext = {
          category: 'form_context',
          content: JSON.stringify({ form_id: 'per-message-form' }),
          metadata: '{}',
        };
        // Per-message context is gathered from the system context providers on each send.
        jest
          .spyOn(SystemContextManager.prototype, 'getSystemContextItems')
          .mockResolvedValue([perMessageFormContext]);
        startChat({
          agent: { name: DUO_FOUNDATIONAL_AGENT_MOCK.name },
          additionalContext: [sessionFormContext],
        });
        await waitForPromises();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
        const { additionalContext } = call[0];
        const formEnvelopes = additionalContext.filter((c) => c.category === 'form_context');

        expect(formEnvelopes).toEqual([sessionFormContext]);
      });

      describe('attachments', () => {
        const attachment = {
          id: 'att-1',
          filename: 'diagram.png',
          mimeType: 'image/png',
          byteSize: 2048,
          data: 'aGVsbG8=',
          previewUrl: 'data:image/png;base64,aGVsbG8=',
        };

        const sendWithAttachments = async (attachments) => {
          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content, attachments }),
          );
          await waitForPromises();
        };

        it('sends one attachments envelope per file alongside the other context', async () => {
          await sendWithAttachments([attachment]);

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
          const envelopes = call[0].additionalContext.filter((c) => c.category === 'attachments');

          expect(envelopes).toEqual([
            {
              category: 'attachments',
              content: JSON.stringify({
                mime_type: 'image/png',
                data: 'aGVsbG8=',
                filename: 'diagram.png',
              }),
              metadata: '{}',
            },
          ]);
        });

        it('preserves the non-attachment context envelopes', async () => {
          await sendWithAttachments([attachment]);

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;

          expect(call[0].additionalContext).toEqual(
            expect.arrayContaining(expectedAdditionalContext),
          );
        });

        // ADD_MESSAGE spreads the echoed turn over the pending message, so `extras`
        // would be replaced wholesale, while `attachments` survives for the thumbnails.
        // The bytes went to the model; they have no business sitting in the store.
        it('pins the previews, not the bytes or extras, on the sent user message', async () => {
          await sendWithAttachments([attachment]);

          expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
            expect.anything(),
            expect.objectContaining({
              attachments: [
                {
                  id: 'att-1',
                  filename: 'diagram.png',
                  mimeType: 'image/png',
                  byteSize: 2048,
                  previewUrl: 'data:image/png;base64,aGVsbG8=',
                },
              ],
            }),
          );
          expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
            expect.anything(),
            expect.not.objectContaining({ extras: expect.anything() }),
          );
        });

        it('pins nothing on a user message sent without files', async () => {
          await sendWithAttachments([]);

          expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
            expect.anything(),
            expect.not.objectContaining({ attachments: expect.anything() }),
          );
        });

        // An image on its own is a user turn, not an approval resume, so it keeps the
        // context that only a user turn carries.
        it('carries the foundational agent context when only images are sent', async () => {
          createComponent({
            data: {
              orbitEnabled: true,
              selectedFoundationalAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT,
            },
            initialState: { currentAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
          });

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: '', attachments: [attachment] }),
          );
          await waitForPromises();

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;

          expect(call[0].additionalContext).toEqual(
            expect.arrayContaining([orbitContextEnvelope(true)]),
          );
        });

        it('adds no attachments envelope when nothing is attached', async () => {
          await sendWithAttachments([]);

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;

          expect(call[0].additionalContext.filter((c) => c.category === 'attachments')).toEqual([]);
        });

        it('does not break when the event omits the attachments argument', async () => {
          findDuoChat().vm.$emit('send-chat-prompt', MOCK_USER_MESSAGE.content);
          await waitForPromises();

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;

          expect(call[0].additionalContext.filter((c) => c.category === 'attachments')).toEqual([]);
        });

        describe('with persistent uploads', () => {
          const file = new File(['x'], 'diagram.png', { type: 'image/png' });
          const [MOCK_WORKFLOW_NODE] = MOCK_WORKFLOW_EVENTS_RESPONSE.duoWorkflowWorkflows.nodes;

          const createWithUploads = ({ fileAttachmentsAllowed = true } = {}) =>
            createComponent({
              provide: {
                glFeatures: {
                  duoWorkflowSessionFilePersistentUploads: true,
                  dapWebChatFileAttachments: true,
                },
                fileAttachmentsAllowed,
              },
            });

          const sentAttachmentEnvelope = () => {
            const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
            const [envelope] = call[0].additionalContext.filter(
              (c) => c.category === 'attachments',
            );

            return JSON.parse(envelope.content);
          };

          describe('when attachments are allowed', () => {
            beforeEach(() => {
              createWithUploads();
            });

            it('uploads the file and references it instead of sending its bytes', async () => {
              jest
                .spyOn(Api, 'uploadDuoWorkflowSessionFile')
                .mockResolvedValue({ data: { id: 5 } });

              await sendWithAttachments([{ ...attachment, file }]);

              expect(Api.uploadDuoWorkflowSessionFile).toHaveBeenCalledWith(
                expect.anything(),
                file,
              );
              expect(sentAttachmentEnvelope()).toEqual({
                url: expect.stringMatching(/\/session_files\/5$/),
                filename: 'diagram.png',
              });
            });

            it('does not start the workflow when an upload fails', async () => {
              jest.spyOn(Api, 'uploadDuoWorkflowSessionFile').mockRejectedValue(new Error('500'));

              await sendWithAttachments([{ ...attachment, file }]);

              expect(WorkflowSocketUtils.buildStartRequest).not.toHaveBeenCalled();
            });
          });

          describe('when attachments are not allowed', () => {
            beforeEach(() => {
              createWithUploads({ fileAttachmentsAllowed: false });
            });

            it('sends the file inline without uploading it', async () => {
              jest.spyOn(Api, 'uploadDuoWorkflowSessionFile');

              await sendWithAttachments([{ ...attachment, file }]);

              expect(Api.uploadDuoWorkflowSessionFile).not.toHaveBeenCalled();
              expect(sentAttachmentEnvelope()).not.toHaveProperty('url');
            });

            // The reverse: a session created while attachments were on keeps
            // uploading after the setting is turned off.
            describe('and the open session allows them', () => {
              beforeEach(async () => {
                workflowEventsQueryMock.mockResolvedValueOnce({
                  data: {
                    duoWorkflowWorkflows: {
                      nodes: [{ ...MOCK_WORKFLOW_NODE, fileAttachmentsAllowed: true }],
                    },
                  },
                });
                wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
                await wrapper.vm.loadActiveWorkflow();
              });

              it('uploads the file to the session', async () => {
                jest
                  .spyOn(Api, 'uploadDuoWorkflowSessionFile')
                  .mockResolvedValue({ data: { id: 5 } });

                await sendWithAttachments([{ ...attachment, file }]);

                expect(Api.uploadDuoWorkflowSessionFile).toHaveBeenCalledWith(
                  expect.anything(),
                  file,
                );
              });
            });
          });

          // A session created while attachments were off stays inline after the setting
          // is turned on, because the flow service enforces the session's own answer.
          describe('when the open session does not allow attachments', () => {
            beforeEach(async () => {
              createWithUploads();
              workflowEventsQueryMock.mockResolvedValueOnce({
                data: {
                  duoWorkflowWorkflows: {
                    nodes: [{ ...MOCK_WORKFLOW_NODE, fileAttachmentsAllowed: false }],
                  },
                },
              });
              wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
              await wrapper.vm.loadActiveWorkflow();
            });

            it('sends the file inline without uploading it', async () => {
              jest.spyOn(Api, 'uploadDuoWorkflowSessionFile');

              await sendWithAttachments([{ ...attachment, file }]);

              expect(Api.uploadDuoWorkflowSessionFile).not.toHaveBeenCalled();
              expect(sentAttachmentEnvelope()).not.toHaveProperty('url');
            });
          });
        });
      });

      describe('external context from context.set', () => {
        const EXTERNAL_CATEGORY = 'permissions_form_context';

        const sendUserPrompt = async () => {
          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();
        };
        const sentExternalContext = () =>
          WorkflowSocketUtils.buildStartRequest.mock.calls
            .at(-1)[0]
            .additionalContext.find(({ category }) => category === EXTERNAL_CATEGORY);

        beforeEach(() => {
          createComponent({
            initialState: { currentAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
          });
        });

        it('sends the latest value of each category with every send', async () => {
          setContext(EXTERNAL_CATEGORY, { namespace: ['read_project'] });
          await sendUserPrompt();

          expect(sentExternalContext()).toEqual({
            category: EXTERNAL_CATEGORY,
            content: JSON.stringify({ namespace: ['read_project'] }),
            metadata: '{}',
          });

          setContext(EXTERNAL_CATEGORY, { namespace: ['read_project', 'write_project'] });
          await sendUserPrompt();

          expect(sentExternalContext().content).toBe(
            JSON.stringify({ namespace: ['read_project', 'write_project'] }),
          );
        });

        it('stops sending a category set to null', async () => {
          setContext(EXTERNAL_CATEGORY, { namespace: ['read_project'] });
          setContext(EXTERNAL_CATEGORY, null);
          await sendUserPrompt();

          expect(sentExternalContext()).toBeUndefined();
        });
      });

      describe('flowConfig', () => {
        it('passes flowConfig as null when no agent is selected', async () => {
          createComponent();

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({ flowConfig: null }),
          );
        });

        it('passes the selected agent flowConfig', async () => {
          createComponent();
          await waitForPromises();

          wrapper.vm.selectedFoundationalAgent = {
            ...DUO_CHAT_AGENT_MOCK,
            flowConfig: {
              flowConfigId: 'chat',
              flowConfigSchemaVersion: null,
              flowVersion: '^1.0.0',
            },
          };

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
            expect.objectContaining({
              flowConfig: {
                flowConfigId: 'chat',
                flowConfigSchemaVersion: null,
                flowVersion: '^1.0.0',
              },
            }),
          );
        });
      });

      it('creates a new workflow when sending a prompt for the first time with namespaceId', async () => {
        createComponent({
          propsData: { namespaceId: MOCK_NAMESPACE_ID, resourceId: MOCK_RESOURCE_ID },
        });

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({
            namespaceId: MOCK_NAMESPACE_ID,
            goal: MOCK_USER_MESSAGE.content,
          }),
        );

        expect(WorkflowSocketUtils.buildWebsocketUrl).toHaveBeenCalledWith({
          rootNamespaceId: null,
          namespaceId: MOCK_NAMESPACE_ID,
          projectId: null,
          userModelSelectionEnabled: false,
          currentModel: MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          defaultModel: MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          aiCatalogItemVersionId: '',
          workflowDefinition: undefined,
          workflowId: '456',
        });

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalledWith(
          '/api/v4/ai/duo_workflows/ws',
          expect.any(Object),
        );

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            content: MOCK_USER_MESSAGE.content,
            role: 'user',
            requestId: DUO_AGENTIC_CHAT_PENDING_USER_MESSAGE_ID,
          }),
        );
      });

      it('creates a new workflow when sending a prompt for the first time with both projectId and namespaceId', async () => {
        createComponent({
          propsData: {
            projectId: MOCK_PROJECT_ID,
            namespaceId: MOCK_NAMESPACE_ID,
            resourceId: MOCK_RESOURCE_ID,
          },
        });

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({
            projectId: MOCK_PROJECT_ID,
            namespaceId: MOCK_NAMESPACE_ID,
            goal: MOCK_USER_MESSAGE.content,
          }),
        );
      });

      it('creates a new workflow when sending a prompt for the first time without projectId or namespaceId', async () => {
        createComponent({
          propsData: { resourceId: MOCK_RESOURCE_ID },
        });

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({
            goal: MOCK_USER_MESSAGE.content,
          }),
        );
        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.not.objectContaining({ projectId: expect.anything() }),
        );
      });

      it('creates a new workflow with aiCatalogItemVersionId when catalog agent is selected', async () => {
        const mockCatalogItemVersionId = 'gid://gitlab/Ai::Catalog::ItemVersion/100';
        createComponent({
          propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
        });
        wrapper.vm.aiCatalogItemVersionId = mockCatalogItemVersionId;

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(createWorkflowMutationMock).toHaveBeenCalledWith(
          expect.objectContaining({
            projectId: MOCK_PROJECT_ID,
            goal: MOCK_USER_MESSAGE.content,
            aiCatalogItemVersionId: mockCatalogItemVersionId,
          }),
        );

        expect(WorkflowSocketUtils.buildWebsocketUrl).toHaveBeenCalledWith({
          rootNamespaceId: null,
          namespaceId: null,
          projectId: MOCK_PROJECT_ID,
          userModelSelectionEnabled: false,
          currentModel: MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          defaultModel: MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          aiCatalogItemVersionId: mockCatalogItemVersionId,
          workflowDefinition: undefined,
          workflowId: '456',
        });
      });

      it('sets waiting on prompt to true when sending a prompt', async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await nextTick();

        expect(findDuoChat().props('isLoading')).toBe(true);
      });

      it('does not create a new workflow if one already exists', async () => {
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        createWorkflowMutationMock.mockClear();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('connects to WebSocket and sends start request', async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });

      it('adds user message with pending requestId immediately before async operations', async () => {
        findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Test question' }));
        await nextTick();

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            content: 'Test question',
            role: 'user',
            requestId: DUO_AGENTIC_CHAT_PENDING_USER_MESSAGE_ID,
          }),
        );
      });

      it('tracks submit message event with trial label when on trial', async () => {
        createComponent({
          propsData: { trialActive: true, isTrial: true },
        });
        await waitForPromises();

        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Test question' }));
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledWith(
          'submit_dap_trial_or_paid_empty_state_message',
          { label: 'trial' },
          undefined,
        );
      });

      it('tracks submit message event with paid label when on paid subscription', async () => {
        createComponent({
          propsData: { subscriptionActive: true, isTrial: false },
        });
        await waitForPromises();

        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Test question' }));
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledWith(
          'submit_dap_trial_or_paid_empty_state_message',
          { label: 'paid' },
          undefined,
        );
      });

      it('does not track submit message event when shouldShowActiveTrialOrSubscriptionEmptyState is false', async () => {
        createComponent({
          propsData: { trialActive: false },
        });
        await waitForPromises();

        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Test question' }));
        await waitForPromises();

        expect(trackEventSpy).not.toHaveBeenCalledWith(
          'submit_dap_trial_or_paid_empty_state_message',
        );
      });

      describe('tracks event with the correct properties', () => {
        let trackEventSpy;

        beforeEach(() => {
          createComponent({
            propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
          });
          ({ trackEventSpy } = bindInternalEventDocument(wrapper.element));
        });

        it('tracks event with foundational agent properties when foundational agent is selected', async () => {
          const mockFoundationalAgent = {
            id: 'gid://gitlab/Ai::FoundationalChatAgent/security_analyst',
            name: 'Security Analyst',
            reference: 'security_analyst',
            referenceWithVersion: 'security_analyst/v1',
            version: 'v1',
            foundational: true,
            tools: [{ name: 'create_issue' }, { name: 'get_merge_request' }],
            flowConfig: { flowVersion: '1.2.0' },
          };

          await wrapper.vm.onNewChat(mockFoundationalAgent);
          await waitForPromises();

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(trackEventSpy).toHaveBeenCalledWith(
            CHAT_TRACKING_EVENT,
            {
              label: 'foundational_agent',
              property: 'chat',
              value: null,
              foundational_item_ref: 'security_analyst',
              item_type: 'foundational_agent',
              item_version: '1.2.0',
              item_schema_version: 'v1',
              flow_name: 'chat',
              component_name: 'security_analyst',
              tools: 'create_issue,get_merge_request',
            },
            undefined,
          );
        });

        it('tracks event with catalog agent properties when catalog agent is selected', async () => {
          const mockCatalogAgent = {
            id: 'gid://gitlab/Ai::Catalog::Item/1',
            name: 'Test Catalog Agent',
            itemType: 'AGENT',
            foundational: false,
            latestVersion: { versionName: '1.0.0' },
            pinnedItemVersionId: 'gid://gitlab/Ai::Catalog::ItemVersion/100',
            pinnedItemVersion: {
              versionName: '2.0.0',
              tools: { nodes: [{ name: 'read_file' }, { name: 'grep' }] },
              mcpTools: ['search'],
            },
          };

          await wrapper.vm.onNewChat(mockCatalogAgent);
          await waitForPromises();

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(trackEventSpy).toHaveBeenCalledWith(
            CHAT_TRACKING_EVENT,
            {
              label: 'agent',
              property: 'chat',
              value: 100,
              foundational_item_ref: null,
              item_type: 'custom_agent',
              custom_item_id: 1,
              item_version: '2.0.0',
              item_schema_version: 'v1',
              tools: 'read_file,grep',
              mcp_tools: 'search',
            },
            undefined,
          );
        });

        it('does not track event when neither foundational nor catalog agent is selected', async () => {
          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(trackEventSpy).not.toHaveBeenCalled();
        });
      });
    });

    describe('WebSocket message handling', () => {
      beforeEach(async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        actionSpies.addDuoChatMessage.mockClear();
      });

      it('processes messages from the WebSocket and updates the UI', async () => {
        const checkpointData = {
          requestID: 'request-id-1',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  { content: 'Hello, how can I help?', message_type: 'agent' },
                  {
                    content: 'I can assist with optimizing your CI pipeline.',
                    message_type: 'agent',
                  },
                ],
              },
            },
            status: 'completed',
            goal: 'Test goal for activeThread',
          },
        };
        const mockEvent = { type: 'message', data: checkpointData };

        triggerStreamEvent('message', mockEvent);
        await waitForPromises();

        expect(WorkflowSocketUtils.processWorkflowMessage).toHaveBeenCalledWith(mockEvent, null);

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.any(Object),
          MOCK_TRANSFORMED_MESSAGES.at(-1),
        );
      });

      it('handles tool approval flow', async () => {
        const mockCheckpointData = {
          requestID: 'request-id-1',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  {
                    content: 'I need to run a command.',
                    message_type: 'assistant',
                    tool_info: {
                      name: 'run_command',
                      args: { command: 'ls -la' },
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
          data: mockCheckpointData,
        });
        await waitForPromises();
        await nextTick();

        expect(findDuoChat().props('isToolApprovalProcessing')).toBe(false);
      });

      it('sets waiting on prompt to false when workflow status is INPUT_REQUIRED', async () => {
        const mockCheckpointData = {
          requestID: 'request-id-4',
          newCheckpoint: {
            checkpoint: {
              channel_values: {
                ui_chat_log: [
                  {
                    content: 'Please provide more information',
                    message_type: 'agent',
                  },
                ],
              },
            },
            status: DUO_WORKFLOW_STATUS_INPUT_REQUIRED,
          },
        };

        triggerStreamEvent('message', {
          type: 'message',
          data: mockCheckpointData,
        });
        await waitForPromises();

        expect(findDuoChat().props('isLoading')).toBe(false);
      });

      it('handles errors from WebSocket', () => {
        triggerStreamEvent('error', { type: 'error', origin: 'decode', message: 'read failed' });

        expect(actionSpies.addDuoChatMessage).toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            errors: ['Error: Unable to connect to workflow service. Please try again.'],
          }),
        );
        expect(captureExceptionForDuoChat).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'Unable to connect to workflow service. Please try again.',
          }),
          { extra: { type: 'error', origin: 'decode', message: 'read failed' } },
        );
      });
    });

    describe('Race condition prevention in message processing', () => {
      beforeEach(async () => {
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        actionSpies.addDuoChatMessage.mockClear();
      });

      it('prevents concurrent processing of messages', async () => {
        const createMockEvent = (messageContent) => ({
          type: 'message',
          data: {
            requestID: 'request-id-race',
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [{ content: messageContent, message_type: 'agent' }],
                },
              },
              status: 'running',
            },
          },
        });

        // Set up processWorkflowMessage to return proper data
        WorkflowSocketUtils.processWorkflowMessage
          .mockReturnValueOnce({
            messages: [MOCK_TRANSFORMED_MESSAGES[0]],
            status: 'running',
            lastProcessedMessageId: 'message-0',
          })
          .mockReturnValueOnce({
            messages: [MOCK_TRANSFORMED_MESSAGES[0]],
            status: 'running',
            lastProcessedMessageId: 'message-1',
          });

        // Fire two events rapidly (simulating race condition)
        triggerStreamEvent('message', createMockEvent('First message'));
        triggerStreamEvent('message', createMockEvent('Second message'));

        // Wait for all processing to complete
        await waitForPromises();
        await nextTick();

        // Verify processWorkflowMessage was called sequentially, not concurrently
        // First call should have null, second should have updated message id
        expect(WorkflowSocketUtils.processWorkflowMessage).toHaveBeenNthCalledWith(
          1,
          expect.anything(),
          null,
        );
        expect(WorkflowSocketUtils.processWorkflowMessage).toHaveBeenNthCalledWith(
          2,
          expect.anything(),
          'message-0', // Uses updated lastProcessedMessageId from first call
        );
      });

      it('processes the final event when multiple events arrive rapidly', async () => {
        const createMockEvent = (id, messageContent) => ({
          type: 'message',
          data: {
            requestID: `request-id-${id}`,
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [{ content: messageContent, message_type: 'agent' }],
                },
              },
              status: 'running',
            },
          },
        });

        // Mock processWorkflowMessage to return data
        WorkflowSocketUtils.processWorkflowMessage.mockImplementation(() => ({
          messages: [MOCK_TRANSFORMED_MESSAGES[0]],
          status: 'running',
          lastProcessedMessageId: 'message-0',
        }));

        // Fire multiple events rapidly - only first and last should be processed
        triggerStreamEvent('message', createMockEvent(1, 'Message 1'));
        triggerStreamEvent('message', createMockEvent(2, 'Message 2'));
        triggerStreamEvent('message', createMockEvent(3, 'Message 3'));
        triggerStreamEvent('message', createMockEvent(4, 'Final message'));

        await waitForPromises();
        await nextTick();

        // Should process at least 2 messages: first one that started immediately,
        // and the last one that was pending
        expect(WorkflowSocketUtils.processWorkflowMessage).toHaveBeenCalled();
        // The final event should have been processed
        const lastCall =
          WorkflowSocketUtils.processWorkflowMessage.mock.calls[
            WorkflowSocketUtils.processWorkflowMessage.mock.calls.length - 1
          ];
        // Verify the last event was processed (request-id-4)
        expect(lastCall[0].data).toBeDefined();
      });

      it('maintains correct lastProcessedMessageId across sequential processing', async () => {
        const createMockEvent = (index) => ({
          type: 'message',
          data: {
            requestID: `request-id-${index}`,
            newCheckpoint: {
              checkpoint: {
                channel_values: {
                  ui_chat_log: [
                    {
                      content: `Message ${index}`,
                      message_type: 'agent',
                      message_id: `message-${index}`,
                    },
                  ],
                },
              },
              status: 'running',
            },
          },
        });

        // Mock to return incrementing lastProcessedMessageId
        WorkflowSocketUtils.processWorkflowMessage
          .mockReturnValueOnce({
            messages: [MOCK_TRANSFORMED_MESSAGES[0]],
            status: 'running',
            lastProcessedMessageId: 'message-0',
          })
          .mockReturnValueOnce({
            messages: [MOCK_TRANSFORMED_MESSAGES[0]],
            status: 'running',
            lastProcessedMessageId: 'message-1',
          });

        // Send two events
        triggerStreamEvent('message', createMockEvent(1));
        await waitForPromises();

        triggerStreamEvent('message', createMockEvent(2));
        await waitForPromises();

        // Verify the message id was properly updated and passed
        expect(wrapper.vm.lastProcessedMessageId).toBe('message-1');
      });

      it('clears processing state when cleanupState is called', () => {
        const mockEvent = {
          type: 'message',
          data: {
            requestID: 'request-id-cleanup',
            newCheckpoint: {
              checkpoint: {
                channel_values: { ui_chat_log: [] },
              },
              status: 'running',
            },
          },
        };

        // Simulate in-flight processing state (processWorkflowMessage is synchronous,
        // so we set the state directly to mimic what happens during async processing)
        wrapper.vm.isProcessingMessage = true;
        wrapper.vm.pendingEvent = mockEvent;

        expect(wrapper.vm.isProcessingMessage).toBe(true);

        // Call cleanup
        wrapper.vm.cleanupState();

        expect(wrapper.vm.isProcessingMessage).toBe(false);
        expect(wrapper.vm.pendingEvent).toBe(null);
      });
    });

    describe('@chat-cancel', () => {
      it('cancels the active connection, does not reset the workflowID', async () => {
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        findDuoChat().vm.$emit('chat-cancel');
        await nextTick();

        expect(workflowStreamFactory.getWorkflowStream().disconnect).toHaveBeenCalled();

        expect(findChatLoadingState().exists()).toBe(false);
        expect(findDuoChat().props('isLoading')).toBe(false);
        expect(wrapper.vm.workflowId).toBe(MOCK_WORKFLOW_ID);
      });
    });

    describe('onNewChat', () => {
      it('resets chat state for new conversation', async () => {
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;

        wrapper.vm.onNewChat();
        await nextTick();

        expect(wrapper.vm.workflowId).toBe(null);
        expect(actionSpies.setMessages).toHaveBeenCalledWith(expect.anything(), []);
        expect(findChatLoadingState().exists()).toBe(false);
        expect(findDuoChat().props('isLoading')).toBe(false);
      });
      it('leaves the stream connected so an in-flight turn keeps running server-side', async () => {
        wrapper.vm.workflowId = MOCK_WORKFLOW_ID;
        workflowStreamFactory.getWorkflowStream().disconnect.mockClear();

        wrapper.vm.onNewChat();
        await nextTick();

        expect(workflowStreamFactory.getWorkflowStream().disconnect).not.toHaveBeenCalled();
      });
      it('clears the active thread', async () => {
        const clearActiveWorkflowSpy = jest.spyOn(wrapper.vm, 'clearActiveWorkflow');

        wrapper.vm.onNewChat();
        await nextTick();

        expect(clearActiveWorkflowSpy).toHaveBeenCalled();
      });
      it('clears archived thread state when starting a new chat', async () => {
        getSessionStorageValue.mockReturnValue({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockResolvedValue({ data: MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE });
        createComponent();
        await waitForPromises();

        expect(getInstanceSlots(findDuoChat().vm)['custom-empty-state']({})).toBeDefined();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: GENIE_CHAT_NEW_MESSAGE }),
        );
        await nextTick();

        expect(getInstanceSlots(findDuoChat().vm)['custom-empty-state']).toBeUndefined();
      });
    });
  });
});
