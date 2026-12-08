export const mockSelfHostedModels = [
  {
    id: 'gid://gitlab/Ai::SelfHostedModel/1',
    name: 'Model 1',
    model: 'mistral',
    modelDisplayName: 'Mistral',
    releaseState: 'GA',
  },
  {
    id: 'gid://gitlab/Ai::SelfHostedModel/2',
    name: 'Model 2',
    model: 'codellama',
    modelDisplayName: 'Code Llama',
    releaseState: 'BETA',
  },
  {
    id: 'gid://gitlab/Ai::SelfHostedModel/3',
    name: 'Model 3',
    model: 'codegemma',
    modelDisplayName: 'CodeGemma',
    releaseState: 'BETA',
  },
  {
    id: 'gid://gitlab/Ai::SelfHostedModel/4',
    name: 'Model 4',
    model: 'gpt',
    modelDisplayName: 'GPT',
    releaseState: 'GA',
  },
  {
    id: 'gid://gitlab/Ai::SelfHostedModel/5',
    name: 'Model 5',
    model: 'claude_3',
    modelDisplayName: 'Claude',
    releaseState: 'GA',
  },
];

export const mockGitlabManagedModels = [
  {
    name: 'Claude Sonnet 4.0',
    ref: 'claude_sonnet_4_20250514',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  {
    name: 'Claude Sonnet 3.7',
    ref: 'claude_sonnet_3_7_20250219_vertex',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  {
    name: 'Claude Sonnet 4.6 - Anthropic',
    ref: 'claude_sonnet_4_6',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
];

export const mockDefaultGitlabModel = {
  name: 'Claude Sonnet 4.0',
  ref: 'claude_sonnet_4_20250514',
  modelProvider: 'Anthropic',
  modelDescription: 'Fast, cost-effective responses',
  costIndicator: '$$$',
  requiresPaidCredits: false,
};

export const mockLoadBalancedDefaultModel = {
  name: 'Claude Sonnet 4.6',
  ref: '__default__duo_agent_platform_agentic_chat',
  modelProvider: 'Load-balanced',
  modelDescription: 'Fast, cost-effective responses',
  costIndicator: '$$$',
  requiresPaidCredits: false,
};

export const mockModelsWithLoadBalancedDefault = [
  mockLoadBalancedDefaultModel,
  ...mockGitlabManagedModels,
];

export const mockCodeSuggestionsFeatureSettings = [
  {
    feature: 'code_generations',
    title: 'Code Generation',
    mainFeature: 'Code Suggestions',
    releaseState: 'GA',
    provider: 'vendored',
    selfHostedModel: null,
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
  {
    feature: 'code_completions',
    title: 'Code Completion',
    mainFeature: 'Code Suggestions',
    releaseState: 'GA',
    provider: 'disabled',
    selfHostedModel: null,
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
];

export const mockDuoChatFeatureSettings = [
  {
    feature: 'duo_chat_troubleshoot_job',
    title: 'Troubleshoot Job',
    mainFeature: 'GitLab Duo Chat',
    releaseState: 'EXPERIMENT',
    provider: 'self_hosted',
    selfHostedModel: {
      id: 'gid://gitlab/Ai::SelfHostedModel/1',
      name: 'Model 1',
      releaseState: 'GA',
    },
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
  {
    feature: 'duo_chat',
    title: 'General Chat',
    mainFeature: 'GitLab Duo Chat',
    releaseState: 'GA',
    provider: 'self_hosted',
    selfHostedModel: {
      id: 'gid://gitlab/Ai::SelfHostedModel/1',
      name: 'Model 1',
      releaseState: 'GA',
    },
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
  {
    feature: 'duo_chat_explain_code',
    title: 'Explain Code',
    mainFeature: 'GitLab Duo Chat',
    releaseState: 'BETA',
    provider: 'self_hosted',
    selfHostedModel: {
      id: 'gid://gitlab/Ai::SelfHostedModel/1',
      name: 'Model 1',
      releaseState: 'GA',
    },
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
];

export const mockInstanceModelSelectionFeatureSettings = mockDuoChatFeatureSettings.map(
  (setting) => ({
    ...setting,
    provider: 'vendored',
    selfHostedModel: null,
    gitlabModel: mockGitlabManagedModels[0],
    pinnedGitlabModel: {
      name: mockGitlabManagedModels[0].name,
      ref: mockGitlabManagedModels[0].ref,
    },
    defaultGitlabModel: mockGitlabManagedModels[0],
    validGitlabModels: { nodes: mockGitlabManagedModels },
  }),
);

const mockMergeRequestFeatureSettings = [
  {
    feature: 'summarize_review',
    title: 'Code Review Summary',
    mainFeature: 'GitLab Duo for merge requests',
    releaseState: 'BETA',
    provider: 'disabled',
    selfHostedModel: null,
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
  {
    feature: 'generate_commit_message',
    title: 'Merge Commit Message Generation',
    mainFeature: 'GitLab Duo for merge requests',
    releaseState: 'BETA',
    provider: 'self_hosted',
    selfHostedModel: {
      id: 'gid://gitlab/Ai::SelfHostedModel/1',
      name: 'Model 1',
      releaseState: 'GA',
    },
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
];

const mockIssueFeatureSettings = [
  {
    feature: 'duo_chat_summarize_comments',
    title: 'Discussion Summary',
    mainFeature: 'GitLab Duo for issues',
    releaseState: 'BETA',
    provider: 'disabled',
    selfHostedModel: null,
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
];

const mockDuoAgentPlatformFeatureSettings = [
  {
    feature: 'duo_agent_platform',
    title: 'GitLab Duo Agent Platform - all agents',
    mainFeature: 'GitLab Duo Agent Platform',
    releaseState: 'EXPERIMENT',
    provider: 'self_hosted',
    selfHostedModel: {
      id: 'gid://gitlab/Ai::SelfHostedModel/1',
      name: 'Model 1',
      releaseState: 'GA',
    },
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
];

export const mockAgenticChatFeatureSetting = {
  feature: 'duo_agent_platform_agentic_chat',
  title: 'GitLab Duo Agentic Chat',
  mainFeature: 'GitLab Duo Agent Platform',
  releaseState: 'GA',
  provider: 'vendored',
  selfHostedModel: null,
  validModels: { nodes: mockSelfHostedModels },
  gitlabModel: {
    name: 'Claude Sonnet 4.6 - Anthropic',
    ref: 'claude_sonnet_4_6',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  pinnedGitlabModel: {
    name: 'Claude Sonnet 4.6 - Anthropic',
    ref: 'claude_sonnet_4_6',
  },
  defaultGitlabModel: mockDefaultGitlabModel,
  validGitlabModels: { nodes: mockGitlabManagedModels },
  allowList: {
    enabled: true,
    models: {
      nodes: [
        {
          ref: 'claude_sonnet_4_20250514',
          name: 'Claude Sonnet 4.0',
          modelDescription: 'Fast, cost-effective responses',
          costIndicator: '$$$',
          requiresPaidCredits: false,
          allowed: true,
        },
        {
          ref: 'claude_sonnet_3_7_20250219_vertex',
          name: 'Claude Sonnet 3.7',
          modelDescription: 'Fast, cost-effective responses',
          costIndicator: '$$$',
          requiresPaidCredits: false,
          allowed: false,
        },
        {
          ref: 'claude_sonnet_4_6',
          name: 'Claude Sonnet 4.6 - Anthropic',
          modelProvider: 'Anthropic',
          modelDescription: 'Fast, cost-effective responses',
          costIndicator: '$$$',
          requiresPaidCredits: false,
          allowed: true,
        },
      ],
    },
  },
};

export const mockDuoDeveloperFeatureSetting = {
  feature: 'duo_developer',
  title: 'Duo Developer',
  provider: 'unassigned',
  validModels: { nodes: [] },
  validGitlabModels: { nodes: mockGitlabManagedModels },
  defaultGitlabModel: mockDefaultGitlabModel,
  gitlabModel: null,
  pinnedGitlabModel: null,
};

const mockOtherDuoFeaturesSettings = [
  {
    feature: 'glab_ask_git_command',
    title: 'GitLab Duo for CLI',
    mainFeature: 'Other GitLab Duo features',
    releaseState: 'BETA',
    provider: 'disabled',
    selfHostedModel: null,
    validModels: { nodes: mockSelfHostedModels },
    gitlabModel: null,
    pinnedGitlabModel: null,
    defaultGitlabModel: null,
    validGitlabModels: { nodes: [] },
    allowList: null,
  },
];

export const mockAiFeatureSettings = [
  ...mockCodeSuggestionsFeatureSettings,
  ...mockDuoChatFeatureSettings,
  ...mockMergeRequestFeatureSettings,
  ...mockIssueFeatureSettings,
  ...mockDuoAgentPlatformFeatureSettings,
  ...mockOtherDuoFeaturesSettings,
  mockAgenticChatFeatureSetting,
];
