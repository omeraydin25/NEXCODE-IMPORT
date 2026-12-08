import { s__ } from '~/locale';
import {
  SEVERITY_CRITICAL,
  SEVERITY_HIGH,
  SEVERITY_LOW,
  SEVERITY_MEDIUM,
} from 'ee/vue_shared/components/severity_meter/constants';

export const RISK_ASSESSMENT_FLOW_REFERENCE = 'risk_assessment/v1';

export const STATUS_RUNNING = 'RUNNING';
export const STATUS_COMPLETED = 'COMPLETED';
export const STATUS_FAILED = 'FAILED';

export const AREA_STATUS_SKIPPED = 'SKIPPED';

// Whole sentences per level, so translators control word order. A partly assessed change must
// never read as a plain level, so it gets its own sentence.
export const HEADLINES = {
  [SEVERITY_LOW]: s__('RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} Low'),
  [SEVERITY_MEDIUM]: s__('RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} Medium'),
  [SEVERITY_HIGH]: s__('RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} High'),
  [SEVERITY_CRITICAL]: s__('RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} Critical'),
};

export const PARTIAL_HEADLINES = {
  [SEVERITY_LOW]: s__(
    'RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} Low for the assessed files',
  ),
  [SEVERITY_MEDIUM]: s__(
    'RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} Medium for the assessed files',
  ),
  [SEVERITY_HIGH]: s__(
    'RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} High for the assessed files',
  ),
  [SEVERITY_CRITICAL]: s__(
    'RiskAssessment|%{boldStart}Risk assessment:%{boldEnd} Critical for the assessed files',
  ),
};

export const NEXT_STEPS = {
  [SEVERITY_LOW]: s__('RiskAssessment|A standard review is enough.'),
  [SEVERITY_MEDIUM]: s__('RiskAssessment|Review the Medium areas closely.'),
  [SEVERITY_HIGH]: s__('RiskAssessment|Get a second reviewer for the High areas.'),
  [SEVERITY_CRITICAL]: s__(
    'RiskAssessment|Ask a maintainer from the owning team to review the Critical areas.',
  ),
};
