import { s__ } from '~/locale';
import {
  featureToMutationMap as featureToMutationMapCE,
  SCAN_PROFILE_SCANNER_HEALTH_ACTIVE,
  SCAN_PROFILE_SCANNER_HEALTH_FAILED,
  SCAN_PROFILE_SCANNER_HEALTH_PENDING,
  SCAN_PROFILE_SCANNER_HEALTH_STALE,
  SCAN_PROFILE_SCANNER_HEALTH_UNCONFIGURED,
  SCAN_PROFILE_SCANNER_HEALTH_WARNING,
} from '~/security_configuration/constants';
import {
  REPORT_TYPE_DEPENDENCY_SCANNING,
  REPORT_TYPE_CONTAINER_SCANNING,
} from '~/vue_shared/security_reports/constants';
import configureDependencyScanningMutation from './graphql/configure_dependency_scanning.mutation.graphql';
import configureContainerScanningMutation from './graphql/configure_container_scanning.mutation.graphql';

export { FEATURE_DISABLED_TOOLTIP } from '~/security_configuration/constants';

export const SMALL = 'SMALL';
export const MEDIUM = 'MEDIUM';
export const LARGE = 'LARGE';

// The backend will supply sizes matching the keys of this map; the values
// correspond to values acceptable to the underlying components' size props.
export const SCHEMA_TO_PROP_SIZE_MAP = {
  [SMALL]: 'xs',
  [MEDIUM]: 'md',
  [LARGE]: 'xl',
};

export const CUSTOM_VALUE_MESSAGE = s__(
  "SecurityConfiguration|Using custom settings. You won't receive automatic updates on this variable. %{anchorStart}Restore to default%{anchorEnd}",
);

export const featureToMutationMap = {
  ...featureToMutationMapCE,
  [REPORT_TYPE_DEPENDENCY_SCANNING]: {
    mutationId: 'configureDependencyScanning',
    getMutationPayload: (projectPath) => ({
      mutation: configureDependencyScanningMutation,
      variables: {
        input: {
          projectPath,
        },
      },
    }),
  },
  [REPORT_TYPE_CONTAINER_SCANNING]: {
    mutationId: 'configureContainerScanning',
    getMutationPayload: (projectPath) => ({
      mutation: configureContainerScanningMutation,
      variables: {
        input: {
          projectPath,
        },
      },
    }),
  },
};

export const CONFIGURATION_SNIPPET_MODAL_ID = 'CONFIGURATION_SNIPPET_MODAL_ID';

export const ANALYZER_STATUSES_NOT_CONFIGURED = 'not_configured';
export const ANALYZER_STATUSES_SUCCESS = 'success';
export const ANALYZER_STATUSES_FAILED = 'failed';
export const ANALYZER_STATUSES_STALE = 'stale';

export const GROUP_STATUS_ENABLED = 'enabled';
export const GROUP_STATUS_NOT_ENABLED = 'not_enabled';
export const GROUP_STATUS_PENDING = 'pending';
export const GROUP_STATUS_WARNING = 'warning';
export const GROUP_STATUS_STALE = 'stale';
export const GROUP_STATUS_FAILED = 'failed';

export const GROUP_STATUSES_LABELS = {
  [GROUP_STATUS_ENABLED]: s__('SecurityConfiguration|Enabled'),
  [GROUP_STATUS_NOT_ENABLED]: s__('SecurityConfiguration|Not enabled'),
  [GROUP_STATUS_PENDING]: s__('SecurityConfiguration|Pending'),
  [GROUP_STATUS_WARNING]: s__('SecurityConfiguration|Warning'),
  [GROUP_STATUS_FAILED]: s__('SecurityConfiguration|Failed'),
  [GROUP_STATUS_STALE]: s__('SecurityConfiguration|Stale'),
};

// Merge request reviews run outside pipelines, so no pipeline ever ends their pending state.
export const REVIEW_THREADS_ONLY_STATUS_DETAIL = s__(
  "SecurityProfiles|Review threads only; findings aren't added to the Vulnerability Report",
);

