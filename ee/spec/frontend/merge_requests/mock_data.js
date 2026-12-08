const mockAgentPresenceUser = {
  id: 'gid://gitlab/User/7',
  username: 'nokafor',
  webPath: '/nokafor',
  state: 'active',
};

export const mockAgentPresence = {
  sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
  sessionWebPath: '/other-group/sessions-project/-/automate/agent-sessions/42',
  agentName: 'Developer Agent',
  agentCatalogWebPath: '/explore/ai-catalog/agents/3',
  triggerSource: 'HUMAN',
  user: mockAgentPresenceUser,
  userPermissions: { readDuoWorkflow: true },
};

export const mergeRequestAgentPresenceResponse = (agentPresence = mockAgentPresence) => ({
  data: {
    currentUser: { id: 'gid://gitlab/User/1', duoChatAvailable: true, __typename: 'CurrentUser' },
    project: {
      id: 'gid://gitlab/Project/1',
      mergeRequest: {
        id: 'gid://gitlab/MergeRequest/1',
        agentPresence: agentPresence && {
          ...agentPresence,
          user: agentPresence.user && { __typename: 'UserCore', ...agentPresence.user },
          userPermissions: {
            __typename: 'DuoWorkflowAgentPresencePermissions',
            ...agentPresence.userPermissions,
          },
          __typename: 'DuoWorkflowAgentPresence',
        },
        __typename: 'MergeRequest',
      },
      __typename: 'Project',
    },
  },
});
