import { s__ } from '~/locale';

// Keyed by the raw `agentType` wire values. Entries without an `icon` render an
// initial-letter avatar instead of a sprite.
export const CLIENT_TYPES = {
  'claude-code': { name: s__('AgentArtifacts|Claude') },
  'claude-ai': { name: s__('AgentArtifacts|Claude.ai') },
  opencode: { name: s__('AgentArtifacts|OpenCode') },
  cursor: { name: s__('AgentArtifacts|Cursor') },
  codex: { name: s__('AgentArtifacts|Codex') },
};

// `tanuki` is the GitLab logo, as the MCP server isn't a Duo session.
export const MCP_CLIENT_TYPE = {
  name: s__('AgentArtifacts|GitLab MCP server'),
  icon: 'tanuki',
};

export const DEFAULT_CLIENT_TYPE = {
  name: s__('AgentArtifacts|GitLab Duo'),
  icon: 'tanuki-ai',
};

// Written into the session by compliance violation detection, with the violation's id in its details.
export const COMPLIANCE_VIOLATION_EVENT_NAME = 'ai_compliance_violation_detected';

// Values of the Status filter token, sent as `hasViolation`.
export const STATUS_HAS_VIOLATION = 'has_violation';
export const STATUS_NO_VIOLATIONS = 'no_violations';
