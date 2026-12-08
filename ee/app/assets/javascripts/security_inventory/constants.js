import { GL_COLOR_NEUTRAL_100 } from '@gitlab/ui/src/tokens/build/js/tokens';
import { s__, __ } from '~/locale';
import { CRITICAL, HIGH, MEDIUM, LOW, INFO, UNKNOWN } from 'ee/vulnerabilities/constants';
import {
  OPERATOR_IS,
  OPERATOR_LESS_THAN_OR_EQUAL,
  OPERATOR_GREATER_THAN_OR_EQUAL,
} from '~/vue_shared/components/filtered_search_bar/constants';

export const DEPENDENCY_SCANNING_KEY = 'DEPENDENCY_SCANNING';
export const SAST_KEY = 'SAST';
export const SAST_ADVANCED_KEY = 'SAST_ADVANCED';
export const SECRET_DETECTION_KEY = 'SECRET_DETECTION';
export const SECRET_DETECTION_PIPELINE_BASED_KEY = 'SECRET_DETECTION_PIPELINE_BASED';
export const SECRET_PUSH_PROTECTION_KEY = 'SECRET_DETECTION_SECRET_PUSH_PROTECTION';
export const CONTAINER_SCANNING_KEY = 'CONTAINER_SCANNING';
export const CONTAINER_SCANNING_FOR_REGISTRY_KEY = 'CONTAINER_SCANNING_FOR_REGISTRY';
export const DAST_KEY = 'DAST';
export const SAST_IAC_KEY = 'SAST_IAC';
export const BUSINESS_LOGIC_KEY = 'BUSINESS_LOGIC';
export const SKILLGUARD_KEY = 'SKILLGUARD';

export const ANALYZER_KEYS = [
  DEPENDENCY_SCANNING_KEY,
  SAST_KEY,
  SAST_ADVANCED_KEY,
  SECRET_DETECTION_KEY,
  SECRET_DETECTION_PIPELINE_BASED_KEY,
  SECRET_PUSH_PROTECTION_KEY,
  CONTAINER_SCANNING_KEY,
  CONTAINER_SCANNING_FOR_REGISTRY_KEY,
  DAST_KEY,
  SAST_IAC_KEY,
  BUSINESS_LOGIC_KEY,
  SKILLGUARD_KEY,
];

export const SIDEBAR_WIDTH_INITIAL = 300;
export const SIDEBAR_WIDTH_MINIMUM = 200;
export const SIDEBAR_WIDTH_STORAGE_KEY = 'security_inventory_sidebar_width';
export const SIDEBAR_VISIBLE_STORAGE_KEY = 'security_inventory_sidebar_visible';
export const HIDDEN_COLUMNS_STORAGE_KEY = 'security_inventory_hidden_columns';
export const SIDEBAR_INDENTATION_INCREMENT = 20; // pixels
export const SIDEBAR_SEARCH_DEBOUNCE = 500; // milliseconds

export const SECURITY_ATTRIBUTES_COLUMN = {
  key: 'securityAttributes',
  label: s__('SecurityAttributes|Security attributes'),
};
export const CAPABILITIES_COLUMN = {
  key: 'capabilities',
  label: s__('SecurityInventory|Capabilities'),
};
// Columns the user can hide, in the order they appear between Name and the row actions.
export const TOGGLEABLE_COLUMNS = [
  { key: 'vulnerabilities', label: s__('SecurityInventory|Vulnerabilities') },
  { key: 'toolCoverage', label: s__('SecurityInventory|Tool coverage') },
  CAPABILITIES_COLUMN,
  SECURITY_ATTRIBUTES_COLUMN,
];

// These columns hold one control each, so they take a fixed width instead of growing when
// another column is hidden.
export const STATIC_COLUMN_WIDTHS = {
  checkbox: '3rem',
  actions: '4rem',
};

// Relative widths for the remaining columns, kept next to TOGGLEABLE_COLUMNS so a column added
// there without a weight here is visible in the same file. DEFAULT_COLUMN_WIDTH_WEIGHT catches
// it if one is missed.
export const COLUMN_WIDTH_WEIGHTS = {
  name: 18,
  vulnerabilities: 14,
  toolCoverage: 26,
  capabilities: 14,
  securityAttributes: 14,
};
export const DEFAULT_COLUMN_WIDTH_WEIGHT = 14;

