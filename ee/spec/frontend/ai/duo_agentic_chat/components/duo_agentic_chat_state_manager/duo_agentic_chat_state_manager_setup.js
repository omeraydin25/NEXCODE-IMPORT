import {
  createDuoChatCommand,
  DUO_CHAT_COMMAND_CHAT_START,
  DUO_CHAT_COMMAND_CONTEXT_SET,
  DUO_CHAT_COMMAND_PROMPT_SEND,
} from '@gitlab-mfe/context';
import Vue from 'vue';
// eslint-disable-next-line no-restricted-imports
import Vuex from 'vuex';
import VueApollo from 'vue-apollo';
import { parseDocument } from 'yaml';
import ChatLoadingState from 'ee/ai/components/chat_loading_state.vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import storeMutations from 'ee/ai/tanuki_bot/store/mutations';
import * as storeActions from 'ee/ai/tanuki_bot/store/actions';
import getAiChatContextPresets from 'ee/ai/graphql/get_ai_chat_context_presets.query.graphql';
import getAiChatAvailableModels from 'ee/ai/graphql/get_ai_chat_available_models.query.graphql';
import getConfiguredAgents from 'ee/ai/graphql/get_configured_agents.query.graphql';
import getAgentFlowConfig from 'ee/ai/graphql/get_agent_flow_config.query.graphql';
import getFoundationalChatAgents from 'ee/ai/graphql/get_foundational_chat_agents.graphql';
import getFlowStatus from 'ee/ai/graphql/get_flow_status.query.graphql';
import duoWorkflowMutation from 'ee/ai/graphql/duo_workflow.mutation.graphql';
import updateWebSearchMutation from 'ee/ai/graphql/update_duo_workflow_web_search.mutation.graphql';
import getWorkflowLatestCheckpointQuery from 'ee/ai/graphql/get_workflow_latest_checkpoint.query.graphql';
import getWorkflowBranchesQuery from 'ee/ai/graphql/get_workflow_branches.query.graphql';
import getWorkflowMessageLineageQuery from 'ee/ai/graphql/get_workflow_message_lineage.query.graphql';
import getGitlabCreditsStatusQuery from 'ee/ai/graphql/get_gitlab_credits_status.query.graphql';
import PromptInputActions from 'ee/ai/duo_agentic_chat/components/prompt_input_actions.vue';
import DuoAgenticChatStateManager from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager.vue';
import DuoAgenticChatView from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_view.vue';
import { WorkflowUtils } from 'ee/ai/duo_agentic_chat/utils/workflow_utils';
import { ChatMessageUtils } from 'ee/ai/shared/utils/chat_message_utils';
import {
  getCurrentModel,
  getDefaultModel,
  getModel,
  saveModel,
  isModelSelectionDisabled as checkModelSelectionDisabled,
} from 'ee/ai/shared/utils/chat_model_selection_utils';
import * as WorkflowSocketUtils from 'ee/ai/duo_agentic_chat/websocket/workflow_utils';
import { loadThreadSnapshot } from 'ee/ai/duo_agentic_chat/utils/chat_thread_snapshot';
import { loadWebSearchPreference } from 'ee/ai/duo_agentic_chat/utils/web_search_preference';
import CreditGatedModelCard from 'ee/ai/duo_agentic_chat/components/credit_gated_model_card.vue';
import CreditsExhaustedAlert from 'ee/ai/duo_agentic_chat/components/credits_exhausted_alert.vue';
import AgentUnavailableAlert from 'ee/ai/duo_agentic_chat/components/agent_unavailable_alert.vue';
import ConnectionErrorAlert from 'ee/ai/duo_agentic_chat/components/connection_error_alert.vue';
import { getSessionStorageValue } from '~/lib/utils/local_storage';
import PromptQueue from 'ee/ai/duo_agentic_chat/components/prompt_queue.vue';
import {
  DUO_WORKFLOW_ADDITIONAL_CONTEXT_REPOSITORY,
  DUO_WORKFLOW_STATUS_FINISHED,
} from 'ee/ai/constants';
import { workflowStreamFactory } from 'ee/ai/duo_agentic_chat/websocket/workflow_stream_factory';
import {
  MOCK_AI_CHAT_AVAILABLE_MODELS_RESPONSE,
  MOCK_GITLAB_DEFAULT_MODEL_ITEM,
  MOCK_CONFIGURED_AGENTS_RESPONSE,
  MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE,
  MOCK_FLOW_CONFIG_RESPONSE,
  MOCK_FETCHED_FOUNDATIONAL_AGENT,
} from '../mock_data';

