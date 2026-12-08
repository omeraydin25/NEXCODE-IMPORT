import {
  createDuoChatCommand,
  DUO_CHAT_COMMAND_CHAT_START,
  DUO_CHAT_COMMAND_PROMPT_SEND,
} from '@gitlab-mfe/context';
import { nextTick } from 'vue';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import getAiChatAvailableModels from 'ee/ai/graphql/get_ai_chat_available_models.query.graphql';
import AgenticModeToggle from 'ee/ai/duo_agentic_chat/components/agentic_mode_toggle.vue';
import ChatModelSelector from 'ee/ai/shared/components/model_selection/chat_model_selector.vue';
import DuoAgenticChatStateManager from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager.vue';
import DuoAgenticChatView from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_view.vue';
import ActiveTrialOrSubscriptionEmptyState from 'ee/ai/duo_agentic_chat/components/active_trial_or_subscription_empty_state.vue';
import {
  getCurrentModel,
  saveModel,
  isModelSelectionDisabled as checkModelSelectionDisabled,
} from 'ee/ai/shared/utils/chat_model_selection_utils';
import * as WorkflowSocketUtils from 'ee/ai/duo_agentic_chat/websocket/workflow_utils';
import AgentUnavailableAlert from 'ee/ai/duo_agentic_chat/components/agent_unavailable_alert.vue';
import ModelSelectDropdown from 'ee/ai/shared/feature_settings/model_select_dropdown.vue';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { catalogAgentsFromResponse } from 'ee/ai/shared/utils/agent_catalog_utils';
import {
  MOCK_MODEL_LIST_ITEMS,
  MOCK_NEW_MODEL_SELECTION_LIST_ITEMS,
  MOCK_GITLAB_DEFAULT_MODEL_ITEM,
  MOCK_CONFIGURED_AGENTS_RESPONSE,
  MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE,
  MOCK_FETCHED_FOUNDATIONAL_AGENT,
  MOCK_FLOW_AGENT_CONFIG,
  DUO_FOUNDATIONAL_AGENT_MOCK,
} from '../mock_data';
import {
  useStateManagerSetup,
  MOCK_PROJECT_ID,
  MOCK_NAMESPACE_ID,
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
    sendPrompt,
    startChat,
    setContext,
    actionSpies,
    availableModelsQueryHandlerMock,
    configuredAgentsQueryMock,
    aiFoundationalChatAgentsQueryMock,
    agentFlowConfigQueryMock,
    createWorkflowMutationMock,
    workflowEventsQueryMock,
    findDuoChat,
    findCreditGatedModelCard,
    findAgentUnavailableAlert,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper, store } = state);
  });

  describe('Agentic chat user model selection', () => {
    const findModelSelectDropdown = () => wrapper.findComponent(ModelSelectDropdown);

    describe('when user model selection is enabled', () => {
      beforeEach(async () => {
        createComponent({
          propsData: { userModelSelectionEnabled: true, rootNamespaceId: MOCK_NAMESPACE_ID },
        });
        await waitForPromises();
      });

      it('renders `ModelSelectDropdown` in the correct slot', () => {
        expect(findModelSelectDropdown().exists()).toBe(true);
        const slot = findDuoChat().vm.$slots['agentic-model'];
        const vnode = typeof slot === 'function' ? slot()[0] : slot[0];

        const testId = vnode.props
          ? vnode.props['data-testid'] // Vue 3
          : vnode.data.attrs['data-testid']; // Vue 2

        expect(testId).toBe('model-dropdown-container');
      });

      describe('when availableModels query is loading', () => {
        it('triggers a loading state', async () => {
          // Use a never-resolving handler so models stay in loading state
          const pendingModelsHandler = jest.fn().mockReturnValue(new Promise(() => {}));
          createComponent({
            propsData: { userModelSelectionEnabled: true, rootNamespaceId: MOCK_NAMESPACE_ID },
            apolloHandlers: [[getAiChatAvailableModels, pendingModelsHandler]],
          });
          getCurrentModel.mockClear();
          await waitForPromises();

          expect(findModelSelectDropdown().props('isLoading')).toBe(true);
          expect(findModelSelectDropdown().props('selectedOption')).toBe(null);
          expect(getCurrentModel).not.toHaveBeenCalled();
        });
      });

      describe('when availableModels query has loaded', () => {
        it('invokes `getCurrentModel()` with the correct arguments', async () => {
          await waitForPromises();

          expect(getCurrentModel).toHaveBeenCalledWith({
            availableModels: MOCK_MODEL_LIST_ITEMS,
            pinnedModel: null,
            selectedModel: null,
          });
        });

        it('passes the correct props to `ModelSelectDropdown`', async () => {
          await waitForPromises();

          expect(findModelSelectDropdown().props('isLoading')).toBe(false);
          expect(findModelSelectDropdown().props('disabled')).toBe(false);
          expect(findModelSelectDropdown().props('placeholderDropdownText')).toBe('Select a model');
          expect(findModelSelectDropdown().props('items')).toMatchObject(MOCK_MODEL_LIST_ITEMS);
          expect(findModelSelectDropdown().props('selectedOption')).toMatchObject(
            MOCK_GITLAB_DEFAULT_MODEL_ITEM,
          );
        });
      });

      it('saves the model and updates tracker context without starting a new chat when model is selected', async () => {
        await waitForPromises();

        const selectedModel = MOCK_MODEL_LIST_ITEMS[1];
        const onNewChatSpy = jest.spyOn(wrapper.vm, 'onNewChat');

        await findModelSelectDropdown().vm.$emit('select', selectedModel.value);

        expect(saveModel).toHaveBeenCalledWith(selectedModel);
        expect(onNewChatSpy).not.toHaveBeenCalled();
      });

      it('disables dropdown when pinned model is set', async () => {
        const pinnedModel = { text: 'Pinned Model', value: 'pinned/model' };
        checkModelSelectionDisabled.mockReturnValue(true);

        createComponent({
          propsData: { userModelSelectionEnabled: true, rootNamespaceId: MOCK_NAMESPACE_ID },
          data: { pinnedModel },
        });
        await waitForPromises();

        expect(findModelSelectDropdown().props('disabled')).toBe(true);
      });
    });

    describe('when user model selection is disabled', () => {
      beforeEach(() => {
        createComponent({ propsData: { userModelSelectionEnabled: false } });
      });

      it('does not render `ModelSelectDropdown`', () => {
        expect(findModelSelectDropdown().exists()).toBe(false);
      });
    });

    describe('credit-gated models', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      const mountWithCurrentModel = async (currentModel, propsData = {}) => {
        getCurrentModel.mockReturnValue(currentModel);

        createComponent({
          propsData: {
            userModelSelectionEnabled: true,
            rootNamespaceId: MOCK_NAMESPACE_ID,
            trialActive: true,
            canBuyAddon: true,
            ...propsData,
          },
          stubs: {
            DuoAgenticChatView: stubComponent(DuoAgenticChatView, {
              template: '<div><slot name="custom-empty-state"></slot></div>',
            }),
            ActiveTrialOrSubscriptionEmptyState: stubComponent(
              ActiveTrialOrSubscriptionEmptyState,
              {
                template: '<div><slot name="after-header"></slot></div>',
              },
            ),
          },
        });
        await waitForPromises();
      };

      describe('when the selected model requires purchased credits', () => {
        beforeEach(async () => {
          await mountWithCurrentModel({
            ...MOCK_MODEL_LIST_ITEMS[1],
            requiresPaidCredits: true,
          });
        });

        it('renders the purchase credits card under the empty-state header', () => {
          expect(findCreditGatedModelCard().exists()).toBe(true);
        });

        it('names the selected model on the card', () => {
          expect(findCreditGatedModelCard().props()).toMatchObject({
            modelName: 'Claude Sonnet 3.5',
            modelRef: 'claude_3_5_sonnet_20240620',
          });
        });

        it('explains the block in the header once a conversation has messages', () => {
          expect(findDuoChat().props('chatState').reason).toBe(
            "This model isn't included in your trial. Buy credits or pick another.",
          );
        });

        it('sends a user who cannot buy credits to their administrator instead', async () => {
          await mountWithCurrentModel(
            { ...MOCK_MODEL_LIST_ITEMS[1], requiresPaidCredits: true },
            { canBuyAddon: false },
          );

          expect(findDuoChat().props('chatState').reason).toBe(
            "This model isn't included in your trial. Select another model, or contact your administrator.",
          );
        });

        it('blocks sending, so a prompt cannot silently run on a different model', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: false });
        });

        it('refetches the cached models once credits load, to pick up credits bought elsewhere', () => {
          expect(availableModelsQueryHandlerMock).toHaveBeenCalledTimes(2);
        });

        it('ignores a predefined prompt, which reaches the handler without the composer', async () => {
          wrapper
            .findComponent(ActiveTrialOrSubscriptionEmptyState)
            .vm.$emit('send-chat-prompt', 'Explain this project');
          await waitForPromises();

          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
          expect(actionSpies.addDuoChatMessage).not.toHaveBeenCalled();
        });

        it('does not count a refused prompt as a submitted message', async () => {
          const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

          wrapper
            .findComponent(ActiveTrialOrSubscriptionEmptyState)
            .vm.$emit('send-chat-prompt', 'Explain this project');
          await waitForPromises();

          expect(trackEventSpy).not.toHaveBeenCalledWith(
            'submit_dap_trial_or_paid_empty_state_message',
            expect.anything(),
            undefined,
          );
        });
      });

      describe('when the selected model is included in the subscription', () => {
        beforeEach(async () => {
          await mountWithCurrentModel(MOCK_GITLAB_DEFAULT_MODEL_ITEM);
        });

        it('does not render the purchase credits card', () => {
          expect(findCreditGatedModelCard().exists()).toBe(false);
        });

        it('leaves sending enabled', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: true });
        });

        it('does not refetch the cached models', () => {
          expect(availableModelsQueryHandlerMock).toHaveBeenCalledTimes(1);
        });

        it('sends a predefined prompt', async () => {
          wrapper
            .findComponent(ActiveTrialOrSubscriptionEmptyState)
            .vm.$emit('send-chat-prompt', 'Explain this project');
          await waitForPromises();

          expect(createWorkflowMutationMock).toHaveBeenCalled();
        });
      });
    });
  });

  describe('when newModelSelection feature flag is enabled', () => {
    const findModelSelectDropdown = () => wrapper.findComponent(ModelSelectDropdown);
    const findChatModelSelector = () => wrapper.findComponent(ChatModelSelector);
    const findAgenticModeToggle = () => wrapper.findComponent(AgenticModeToggle);
    const findUseClassicChatButton = () => wrapper.findComponentByTestId('use-classic-chat-button');

    const createComponentWithFlag = ({ propsData = {}, provide = {}, ...options } = {}) => {
      createComponent({
        propsData: {
          userModelSelectionEnabled: true,
          rootNamespaceId: MOCK_NAMESPACE_ID,
          ...propsData,
        },
        provide: { glFeatures: { newModelSelection: true }, ...provide },
        ...options,
      });
    };

    beforeEach(() => {
      availableModelsQueryHandlerMock.mockClear();
    });

    describe('when user model selection is enabled', () => {
      beforeEach(async () => {
        createComponentWithFlag();
        await waitForPromises();
      });

      it('renders `ChatModelSelector` instead of `ModelSelectDropdown`', () => {
        expect(findChatModelSelector().exists()).toBe(true);
        expect(findModelSelectDropdown().exists()).toBe(false);
      });

      it('passes the chat context to `ChatModelSelector`', () => {
        expect(findChatModelSelector().props()).toMatchObject({
          rootNamespaceId: MOCK_NAMESPACE_ID,
          namespaceId: null,
          projectId: null,
          disabled: false,
          showClassicChatButton: false,
        });
      });

      it('leaves the available models query to `ChatModelSelector`', () => {
        expect(availableModelsQueryHandlerMock).not.toHaveBeenCalled();
      });

      it('does not provide the legacy header row slots', () => {
        expect(findDuoChat().vm.$scopedSlots['agentic-model']).toBeUndefined();
        expect(findDuoChat().vm.$scopedSlots['agentic-switch']).toBeUndefined();
        expect(findDuoChat().vm.$scopedSlots['textarea-toolbar']).toBeDefined();
      });
    });

    describe('credit-gated models resolved by `ChatModelSelector`', () => {
      const resolveModel = async (currentModel) => {
        createComponentWithFlag({
          propsData: { trialActive: true },
          stubs: {
            DuoAgenticChatView: stubComponent(DuoAgenticChatView, {
              template:
                '<div><slot name="textarea-toolbar"></slot><slot name="custom-empty-state"></slot></div>',
            }),
            ActiveTrialOrSubscriptionEmptyState: stubComponent(
              ActiveTrialOrSubscriptionEmptyState,
              { template: '<div><slot name="after-header"></slot></div>' },
            ),
          },
        });
        await waitForPromises();

        findChatModelSelector().vm.$emit('change', {
          currentModel,
          defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
        });
        await nextTick();
      };

      describe('when the resolved model requires purchased credits', () => {
        beforeEach(async () => {
          await resolveModel({
            ...MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
            requiresPaidCredits: true,
          });
        });

        it('renders the purchase credits card', () => {
          expect(findCreditGatedModelCard().exists()).toBe(true);
        });

        it('blocks sending', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: false });
        });

        it('refetches the models of `ChatModelSelector` when credits load again', async () => {
          const refetchQueriesSpy = jest
            .spyOn(wrapper.vm.$apollo.getClient(), 'refetchQueries')
            .mockResolvedValue([]);

          await wrapper.vm.$apollo.queries.hasCredits.refetch();
          await waitForPromises();

          expect(refetchQueriesSpy).toHaveBeenCalledWith({ include: [getAiChatAvailableModels] });
        });
      });

      describe('when the resolved model does not require purchased credits', () => {
        beforeEach(async () => {
          await resolveModel(MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1]);
        });

        it('does not render the purchase credits card', () => {
          expect(findCreditGatedModelCard().exists()).toBe(false);
        });

        it('leaves sending enabled', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: true });
        });

        it('does not refetch the models when credits load again', async () => {
          const refetchQueriesSpy = jest
            .spyOn(wrapper.vm.$apollo.getClient(), 'refetchQueries')
            .mockResolvedValue([]);

          await wrapper.vm.$apollo.queries.hasCredits.refetch();
          await waitForPromises();

          expect(refetchQueriesSpy).not.toHaveBeenCalled();
        });
      });

      describe('when the user switches away from a gated model', () => {
        const switchToIncludedModel = async () => {
          findChatModelSelector().vm.$emit('change', {
            currentModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
            defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
          });
          await nextTick();
        };

        beforeEach(async () => {
          await resolveModel({
            ...MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
            requiresPaidCredits: true,
          });
        });

        it('removes the purchase credits card', async () => {
          expect(findCreditGatedModelCard().exists()).toBe(true);

          await switchToIncludedModel();

          expect(findCreditGatedModelCard().exists()).toBe(false);
        });

        it('re-enables sending', async () => {
          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: false });

          await switchToIncludedModel();

          expect(findDuoChat().props('chatState')).toMatchObject({ isEnabled: true });
        });

        it('accepts a prompt again', async () => {
          await switchToIncludedModel();

          findDuoChat().vm.$emit(
            'send-chat-prompt',
            createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
          );
          await waitForPromises();

          expect(createWorkflowMutationMock).toHaveBeenCalled();
        });
      });

      describe('with the redesigned empty state', () => {
        beforeEach(async () => {
          createComponentWithFlag({
            propsData: { trialActive: true },
            provide: { glFeatures: { newModelSelection: true, duoChatRedesign: true } },
            stubs: {
              DuoAgenticChatView: stubComponent(DuoAgenticChatView, {
                template:
                  '<div><slot name="textarea-toolbar"></slot><slot name="empty-state-notice"></slot></div>',
              }),
            },
          });
          await waitForPromises();
        });

        describe('when the model requires purchased credits', () => {
          beforeEach(async () => {
            findChatModelSelector().vm.$emit('change', {
              currentModel: {
                ...MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
                requiresPaidCredits: true,
              },
              defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
            });
            await nextTick();
          });

          it('renders the purchase credits card in the empty state notice', () => {
            expect(findCreditGatedModelCard().props()).toMatchObject({
              modelName: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1].text,
              modelRef: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1].value,
            });
          });

          it('removes the purchase credits card when the user switches to an included model', async () => {
            findChatModelSelector().vm.$emit('change', {
              currentModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
              defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
            });
            await nextTick();

            expect(findCreditGatedModelCard().exists()).toBe(false);
          });
        });
      });
    });

    describe('when `ChatModelSelector` resolves a model', () => {
      beforeEach(async () => {
        createComponentWithFlag();
        await waitForPromises();

        findChatModelSelector().vm.$emit('change', {
          currentModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
          defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
          currentEffort: 'high',
        });
        await nextTick();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();
      });

      it('builds the websocket url with the emitted models and effort level', () => {
        expect(WorkflowSocketUtils.buildWebsocketUrl).toHaveBeenCalledWith(
          expect.objectContaining({
            currentModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
            defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
            currentEffort: 'high',
          }),
        );
      });
    });

    describe('when a model is selected', () => {
      let onNewChatSpy;

      beforeEach(async () => {
        onNewChatSpy = jest.spyOn(DuoAgenticChatStateManager.methods, 'onNewChat');
        createComponentWithFlag();
        await waitForPromises();
        onNewChatSpy.mockClear();

        findChatModelSelector().vm.$emit('change', {
          currentModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[1],
          defaultModel: MOCK_NEW_MODEL_SELECTION_LIST_ITEMS[0],
        });
        await nextTick();
      });

      it('keeps the current conversation instead of starting a new chat', () => {
        expect(onNewChatSpy).not.toHaveBeenCalled();
      });
    });

    describe('when the model selector is not rendered but the agentic toggle conditions hold', () => {
      beforeEach(async () => {
        createComponentWithFlag({
          propsData: {
            userModelSelectionEnabled: false,
            forceAgenticModeForCoreDuoUsers: false,
          },
          provide: {
            glFeatures: { newModelSelection: true },
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              defaultProps: {
                isClassicAvailable: true,
              },
            },
          },
        });
        await waitForPromises();
      });

      it('renders the standalone non-agentic chat button in the textarea toolbar slot', () => {
        expect(findChatModelSelector().exists()).toBe(false);
        expect(findAgenticModeToggle().exists()).toBe(false);
        expect(findUseClassicChatButton().exists()).toBe(true);

        const slot = findDuoChat().vm.$scopedSlots['textarea-toolbar'];

        expect(slot()).not.toHaveLength(0);
      });

      it('switches to classic mode when the standalone button is clicked', async () => {
        findUseClassicChatButton().vm.$emit('click');
        await nextTick();

        expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
      });
    });

    describe('when the model selector renders and the agentic toggle conditions hold', () => {
      beforeEach(async () => {
        createComponentWithFlag({
          propsData: { forceAgenticModeForCoreDuoUsers: false },
          provide: {
            glFeatures: { newModelSelection: true },
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              defaultProps: {
                isClassicAvailable: true,
              },
            },
          },
        });
        await waitForPromises();
      });

      it('moves the classic chat action into the selector and renders no standalone control', () => {
        expect(findChatModelSelector().props('showClassicChatButton')).toBe(true);
        expect(findAgenticModeToggle().exists()).toBe(false);
        expect(findUseClassicChatButton().exists()).toBe(false);
      });

      it('switches to classic mode on the selector switch-to-classic event', async () => {
        findChatModelSelector().vm.$emit('switch-to-classic');
        await nextTick();

        expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
      });
    });
  });

  describe('availableModels query skip and variables', () => {
    beforeEach(() => {
      availableModelsQueryHandlerMock.mockClear();
    });

    describe('skip behavior', () => {
      it('skips the query when userModelSelectionEnabled is false', async () => {
        createComponent({
          propsData: { userModelSelectionEnabled: false, rootNamespaceId: MOCK_NAMESPACE_ID },
        });
        await waitForPromises();

        expect(availableModelsQueryHandlerMock).not.toHaveBeenCalled();
      });

      it('skips the query when none of projectId, namespaceId, or rootNamespaceId are provided', async () => {
        createComponent({ propsData: { userModelSelectionEnabled: true } });
        await waitForPromises();

        expect(availableModelsQueryHandlerMock).not.toHaveBeenCalled();
      });

      it('skips the query when newModelSelection is enabled', async () => {
        createComponent({
          propsData: { userModelSelectionEnabled: true, projectId: MOCK_PROJECT_ID },
          provide: { glFeatures: { newModelSelection: true } },
        });
        await waitForPromises();

        expect(availableModelsQueryHandlerMock).not.toHaveBeenCalled();
      });

      it('calls the query when at least one ID is provided', async () => {
        createComponent({
          propsData: { userModelSelectionEnabled: true, projectId: MOCK_PROJECT_ID },
        });
        await waitForPromises();

        expect(availableModelsQueryHandlerMock).toHaveBeenCalled();
      });
    });

    describe('variables prioritization', () => {
      it.each([
        [
          'sends only projectId when projectId is provided',
          {
            projectId: MOCK_PROJECT_ID,
            namespaceId: MOCK_NAMESPACE_ID,
            rootNamespaceId: 'gid://gitlab/Group/789',
          },
          { projectId: MOCK_PROJECT_ID },
        ],
        [
          'sends only namespaceId when projectId is not provided',
          { namespaceId: MOCK_NAMESPACE_ID, rootNamespaceId: 'gid://gitlab/Group/789' },
          { namespaceId: MOCK_NAMESPACE_ID },
        ],
        [
          'sends only rootNamespaceId when neither projectId nor namespaceId are provided',
          { rootNamespaceId: 'gid://gitlab/Group/789' },
          { rootNamespaceId: 'gid://gitlab/Group/789' },
        ],
      ])('%s', async (_, propsData, expectedVariables) => {
        createComponent({ propsData: { userModelSelectionEnabled: true, ...propsData } });
        await waitForPromises();

        expect(availableModelsQueryHandlerMock).toHaveBeenCalledWith(expectedVariables);
      });
    });
  });

  describe('catalogAgents query variables', () => {
    it('passes only projectId when both projectId and namespaceId are provided', async () => {
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          namespaceId: MOCK_NAMESPACE_ID,
          resourceId: MOCK_RESOURCE_ID,
        },
      });
      await waitForPromises();

      expect(configuredAgentsQueryMock).toHaveBeenCalledWith({
        includeFoundationalConsumers: false,
        first: 20,
        projectId: MOCK_PROJECT_ID,
      });
    });

    it('passes only projectId when only projectId is provided', async () => {
      createComponent({
        propsData: {
          projectId: MOCK_PROJECT_ID,
          resourceId: MOCK_RESOURCE_ID,
        },
      });
      await waitForPromises();

      expect(configuredAgentsQueryMock).toHaveBeenCalledWith({
        includeFoundationalConsumers: false,
        first: 20,
        projectId: MOCK_PROJECT_ID,
      });
    });

    it('passes only groupId when only namespaceId is provided', async () => {
      createComponent({
        propsData: {
          namespaceId: MOCK_NAMESPACE_ID,
          resourceId: MOCK_RESOURCE_ID,
        },
      });
      await waitForPromises();

      expect(configuredAgentsQueryMock).toHaveBeenCalledWith({
        includeFoundationalConsumers: false,
        first: 20,
        groupId: MOCK_NAMESPACE_ID,
      });
    });

    it('passes groupId when neither projectId nor namespaceId are provided', async () => {
      createComponent({
        propsData: {
          resourceId: MOCK_RESOURCE_ID,
        },
      });
      await waitForPromises();

      expect(configuredAgentsQueryMock).toHaveBeenCalledWith({
        includeFoundationalConsumers: false,
        first: 20,
        groupId: null,
      });
    });
  });

  describe('Fetching foundational agents', () => {
    describe('when project and namespace are available', () => {
      it('passes project_id and namespace_id', async () => {
        createComponent({
          propsData: { projectId: MOCK_PROJECT_ID, namespaceId: MOCK_NAMESPACE_ID },
        });

        await waitForPromises();

        expect(aiFoundationalChatAgentsQueryMock).toHaveBeenCalledWith({
          namespaceId: MOCK_NAMESPACE_ID,
          projectId: MOCK_PROJECT_ID,
        });
      });
    });

    describe('when project and namespace are not available', () => {
      it('does not pass project_id and namespace_id', async () => {
        createComponent({ propsData: {} });

        await waitForPromises();

        expect(aiFoundationalChatAgentsQueryMock).toHaveBeenCalledWith({
          namespaceId: null,
          projectId: null,
        });
      });
    });
  });

  describe('agent selection', () => {
    let agent;

    beforeEach(async () => {
      createComponent();
      await waitForPromises();

      const agentResponse = MOCK_CONFIGURED_AGENTS_RESPONSE.data.aiCatalogConfiguredItems.nodes[0];
      agent = {
        ...agentResponse.item,
        pinnedItemVersionId: agentResponse.pinnedItemVersion.id,
        text: agentResponse.item.name,
      };
    });

    it('uses catalogAgentsFromResponse to transform the Apollo response', () => {
      expect(catalogAgentsFromResponse).toHaveBeenCalled();
    });

    it('uses the agentConfig from Apollo query when start workflow is called', async () => {
      await wrapper.vm.onNewChat(agent);
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(agentFlowConfigQueryMock).toHaveBeenCalledWith({
        agentVersionId: agent.pinnedItemVersionId,
      });

      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          agentConfig: MOCK_FLOW_AGENT_CONFIG,
          clientCapabilities: ['incremental_streaming', 'web_search'],
        }),
      );

      expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
    });

    it('uses workflow definition when foundational chat is selected', async () => {
      await wrapper.vm.onNewChat(MOCK_FETCHED_FOUNDATIONAL_AGENT);
      await waitForPromises();

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(agentFlowConfigQueryMock).not.toHaveBeenCalled();
      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          workflowDefinition: 'agent/v1',
          agentConfig: null,
          clientCapabilities: ['incremental_streaming', 'web_search'],
        }),
      );

      expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
    });

    describe('switching from a foundational agent to a catalog agent', () => {
      it('fetches agent flow config and sends agent version id', async () => {
        wrapper.vm.onNewChat(MOCK_FETCHED_FOUNDATIONAL_AGENT);
        await waitForPromises();

        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenLastCalledWith(
          expect.objectContaining({
            workflowDefinition: 'agent/v1',
            agentConfig: null,
            clientCapabilities: ['incremental_streaming', 'web_search'],
          }),
        );

        await wrapper.vm.onNewChat(agent);
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );

        await waitForPromises();

        expect(agentFlowConfigQueryMock).toHaveBeenCalledWith({
          agentVersionId: agent.pinnedItemVersionId,
        });

        expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenLastCalledWith(
          expect.objectContaining({
            workflowDefinition: undefined,
            clientCapabilities: ['incremental_streaming', 'web_search'],
          }),
        );

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
      });
    });

    it('re-uses the selected flow config when /new is used to start a new thread', async () => {
      await wrapper.vm.onNewChat(agent);
      await waitForPromises();

      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: '/new' }));
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
    });

    it('preserves agentConfig when selecting the same custom agent multiple times', async () => {
      // Select custom agent first time
      await wrapper.vm.onNewChat(agent);
      await waitForPromises();

      // Send first message to ensure agentConfig is populated
      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'First message' }));
      await waitForPromises();

      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          agentConfig: MOCK_FLOW_AGENT_CONFIG,
          clientCapabilities: ['incremental_streaming', 'web_search'],
        }),
      );

      // Clear mocks to verify next call
      WorkflowSocketUtils.buildStartRequest.mockClear();

      // Select the SAME custom agent again (new chat with same agent)
      await wrapper.vm.onNewChat(agent);
      await waitForPromises();

      // Send another message
      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'Second message' }));
      await waitForPromises();

      // Verify agentConfig is still present (not null)
      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          agentConfig: MOCK_FLOW_AGENT_CONFIG,
          clientCapabilities: ['incremental_streaming', 'web_search'],
        }),
      );
    });

    it('resets agentConfig when default agent follows a custom agent chat', async () => {
      // Select custom agent first
      await wrapper.vm.onNewChat(agent);
      await waitForPromises();

      // Send message with custom agent
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: 'Custom agent message' }),
      );
      await waitForPromises();

      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          agentConfig: MOCK_FLOW_AGENT_CONFIG,
          clientCapabilities: ['incremental_streaming', 'web_search'],
        }),
      );

      // Clear mocks to verify next call
      WorkflowSocketUtils.buildStartRequest.mockClear();

      // Switch to foundational agent
      await wrapper.vm.onNewChat(MOCK_FETCHED_FOUNDATIONAL_AGENT);
      await waitForPromises();

      // Send message with foundational agent
      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: 'Foundational agent message' }),
      );
      await waitForPromises();

      // Verify agentConfig is null and workflowDefinition is used instead
      expect(WorkflowSocketUtils.buildStartRequest).toHaveBeenCalledWith(
        expect.objectContaining({
          workflowDefinition: MOCK_FETCHED_FOUNDATIONAL_AGENT.referenceWithVersion,
          agentConfig: null,
          clientCapabilities: ['incremental_streaming', 'web_search'],
        }),
      );
    });

    it('sends no config when the default agent is selected (no id on selection)', async () => {
      await wrapper.vm.onNewChat({ name: 'default duo' });

      findDuoChat().vm.$emit(
        'send-chat-prompt',
        createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
      );
      await waitForPromises();

      expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
    });

    describe('when a prompt.send command names an agent', () => {
      it('sets the selected agent from the command by id and displays it', async () => {
        sendPrompt('Analyze this code for vulnerabilities', { id: DUO_FOUNDATIONAL_AGENT_MOCK.id });
        await nextTick();

        expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(
          expect.anything(),
          MOCK_FETCHED_FOUNDATIONAL_AGENT,
        );
        expect(findDuoChat().props('title')).toBe(DUO_FOUNDATIONAL_AGENT_MOCK.name);
      });

      it('sets the selected agent from the command by name and displays it', async () => {
        sendPrompt('Analyze this code for vulnerabilities', {
          name: DUO_FOUNDATIONAL_AGENT_MOCK.name,
        });
        await nextTick();

        expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(
          expect.anything(),
          MOCK_FETCHED_FOUNDATIONAL_AGENT,
        );
        expect(findDuoChat().props('title')).toBe(DUO_FOUNDATIONAL_AGENT_MOCK.name);
      });
    });
  });

  describe('Agent deletion handling', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('disables chat when agent is deleted', async () => {
      // Mock thread with deleted agent
      workflowEventsQueryMock.mockResolvedValue({
        data: {
          ...MOCK_WORKFLOW_EVENTS_RESPONSE,
          duoWorkflowWorkflows: {
            nodes: [
              {
                id: 'workflow-1',
                status: 'completed',
                title: null,
                aiCatalogItemVersionId: 'AgentVersion 999',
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

      createComponent({ data: { workflowId: MOCK_WORKFLOW_ID } });
      await waitForPromises();

      expect(findDuoChat().props('isChatAvailable')).toBe(false);
      expect(findDuoChat().props('error')).toBe(
        'The agent associated with this conversation is no longer available. You can view the conversation history but cannot send new messages.',
      );
    });

    it('re-enables chat when starting new chat after viewing deleted agent thread', async () => {
      // Mock thread with deleted agent
      workflowEventsQueryMock.mockResolvedValue({
        data: {
          ...MOCK_WORKFLOW_EVENTS_RESPONSE,
          duoWorkflowWorkflows: {
            nodes: [
              {
                id: 'workflow-1',
                status: 'completed',
                title: null,
                aiCatalogItemVersionId: 'AgentVersion 999',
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

      // Create component with workflowId to trigger hydration on mount
      createComponent({ data: { workflowId: MOCK_WORKFLOW_ID } });
      await waitForPromises();

      // Verify chat is disabled
      expect(findDuoChat().props('isChatAvailable')).toBe(false);
      expect(findDuoChat().props('error')).toBe(
        'The agent associated with this conversation is no longer available. You can view the conversation history but cannot send new messages.',
      );

      // Start a new chat with default agent
      wrapper.vm.onNewChat({ name: 'GitLab Duo Agent' });
      await nextTick();

      // Verify chat is re-enabled and error is cleared
      expect(findDuoChat().props('isChatAvailable')).toBe(true);
      expect(findDuoChat().props('error')).toBe('');
    });
  });

  describe('agent switching via Vuex integration', () => {
    it('updates title when currentAgent changes in store', async () => {
      createComponent({
        initialState: {
          currentAgent: null,
        },
      });
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe('GitLab Duo');

      await wrapper.vm.$store.dispatch('setCurrentAgent', {
        id: 'agent-1',
        name: 'New Agent',
      });
      await nextTick();

      expect(findDuoChat().props('title')).toBe('New Agent');
    });

    it('reverts to default title when currentAgent is set to null', async () => {
      createComponent({
        initialState: {
          currentAgent: { id: 'agent-1', name: 'Some Agent' },
        },
      });
      await waitForPromises();

      expect(findDuoChat().props('title')).toBe('Some Agent');

      await wrapper.vm.$store.dispatch('setCurrentAgent', null);
      await nextTick();

      expect(findDuoChat().props('title')).toBe('GitLab Duo');
    });
  });

  describe('flowConfig Apollo query integration', () => {
    beforeEach(() => {
      createWorkflowMutationMock.mockResolvedValue({
        data: { aiDuoWorkflowCreate: { workflow: { id: '456' }, errors: [] } },
      });
    });

    it('queries agentConfig when aiCatalogItemVersionId is set', async () => {
      agentFlowConfigQueryMock.mockClear();

      createComponent({
        data: {
          aiCatalogItemVersionId: 'gid://gitlab/Ai::Catalog::ItemVersion/1',
        },
      });

      await waitForPromises();

      expect(agentFlowConfigQueryMock).toHaveBeenCalledWith({
        agentVersionId: 'gid://gitlab/Ai::Catalog::ItemVersion/1',
      });
    });

    it('fetches fresh agent config when switching agents', async () => {
      const agent2 = {
        id: 'Agent 2',
        name: 'Test Agent',
        pinnedItemVersionId: 'version-2',
      };

      agentFlowConfigQueryMock.mockClear();

      createComponent({
        data: {
          aiCatalogItemVersionId: 'version-1',
        },
      });
      await waitForPromises();

      // Switch to agent2
      await wrapper.vm.onNewChat(agent2);
      await waitForPromises();

      // Verify query was called with the new agent version id
      expect(agentFlowConfigQueryMock).toHaveBeenCalledWith({
        agentVersionId: 'version-2',
      });
    });

    describe('when switching from custom agent to default agent', () => {
      beforeEach(async () => {
        createComponent({
          data: {
            aiCatalogItemVersionId: 'version-1',
          },
        });
        await waitForPromises();
      });

      it('stops querying agent config', async () => {
        // Verify config query was called for the custom agent
        expect(agentFlowConfigQueryMock).toHaveBeenCalledWith({
          agentVersionId: 'version-1',
        });

        agentFlowConfigQueryMock.mockClear();

        // Switch to default agent (no agent.id)
        wrapper.vm.onNewChat({ name: 'default duo' });
        await waitForPromises();

        // Verify no config is sent when starting workflow with default agent
        findDuoChat().vm.$emit(
          'send-chat-prompt',
          createUserPrompt({ text: MOCK_USER_MESSAGE.content }),
        );
        await waitForPromises();

        expect(workflowStreamFactory.getWorkflowStream().connect).toHaveBeenCalled();
        expect(agentFlowConfigQueryMock).not.toHaveBeenCalled();
      });
    });
  });

  describe('deferred agent selection', () => {
    let resolveFoundationalAgents;
    let rejectFoundationalAgents;
    let resolveCatalogAgents;

    const pendingFoundationalAgentsMocks = () => {
      aiFoundationalChatAgentsQueryMock.mockReturnValueOnce(
        new Promise((resolve, reject) => {
          resolveFoundationalAgents = resolve;
          rejectFoundationalAgents = reject;
        }),
      );
      configuredAgentsQueryMock.mockResolvedValueOnce({
        data: {
          aiCatalogConfiguredItems: {
            nodes: [],
            pageInfo: { hasNextPage: false, endCursor: null },
            __typename: 'AiCatalogItemConsumerConnection',
          },
        },
      });
    };

    const pendingCatalogAgentsMocks = () => {
      aiFoundationalChatAgentsQueryMock.mockResolvedValueOnce(
        MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE,
      );
      configuredAgentsQueryMock.mockReturnValueOnce(
        new Promise((resolve) => {
          resolveCatalogAgents = resolve;
        }),
      );
    };

    const pushAgentCommand = async (agentName) => {
      startChat({ agent: { name: agentName } });
      await nextTick();
    };

    const resolveFoundational = async (response = MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE) => {
      resolveFoundationalAgents(response);
      await waitForPromises();
    };

    const resolveCatalog = async () => {
      resolveCatalogAgents({
        data: {
          aiCatalogConfiguredItems: {
            nodes: [],
            pageInfo: { hasNextPage: false, endCursor: null },
            __typename: 'AiCatalogItemConsumerConnection',
          },
        },
      });
      await waitForPromises();
    };

    it('does not process agent command while foundationalAgents are loading', async () => {
      pendingFoundationalAgentsMocks();
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);

      expect(actionSpies.setCurrentAgent).not.toHaveBeenCalled();
    });

    it('does not process agent command while catalogAgents are loading', async () => {
      pendingCatalogAgentsMocks();
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);

      expect(actionSpies.setCurrentAgent).not.toHaveBeenCalled();
    });

    it('selects the agent when agents finish loading', async () => {
      pendingFoundationalAgentsMocks();
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);
      await resolveFoundational();

      expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({ name: DUO_FOUNDATIONAL_AGENT_MOCK.name }),
      );
    });

    it('selects the agent when catalogAgents finish loading', async () => {
      pendingCatalogAgentsMocks();
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);
      await resolveCatalog();

      expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({ name: DUO_FOUNDATIONAL_AGENT_MOCK.name }),
      );
    });

    it('uses the correct agent definition when creating a workflow', async () => {
      pendingFoundationalAgentsMocks();
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);
      await resolveFoundational();

      findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'test question' }));
      await waitForPromises();

      expect(createWorkflowMutationMock).toHaveBeenCalledWith(
        expect.objectContaining({
          workflowDefinition: DUO_FOUNDATIONAL_AGENT_MOCK.referenceWithVersion,
        }),
      );
    });

    it('selects the default agent when the agent is not in the loaded list', async () => {
      pendingFoundationalAgentsMocks();
      createComponent({
        propsData: { projectId: MOCK_PROJECT_ID, resourceId: MOCK_RESOURCE_ID },
      });

      await pushAgentCommand('Non-existent Agent');
      await resolveFoundational();

      expect(actionSpies.setCurrentAgent).toHaveBeenCalledTimes(1);
      expect(actionSpies.setCurrentAgent).toHaveBeenCalledWith(expect.anything(), null);
    });

    describe('when the requested agent is not in the loaded list', () => {
      const mockUnavailableAgentCommand = createDuoChatCommand(DUO_CHAT_COMMAND_CHAT_START, {
        agent: { name: 'Data Analyst' },
        welcomeMessage: 'Ask me about the data on this dashboard.',
        predefinedPrompts: [{ text: 'Summarize this dashboard' }],
        additionalContext: [{ category: 'dashboard', content: '{}', metadata: '{}' }],
      });

      const findNoticeSlot = () => wrapper.findByTestId('empty-state-notice-slot');
      const findFooterSlot = () => wrapper.findByTestId('before-footer-slot');

      const mountWithUnavailableAgent = async ({
        propsData = {},
        glFeatures = {},
        command = mockUnavailableAgentCommand,
        resolveAgents = resolveFoundational,
        defaultProps = {},
        initialState = {},
      } = {}) => {
        pendingFoundationalAgentsMocks();
        createComponent({
          initialState,
          propsData: { resourceId: MOCK_RESOURCE_ID, isSaas: true, ...propsData },
          provide: {
            glFeatures,
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              defaultProps: {
                defaultNamespaceSelected: true,
                defaultNamespaceGoverns: true,
                preferencesPath: '/-/profile/preferences#duo',
                ...defaultProps,
              },
            },
          },
          stubs: {
            DuoAgenticChatView: stubComponent(DuoAgenticChatView, {
              template: `<div>
                <div data-testid="empty-state-notice-slot"><slot name="empty-state-notice"></slot></div>
                <div data-testid="before-footer-slot"><slot name="before-footer"></slot></div>
              </div>`,
            }),
          },
        });

        if (command) {
          wrapper.vm.dispatch(command);
          await nextTick();
        }
        await resolveAgents();
      };

      describe('when the default namespace decides', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent();
        });

        it('shows the alert with a link to the Duo preferences', () => {
          expect(findAgentUnavailableAlert().props()).toEqual({
            agentName: 'Data Analyst',
            defaultNamespaceGoverns: true,
            isSaas: true,
            preferencesPath: '/-/profile/preferences#duo',
          });
        });

        it("does not show the command's welcome message or prompts", () => {
          expect(findDuoChat().props('emptyStateTitle')).toBeNull();
          expect(findDuoChat().props('predefinedPrompts')).toEqual(
            MOCK_CONTEXT_PRESETS_RESPONSE.data.aiChatContextPresets.questions,
          );
        });

        it("does not send the command's additional context", async () => {
          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'test question' }));
          await waitForPromises();

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
          const categories = call[0].additionalContext.map(({ category }) => category);

          expect(categories).not.toContain('dashboard');
        });

        it('removes the alert when a command for an available agent arrives', async () => {
          await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);

          expect(findAgentUnavailableAlert().exists()).toBe(false);
        });
      });

      describe('when another agent was selected before', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({
            initialState: { currentAgent: MOCK_FETCHED_FOUNDATIONAL_AGENT },
          });
        });

        it("does not send the page's external context to the default agent", async () => {
          setContext('dashboard_panels', {});

          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'test question' }));
          await waitForPromises();

          const [call] = WorkflowSocketUtils.buildStartRequest.mock.calls;
          const categories = call[0].additionalContext.map(({ category }) => category);

          expect(categories).not.toContain('dashboard_panels');
        });

        it('sends the next message to the default agent', async () => {
          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'test question' }));
          await waitForPromises();

          expect(store.state.currentAgent).toBeNull();
          expect(createWorkflowMutationMock).not.toHaveBeenCalledWith(
            expect.objectContaining({
              workflowDefinition: MOCK_FETCHED_FOUNDATIONAL_AGENT.referenceWithVersion,
            }),
          );
          expect(createWorkflowMutationMock).toHaveBeenCalledWith(
            expect.objectContaining({ goal: 'test question' }),
          );
        });
      });

      describe('when the command requests the agent by ID only', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({
            command: createDuoChatCommand(DUO_CHAT_COMMAND_CHAT_START, {
              agent: { id: 'gid://gitlab/Agent/1' },
            }),
          });
        });

        it('shows the alert without an agent name', () => {
          expect(findAgentUnavailableAlert().props('agentName')).toBe('');
        });
      });

      describe('when the command sends its question automatically', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({
            command: createDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, {
              agent: { name: 'Data Analyst' },
              prompt: 'Analyze my pipeline',
            }),
          });
        });

        it('does not send the question', () => {
          expect(createWorkflowMutationMock).not.toHaveBeenCalled();
        });

        it('shows the alert', () => {
          expect(findAgentUnavailableAlert().props('agentName')).toBe('Data Analyst');
        });
      });

      describe('when a command arrives after the agents query failed', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({
            command: null,
            resolveAgents: async () => {
              rejectFoundationalAgents(new Error('Network error'));
              await waitForPromises();
            },
          });

          wrapper.vm.dispatch(mockUnavailableAgentCommand);
          await nextTick();
          await waitForPromises();
        });

        it('does not show the alert', () => {
          expect(findAgentUnavailableAlert().exists()).toBe(false);
        });

        it("does not show the command's welcome message", () => {
          expect(findDuoChat().props('emptyStateTitle')).toBeNull();
        });

        it('shows the alert again once the agents query succeeds', async () => {
          wrapper.setProps({ namespaceId: 'gid://gitlab/Group/2' });
          await waitForPromises();

          wrapper.vm.dispatch(mockUnavailableAgentCommand);
          await nextTick();
          await waitForPromises();

          expect(findAgentUnavailableAlert().exists()).toBe(true);
        });
      });

      describe("when the page's group decides", () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({
            propsData: { projectId: MOCK_PROJECT_ID },
            defaultProps: { defaultNamespaceGoverns: false },
          });
        });

        it('tells the alert the default namespace does not decide', () => {
          expect(findAgentUnavailableAlert().props('defaultNamespaceGoverns')).toBe(false);
        });
      });

      describe('on a self-managed instance', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({ propsData: { isSaas: false } });
        });

        it('tells the alert the instance is not GitLab.com', () => {
          expect(findAgentUnavailableAlert().props('isSaas')).toBe(false);
        });
      });

      describe('when duoChatRedesign is enabled', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({ glFeatures: { duoChatRedesign: true } });
        });

        it('shows the alert above the empty-state composer only', () => {
          expect(findNoticeSlot().findComponent(AgentUnavailableAlert).exists()).toBe(true);
          expect(findFooterSlot().findComponent(AgentUnavailableAlert).exists()).toBe(false);
        });

        it('moves the alert above the footer composer once the chat has messages', async () => {
          store.state.messages = [{ role: 'user', content: 'Hello' }];
          await nextTick();

          expect(findFooterSlot().findComponent(AgentUnavailableAlert).exists()).toBe(true);
        });
      });

      describe('when duoChatRedesign is disabled', () => {
        beforeEach(async () => {
          await mountWithUnavailableAgent({ glFeatures: { duoChatRedesign: false } });
        });

        it('shows the alert above the footer composer', () => {
          expect(findFooterSlot().findComponent(AgentUnavailableAlert).exists()).toBe(true);
        });
      });
    });

    describe('when the requested agent is in the loaded list', () => {
      beforeEach(async () => {
        pendingFoundationalAgentsMocks();
        createComponent({ propsData: { resourceId: MOCK_RESOURCE_ID } });

        await pushAgentCommand(DUO_FOUNDATIONAL_AGENT_MOCK.name);
        await resolveFoundational();
      });

      it('does not show the agent unavailable alert', () => {
        expect(findAgentUnavailableAlert().exists()).toBe(false);
      });
    });
  });
});