const SAST_LABEL = s__('SecurityInventory|SAST');
const DAST_LABEL = s__('SecurityInventory|DAST');
const SAST_IAC_LABEL = s__('SecurityInventory|IaC');
const SECRET_DETECTION_LABEL = s__('SecurityInventory|SD');
const DEPENDENCY_SCANNING_LABEL = s__('SecurityInventory|DS');
const CONTAINER_SCANNING_LABEL = s__('SecurityInventory|CS');
const BUSINESS_LOGIC_LABEL = s__('SecurityInventory|BL');
const SKILLGUARD_LABEL = s__('SecurityInventory|SG');

export const SCANNER_TYPES = {
  [DEPENDENCY_SCANNING_KEY]: {
    textLabel: DEPENDENCY_SCANNING_LABEL,
    name: s__('SecurityInventory|Dependency scanning'),
  },
  [SAST_KEY]: {
    textLabel: SAST_LABEL,
    name: s__('SecurityInventory|Static application security testing (SAST)'),
  },
  [SAST_ADVANCED_KEY]: {
    textLabel: SAST_LABEL,
    name: s__('SecurityInventory|Static application security testing (SAST)'),
  },
  [SECRET_DETECTION_KEY]: {
    textLabel: SECRET_DETECTION_LABEL,
    name: s__('SecurityInventory|Secret detection'),
  },
  [SECRET_PUSH_PROTECTION_KEY]: {
    textLabel: SECRET_DETECTION_LABEL,
    name: s__('SecurityInventory|Secret push protection'),
  },
  [CONTAINER_SCANNING_KEY]: {
    textLabel: CONTAINER_SCANNING_LABEL,
    name: s__('SecurityInventory|Container scanning'),
  },
  [CONTAINER_SCANNING_FOR_REGISTRY_KEY]: {
    textLabel: CONTAINER_SCANNING_LABEL,
    name: s__('SecurityInventory|Container scanning'),
  },
  [DAST_KEY]: {
    textLabel: DAST_LABEL,
    name: s__('SecurityInventory|Dynamic application security testing (DAST)'),
  },
  [SAST_IAC_KEY]: {
    textLabel: SAST_IAC_LABEL,
    name: s__('SecurityInventory|Infrastructure as code scanning (IaC)'),
  },
  [BUSINESS_LOGIC_KEY]: {
    textLabel: BUSINESS_LOGIC_LABEL,
    name: s__('SecurityInventory|Business logic scanning'),
  },
  [SKILLGUARD_KEY]: {
    textLabel: SKILLGUARD_LABEL,
    name: s__('SecurityInventory|SkillGuard'),
  },
};

export const SCANNER_POPOVER_GROUPS = {
  [DEPENDENCY_SCANNING_KEY]: ['DEPENDENCY_SCANNING'],
  [SAST_KEY]: ['SAST', 'SAST_ADVANCED'],
  [SECRET_DETECTION_KEY]: [SECRET_DETECTION_PIPELINE_BASED_KEY, SECRET_PUSH_PROTECTION_KEY],
  [CONTAINER_SCANNING_KEY]: ['CONTAINER_SCANNING', 'CONTAINER_SCANNING_FOR_REGISTRY'],
  [DAST_KEY]: ['DAST'],
  [SAST_IAC_KEY]: ['SAST_IAC'],
  // Hidden by visibleScannerGroups() while the bl_security_analyzer flag is off.
  [BUSINESS_LOGIC_KEY]: [BUSINESS_LOGIC_KEY],
  // Hidden by visibleScannerGroups() while the skillguard_analyzer flag is off.
  [SKILLGUARD_KEY]: [SKILLGUARD_KEY],
};