export const MOCK_PROJECT_ID = 'gid://gitlab/Project/123';

export const MOCK_NAMESPACE_ID = 'gid://gitlab/Group/456';

export const MOCK_RESOURCE_ID = 'gid://gitlab/Resource/789';

export const MOCK_WORKFLOW_ID = 'gid://gitlab/Ai::DuoWorkflows::Workflow/456';

export const MOCK_USER_MESSAGE = {
  content: 'How can I optimize my CI pipeline?',
  role: 'user',
  requestId: `${MOCK_WORKFLOW_ID}-0-user`,
};

export const MOCK_QUESTION_CATEGORIES = [
  {
    key: 'merge_request',
    title: '!42',
    contextual: true,
    questions: ['What changed in this diff?'],
  },
  {
    key: 'get_started',
    title: 'Get started',
    contextual: false,
    questions: ['Help me make my CI pipelines run faster'],
  },
  {
    key: 'development',
    title: 'Development',
    contextual: false,
    questions: ['Show me automated testing strategies'],
  },
];

export const MOCK_CONTEXT_PRESETS_RESPONSE = {
  data: {
    aiChatContextPresets: {
      questions: [
        'How can I optimize my CI pipeline?',
        'What are best practices for merge requests?',
        'How do I set up a workflow for my project?',
        'What are the advantages of using GitLab CI/CD?',
      ],
      questionCategories: MOCK_QUESTION_CATEGORIES,
    },
  },
};

export const MOCK_CREATE_WORKFLOW_MUTATION_RESPONSE = {
  data: {
    aiDuoWorkflowCreate: {
      workflow: { id: MOCK_WORKFLOW_ID },
      errors: [],
    },
  },
};

export const MOCK_UPDATE_WEB_SEARCH_MUTATION_RESPONSE = {
  data: {
    updateDuoWorkflowWebSearch: {
      workflow: { id: MOCK_WORKFLOW_ID },
      errors: [],
    },
  },
};

export const MOCK_WORKFLOW_EVENTS_RESPONSE = {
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
        latestCheckpoint: {
          workflowGoal: '',
          workflowStatus: 'completed',
          errors: null,
          duoMessages: [],
        },
      },
    ],
  },
};

export const MOCK_WORKFLOW_EVENTS_ARCHIVED_RESPONSE = {
  duoWorkflowWorkflows: {
    nodes: [
      {
        ...MOCK_WORKFLOW_EVENTS_RESPONSE.duoWorkflowWorkflows.nodes[0],
        archived: true,
        stalled: false,
      },
    ],
  },
};

export const MOCK_WORKFLOW_EVENTS_EMPTY_RESPONSE = {
  duoWorkflowWorkflows: {
    nodes: [],
  },
};

