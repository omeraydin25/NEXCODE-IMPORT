import { s__ } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';

// Extra goal context passed to the "Generate MR with Duo" action so the
// agent treats the saved workplan as the primary spec instead of starting
// from the work-item description.
export const WORKPLAN_GOAL_PREFIX =
  'The work item has an agent_plan widget containing a workplan authored for you. Treat that plan as the primary specification: define your tasks and approach from it, and only fall back to the description or comments for additional context when the plan is unclear. The widget can also contain readiness feedback (readinessScoreFeedback) from a review of that plan. Treat every point in it as a finding to resolve, including non-blocking ones: address each one in your implementation, or explain in the merge request description why you did not.';

export const WORKPLAN_SOURCE = 'work_item_plan_to_merge_request';

export const WORKPLAN_ACTION_EVENT = 'click_work_item_workplan_action';

export const WORKPLAN_QUESTION_NAVIGATION_EVENT = 'click_work_item_workplan_question_navigation';

export const WORKPLAN_QUESTION_NAVIGATION_SURFACES = {
  INLINE_ROW: 'inline_row',
  STICKY_HEADER: 'sticky_header',
};

export const GENERATE_MR_BUTTON_OPTIONS = {
  size: 'medium',
  variant: 'confirm',
  category: 'primary',
};

export const IMPLEMENTATION_UNAVAILABLE_MESSAGE = s__(
  "DuoAgentPlatform|Implementation with GitLab Duo isn't turned on for this project.",
);

export const IMPLEMENTATION_HELP_PATH = helpPagePath('user/work_items/workplan', {
  anchor: 'implement-a-workplan-with-gitlab-duo',
});

export const IMPLEMENTATION_WITHOUT_WORKPLAN_HELP_PATH = helpPagePath('user/work_items/workplan', {
  anchor: 'implement-a-work-item-without-a-workplan',
});

export const WORKPLAN_PANEL_URL_VALUE = 'workplan';

export const WORKPLAN_STATE_PARAM = 'workplan_state';

export const WORKPLAN_STATE_EDIT = 'edit';

export const PLAN_READINESS_LEVELS = {
  LOW: {
    value: 'LOW',
    variant: 'error',
  },
  MEDIUM: {
    value: 'MEDIUM',
    variant: 'warning',
  },
  HIGH: {
    value: 'HIGH',
    variant: 'success',
  },
};

const DUO_GRADIENT_CYCLE =
  'var(--gl-color-blue-300), var(--gl-color-purple-300), var(--gl-color-red-300), var(--gl-color-orange-300), var(--gl-color-red-300), var(--gl-color-purple-300)';

export const AGENT_STEP_PILL_VARIANTS = {
  error: 'var(--gl-status-danger-icon-color)',
  warning: 'var(--gl-status-warning-icon-color)',
  info: 'var(--gl-status-info-icon-color)',
  success: 'var(--gl-status-success-icon-color)',
  placeholder: 'var(--gl-status-neutral-background-color)',
  neutral: 'var(--gl-status-neutral-icon-color)',
  // Two cycles, so the animated status bar can loop one of them without a seam.
  duo: `linear-gradient(to bottom, ${DUO_GRADIENT_CYCLE}, ${DUO_GRADIENT_CYCLE}, var(--gl-color-blue-300))`,
  merged: 'var(--gl-status-info-text-color)',
};

// `generationStatus` values for the work item's latest `workplan/v1` flow.
export const GENERATION_STATUS_NOT_STARTED = 'NOT_STARTED';
export const GENERATION_STATUS_GENERATING = 'GENERATING';
export const GENERATION_STATUS_NEEDS_INPUT = 'NEEDS_INPUT';
export const GENERATION_STATUS_COMPLETED = 'COMPLETED';
export const GENERATION_STATUS_CANCELED = 'CANCELED';
export const GENERATION_STATUS_FAILED = 'FAILED';

export const GENERATION_STATUSES = [
  GENERATION_STATUS_NOT_STARTED,
  GENERATION_STATUS_GENERATING,
  GENERATION_STATUS_NEEDS_INPUT,
  GENERATION_STATUS_COMPLETED,
  GENERATION_STATUS_CANCELED,
  GENERATION_STATUS_FAILED,
];

// The row offers exactly one of these at a time.
export const WORKPLAN_ACTION = {
  VIEW: 'view',
  CONTINUE: 'continue',
  RETRY: 'retry',
  CREATE: 'create',
  NONE: 'none',
};

// Watchdog for a pending flow action. Every real ending moves `generationStatus`,
// which releases the action, so this only fires for a run whose status never moves
// at all. Well above the seconds a healthy run takes, to not release one early.
export const FLOW_ACTION_TIMEOUT_MS = 2 * 60 * 1000;

// Safety net while a run is active. The `workItemUpdated` push that carries the run's
// terminal status does not reliably arrive, which would otherwise strand the widget on
// "Reviewing work item..." until a reload. Polling stops the moment the status settles.
export const ACTIVE_RUN_POLL_INTERVAL_MS = 10 * 1000;

// A run we started can read as terminal for a moment before it truly ends, which would
// otherwise stop the polling that corrects it. Longer than one poll, so a genuine
// terminal status is confirmed by a fresh read rather than the one that raised it.
export const TERMINAL_STATUS_CONFIRM_MS = 15 * 1000;

// Statuses where a run owns the workplan, so the UI must not offer to start another.
export const GENERATION_STATUSES_ACTIVE = [
  GENERATION_STATUS_GENERATING,
  GENERATION_STATUS_NEEDS_INPUT,
];

