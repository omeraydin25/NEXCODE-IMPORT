import { __, s__ } from '~/locale';

// AiToolActionType GraphQL enum values. Used by the AI tool rules search filter.
const ACTION_TYPE_READ = 'READ';
const ACTION_TYPE_WRITE = 'WRITE';
const ACTION_TYPE_DESTROY = 'DESTROY';

// Filtered-search token type for the action filter.
export const TOKEN_TYPE_ACTION = 'action';

// Static options for the action token, mapping a human title to the enum value.
export const ACTION_TOKEN_OPTIONS = [
  { value: ACTION_TYPE_READ, title: s__('AiGovernance|Read') },
  { value: ACTION_TYPE_WRITE, title: s__('AiGovernance|Write') },
  { value: ACTION_TYPE_DESTROY, title: s__('AiGovernance|Destroy') },
];

// Filtered-search token type for the source filter.
export const TOKEN_TYPE_SOURCE = 'source';

// Static options for the source token, mapping a human title to the AiToolSource enum value.
export const SOURCE_TOKEN_OPTIONS = [
  { value: 'GITLAB', title: __('GitLab') },
  { value: 'MCP', title: s__('AiGovernance|MCP') },
];

// AiGovernanceAgentClass GraphQL enum values. Drives the dashboard agent-class
// filter and every card query that segments by it.
export const AGENT_CLASS_ALL = 'ALL';
export const AGENT_CLASS_INTERNAL_DAP = 'INTERNAL_DAP';
export const AGENT_CLASS_EXTERNAL = 'EXTERNAL';

// AiGovernanceSessionSource GraphQL enum values, as shown on dashboard session rows.
export const SESSION_SOURCE_LABELS = {
  GITLAB_DUO: s__('AiGovernance|GitLab Duo'),
  CLAUDE_CODE_COMPLIANCE_API: s__('AiGovernance|Claude (Compliance API)'),
  CLAUDE_CODE_GLAB: s__('AiGovernance|Claude (glab)'),
  MCP: s__('AiGovernance|GitLab MCP server'),
};

// AiGovernanceMetricsTimeframe GraphQL enum values. The enum also accepts
// LAST_24_HOURS, which needs an hourly chart axis before it can be offered.
export const TIMEFRAME_LAST_SEVEN_DAYS = 'LAST_7_DAYS';
export const TIMEFRAME_LAST_THIRTY_DAYS = 'LAST_30_DAYS';

// SkillGuard publishes as a SAST report, so `report_type` cannot distinguish it.
// The scanner `external_id` is the discriminator, and the project-scope deep-link param.
export const SKILLGUARD_SCANNER_ID = 'skillguard';

// Group-scope deep-link param: the group Vulnerability Report offers an identifier
// token but no scanner one. Matches `primaryIdentifierName` in the analyzer's convert.go.
export const SKILLGUARD_IDENTIFIER_NAME = 'SkillGuard Skill Analysis';

// Rows on the SkillGuard card. The dashboard's AI security tile sends the same variables, so
// Apollo answers both from one request.
export const SKILLGUARD_CARD_ROW_LIMIT = 5;

// Most severe first.
export const SKILLGUARD_SEVERITIES = ['critical', 'high', 'medium', 'low', 'unknown', 'info'];

// The analyzer's own verdicts (`llm/stages.go`); `safe` skills publish no finding. The analyzer sets
// severity separately, so a High finding can still be malicious.
export const SKILLGUARD_ANALYZER_VERDICTS = {
  malicious: { label: s__('AiGovernance|Malicious'), variant: 'danger', icon: 'bug' },
  dangerous: { label: s__('AiGovernance|Dangerous'), variant: 'danger', icon: 'bug' },
  suspicious: { label: s__('AiGovernance|Suspicious'), variant: 'warning', icon: 'warning' },
  risky: { label: s__('AiGovernance|Risky'), variant: 'warning', icon: 'warning' },
};

// Severity-to-verdict fallback agreed on #629070, only for findings without the analyzer's verdict.
// Severities absent here get no verdict instead of a guessed one.
export const SKILLGUARD_SEVERITY_VERDICTS = {
  critical: 'malicious',
  high: 'suspicious',
};

// The risk bands the analyzer adds to its risk score.
export const SKILLGUARD_RISK_BANDS = {
  DO_NOT_INSTALL: s__('AiGovernance|Do not install'),
  CAUTION: s__('AiGovernance|Caution'),
  SAFE: s__('AiGovernance|Safe'),
};

// Whole sentences per verdict, so translators control case and word agreement.
export const SKILLGUARD_SKILL_TOOLTIPS = {
  malicious: {
    skill: s__('AiGovernance|Malicious skill'),
    skillInProject: s__('AiGovernance|Malicious skill in %{project}'),
  },
  dangerous: {
    skill: s__('AiGovernance|Dangerous skill'),
    skillInProject: s__('AiGovernance|Dangerous skill in %{project}'),
  },
  suspicious: {
    skill: s__('AiGovernance|Suspicious skill'),
    skillInProject: s__('AiGovernance|Suspicious skill in %{project}'),
  },
  risky: {
    skill: s__('AiGovernance|Risky skill'),
    skillInProject: s__('AiGovernance|Risky skill in %{project}'),
  },
};

// Product names for external agent types, keyed by the `agent_type` the backend
// stores (Ai::ExternalAgents::AgentIdentity::AGENT_TYPES), plus `claude-ai` from
// MCP sessions and the reserved `gitlab_duo` slice. Humanizing would lowercase
// them, for example "Claude code".
export const AGENT_TYPE_LABELS = {
  gitlab_duo: __('GitLab Duo'),
  'claude-code': s__('AiGovernance|Claude'),
  'claude-ai': s__('AiGovernance|Claude.ai'),
  cursor: s__('AiGovernance|Cursor'),
  opencode: s__('AiGovernance|OpenCode'),
  codex: s__('AiGovernance|Codex'),
};

// Filter options for connected agents, as the Audit events tab offers them. The
// reserved `gitlab_duo` slice is left out: GitLab Duo sessions have no `agent_type`.
// MCP sessions store `unknown` when the client's name matches no known agent.
export const CONNECTED_AGENT_TYPE_OPTIONS = [
  ...Object.entries(AGENT_TYPE_LABELS)
    .filter(([agentType]) => agentType !== 'gitlab_duo')
    .map(([value, title]) => ({ value, title })),
  { value: 'unknown', title: SESSION_SOURCE_LABELS.MCP },
];

// Labels of the `AiGovernanceToolRisk` values, shared by the Tool calls by action card and
// the Audit events Tool action filter.
export const TOOL_RISK_LABELS = {
  READ: s__('AiGovernance|Read'),
  WRITE: s__('AiGovernance|Write'),
  DESTROY: s__('AiGovernance|Destructive'),
  UNCLASSIFIED: s__('AiGovernance|Unclassified'),
};

export const TOOL_RISK_OPTIONS = Object.entries(TOOL_RISK_LABELS).map(([value, title]) => ({
  value,
  title,
}));

// Action type badge variants shared by the Tool management tab and the Top tools card.
export const ACTION_TYPE_BADGE_VARIANTS = { READ: 'info', WRITE: 'warning', DESTROY: 'danger' };
