import { s__ } from '~/locale';
import {
  AGENT_SESSION_AWAITING_INPUT_LABEL,
  WORKFLOW_AWAITING_INPUT_STATUSES,
} from 'ee/ai/duo_agents_platform/constants';

export const SESSION_AWAITING_INPUT_GROUP = {
  statuses: WORKFLOW_AWAITING_INPUT_STATUSES,
  title: AGENT_SESSION_AWAITING_INPUT_LABEL,
};

export const SESSION_OTHER_GROUPS = [
  { statuses: ['RUNNING'], title: s__('DuoAgentPlatform|Running') },
  { statuses: ['IDLE'], title: s__('DuoAgentPlatform|Idle') },
  { statuses: ['PAUSED'], title: s__('DuoAgentPlatform|Paused') },
  { statuses: ['FAILED'], title: s__('DuoAgentPlatform|Failed') },
  { statuses: ['CREATED'], title: s__('DuoAgentPlatform|Created') },
  { statuses: ['FINISHED'], title: s__('DuoAgentPlatform|Finished') },
  { statuses: ['STOPPED'], title: s__('DuoAgentPlatform|Canceled') },
];

export const AGENT_SESSIONS_POLL_INTERVAL = 30000;
// Passed explicitly by both the sessions query and its subscription: the pushed frame
// only updates the list if it writes the same cache field key the query reads.
export const AGENT_SESSIONS_PAGE_SIZE = 20;

export const AWAITING_INPUT_HEADER_BG_CLASS = 'gl-bg-feedback-warning';
export const OTHER_GROUP_HEADER_BG_CLASS = 'gl-bg-subtle';

// Values of the DuoWorkflowTriggerSource GraphQL enum: what started a session.
export const SESSION_TRIGGER_SOURCE_HUMAN = 'HUMAN';
export const SESSION_TRIGGER_SOURCE_SCHEDULED = 'SCHEDULED';
export const SESSION_TRIGGER_SOURCE_FLOW = 'FLOW';
export const SESSION_TRIGGER_SOURCE_VERIFICATION = 'VERIFICATION';
export const SESSION_TRIGGER_SOURCE_SYSTEM = 'SYSTEM';

// Value of the UserState GraphQL enum.
export const USER_STATE_DEACTIVATED = 'deactivated';

export const AGENT_ACTOR_LINE_PART_AUTHOR = 'author';
export const AGENT_ACTOR_LINE_PART_SESSION = 'session';

export const AGENT_AUTHOR_TRIGGER_MESSAGES = {
  [SESSION_TRIGGER_SOURCE_SCHEDULED]: s__('DuoAgentPlatform|%{agentName} triggered by a schedule'),
  [SESSION_TRIGGER_SOURCE_FLOW]: s__('DuoAgentPlatform|%{agentName} triggered by another session'),
  [SESSION_TRIGGER_SOURCE_VERIFICATION]: s__(
    'DuoAgentPlatform|%{agentName} triggered by a verification check',
  ),
  [SESSION_TRIGGER_SOURCE_SYSTEM]: s__('DuoAgentPlatform|%{agentName} triggered by GitLab'),
};

export const AGENT_SESSION_LINK_TRIGGER_LABELS = {
  [SESSION_TRIGGER_SOURCE_SCHEDULED]: s__(
    'DuoAgentPlatform|Session by %{agentName} triggered by a schedule',
  ),
  [SESSION_TRIGGER_SOURCE_FLOW]: s__(
    'DuoAgentPlatform|Session by %{agentName} triggered by another session',
  ),
  [SESSION_TRIGGER_SOURCE_VERIFICATION]: s__(
    'DuoAgentPlatform|Session by %{agentName} triggered by a verification check',
  ),
  [SESSION_TRIGGER_SOURCE_SYSTEM]: s__(
    'DuoAgentPlatform|Session by %{agentName} triggered by GitLab',
  ),
};

export const SESSION_ACTION_MESSAGES = {
  [SESSION_TRIGGER_SOURCE_SCHEDULED]: {
    started: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started, triggered by a schedule',
    ),
    stopped: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped, triggered by a schedule',
    ),
    completed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed, triggered by a schedule',
    ),
    failed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed, triggered by a schedule',
    ),
    failedWithReason: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}), triggered by a schedule',
    ),
  },
  [SESSION_TRIGGER_SOURCE_FLOW]: {
    started: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started, triggered by another session',
    ),
    stopped: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped, triggered by another session',
    ),
    completed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed, triggered by another session',
    ),
    failed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed, triggered by another session',
    ),
    failedWithReason: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}), triggered by another session',
    ),
  },
  [SESSION_TRIGGER_SOURCE_VERIFICATION]: {
    started: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started, triggered by a verification check',
    ),
    stopped: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped, triggered by a verification check',
    ),
    completed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed, triggered by a verification check',
    ),
    failed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed, triggered by a verification check',
    ),
    failedWithReason: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}), triggered by a verification check',
    ),
  },
  [SESSION_TRIGGER_SOURCE_SYSTEM]: {
    started: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started, triggered by GitLab',
    ),
    stopped: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped, triggered by GitLab',
    ),
    completed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed, triggered by GitLab',
    ),
    failed: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed, triggered by GitLab',
    ),
    failedWithReason: s__(
      'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}), triggered by GitLab',
    ),
  },
};

export const SESSION_ACTION_ON_BEHALF_MESSAGES = {
  started: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started on behalf of %{initiatorName}',
  ),
  stopped: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped on behalf of %{initiatorName}',
  ),
  completed: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed on behalf of %{initiatorName}',
  ),
  failed: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed on behalf of %{initiatorName}',
  ),
  failedWithReason: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}) on behalf of %{initiatorName}',
  ),
};

export const SESSION_ACTION_DELETED_USER_MESSAGES = {
  started: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started on behalf of a deleted user',
  ),
  stopped: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped on behalf of a deleted user',
  ),
  completed: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed on behalf of a deleted user',
  ),
  failed: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed on behalf of a deleted user',
  ),
  failedWithReason: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}) on behalf of a deleted user',
  ),
};

export const SESSION_ACTION_DEACTIVATED_USER_MESSAGES = {
  started: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started on behalf of a deactivated user',
  ),
  stopped: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped on behalf of a deactivated user',
  ),
  completed: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed on behalf of a deactivated user',
  ),
  failed: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed on behalf of a deactivated user',
  ),
  failedWithReason: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason}) on behalf of a deactivated user',
  ),
};

export const SESSION_ACTION_PLAIN_MESSAGES = {
  started: s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} started'),
  stopped: s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} stopped'),
  completed: s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} completed'),
  failed: s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed'),
  failedWithReason: s__(
    'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} failed (%{reason})',
  ),
};
