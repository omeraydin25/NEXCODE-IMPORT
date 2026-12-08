import { nextTick } from 'vue';
import { getInstanceSlots } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { refreshCurrentPage } from '~/lib/utils/url_utility';
import NoNamespaceEmptyState from 'ee/ai/duo_agentic_chat/components/no_namespace_empty_state.vue';
import NoCreditsEmptyState from 'ee/ai/duo_agentic_chat/components/no_credits_empty_state.vue';
import ThreadLoadErrorEmptyState from 'ee/ai/duo_agentic_chat/components/thread_load_error_empty_state.vue';
import ThreadLoadingEmptyState from 'ee/ai/duo_agentic_chat/components/thread_loading_empty_state.vue';
import { clearThreadSnapshot } from 'ee/ai/duo_agentic_chat/utils/chat_thread_snapshot';
import { getSessionStorageValue } from '~/lib/utils/local_storage';
import ModelSelectDropdown from 'ee/ai/shared/feature_settings/model_select_dropdown.vue';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import { NO_RESOURCE_PERMISSIONS } from 'ee/ai/duo_agentic_chat/constants';
import { useStateManagerSetup, MOCK_WORKFLOW_ID } from './duo_agentic_chat_state_manager_setup';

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
    workflowEventsQueryMock,
    creditsAvailableQueryMock,
    findDuoChat,
    findCreditsExhaustedAlert,
    triggerStreamEvent,
    createComponent,
  } = useStateManagerSetup((state) => {
    ({ wrapper, store } = state);
  });

  describe('showErrorBannerMessage computed property', () => {
    const PREFERENCES_PATH = '/-/profile/preferences';

    const createComponentWithNamespaceConfig = ({
      defaultNamespaceSelected,
      preferencesPath = PREFERENCES_PATH,
      agentOrWorkflowDeletedError = '',
      namespaceSaveError = '',
    }) => {
      createComponent({
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected,
              preferencesPath,
            },
          },
        },
        data: { agentOrWorkflowDeletedError, namespaceSaveError },
      });
    };

    describe.each`
      defaultNamespaceSelected | agentOrWorkflowDeletedError | namespaceSaveError  | expectedError          | description
      ${false}                 | ${''}                       | ${''}               | ${''}                  | ${'returns empty string when namespace not selected (now handled by empty state)'}
      ${true}                  | ${''}                       | ${''}               | ${''}                  | ${'returns empty string when namespace is selected'}
      ${false}                 | ${'Agent was deleted'}      | ${''}               | ${'Agent was deleted'} | ${'shows agentOrWorkflowDeletedError'}
      ${true}                  | ${'Agent was deleted'}      | ${''}               | ${'Agent was deleted'} | ${'shows agentOrWorkflowDeletedError when namespace is selected'}
      ${false}                 | ${''}                       | ${'Unable to save'} | ${'Unable to save'}    | ${'shows namespaceSaveError'}
      ${false}                 | ${'Agent was deleted'}      | ${'Unable to save'} | ${'Unable to save'}    | ${'prioritizes namespaceSaveError over agentOrWorkflowDeletedError'}
    `(
      '$description',
      ({
        defaultNamespaceSelected,
        agentOrWorkflowDeletedError,
        namespaceSaveError,
        expectedError,
      }) => {
        it('returns correct error', () => {
          createComponentWithNamespaceConfig({
            defaultNamespaceSelected,
            agentOrWorkflowDeletedError,
            namespaceSaveError,
          });

          const errorProp = findDuoChat().props('error');
          expect(errorProp).toBe(expectedError);
        });
      },
    );
  });

  describe('showNoNamespaceEmptyState computed property', () => {
    const PREFERENCES_PATH = '/-/profile/preferences';

    const createComponentWithNamespaceConfig = ({
      defaultNamespaceSelected,
      preferencesPath = PREFERENCES_PATH,
    }) => {
      createComponent({
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected,
              preferencesPath,
            },
          },
        },
      });
    };

    describe('when namespace is not selected', () => {
      it('renders no-namespace empty state in CHAT view', () => {
        createComponentWithNamespaceConfig({
          defaultNamespaceSelected: false,
        });

        const duoChat = findDuoChat();
        const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

        expect(customEmptyState).toBeDefined();
      });

      it('disables the chat input', async () => {
        createComponentWithNamespaceConfig({
          defaultNamespaceSelected: false,
        });

        await nextTick();

        const duoChat = findDuoChat();

        expect(duoChat.props('chatState')).toMatchObject({
          isEnabled: false,
        });
      });
    });

    describe('when namespace is selected', () => {
      it('does not render no-namespace empty state', () => {
        createComponentWithNamespaceConfig({
          defaultNamespaceSelected: true,
        });

        const duoChat = findDuoChat();
        const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state'];

        expect(customEmptyState).toBeUndefined();
      });
    });

    describe('when NoNamespaceEmptyState emits save-error', () => {
      it('shows the message in the error banner', async () => {
        createComponentWithNamespaceConfig({
          defaultNamespaceSelected: false,
        });
        await waitForPromises();

        wrapper
          .findComponent(NoNamespaceEmptyState)
          .vm.$emit('save-error', 'Unable to save your namespace selection. Try again.');
        await nextTick();

        expect(findDuoChat().props('error')).toBe(
          'Unable to save your namespace selection. Try again.',
        );
      });

      it('clears the error banner when starting a new chat', async () => {
        createComponentWithNamespaceConfig({
          defaultNamespaceSelected: false,
        });
        await waitForPromises();

        wrapper
          .findComponent(NoNamespaceEmptyState)
          .vm.$emit('save-error', 'Unable to save your namespace selection. Try again.');
        await nextTick();

        expect(findDuoChat().props('error')).toBe(
          'Unable to save your namespace selection. Try again.',
        );

        // Initialization is driven by isNewChat, not the mode prop: flip it to
        // trigger onNewChat's cleanup.
        wrapper.setProps({ isNewChat: true });
        await nextTick();

        expect(findDuoChat().props('error')).toBe('');
      });
    });

    describe('when NoNamespaceEmptyState emits namespace-selected', () => {
      it('refreshes the page', async () => {
        createComponentWithNamespaceConfig({
          defaultNamespaceSelected: false,
        });
        await waitForPromises();

        expect(refreshCurrentPage).not.toHaveBeenCalled();

        wrapper.findComponent(NoNamespaceEmptyState).vm.$emit('namespace-selected');
        await nextTick();

        expect(refreshCurrentPage).toHaveBeenCalledTimes(1);
      });
    });
  });

  describe('empty state priority', () => {
    const PREFERENCES_PATH = '/-/profile/preferences';

    it('shows no-namespace empty state over no-credits when both conditions are true', async () => {
      creditsAvailableQueryMock.mockResolvedValue({
        data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
      });

      createComponent({
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected: false,
              preferencesPath: PREFERENCES_PATH,
            },
          },
        },
      });
      await waitForPromises();

      const duoChat = findDuoChat();
      const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

      expect(customEmptyState).toBeDefined();
    });

    it('shows no-credits empty state when namespace is selected but credits exhausted', async () => {
      creditsAvailableQueryMock.mockResolvedValue({
        data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
      });

      createComponent({
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected: true,
              preferencesPath: PREFERENCES_PATH,
            },
          },
        },
      });
      await waitForPromises();

      const duoChat = findDuoChat();
      const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

      expect(customEmptyState).toBeDefined();
    });

    it('shows no-namespace empty state over trial/subscription when both conditions are true', () => {
      createComponent({
        propsData: { trialActive: true },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected: false,
              preferencesPath: PREFERENCES_PATH,
            },
          },
        },
      });

      const duoChat = findDuoChat();
      const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

      expect(customEmptyState).toBeDefined();
    });

    it('shows no-credits empty state over trial/subscription when both conditions are true', async () => {
      creditsAvailableQueryMock.mockResolvedValue({
        data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
      });

      createComponent({
        propsData: { trialActive: true },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected: true,
              preferencesPath: PREFERENCES_PATH,
            },
          },
        },
      });
      await waitForPromises();

      const duoChat = findDuoChat();
      const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

      expect(customEmptyState).toBeDefined();
    });

    describe('thread load retry and error states', () => {
      const errorText = 'Network timeout occurred';
      const RETRY_DELAY_MS = 10000;

      it('shows the loading state over no-namespace empty state while a retry is in progress', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent({
          provide: {
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              defaultProps: {
                defaultNamespaceSelected: false,
                preferencesPath: PREFERENCES_PATH,
              },
            },
          },
        });
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);
        expect(wrapper.findComponent(NoNamespaceEmptyState).exists()).toBe(false);
      });

      it('shows the error state over no-namespace empty state once retries are exhausted', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent({
          provide: {
            chatConfiguration: {
              title: 'GitLab Duo Agentic Chat',
              defaultProps: {
                defaultNamespaceSelected: false,
                preferencesPath: PREFERENCES_PATH,
              },
            },
          },
        });
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();
        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(true);
        expect(wrapper.findComponent(NoNamespaceEmptyState).exists()).toBe(false);
      });

      it('shows the loading state over no-credits empty state while a retry is in progress', async () => {
        creditsAvailableQueryMock.mockResolvedValue({
          data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
        });
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue(new Error(errorText));

        createComponent();
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);
        expect(wrapper.findComponent(NoCreditsEmptyState).exists()).toBe(false);
      });

      it('shows the error state over no-credits empty state once retries are exhausted', async () => {
        creditsAvailableQueryMock.mockResolvedValue({
          data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
        });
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
        expect(wrapper.findComponent(NoCreditsEmptyState).exists()).toBe(false);
      });

      it('shows the error state immediately, without retrying, on a permission error', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValue({
          graphQLErrors: [{ message: 'Forbidden', extensions: { code: NO_RESOURCE_PERMISSIONS } }],
        });

        createComponent();
        await waitForPromises();

        expect(workflowEventsQueryMock).toHaveBeenCalledTimes(1);
        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(true);
        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(false);
      });

      it('resets the loading state when a retry attempt resolves via a non-permission handler', async () => {
        getSessionStorageValue.mockReturnValueOnce({
          exists: true,
          value: { workflowId: MOCK_WORKFLOW_ID },
        });
        workflowEventsQueryMock.mockRejectedValueOnce(new Error(errorText)).mockRejectedValueOnce({
          graphQLErrors: [
            { message: 'Workflow not found', extensions: { code: 'WORKFLOW_NOT_FOUND' } },
          ],
        });

        createComponent();
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(true);

        jest.advanceTimersByTime(RETRY_DELAY_MS);
        await waitForPromises();

        expect(wrapper.findComponent(ThreadLoadingEmptyState).exists()).toBe(false);
        expect(wrapper.findComponent(ThreadLoadErrorEmptyState).exists()).toBe(false);
        expect(clearThreadSnapshot).toHaveBeenCalledWith(MOCK_WORKFLOW_ID);
      });
    });

    // Messages are set via direct store mutation because clearActiveWorkflow()
    // wipes messages set via initialState during mount (no stream is connected
    // in tests). Mutating after mount ensures messages survive the wipe.
    describe('credits exhausted banner', () => {
      it('shows the credits exhausted alert when out of credits and messages exist', async () => {
        creditsAvailableQueryMock.mockResolvedValue({
          data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
        });
        createComponent();
        await waitForPromises();
        store.state.messages = [{ role: 'user', content: 'Hello' }];
        await nextTick();

        expect(findCreditsExhaustedAlert().exists()).toBe(true);
      });

      it('does not show the credits exhausted alert when out of credits but no messages exist', () => {
        createComponent({ data: { hasCredits: false } });

        expect(findCreditsExhaustedAlert().exists()).toBe(false);
      });

      it('does not show the credits exhausted alert when credits are available', async () => {
        createComponent();
        store.state.messages = [{ role: 'user', content: 'Hello' }];
        await nextTick();

        expect(findCreditsExhaustedAlert().exists()).toBe(false);
      });

      it('passes props to the alert', async () => {
        creditsAvailableQueryMock.mockResolvedValue({
          data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
        });
        createComponent({
          propsData: {
            isTrial: true,
            isFreeAddonCreditsUser: true,
            purchaseCreditsPath: '/buy',
            canBuyAddon: true,
          },
        });
        await waitForPromises();
        store.state.messages = [{ role: 'user', content: 'Hello' }];
        await nextTick();

        const alert = findCreditsExhaustedAlert();
        expect(alert.props('isTrial')).toBe(true);
        expect(alert.props('isFreeAddonCreditsUser')).toBe(true);
        expect(alert.props('hasAgenticToggle')).toBe(false);
        expect(alert.props('purchaseCreditsPath')).toBe('/buy');
        expect(alert.props('canBuyAddon')).toBe(true);
      });
    });

    it('shows trial/subscription empty state when namespace selected and credits available', () => {
      createComponent({
        propsData: { trialActive: true },
        provide: {
          chatConfiguration: {
            title: 'GitLab Duo Agentic Chat',
            defaultProps: {
              defaultNamespaceSelected: true,
              preferencesPath: PREFERENCES_PATH,
            },
          },
        },
      });

      const duoChat = findDuoChat();
      const customEmptyState = getInstanceSlots(duoChat.vm)['custom-empty-state']({});

      expect(customEmptyState).toBeDefined();
    });
  });

  describe('Credit limitation', () => {
    describe('when credits are unavailable on load', () => {
      beforeEach(async () => {
        creditsAvailableQueryMock.mockResolvedValue({
          data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
        });

        createComponent();
        await waitForPromises();
      });

      it('disables chat when credits are exhausted', () => {
        const duoChat = findDuoChat();

        expect(duoChat.props('chatState')).toMatchObject({
          isEnabled: false,
          reason: '',
        });
      });

      it('hides model selector when userModelSelectionEnabled is true', async () => {
        creditsAvailableQueryMock.mockResolvedValue({
          data: { gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null },
        });

        createComponent({
          propsData: {
            userModelSelectionEnabled: true,
          },
        });
        await waitForPromises();

        const modelSelector = wrapper.findComponent(ModelSelectDropdown);
        expect(modelSelector.exists()).toBe(false);
      });

      it('renders custom empty state in duo chat', () => {
        const duoChat = findDuoChat();
        const customEmptyStateSlot = getInstanceSlots(duoChat.vm)['custom-empty-state'];

        expect(customEmptyStateSlot).toBeDefined();
        expect(typeof customEmptyStateSlot).toBe('function');

        const customEmptyState = customEmptyStateSlot({});
        expect(customEmptyState).toBeDefined();
      });
    });

    describe('when credits are available on load', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('passes enabled chatState to duo chat component', () => {
        const duoChat = findDuoChat();

        expect(duoChat.props('chatState')).toMatchObject({
          isEnabled: true,
        });
      });

      it('shows model selector when userModelSelectionEnabled is true', async () => {
        createComponent({
          propsData: {
            userModelSelectionEnabled: true,
          },
        });
        await waitForPromises();

        const modelSelector = wrapper.findComponent(ModelSelectDropdown);
        expect(modelSelector.exists()).toBe(true);
      });
    });

    describe('runtime credit exhaustion', () => {
      describe('and the code is 1008 (insufficient credits)', () => {
        beforeEach(async () => {
          createComponent({
            propsData: {
              userModelSelectionEnabled: true,
            },
          });
          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'test message' }));
          await waitForPromises();

          triggerStreamEvent('close', {
            type: 'close',
            code: 1008,
            reason: 'Insufficient credits: quota exceeded',
          });
          await waitForPromises();
          await nextTick();
        });

        it('disables chat when credits are exhausted', () => {
          const duoChat = findDuoChat();

          expect(duoChat.props('chatState')).toMatchObject({
            isEnabled: false,
            reason: '',
          });
        });

        it('hides model selector', () => {
          const modelSelector = wrapper.findComponent(ModelSelectDropdown);
          expect(modelSelector.exists()).toBe(false);
        });
      });

      describe('and the code is 1008 with USAGE_BILLING_FORBIDDEN reason', () => {
        beforeEach(async () => {
          createComponent({
            propsData: {
              userModelSelectionEnabled: true,
            },
          });
          findDuoChat().vm.$emit('send-chat-prompt', createUserPrompt({ text: 'test message' }));
          await waitForPromises();

          triggerStreamEvent('close', {
            type: 'close',
            code: 1008,
            reason: 'USAGE_BILLING_FORBIDDEN: Usage billing not available',
          });
          await waitForPromises();
          await nextTick();
        });

        it('disables chat with billing forbidden message', () => {
          expect(findDuoChat().props('chatState')).toMatchObject({
            isEnabled: false,
            reason: expect.stringContaining('contact your administrator'),
          });
        });
      });
    });
  });
});