export const STATUS_NORMALIZATION_MAP = {
  [SCAN_PROFILE_SCANNER_HEALTH_ACTIVE]: GROUP_STATUS_ENABLED,
  [ANALYZER_STATUSES_SUCCESS]: GROUP_STATUS_ENABLED,
  [SCAN_PROFILE_SCANNER_HEALTH_PENDING]: GROUP_STATUS_PENDING,
  [SCAN_PROFILE_SCANNER_HEALTH_UNCONFIGURED]: GROUP_STATUS_NOT_ENABLED,
  [ANALYZER_STATUSES_NOT_CONFIGURED]: GROUP_STATUS_NOT_ENABLED,
  [ANALYZER_STATUSES_FAILED]: GROUP_STATUS_FAILED,
  [SCAN_PROFILE_SCANNER_HEALTH_FAILED]: GROUP_STATUS_FAILED,
  [ANALYZER_STATUSES_STALE]: GROUP_STATUS_STALE,
  [SCAN_PROFILE_SCANNER_HEALTH_STALE]: GROUP_STATUS_STALE,
  [SCAN_PROFILE_SCANNER_HEALTH_WARNING]: GROUP_STATUS_WARNING,
};

export const SCANNER_STATUS_ICONS = {
  [SCAN_PROFILE_SCANNER_HEALTH_PENDING]: 'status-waiting',
  [SCAN_PROFILE_SCANNER_HEALTH_UNCONFIGURED]: 'clear',
  [GROUP_STATUS_NOT_ENABLED]: 'clear',
  [SCAN_PROFILE_SCANNER_HEALTH_ACTIVE]: 'status-success',
  [GROUP_STATUS_ENABLED]: 'status-success',
  [SCAN_PROFILE_SCANNER_HEALTH_WARNING]: 'status_warning',
  [SCAN_PROFILE_SCANNER_HEALTH_FAILED]: 'status-failed',
  [SCAN_PROFILE_SCANNER_HEALTH_STALE]: 'status-scheduled',
};

export const SCANNER_STATUS_ICON_CLASSES = {
  [SCAN_PROFILE_SCANNER_HEALTH_PENDING]: 'gl-text-subtle',
  [SCAN_PROFILE_SCANNER_HEALTH_UNCONFIGURED]: 'gl-text-subtle',
  [GROUP_STATUS_NOT_ENABLED]: 'gl-text-subtle',
  [SCAN_PROFILE_SCANNER_HEALTH_ACTIVE]: 'gl-text-success',
  [GROUP_STATUS_ENABLED]: 'gl-text-success',
  [SCAN_PROFILE_SCANNER_HEALTH_WARNING]: 'gl-text-warning',
  [SCAN_PROFILE_SCANNER_HEALTH_FAILED]: 'gl-text-danger',
  [SCAN_PROFILE_SCANNER_HEALTH_STALE]: 'gl-text-subtle',
};

// Values of the ScanProfileTriggerType GraphQL enum.
export const SAST_FALSE_POSITIVE = 'SAST_FALSE_POSITIVE';
export const SAST_VULNERABILITY_RESOLUTION = 'SAST_VULNERABILITY_RESOLUTION';
export const SBOM_INGESTED = 'SBOM_INGESTED';
export const SECRET_DETECTION_FALSE_POSITIVE = 'SECRET_DETECTION_FALSE_POSITIVE';
export const VULNERABILITY_ENRICHMENT = 'VULNERABILITY_ENRICHMENT';

export const TRIAGE_PRESET_CAPABILITY_GROUPS = [
  {
    title: s__('ScanProfiles|SAST'),
    capabilities: [
      {
        triggerType: SAST_FALSE_POSITIVE,
        icon: 'false-positive',
        title: s__('ScanProfiles|SAST false positive detection'),
      },
      {
        triggerType: SAST_VULNERABILITY_RESOLUTION,
        icon: 'merge-request',
        title: s__('ScanProfiles|SAST vulnerability resolution'),
      },
    ],
  },
  {
    title: s__('ScanProfiles|Dependencies'),
    capabilities: [
      {
        triggerType: SBOM_INGESTED,
        icon: 'package',
        title: s__('ScanProfiles|Dependency scanning auto-remediation'),
      },
    ],
  },
  {
    title: s__('ScanProfiles|Secrets'),
    capabilities: [
      {
        triggerType: SECRET_DETECTION_FALSE_POSITIVE,
        icon: 'key',
        title: s__('ScanProfiles|Secret detection false positive detection'),
      },
    ],
  },
];

// Kept out of the groups above, as it is shown only when the vulnerability_context_profile_trigger
// flag is on.
export const TRIAGE_VULNERABILITY_CONTEXT_GROUP = {
  title: s__('ScanProfiles|All vulnerabilities'),
  capabilities: [
    {
      triggerType: VULNERABILITY_ENRICHMENT,
      icon: 'bulb',
      title: s__('ScanProfiles|Vulnerability context'),
    },
  ],
};

export const TRIAGE_PRESET_CAPABILITIES = TRIAGE_PRESET_CAPABILITY_GROUPS.flatMap(
  ({ capabilities }) => capabilities,
);

