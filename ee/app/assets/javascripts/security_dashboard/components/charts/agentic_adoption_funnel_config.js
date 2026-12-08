import { s__ } from '~/locale';

// For each supported report type, their steps and the copy.
// A step with `emptyState` is the first step of a feature. When that feature is disabled,
// an empty state is shown instead of that step and the steps that follow without `emptyState`.
export const FUNNEL_STEPS = {
  SAST: {
    DETECTED: {
      title: s__('SecurityReports|Critical & High SAST vulnerabilities'),
    },
    TRUE_POSITIVES: {
      title: s__('SecurityReports|True positive'),
      description: s__('SecurityReports|False Positive Detection'),
      emptyState: {
        icon: 'false-positive',
        title: s__('SecurityReports|False Positive Detection turned off'),
        description: s__(
          'SecurityReports|AI evaluates for false positives, helping to tune the noise to signal ratio.',
        ),
        groupDisabledDescription: s__(
          'SecurityReports|Enable False Positive Detection on at least 1 project in this group.',
        ),
      },
    },
    MERGE_REQUESTS_CREATED: {
      title: s__('SecurityReports|Vulnerabilities with AI-created MRs'),
      description: s__('SecurityReports|Vulnerability Resolution'),
      emptyState: {
        icon: 'merge-request',
        title: s__('SecurityReports|Vulnerability Resolution turned off'),
        description: s__(
          'SecurityReports|Reduce time and effort with proposed fixes from AI-created MRs.',
        ),
        groupDisabledDescription: s__(
          'SecurityReports|Enable Vulnerability Resolution on at least 1 project in this group.',
        ),
      },
    },
    MERGE_REQUESTS_MERGED: {
      title: s__('SecurityReports|Vulnerabilities fixed'),
      description: s__('SecurityReports|From AI-created MRs'),
    },
  },
  DEPENDENCY_SCANNING: {
    DETECTED: {
      title: s__('SecurityReports|Critical & High dependency vulnerabilities'),
    },
    MERGE_REQUESTS_CREATED: {
      title: s__('SecurityReports|Vulnerabilities with auto-remediation MRs'),
      tooltip: s__(
        'SecurityReports|Each auto-remediation MR upgrades one package and links only its most severe vulnerability, so it can fix more vulnerabilities than this step counts.',
      ),
      emptyState: {
        icon: 'merge-request',
        title: s__('SecurityReports|Auto-remediation turned off'),
        description: s__(
          'SecurityReports|Automatically open MRs that upgrade vulnerable dependencies.',
        ),
        disabledDescription: s__(
          'SecurityReports|Ask someone with the Security Manager, Maintainer, or Owner role to turn it on.',
        ),
        groupDisabledDescription: s__(
          'SecurityReports|Enable auto-remediation on at least 1 project in this group.',
        ),
        linksToScanProfiles: true,
      },
    },
    MERGE_REQUESTS_MERGED: {
      title: s__('SecurityReports|Vulnerabilities fixed'),
      description: s__('SecurityReports|From auto-remediation MRs'),
    },
  },
  SECRET_DETECTION: {
    DETECTED: {
      title: s__('SecurityReports|Critical & High secrets'),
    },
    TRUE_POSITIVES: {
      title: s__('SecurityReports|True positive'),
      description: s__('SecurityReports|False Positive Detection'),
      emptyState: {
        icon: 'false-positive',
        title: s__('SecurityReports|False Positive Detection turned off'),
        description: s__(
          'SecurityReports|AI checks whether a detected secret is real, so you know which ones to revoke.',
        ),
        groupDisabledDescription: s__(
          'SecurityReports|Enable False Positive Detection for secret detection on at least 1 project in this group.',
        ),
      },
    },
    RESOLVED: {
      title: s__('SecurityReports|Secrets resolved'),
      description: s__('SecurityReports|Of the true positives'),
    },
  },
};

// Features without a step of their own, keyed by feature name. When the feature is on, its step
// shows `availableDescription`. When it can be turned on, `emptyState` shows to the right of the chart.
export const FUNNEL_FEATURES = {
  DEPENDENCY_BUMP_BREAKING_CHANGES: {
    step: 'MERGE_REQUESTS_CREATED',
    availableDescription: s__('SecurityReports|Includes MRs fixed by GitLab Duo'),
    emptyState: {
      icon: 'tanuki-ai',
      title: s__('SecurityReports|Agentic Breaking Change Resolution turned off'),
      description: s__(
        'SecurityReports|AI fixes breaking changes in auto-remediation MRs, so they can upgrade to major versions.',
      ),
      groupDisabledDescription: s__(
        'SecurityReports|Enable Agentic Breaking Change Resolution on at least 1 project in this group.',
      ),
    },
  },
};
