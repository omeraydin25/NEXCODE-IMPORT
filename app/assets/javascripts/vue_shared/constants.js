import { __, n__, s__ } from '~/locale';
import { NAMESPACE_GROUP, NAMESPACE_PROJECT } from '~/issues/constants';

const INTERVALS = {
  minute: 'minute',
  hour: 'hour',
  day: 'day',
};

export const FILE_SYMLINK_MODE = '120000';

export const SHORT_DATE_FORMAT = 'mmm dd, yyyy';

export const SHORT_DATE_FORMAT_WITH_TIME = 'mmm dd, yyyy HH:MM';

export const ISO_SHORT_FORMAT = 'yyyy-mm-dd';

export const LONG_DATE_FORMAT_WITH_TZ = 'yyyy-mm-dd HH:MM:ss Z';

export const DATE_FORMATS = [
  SHORT_DATE_FORMAT,
  SHORT_DATE_FORMAT_WITH_TIME,
  ISO_SHORT_FORMAT,
  LONG_DATE_FORMAT_WITH_TZ,
];

const getTimeLabel = (days) => n__('%d day', '%d days', days);

/* eslint-disable @gitlab/require-i18n-strings */
export const timeRanges = [
  {
    label: n__('%d minute', '%d minutes', 30),
    shortcut: '30_minutes',
    duration: { seconds: 60 * 30 },
    name: 'thirtyMinutes',
    interval: INTERVALS.minute,
  },
  {
    label: n__('%d hour', '%d hours', 3),
    shortcut: '3_hours',
    duration: { seconds: 60 * 60 * 3 },
    name: 'threeHours',
    interval: INTERVALS.hour,
  },
  {
    label: n__('%d hour', '%d hours', 8),
    shortcut: '8_hours',
    duration: { seconds: 60 * 60 * 8 },
    name: 'eightHours',
    default: true,
    interval: INTERVALS.hour,
  },
  {
    label: getTimeLabel(1),
    shortcut: '1_day',
    duration: { seconds: 60 * 60 * 24 * 1 },
    name: 'oneDay',
    interval: INTERVALS.hour,
  },
  {
    label: getTimeLabel(3),
    shortcut: '3_days',
    duration: { seconds: 60 * 60 * 24 * 3 },
    name: 'threeDays',
    interval: INTERVALS.hour,
  },
  {
    label: getTimeLabel(7),
    shortcut: '7_days',
    duration: { seconds: 60 * 60 * 24 * 7 * 1 },
    name: 'oneWeek',
    interval: INTERVALS.day,
  },
  {
    label: getTimeLabel(30),
    shortcut: '30_days',
    duration: { seconds: 60 * 60 * 24 * 30 },
    name: 'oneMonth',
    interval: INTERVALS.day,
  },
];
/* eslint-enable @gitlab/require-i18n-strings */

export const AVATAR_SHAPE_OPTION_CIRCLE = 'circle';
export const AVATAR_SHAPE_OPTION_RECT = 'rect';

// Full sentences per workspace and type, so translators can change the word order.
// Keys are the lowercase type names with underscores, for example `test_case` and `key_result`.
const CONFIDENTIALITY_INFO_TEXT = {
  [NAMESPACE_PROJECT]: {
    issue: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role, the author, and assignees can view or be notified about this issue.',
    ),
    incident: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this incident.',
    ),
    ticket: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this ticket.',
    ),
    test_case: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this test case.',
    ),
    epic: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this epic.',
    ),
    task: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this task.',
    ),
    objective: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this objective.',
    ),
    key_result: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this key result.',
    ),
    requirement: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this requirement.',
    ),
    default: s__(
      'ConfidentialityBadge|Only project members with at least the Planner role can view or be notified about this item.',
    ),
  },
  [NAMESPACE_GROUP]: {
    issue: s__(
      'ConfidentialityBadge|Only group members with at least the Planner role, the author, and assignees can view or be notified about this issue.',
    ),
    epic: s__(
      'ConfidentialityBadge|Only group members with at least the Planner role can view or be notified about this epic.',
    ),
    default: s__(
      'ConfidentialityBadge|Only group members with at least the Planner role can view or be notified about this item.',
    ),
  },
};

export const confidentialityInfoText = (workspaceType, issuableType) => {
  const texts =
    workspaceType === NAMESPACE_PROJECT
      ? CONFIDENTIALITY_INFO_TEXT[NAMESPACE_PROJECT]
      : CONFIDENTIALITY_INFO_TEXT[NAMESPACE_GROUP];
  const key = issuableType.toLowerCase().replaceAll(' ', '_');

  return Object.hasOwn(texts, key) ? texts[key] : texts.default;
};

export const EDITING_MODE_KEY = 'gl-markdown-editor-mode';
export const EDITING_MODE_MARKDOWN_FIELD = 'markdownField';
export const EDITING_MODE_CONTENT_EDITOR = 'contentEditor';

// The mode values above are persisted in localStorage under EDITING_MODE_KEY, so they
// cannot be renamed. This maps them to the kebab-case events MarkdownEditor emits.
export const EDITING_MODE_EVENTS = {
  [EDITING_MODE_MARKDOWN_FIELD]: 'markdown-field',
  [EDITING_MODE_CONTENT_EDITOR]: 'content-editor',
};

export const CLEAR_AUTOSAVE_ENTRY_EVENT = 'markdown_clear_autosave_entry';
export const CONTENT_EDITOR_READY_EVENT = 'content_editor_ready';
export const CONTENT_EDITOR_PASTE = 'content_editor_paste';
export const MARKDOWN_EDITOR_READY_EVENT = 'markdown_editor_ready';

export const SEVERITY_LEVEL_CRITICAL = 'critical';
export const SEVERITY_LEVEL_HIGH = 'high';
export const SEVERITY_LEVEL_UNKNOWN = 'unknown';
export const SEVERITY_LEVEL_MEDIUM = 'medium';
export const SEVERITY_LEVEL_LOW = 'low';
export const SEVERITY_LEVEL_INFO = 'info';

export const SEVERITY_LEVELS = {
  [SEVERITY_LEVEL_CRITICAL]: s__('severity|Critical'),
  [SEVERITY_LEVEL_HIGH]: s__('severity|High'),
  [SEVERITY_LEVEL_MEDIUM]: s__('severity|Medium'),
  [SEVERITY_LEVEL_LOW]: s__('severity|Low'),
  [SEVERITY_LEVEL_INFO]: s__('severity|Info'),
  [SEVERITY_LEVEL_UNKNOWN]: s__('severity|Unknown'),
};

export const FLOW_TRIGGER_EVENTS = {
  MENTION: 'MENTION',
  ASSIGN: 'ASSIGN',
  ASSIGN_REVIEWER: 'ASSIGN_REVIEWER',
  PIPELINE_HOOKS: 'PIPELINE_HOOKS',
};

export const NOTEABLE_ROLE_LABELS = {
  author: __('Author'),
  assignee: __('Assignee'),
  reviewer: __('Reviewer'),
};
