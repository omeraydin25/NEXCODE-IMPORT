/* eslint-disable @gitlab/require-i18n-strings */
import { s__ } from '~/locale';

// Shared by the instance and group model selectors so the two surfaces cannot drift apart.
export const REQUIRES_PAID_CREDITS_MESSAGE = s__(
  'ModelSelection|Requires paid credits for use. %{linkStart}Purchase credits%{linkEnd}.',
);

export const RELEASE_STATES = {
  GA: 'GA',
  BETA: 'BETA',
  EXPERIMENT: 'EXPERIMENT',
};

export const RELEASE_STATE_DISPLAY_ORDER = {
  [RELEASE_STATES.GA]: 1,
  [RELEASE_STATES.BETA]: 2,
  [RELEASE_STATES.EXPERIMENT]: 3,
};

export const DUO_MAIN_FEATURES = {
  CODE_SUGGESTIONS: 'Code Suggestions',
  DUO_CHAT: 'GitLab Duo Chat',
  MERGE_REQUESTS: 'GitLab Duo for merge requests',
  ISSUES: 'GitLab Duo for issues',
  OTHER_GITLAB_DUO_FEATURES: 'Other GitLab Duo features',
  AGENT_PLATFORM: 'GitLab Duo Agent Platform',
};

export const FEATURE_SETTINGS_FIXED_LOADER_WIDTH = '440';
export const FEATURE_SETTINGS_VARIABLE_LOADER_WIDTHS = ['200', '80', '150'];

// Code Review has one model setting per review level, in display order.
export const DUO_CODE_REVIEW_LEVELS = {
  review_merge_request_dap: {
    label: s__('AdminAIPoweredFeatures|Lite'),
    description: s__('AdminAIPoweredFeatures|Fast, fixed-cost review for routine changes'),
  },
  review_merge_request_dap_standard: {
    label: s__('AdminAIPoweredFeatures|Standard'),
    description: s__('AdminAIPoweredFeatures|Thorough, variable-cost review for complex changes'),
  },
};

export const DUO_CODE_REVIEW_LEVELS_HEADER_KEY = 'duo_code_review_levels';
