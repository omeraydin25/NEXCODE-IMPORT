export const MOCK_PROJECT_ID = 'gid://gitlab/Project/123';
export const MOCK_NAMESPACE_ID = 'gid://gitlab/Group/456';

export const MOCK_CONFIGURED_AGENTS_RESPONSE = {
  data: {
    aiCatalogConfiguredItems: {
      nodes: [
        {
          id: 'Configured Item 5',
          pinnedVersionPrefix: '1.0.0',
          pinnedItemVersion: {
            id: 'AgentVersion 5',
            versionName: '1.0.0',
            tools: { nodes: [] },
            mcpTools: [],
          },
          item: {
            id: 'Agent 5',
            name: 'My Custom Agent',
            description: 'This is my custom agent',
            itemType: 'AGENT',
            foundational: false,
            latestVersion: {
              id: 'AgentVersion 5',
              versionName: '1.0.0',
            },
          },
        },
      ],
      pageInfo: {
        hasNextPage: false,
        hasPreviousPage: false,
        startCursor: 'start',
        endCursor: 'end',
      },
      __typename: 'AiCatalogItemConsumerConnection',
    },
  },
};

export const DUO_CHAT_AGENT_MOCK = {
  id: 'gid://gitlab/Ai::FoundationalChatAgent/chat',
  name: 'GitLab Duo Agent',
  description: 'Duo is your general development assistant',
  reference: 'chat',
  referenceWithVersion: 'chat',
  version: null,
  avatarUrl: '/assets/bot_avatars/gitlab-duo-agent.png',
  selectableInChat: true,
  tools: [],
  flowConfig: {
    flowConfigId: 'chat',
    flowConfigSchemaVersion: null,
    flowVersion: '^1.0.0',
  },
};

export const DUO_FOUNDATIONAL_AGENT_MOCK = {
  id: 'gid://gitlab/Ai::FoundationalChatAgent/agent-v1',
  name: 'Cool agent',
  description: 'An agent that makes things cooler',
  reference: 'agent',
  referenceWithVersion: 'agent/v1',
  version: 'v1',
  foundational: true,
  avatarUrl: '/assets/bot_avatars/gitlab-duo-agent.png',
  selectableInChat: true,
  tools: [],
  flowConfig: null,
};

export const MOCK_FOUNDATIONAL_CHAT_AGENTS_RESPONSE = {
  data: {
    aiFoundationalChatAgents: {
      nodes: [DUO_CHAT_AGENT_MOCK, DUO_FOUNDATIONAL_AGENT_MOCK],
    },
  },
};