export const MOCK_WORKFLOW_EVENTS_RESPONSE_WITH_FOUNDATIONAL_AGENT = {
  duoWorkflowWorkflows: {
    nodes: [
      {
        id: 'workflow-1',
        status: 'completed',
        title: null,
        aiCatalogItemVersionId: '',
        workflowDefinition: MOCK_FETCHED_FOUNDATIONAL_AGENT.referenceWithVersion,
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
};

export const MOCK_TRANSFORMED_MESSAGES = [
  {
    content: 'Hello, how can I help?',
    role: 'assistant',
    requestId: '456-1-agent',
    message_type: 'agent',
  },
];

export const MOCK_PARSED_FLOW_CONFIG = { components: [{ name: 'test', type: 'agent' }] };

export const MOCK_UTILS_SETUP = () => {
  ChatMessageUtils.transformChatMessages.mockReturnValue(MOCK_TRANSFORMED_MESSAGES);
  ChatMessageUtils.normalizeDuoMessages.mockReturnValue([]);
  WorkflowUtils.parseWorkflowData.mockReturnValue({
    workflowGoal: '',
    workflowStatus: 'completed',
    errors: null,
    duoMessages: [],
  });
  parseDocument.mockReturnValue(MOCK_PARSED_FLOW_CONFIG);

  getCurrentModel.mockReturnValue(MOCK_GITLAB_DEFAULT_MODEL_ITEM);
  getDefaultModel.mockReturnValue(MOCK_GITLAB_DEFAULT_MODEL_ITEM);
  // getModel needs to search arrays by value, simple Array.find helper
  getModel.mockImplementation((models, value) => models?.find((m) => m.value === value));
  saveModel.mockReturnValue(true);
  checkModelSelectionDisabled.mockReturnValue(false);

  jest
    .spyOn(WorkflowSocketUtils, 'buildWebsocketUrl')
    .mockReturnValue('/api/v4/ai/duo_workflows/ws');
  jest.spyOn(WorkflowSocketUtils, 'buildStartRequest').mockReturnValue({
    startRequest: {
      workflowID: '456',
      clientVersion: '1.0',
      workflowDefinition: 'chat',
      goal: '',
      approval: {},
    },
  });
  jest.spyOn(WorkflowSocketUtils, 'processWorkflowMessage');
};

export const expectedPageContextItem = {
  id: 'page-context',
  content: `<current_gitlab_page_url>http://test.host/</current_gitlab_page_url>
<current_gitlab_page_title></current_gitlab_page_title>`,
  category: DUO_WORKFLOW_ADDITIONAL_CONTEXT_REPOSITORY,
  metadata: JSON.stringify({
    title: 'Current page',
    enabled: true,
    icon: 'link',
    secondaryText: 'Page context /',
    subType: 'open_tab',
    subTypeLabel: 'Current page',
    projectPath: '',
    pagePath: '/',
  }),
};

export const orbitContextEnvelope = (orbitEnabled = false) => ({
  category: 'orbit_context',
  content: JSON.stringify({ orbit_enabled: orbitEnabled }),
  metadata: '{}',
});

export const expectedAdditionalContext = [expectedPageContextItem];

Vue.use(Vuex);

Vue.use(VueApollo);

// Registers the shared hooks and returns the shared helpers. `syncState` gets the
// current wrapper and store whenever they change, so specs keep plain locals.
export const useStateManagerSetup = (syncState) => {
  let wrapper;
  let store;

  const sendCommand = (type, payload) => wrapper.vm.dispatch(createDuoChatCommand(type, payload));
  const sendPrompt = (prompt, agent) =>
    sendCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt, ...(agent && { agent }) });
  const startChat = (payload) => sendCommand(DUO_CHAT_COMMAND_CHAT_START, payload);
  const setContext = (category, content) =>
    sendCommand(DUO_CHAT_COMMAND_CONTEXT_SET, { category, content });

  const actionSpies = {
    addDuoChatMessage: jest.fn((context, message) => {
      // Use the real action implementation
      storeActions.addDuoChatMessage(context, message);
    }),
    setMessages: jest.fn((context, messages = []) => {
      // Directly commit to store instead of async dispatches to avoid timing issues
      context.commit('CLEAN_MESSAGES');
      messages?.forEach((msg) => {
        storeActions.addDuoChatMessage(context, msg);
      });
    }),
    setCurrentAgent: jest.fn((context, agent) => {
      storeActions.setCurrentAgent(context, agent);
    }),
  };

  const docsUrlHost = 'docs.gitlab.com';
  const contextPresetsQueryHandlerMock = jest.fn().mockResolvedValue(MOCK_CONTEXT_PRESETS_RESPONSE);
  const availableModelsQueryHandlerMock = jest
    .fn()
    .mockResolvedValue(MOCK_AI_CHAT_AVAILABLE_MODELS_RESPONSE);
  const configuredAgentsQueryMock = jest.fn().mockResolvedValue(MOCK_CONFIGURED_AGENTS_RESPONSE);
  const aiFoundationalChatAgentsQueryMock = jest
    .fn()
    .mockResolvedValue(MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE);
  const agentFlowConfigQueryMock = jest.fn().mockResolvedValue(MOCK_FLOW_CONFIG_RESPONSE);
  const flowStatusResponse = (status) => ({
    data: {
      duoWorkflowWorkflows: {
        edges: [
          {
            node: {
              id: '1',
              status,
            },
          },
        ],
      },
    },
  });
  const DEFAULT_FLOW_STATUS_RESPONSE = flowStatusResponse(DUO_WORKFLOW_STATUS_FINISHED);
  const flowStatusQueryMock = jest.fn().mockResolvedValue(DEFAULT_FLOW_STATUS_RESPONSE);
  const createWorkflowMutationMock = jest
    .fn()
    .mockResolvedValue(MOCK_CREATE_WORKFLOW_MUTATION_RESPONSE);
  const updateWebSearchMutationMock = jest
    .fn()
    .mockResolvedValue(MOCK_UPDATE_WEB_SEARCH_MUTATION_RESPONSE);
  const workflowEventsQueryMock = jest
    .fn()
    .mockResolvedValue({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });
  const workflowBranchesQueryMock = jest
    .fn()
    .mockResolvedValue({ data: { duoWorkflowBranches: [] } });
  const MOCK_WORKFLOW_MESSAGE_LINEAGE_RESPONSE = {
    duoWorkflowWorkflows: {
      nodes: [
        {
          id: MOCK_WORKFLOW_ID,
          latestCheckpoint: {
            messages: { nodes: [], pageInfo: { startCursor: null, hasPreviousPage: false } },
          },
        },
      ],
    },
  };
  const workflowMessageLineageQueryMock = jest
    .fn()
    .mockResolvedValue({ data: MOCK_WORKFLOW_MESSAGE_LINEAGE_RESPONSE });
  const creditsAvailableQueryMock = jest.fn().mockResolvedValue({
    data: { gitlabCreditsAvailable: true, gitlabCreditsUnavailableReason: null },
  });

  const findDuoChat = () => wrapper.findComponent(DuoAgenticChatView);
  const findPromptInputActions = () => wrapper.findComponent(PromptInputActions);
  const findChatLoadingState = () => wrapper.findComponent(ChatLoadingState);
  const findCreditsExhaustedAlert = () => wrapper.findComponent(CreditsExhaustedAlert);
  const findCreditGatedModelCard = () => wrapper.findComponent(CreditGatedModelCard);
  const findConnectionErrorAlert = () => wrapper.findComponent(ConnectionErrorAlert);
  const findAgentUnavailableAlert = () => wrapper.findComponent(AgentUnavailableAlert);

  const triggerStreamEvent = (eventType, data) => {
    const subscribeCalls = workflowStreamFactory.getWorkflowStream().subscribe.mock.calls;
    const uniqueCallbacks = [
      ...new Set(subscribeCalls.filter(([type]) => type === eventType).map(([, cb]) => cb)),
    ];
    uniqueCallbacks.forEach((callback) => callback(data));
  };
  const snapshotMessages = [
    { role: 'user', content: 'Cached user message', ts: 1000 },
    { role: 'assistant', content: 'Cached assistant reply', ts: 2000 },
  ];
  const threadSnapshotWithMessages = {
    v: 1,
    convoId: '456',
    lastTs: 2000,
    messages: snapshotMessages,
  };
  const threadSnapshotEmpty = null;

  const createComponent = ({
    initialState = {},
    propsData = {},
    data = {},
    apolloHandlers = [[getAiChatAvailableModels, availableModelsQueryHandlerMock]],
    provide = {},
    stubs = {},
    mountFn = shallowMountExtended,
    isNewChat = false,
  } = {}) => {
    store = new Vuex.Store({
      mutations: storeMutations,
      actions: actionSpies,
      state: {
        messages: [],
        toolMessage: '',
        currentAgent: null,
        ...initialState,
      },
    });

    const apolloProvider = createMockApollo([
      [getAiChatContextPresets, contextPresetsQueryHandlerMock],
      [getConfiguredAgents, configuredAgentsQueryMock],
      [getFoundationalChatAgents, aiFoundationalChatAgentsQueryMock],
      [getAgentFlowConfig, agentFlowConfigQueryMock],
      [getFlowStatus, flowStatusQueryMock],
      [duoWorkflowMutation, createWorkflowMutationMock],
      [updateWebSearchMutation, updateWebSearchMutationMock],
      [getWorkflowLatestCheckpointQuery, workflowEventsQueryMock],
      [getWorkflowBranchesQuery, workflowBranchesQueryMock],
      [getWorkflowMessageLineageQuery, workflowMessageLineageQueryMock],
      [getGitlabCreditsStatusQuery, creditsAvailableQueryMock],
      ...apolloHandlers,
    ]);

    const defaultProvide = {
      chatConfiguration: {
        title: 'GitLab Duo Agentic Chat',
        isClassicAvailable: false,
        defaultProps: {
          defaultNamespaceSelected: true,
        },
      },
      activeTabData: {
        props: {
          isClassicAvailable: false,
        },
      },
      ...provide,
    };

    wrapper = mountFn(DuoAgenticChatStateManager, {
      store,
      apolloProvider,
      propsData: {
        userId: 'gid://gitlab/User/1',
        exploreAiCatalogPath: '/-/ai/catalog',
        isNewChat,
        ...propsData,
      },
      provide: defaultProvide,
      // PromptQueue renders nothing and owns the queued-prompt logic under test,
      // so it is always rendered for real rather than stubbed out.
      stubs: { PromptQueue, ...stubs },
      data() {
        return data;
      },
    });

    syncState({ wrapper, store });
  };

  beforeEach(() => {
    loadThreadSnapshot.mockReturnValue(threadSnapshotEmpty);
    loadWebSearchPreference.mockReturnValue(false);
    MOCK_UTILS_SETUP();
    // Reset Apollo handler mocks to default values
    createWorkflowMutationMock.mockResolvedValue(MOCK_CREATE_WORKFLOW_MUTATION_RESPONSE);
    workflowEventsQueryMock.mockResolvedValue({ data: MOCK_WORKFLOW_EVENTS_RESPONSE });
    flowStatusQueryMock.mockResolvedValue(DEFAULT_FLOW_STATUS_RESPONSE);
    workflowMessageLineageQueryMock.mockResolvedValue({
      data: MOCK_WORKFLOW_MESSAGE_LINEAGE_RESPONSE,
    });
    workflowBranchesQueryMock.mockClear();
    workflowBranchesQueryMock.mockResolvedValue({ data: { duoWorkflowBranches: [] } });
    creditsAvailableQueryMock.mockResolvedValue({
      data: { gitlabCreditsAvailable: true, gitlabCreditsUnavailableReason: null },
    });
    // In the default state, there isn't workflowId registered in session storage
    getSessionStorageValue.mockReturnValue({ exists: false, value: null });
  });

  return {
    sendCommand,
    sendPrompt,
    startChat,
    setContext,
    actionSpies,
    docsUrlHost,
    contextPresetsQueryHandlerMock,
    availableModelsQueryHandlerMock,
    configuredAgentsQueryMock,
    aiFoundationalChatAgentsQueryMock,
    agentFlowConfigQueryMock,
    flowStatusResponse,
    DEFAULT_FLOW_STATUS_RESPONSE,
    flowStatusQueryMock,
    createWorkflowMutationMock,
    updateWebSearchMutationMock,
    workflowEventsQueryMock,
    workflowBranchesQueryMock,
    MOCK_WORKFLOW_MESSAGE_LINEAGE_RESPONSE,
    workflowMessageLineageQueryMock,
    creditsAvailableQueryMock,
    findDuoChat,
    findPromptInputActions,
    findChatLoadingState,
    findCreditsExhaustedAlert,
    findCreditGatedModelCard,
    findConnectionErrorAlert,
    findAgentUnavailableAlert,
    triggerStreamEvent,
    snapshotMessages,
    threadSnapshotWithMessages,
    threadSnapshotEmpty,
    createComponent,
  };
};