export const SCANNER_POPOVER_LABELS = {
  [SAST_KEY]: s__('SecurityInventory|Basic SAST'),
  [SAST_ADVANCED_KEY]: s__('SecurityInventory|GitLab Advanced SAST'),
  [SECRET_DETECTION_PIPELINE_BASED_KEY]: s__('SecurityInventory|Pipeline secret detection'),
  [SECRET_PUSH_PROTECTION_KEY]: s__('SecurityInventory|Secret push protection'),
  [CONTAINER_SCANNING_KEY]: s__('SecurityInventory|Container scanning (standard)'),
  [CONTAINER_SCANNING_FOR_REGISTRY_KEY]: s__('SecurityInventory|Container scanning for registry'),
};

export const SEVERITY_SEGMENTS = [CRITICAL, HIGH, MEDIUM, LOW];

export const ENABLE_SCANNERS_ROUTE = '#/enable_scanners';

export const VISIBLE_ATTRIBUTE_COUNT = 3;
export const LIGHT_GRAY = GL_COLOR_NEUTRAL_100;

export const SCANNER_FILTER_LABELS = {
  [DEPENDENCY_SCANNING_KEY]: s__('SecurityInventory|Dependency scanning (DS)'),
  [SAST_KEY]: s__('SecurityInventory|Basic SAST (SAST)'),
  [SAST_ADVANCED_KEY]: s__('SecurityInventory|Advanced SAST (SAST)'),
  [SECRET_DETECTION_KEY]: s__('SecurityInventory|Secret detection (SD)'),
  [SECRET_DETECTION_PIPELINE_BASED_KEY]: s__('SecurityInventory|Pipeline secret detection (SD)'),
  [SECRET_PUSH_PROTECTION_KEY]: s__('SecurityInventory|Secret push protection (SD)'),
  [CONTAINER_SCANNING_KEY]: s__('SecurityInventory|Container scanning (CS)'),
  [CONTAINER_SCANNING_FOR_REGISTRY_KEY]: s__(
    'SecurityInventory|Container scanning for registry (CS)',
  ),
  [DAST_KEY]: s__('SecurityInventory|Dynamic Application Security Testing (DAST)'),
  [SAST_IAC_KEY]: s__('SecurityInventory|Infrastructure as Code (IaC)'),
  [BUSINESS_LOGIC_KEY]: s__('SecurityInventory|Business logic scanning (BL)'),
  [SKILLGUARD_KEY]: s__('SecurityInventory|SkillGuard (SG)'),
};
export const SCANNER_SEGMENT_LABELS = {
  [DEPENDENCY_SCANNING_KEY]: s__('SecurityInventory|Dependency scanning'),
  [SAST_KEY]: s__('SecurityInventory|Basic SAST'),
  [SAST_ADVANCED_KEY]: s__('SecurityInventory|Advanced SAST'),
  [SECRET_DETECTION_KEY]: s__('SecurityInventory|Any secret detection'),
  [SECRET_DETECTION_PIPELINE_BASED_KEY]: s__('SecurityInventory|Secret detection'),
  [SECRET_PUSH_PROTECTION_KEY]: s__('SecurityInventory|Secret push protection'),
  [CONTAINER_SCANNING_KEY]: s__('SecurityInventory|Container scanning'),
  [CONTAINER_SCANNING_FOR_REGISTRY_KEY]: s__('SecurityInventory|Container scanning for registry'),
  [DAST_KEY]: s__('SecurityInventory|Dynamic Application Security Testing (DAST)'),
  [SAST_IAC_KEY]: s__('SecurityInventory|Infrastructure as Code (IaC)'),
  [BUSINESS_LOGIC_KEY]: s__('SecurityInventory|Business logic scanning'),
  [SKILLGUARD_KEY]: s__('SecurityInventory|SkillGuard'),
};

export const TOOL_ENABLED = 'SUCCESS';
export const TOOL_NOT_ENABLED = 'NOT_CONFIGURED';
export const TOOL_FAILED = 'FAILED';
export const TOOL_STALE = 'STALE';