export const TRIAGE_CAPABILITY_MARKERS = {
  [SAST_FALSE_POSITIVE]: { ai: true },
  [SAST_VULNERABILITY_RESOLUTION]: { ai: true },
  [SBOM_INGESTED]: { beta: true },
  [SECRET_DETECTION_FALSE_POSITIVE]: { ai: true },
};

export const FLOW_STATUS_UNAVAILABLE = 'FLOW_UNAVAILABLE';
export const FLOW_STATUSES_OFF_FOR_GROUP = ['FLOW_NOT_ENABLED', 'FOUNDATIONAL_FLOWS_DISABLED'];
export const FLOW_STATUSES_READY = ['AVAILABLE', 'NOT_APPLICABLE'];

// Colors a GlToggle green when it is on, for the trigger and capability toggles of scan profiles.
export const SCAN_PROFILE_ENABLED_TOGGLE_STYLE = {
  '--gl-toggle-switch-track-color-checked-default': 'var(--gl-color-green-500)',
  '--gl-toggle-switch-track-border-color-checked-default': 'var(--gl-color-green-500)',
};

export const TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP = {
  label: s__('SecurityConfiguration|Off for group'),
  icon: 'status-alert',
  variant: 'warning',
};
export const TRIAGE_CAPABILITY_STATUS_UNAVAILABLE = {
  label: s__('SecurityConfiguration|Unavailable'),
  icon: 'status-failed',
  variant: 'danger',
};
export const TRIAGE_CAPABILITY_STATUS_ACTIVE = {
  label: s__('SecurityConfiguration|Active'),
  icon: 'status-success',
  variant: 'success',
};
export const TRIAGE_CAPABILITY_STATUS_OFF = {
  label: s__('SecurityConfiguration|Off'),
  icon: 'clear',
  variant: 'subtle',
};

export const TRIAGE_RUN_MODE_MANUAL = 'MANUAL';

export const TRIAGE_RUN_MODE_LABELS = {
  AUTO: s__('SecurityConfiguration|Automatic'),
  [TRIAGE_RUN_MODE_MANUAL]: s__('SecurityConfiguration|On demand'),
};

export const TRIAGE_SEVERITY_SCOPES = {
  CRITICAL: s__('ScanProfiles|Critical only'),
  HIGH: s__('ScanProfiles|High and above'),
  MEDIUM: s__('ScanProfiles|Medium and above'),
  LOW: s__('ScanProfiles|Low and above'),
  UNKNOWN: s__('ScanProfiles|Unknown and above'),
  INFO: s__('ScanProfiles|All severities'),
};

// The dependency auto-remediation scheduler has no info or unknown level.
export const TRIAGE_DEPENDENCY_SEVERITY_SCOPES = {
  ...TRIAGE_SEVERITY_SCOPES,
  UNKNOWN: TRIAGE_SEVERITY_SCOPES.LOW,
  INFO: TRIAGE_SEVERITY_SCOPES.LOW,
};

export const TRIAGE_UPGRADE_POLICIES = {
  PATCH: s__('ScanProfiles|Patch versions'),
  MINOR: s__('ScanProfiles|Minor and patch versions'),
  MAJOR: s__('ScanProfiles|Major, minor and patch versions'),
};

export const TRIAGE_CAPABILITY_DETAILS = {
  [SAST_FALSE_POSITIVE]: {
    description: s__(
      'ScanProfiles|Reviews each SAST vulnerability and flags likely false positives.',
    ),
    note: s__('ScanProfiles|AI analyzes the vulnerability.'),
  },
  [SAST_VULNERABILITY_RESOLUTION]: {
    description: s__('ScanProfiles|Opens a merge request that fixes the vulnerable code.'),
    note: s__('ScanProfiles|AI writes the fix.'),
  },
  [SBOM_INGESTED]: {
    description: s__(
      'ScanProfiles|Opens a merge request that updates the dependency to a safe version.',
    ),
    note: s__('ScanProfiles|Runs without AI, so it uses no credits.'),
  },
  [SECRET_DETECTION_FALSE_POSITIVE]: {
    description: s__('ScanProfiles|Reviews each detected secret and flags likely false positives.'),
    note: s__('ScanProfiles|AI analyzes the secret.'),
  },
  [VULNERABILITY_ENRICHMENT]: {
    description: s__('ScanProfiles|Adds risk and SDLC context to help you prioritize.'),
    note: s__('ScanProfiles|AI generates the context.'),
  },
};

export const TRIAGE_UPGRADE_POLICY_HELP = s__(
  'ScanProfiles|Projects with Agentic Breaking Change Resolution turned on can also get major version upgrades.',
);

