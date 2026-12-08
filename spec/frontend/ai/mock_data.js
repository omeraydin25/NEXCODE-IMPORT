export const AgentActorLineStub = {
  name: 'AgentActorLine',
  props: {
    agentName: String,
    agentCatalogPath: String,
    sessionId: String,
    user: Object,
    triggerSource: String,
    canViewSession: Boolean,
    withAgentName: Boolean,
    boldAgentName: Boolean,
    sessionAction: String,
    sessionFailureReason: String,
  },
  template: '<span></span>',
};

export const mockRestAgentPresence = {
  session_id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
  agent_name: 'Developer Agent',
  agent_catalog_web_path: '/-/ai/catalog/agents/3',
  trigger_source: 'HUMAN',
  user: { id: 'gid://gitlab/User/7', username: 'nokafor', web_path: '/nokafor' },
  user_permissions: { read_duo_workflow: true },
};

export const mockGraphqlAgentPresence = {
  sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
  agentName: 'Developer Agent',
  agentCatalogWebPath: '/-/ai/catalog/agents/3',
  triggerSource: 'HUMAN',
  user: { id: 'gid://gitlab/User/7', username: 'nokafor', webPath: '/nokafor' },
  userPermissions: { readDuoWorkflow: true },
};