// Analyzers that must be running for a triage and remediation capability to act.
export const TRIAGE_CAPABILITY_ANALYZER_TYPES = {
  SAST_FALSE_POSITIVE: [SAST_KEY, SAST_ADVANCED_KEY],
  SAST_VULNERABILITY_RESOLUTION: [SAST_KEY, SAST_ADVANCED_KEY],
  SECRET_DETECTION_FALSE_POSITIVE: [
    SECRET_DETECTION_KEY,
    SECRET_DETECTION_PIPELINE_BASED_KEY,
    SECRET_PUSH_PROTECTION_KEY,
  ],
  SBOM_INGESTED: [DEPENDENCY_SCANNING_KEY],
};

export const TOOL_FILTER_LABELS = {
  [TOOL_ENABLED]: __('Enabled'),
  [TOOL_NOT_ENABLED]: __('Not enabled'),
  [TOOL_FAILED]: __('Failed'),
  [TOOL_STALE]: s__('SecurityInventory|Stale'),
};

// These need to be CSS variables because the donut chart, the chart legend, and
// the segmented bars all use them and need to match across dark and light modes
export const TOOL_STATUS_CONFIG = {
  [TOOL_ENABLED]: {
    name: 'check-circle-filled',
    variant: 'success',
    text: s__('SecurityInventory|Enabled'),
    fieldKey: 'success',
    color: 'var(--green-500)',
  },
  [TOOL_FAILED]: {
    name: 'status-failed',
    variant: 'danger',
    text: s__('SecurityInventory|Failed'),
    fieldKey: 'failure',
    color: 'var(--red-500)',
  },
  [TOOL_STALE]: {
    name: 'status-scheduled',
    variant: 'subtle',
    text: s__('SecurityInventory|Stale'),
    fieldKey: 'stale',
    color: 'var(--gl-color-neutral-600)',
  },
  [TOOL_NOT_ENABLED]: {
    name: 'clear',
    variant: 'disabled',
    text: s__('SecurityInventory|Not enabled'),
    fieldKey: 'notConfigured',
    color: 'var(--gl-color-neutral-200)',
  },
};

export const CAPABILITY_TRIAGE_AND_REMEDIATION = 'AUTOMATED_TRIAGE_AND_REMEDIATION';
export const CAPABILITY_NONE_ENABLED = 'NONE_ENABLED';

export const CAPABILITIES_CARD_CONFIG = {
  [CAPABILITY_TRIAGE_AND_REMEDIATION]: {
    text: s__('SecurityInventory|Automated Triage and Remediation'),
    color: 'var(--gl-color-data-blue-500)',
  },
  [CAPABILITY_NONE_ENABLED]: {
    text: s__('SecurityInventory|None enabled'),
    color: TOOL_STATUS_CONFIG[TOOL_NOT_ENABLED].color,
  },
};

export const CAPABILITIES_CARD_KEYS = Object.keys(CAPABILITIES_CARD_CONFIG);

export const CAPABILITIES_CARD_FILTER_TO_VARIABLES = {
  [CAPABILITY_TRIAGE_AND_REMEDIATION]: { hasTriageCoverage: true },
  [CAPABILITY_NONE_ENABLED]: { hasTriageCoverage: false },
};

export const SEVERITY_FILTER_LABELS = {
  [CRITICAL]: s__('SecurityInventory|Severity critical'),
  [HIGH]: s__('SecurityInventory|Severity high'),
  [MEDIUM]: s__('SecurityInventory|Severity medium'),
  [LOW]: s__('SecurityInventory|Severity low'),
  [INFO]: s__('SecurityInventory|Severity info'),
  [UNKNOWN]: s__('SecurityInventory|Severity unknown'),
};
export const SEVERITY_SEGMENT_LABELS = {
  [CRITICAL]: s__('SecurityInventory|Vulnerability count critical'),
  [HIGH]: s__('SecurityInventory|Vulnerability count high'),
  [MEDIUM]: s__('SecurityInventory|Vulnerability count medium'),
  [LOW]: s__('SecurityInventory|Vulnerability count low'),
  [INFO]: s__('SecurityInventory|Vulnerability count info'),
  [UNKNOWN]: s__('SecurityInventory|Vulnerability count unknown'),
};
export const SEVERITY_FILTER_OPERATOR_TO_CONST = {
  [OPERATOR_LESS_THAN_OR_EQUAL]: 'LESS_THAN_OR_EQUAL_TO',
  [OPERATOR_IS]: 'EQUAL_TO',
  [OPERATOR_GREATER_THAN_OR_EQUAL]: 'GREATER_THAN_OR_EQUAL_TO',
};