export const TRIAGE_SEVERITY_ORDER = ['CRITICAL', 'HIGH', 'MEDIUM', 'LOW', 'UNKNOWN', 'INFO'];

export const TRIAGE_FALSE_POSITIVE_CONFIDENCE_LABELS = {
  LIKELY_FALSE_POSITIVE: s__('ScanProfiles|Likely false positive'),
  LIKELY_NOT_FALSE_POSITIVE: s__('ScanProfiles|Likely not a false positive'),
};

export const TRIAGE_FALSE_POSITIVE_UNSET_LABEL = s__(
  'ScanProfiles|Likely not a false positive, or assessment failed',
);

export const TRIAGE_FALSE_POSITIVE_OPTIONS = [
  { value: '', text: TRIAGE_FALSE_POSITIVE_UNSET_LABEL },
  {
    value: 'LIKELY_NOT_FALSE_POSITIVE',
    text: TRIAGE_FALSE_POSITIVE_CONFIDENCE_LABELS.LIKELY_NOT_FALSE_POSITIVE,
  },
  {
    value: 'LIKELY_FALSE_POSITIVE',
    text: TRIAGE_FALSE_POSITIVE_CONFIDENCE_LABELS.LIKELY_FALSE_POSITIVE,
  },
];

export const TRIAGE_CWE_TRIGGER_TYPES = [SAST_FALSE_POSITIVE, SAST_VULNERABILITY_RESOLUTION];

export const TRIAGE_EDITABLE_TRIGGER_TYPES = [
  SAST_FALSE_POSITIVE,
  SAST_VULNERABILITY_RESOLUTION,
  SBOM_INGESTED,
  SECRET_DETECTION_FALSE_POSITIVE,
  VULNERABILITY_ENRICHMENT,
];

// A manual run mode means off for these, as nobody can start the flow by hand yet.
// https://gitlab.com/gitlab-org/gitlab/-/work_items/641067
export const TRIAGE_RUN_MODE_HIDDEN_TRIGGER_TYPES = [VULNERABILITY_ENRICHMENT];

// What the backend applies to a capability that has no stored settings yet.
export const TRIAGE_DEFAULT_CONFIGURATION = { severityLevel: 'MEDIUM', runMode: 'AUTO' };

// batchUpdates and maxUpdatesPerBatch mirror the backend defaults.
export const TRIAGE_DEPENDENCY_DEFAULT_CONFIGURATION = {
  severityLevel: 'HIGH',
  upgradePolicy: 'MINOR',
  openMergeRequestsLimit: 30,
  cooldown: 7,
  runnerTags: [],
  batchUpdates: false,
  maxUpdatesPerBatch: 10,
};

// Mirrors the backend schema.
export const TRIAGE_DEPENDENCY_LIMITS = {
  openMergeRequestsLimit: { min: 0, max: 30 },
  cooldown: { min: 0, max: 100 },
  runnerTags: { maxCount: 20, maxLength: 255 },
};

export const TRIAGE_RUN_MODE_DESCRIPTIONS = {
  AUTO: s__('ScanProfiles|Runs on every matching vulnerability.'),
  [TRIAGE_RUN_MODE_MANUAL]: s__(
    'ScanProfiles|Runs when someone starts it from the vulnerability report.',
  ),
};

export const TRIAGE_CWE_CLASSES = {
  'CWE-79': s__('ScanProfiles|Cross-site scripting (XSS)'),
  'CWE-89': s__('ScanProfiles|SQL injection'),
  'CWE-78': s__('ScanProfiles|OS command injection'),
  'CWE-22': s__('ScanProfiles|Path traversal'),
  'CWE-352': s__('ScanProfiles|Cross-site request forgery (CSRF)'),
  'CWE-502': s__('ScanProfiles|Deserialization of untrusted data'),
  'CWE-611': s__('ScanProfiles|XML external entities (XXE)'),
  'CWE-798': s__('ScanProfiles|Use of hard-coded credentials'),
};

export const TRIAGE_DEPENDENCY_SEVERITY_FLOOR = { UNKNOWN: 'LOW', INFO: 'LOW' };

// The dependency auto-remediation has no level below Low.
export const TRIAGE_DEPENDENCY_SEVERITY_ORDER = TRIAGE_SEVERITY_ORDER.slice(
  0,
  TRIAGE_SEVERITY_ORDER.indexOf('LOW') + 1,
);

// The name lets the chat's "agent unavailable" alert say which agent is off.
export const SECURITY_ANALYST_AGENT = {
  id: 'gid://gitlab/Ai::FoundationalChatAgent/security_analyst_agent-v1',
  name: s__('SecurityConfiguration|Security Analyst'),
};