// Bounds of the `readinessScore` GraphQL field, matching the `WorkItems::AgentPlan` validation.
export const READINESS_SCORE_MIN = 0;

export const READINESS_SCORE_MAX = 100;

export const READINESS_SCORE_STATUS_EVALUATED = 'EVALUATED';
export const READINESS_SCORE_STATUS_EVALUATING = 'EVALUATING';
export const READINESS_SCORE_STATUS_FAILED = 'FAILED';
export const READINESS_SCORE_STATUS_CANCELED = 'CANCELED';
export const READINESS_SCORE_STATUS_NOT_EVALUATED = 'NOT_EVALUATED';

export const READINESS_SCORE_STATUSES = [
  READINESS_SCORE_STATUS_EVALUATED,
  READINESS_SCORE_STATUS_EVALUATING,
  READINESS_SCORE_STATUS_FAILED,
  READINESS_SCORE_STATUS_CANCELED,
  READINESS_SCORE_STATUS_NOT_EVALUATED,
];

// Thresholds are on the same 0-100 scale as the `readinessScore` GraphQL field.
export const READINESS_SCORE_MEDIUM_THRESHOLD = 40;

export const READINESS_SCORE_HIGH_THRESHOLD = 80;

// What the Build segment shows for the work item's Developer flow sessions.
export const BUILD_STATE = {
  NONE: 'none',
  PENDING: 'pending',
  DEVELOPING: 'developing',
  AWAITING_INPUT: 'awaiting_input',
  UPDATING: 'updating',
  FAILED: 'failed',
  CANCELED: 'canceled',
  NEEDS_ATTENTION: 'needs_attention',
  READY_FOR_REVIEW: 'ready_for_review',
  IN_REVIEW: 'in_review',
  MERGED: 'merged',
};

export const BUILD_STATE_BY_GRAPHQL_VALUE = {
  DEVELOPING: BUILD_STATE.DEVELOPING,
  AWAITING_INPUT: BUILD_STATE.AWAITING_INPUT,
  UPDATING: BUILD_STATE.UPDATING,
  FAILED: BUILD_STATE.FAILED,
  CANCELED: BUILD_STATE.CANCELED,
  NEEDS_ATTENTION: BUILD_STATE.NEEDS_ATTENTION,
  READY_FOR_REVIEW: BUILD_STATE.READY_FOR_REVIEW,
  IN_REVIEW: BUILD_STATE.IN_REVIEW,
  MERGED: BUILD_STATE.MERGED,
};

export const BUILD_STATE_VARIANTS = {
  [BUILD_STATE.DEVELOPING]: 'duo',
  [BUILD_STATE.UPDATING]: 'duo',
  [BUILD_STATE.AWAITING_INPUT]: 'warning',
  [BUILD_STATE.FAILED]: 'error',
  [BUILD_STATE.CANCELED]: 'neutral',
  [BUILD_STATE.NEEDS_ATTENTION]: 'warning',
  [BUILD_STATE.READY_FOR_REVIEW]: 'success',
  [BUILD_STATE.IN_REVIEW]: 'info',
  [BUILD_STATE.MERGED]: 'merged',
};

export const BUILD_STATE_LABELS = {
  [BUILD_STATE.FAILED]: s__('AgentPlan|Implementation failed'),
  [BUILD_STATE.CANCELED]: s__('AgentPlan|Implementation canceled'),
  [BUILD_STATE.MERGED]: s__('AgentPlan|Implementation complete'),
};

// Build states where the widget doesn't show an implementation.
export const BUILD_STATES_WITHOUT_IMPLEMENTATION = [BUILD_STATE.NONE, BUILD_STATE.PENDING];

// Build states where the Workplan section reports the implementation and the Build segment hides.
export const BUILD_STATES_ENDED_EARLY = [BUILD_STATE.FAILED, BUILD_STATE.CANCELED];

export const BUILD_STATES_WITHOUT_REGENERATE = [BUILD_STATE.PENDING, BUILD_STATE.MERGED];

export const BUILD_SEGMENT_LABELS = {
  [BUILD_STATE.DEVELOPING]: s__('AgentPlan|Developing...'),
  [BUILD_STATE.AWAITING_INPUT]: s__('AgentPlan|Awaiting input'),
  [BUILD_STATE.UPDATING]: s__('AgentPlan|Updating...'),
  [BUILD_STATE.NEEDS_ATTENTION]: s__('AgentPlan|Needs attention'),
  [BUILD_STATE.READY_FOR_REVIEW]: s__('AgentPlan|Ready for review'),
  [BUILD_STATE.IN_REVIEW]: s__('AgentPlan|In review'),
  [BUILD_STATE.MERGED]: s__('AgentPlan|Merged'),
};

export const BUILD_STATES_IN_PROGRESS = [BUILD_STATE.DEVELOPING, BUILD_STATE.UPDATING];

// Build states with an open merge request that an Update implementation session can update.
export const BUILD_STATES_WITH_OPEN_MERGE_REQUESTS = [
  BUILD_STATE.READY_FOR_REVIEW,
  BUILD_STATE.IN_REVIEW,
];

export const BUILD_STATES_WITH_SESSION = [
  BUILD_STATE.DEVELOPING,
  BUILD_STATE.AWAITING_INPUT,
  BUILD_STATE.UPDATING,
  BUILD_STATE.NEEDS_ATTENTION,
];

// A paused session uses `status`, and a session that stopped short uses `warning`.
export const BUILD_STATE_WARNING_ICONS = {
  [BUILD_STATE.AWAITING_INPUT]: 'status',
  [BUILD_STATE.NEEDS_ATTENTION]: 'warning',
};
