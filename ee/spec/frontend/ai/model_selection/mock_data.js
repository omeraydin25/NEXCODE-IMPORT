import { GITLAB_DEFAULT_MODEL } from 'ee/ai/model_selection/constants';

export const mockListItems = [
  {
    value: 'claude_3_5_sonnet_20240620',
    text: 'Claude Sonnet 3.5',
    provider: 'Anthropic',
    description: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  {
    value: 'claude_3_7_sonnet_20240620',
    text: 'Claude Sonnet 3.7',
    provider: 'Anthropic',
    description: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  {
    value: 'claude_3_haiku_20240307',
    text: 'Claude Haiku 3',
    provider: 'Anthropic',
    description: 'Earlier generation model for high-volume tasks.',
    costIndicator: '$',
    requiresPaidCredits: false,
  },
  {
    value: GITLAB_DEFAULT_MODEL,
    text: 'Claude Sonnet 3.7 - Default',
    provider: 'Anthropic',
    description: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
];

const selectableModels = [
  {
    ref: 'claude_sonnet_3_7_20250219',
    name: 'Claude Sonnet 3.7',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  {
    ref: 'claude_3_5_sonnet_20240620',
    name: 'Claude Sonnet 3.5',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  {
    ref: 'claude_3_haiku_20240307',
    name: 'Claude Haiku 3',
    modelProvider: 'Anthropic',
    modelDescription: 'Earlier generation model for high-volume tasks.',
    costIndicator: '$',
    requiresPaidCredits: false,
  },
];

export const mockCodeSuggestionsFeatureSettings = [
  {
    feature: 'code_completions',
    title: 'Code Completion',
    mainFeature: 'Code Suggestions',
    selectedModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
    },
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
  {
    feature: 'code_generations',
    title: 'Code Generation',
    mainFeature: 'Code Suggestions',
    selectedModel: {
      ref: GITLAB_DEFAULT_MODEL,
      name: 'GitLab default model',
      modelProvider: 'Anthropic',
    },
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
];

export const mockDuoChatFeatureSettings = [
  {
    feature: 'duo_chat',
    title: 'General Chat',
    mainFeature: 'GitLab Duo Chat',
    selectedModel: null,
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
];

const mockLoadBalancedDefaultModel = {
  ref: '__default__duo_agent_platform_agentic_chat',
  name: 'Claude Sonnet 4.6',
  modelProvider: 'Load-balanced',
  modelDescription: 'Fast, cost-effective responses.',
  costIndicator: '$$$',
  requiresPaidCredits: false,
};

export const mockLoadBalancedAgenticChatFeatureSettings = [
  {
    feature: 'duo_agent_platform_agentic_chat',
    title: 'GitLab Duo Agentic Chat',
    mainFeature: 'GitLab Duo Agent Platform',
    selectedModel: null,
    defaultModel: mockLoadBalancedDefaultModel,
    selectableModels: [mockLoadBalancedDefaultModel, ...selectableModels],
    allowList: null,
  },
];

// A section mixing a load-balanced sub-feature with a normal one whose current
// default is one of its own selectable models. Guards against skipping that
// normal model just because the section has load-balanced defaults enabled.
export const mockMixedLoadBalancedFeatureSettings = [
  mockLoadBalancedAgenticChatFeatureSettings[0],
  {
    feature: 'duo_chat',
    title: 'General Chat',
    mainFeature: 'GitLab Duo Chat',
    selectedModel: null,
    defaultModel: selectableModels[0],
    selectableModels,
    allowList: null,
  },
];

export const mockMergeRequestFeatureSettings = [
  {
    feature: 'summarize_review',
    title: 'Code Review Summary',
    mainFeature: 'GitLab Duo for merge requests',
    selectedModel: null,
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
  {
    feature: 'generate_commit_message',
    title: 'Merge Commit Message Generation',
    mainFeature: 'GitLab Duo for merge requests',
    selectedModel: null,
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
];

export const mockIssueFeatureSettings = [
  {
    feature: 'duo_chat_summarize_comments',
    title: 'Discussion Summary',
    mainFeature: 'GitLab Duo for issues',
    selectedModel: {
      ref: 'claude_3_5_sonnet_20240620',
      name: 'Claude Sonnet 3.5',
      modelProvider: 'Anthropic',
    },
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
];

export const mockDuoAgentPlatformSettings = [
  {
    feature: 'duo_agent_platform',
    title: 'GitLab Duo Agent Platform - all agents',
    mainFeature: 'GitLab Duo Agent Platform',
    selectedModel: {
      ref: 'claude_3_5_sonnet_20240620',
      name: 'Claude Sonnet 3.5',
      modelProvider: 'Anthropic',
    },
    defaultModel: {
      ref: 'claude_sonnet_4_20250514',
      name: 'Claude Sonnet 4.0',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
];

export const mockAgenticChatFeatureSetting = {
  feature: 'duo_agent_platform_agentic_chat',
  title: 'GitLab Duo Agentic Chat',
  mainFeature: 'GitLab Duo Agent Platform',
  selectedModel: {
    ref: 'claude_3_5_sonnet_20240620',
    name: 'Claude Sonnet 3.5',
    modelProvider: 'Anthropic',
  },
  defaultModel: {
    ref: 'claude_sonnet_4_20250514',
    name: 'Claude Sonnet 4.0',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  selectableModels,
  allowList: {
    enabled: true,
    models: {
      nodes: [
        {
          ref: 'claude_sonnet_3_7_20250219',
          name: 'Claude Sonnet 3.7',
          modelDescription: 'Fast, cost-effective responses.',
          costIndicator: '$$$',
          requiresPaidCredits: false,
          allowed: true,
        },
        {
          ref: 'claude_3_5_sonnet_20240620',
          name: 'Claude Sonnet 3.5',
          modelDescription: 'Fast, cost-effective responses.',
          costIndicator: '$$$',
          requiresPaidCredits: false,
          allowed: false,
        },
      ],
    },
  },
};

export const mockDuoDeveloperFeatureSetting = {
  feature: 'duo_developer',
  title: 'Duo Developer',
  mainFeature: 'GitLab Duo Agent Platform',
  selectedModel: null,
  defaultModel: {
    ref: 'claude_sonnet_4_20250514',
    name: 'Claude Sonnet 4.0',
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
    requiresPaidCredits: false,
  },
  selectableModels,
  allowList: null,
};

export const mockOtherDuoFeaturesSettings = [
  {
    feature: 'glab_ask_git_command',
    title: 'GitLab Duo for CLI',
    mainFeature: 'Other GitLab Duo features',
    selectedModel: {
      ref: 'claude_3_5_sonnet_20240620',
      name: 'Claude Sonnet 3.5',
      modelProvider: 'Anthropic',
    },
    defaultModel: {
      ref: 'claude_sonnet_3_7_20250219',
      name: 'Claude Sonnet 3.7',
      modelProvider: 'Anthropic',
      modelDescription: 'Fast, cost-effective responses.',
      costIndicator: '$$$',
      requiresPaidCredits: false,
    },
    selectableModels,
    allowList: null,
  },
];

export const mockAiFeatureSettings = [
  ...mockCodeSuggestionsFeatureSettings,
  ...mockDuoChatFeatureSettings,
  ...mockMergeRequestFeatureSettings,
  ...mockIssueFeatureSettings,
  ...mockOtherDuoFeaturesSettings,
  ...mockDuoAgentPlatformSettings,
];

export const mockAiFeatureSettingsWithAgenticChat = [
  ...mockAiFeatureSettings,
  mockAgenticChatFeatureSetting,
];
