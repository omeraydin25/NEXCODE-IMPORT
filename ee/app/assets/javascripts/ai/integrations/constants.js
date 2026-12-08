import { s__ } from '~/locale';

export const DISABLED_REASON_INVALID_KEY = 'INVALID_KEY';
export const DISABLED_REASON_LOCAL_SESSIONS_UNAVAILABLE = 'LOCAL_SESSIONS_UNAVAILABLE';
export const DISABLED_REASON_REPEATED_FAILURES = 'REPEATED_FAILURES';

// Each reason needs a different fix, so each gets its own message and action.
export const DISABLED_REASON_MESSAGES = {
  [DISABLED_REASON_INVALID_KEY]: {
    title: s__('AiGovernance|Anthropic rejected the Compliance Access Key'),
    body: s__(
      'AiGovernance|GitLab stopped syncing because the key is invalid, revoked, or the wrong type. Create a new Compliance Access Key in Claude and replace the key.',
    ),
    action: s__('AiGovernance|Fix'),
  },
  [DISABLED_REASON_LOCAL_SESSIONS_UNAVAILABLE]: {
    title: s__('AiGovernance|Local sessions are not available for your Claude organization'),
    body: s__(
      'AiGovernance|The key works, but Anthropic does not provide Claude Code local sessions for your organization. Contact Anthropic to make them available, then check again.',
    ),
    action: s__('AiGovernance|Check again'),
  },
  [DISABLED_REASON_REPEATED_FAILURES]: {
    title: s__('AiGovernance|GitLab stopped syncing after repeated failures'),
    body: s__('AiGovernance|Turn syncing on again. If it stops again, contact GitLab Support.'),
    action: s__('AiGovernance|Turn on again'),
  },
};