export const STATUS_KEY = 'STATUS';
export const STATUS_NEEDS_ATTENTION = 'NEEDS_ATTENTION';
export const STATUS_STALE_SCANS = 'STALE_SCANS';
export const STATUS_UNPROTECTED = 'UNPROTECTED';
export const STATUS_HAS_SCANNERS = 'HAS_SCANNERS';
export const STATUS_FILTER_LABELS = {
  [STATUS_NEEDS_ATTENTION]: s__('SecurityInventory|Needs attention'),
  [STATUS_STALE_SCANS]: s__('SecurityInventory|Has stale scans'),
  [STATUS_UNPROTECTED]: s__('SecurityInventory|Unprotected'),
  [STATUS_HAS_SCANNERS]: s__('SecurityInventory|Has scanners enabled'),
};
export const STATUS_FILTER_TO_VARIABLES = {
  [STATUS_NEEDS_ATTENTION]: { hasFailedOrWarning: true },
  [STATUS_STALE_SCANS]: { hasStale: true },
  [STATUS_UNPROTECTED]: { hasScanners: false },
  [STATUS_HAS_SCANNERS]: { hasScanners: true },
};
export const STATUS_FILTER_TO_TOOL_STATUS = {
  [STATUS_NEEDS_ATTENTION]: TOOL_FAILED,
  [STATUS_STALE_SCANS]: TOOL_STALE,
  [STATUS_UNPROTECTED]: TOOL_NOT_ENABLED,
  [STATUS_HAS_SCANNERS]: TOOL_ENABLED,
};
export const STATUS_FILTER_KEYS = Array.from(
  new Set(Object.values(STATUS_FILTER_TO_VARIABLES).flatMap(Object.keys)),
);

export const CAPABILITIES_KEY = 'CAPABILITIES';
export const CAPABILITIES_FILTER_LABELS = {
  SAST_FALSE_POSITIVE: s__('SecurityInventory|SAST false positive detection'),
  SAST_VULNERABILITY_RESOLUTION: s__('SecurityInventory|SAST vulnerability resolution'),
  SECRET_DETECTION_FALSE_POSITIVE: s__(
    'SecurityInventory|Secret detection false positive detection',
  ),
  SBOM_INGESTED: s__('SecurityInventory|Dependency scanning auto-remediation'),
};

export const PROJECTS_CARD_STATUSES = [
  STATUS_NEEDS_ATTENTION,
  STATUS_STALE_SCANS,
  STATUS_UNPROTECTED,
];

export const MAX_SELECTED_COUNT = 100;

export const ACTION_TYPE_BULK_EDIT_SCANNERS = 'SCANNERS';
export const ACTION_TYPE_BULK_EDIT_ATTRIBUTES = 'ATTRIBUTES';
export const ACTION_TYPE_BULK_EDIT_TRIAGE = 'TRIAGE';
export const ACTION_TYPE_BULK_TURN_OFF_TRIAGE = 'TURN_OFF_TRIAGE';

export const ALL_SCANNERS_KEY = 'ANY';

export const ATR_STATUS_ENABLED = 'enabled';
export const ATR_STATUS_NEEDS_ATTENTION = 'needsAttention';
export const ATR_STATUS_NOT_ENABLED = 'notEnabled';
export const ATR_STATUS_CONFIG = {
  [ATR_STATUS_ENABLED]: TOOL_STATUS_CONFIG[TOOL_ENABLED],
  [ATR_STATUS_NEEDS_ATTENTION]: {
    name: 'status-alert',
    variant: 'warning',
    text: s__('SecurityInventory|Needs attention'),
    color: 'var(--orange-500)',
  },
  [ATR_STATUS_NOT_ENABLED]: TOOL_STATUS_CONFIG[TOOL_NOT_ENABLED],
};

export const CAPABILITIES_NEW_LABEL = 'security_inventory_capabilities_new_label';
