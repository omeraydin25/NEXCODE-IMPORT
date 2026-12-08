import { n__, s__ } from '~/locale';
import { POLICY_STATUS_ACTIVE, POLICY_STATUS_DISABLED } from '../../constants';
import { ENFORCEMENT_MODES } from '../editor/constants';

const STATUS = {
  [POLICY_STATUS_ACTIVE]: { label: s__('PolicyStore|Active'), variant: 'success' },
  [POLICY_STATUS_DISABLED]: { label: s__('PolicyStore|Disabled'), variant: 'neutral' },
};

const findMode = (mode) => ENFORCEMENT_MODES.find(({ value }) => value === mode);

export const modeLabel = (mode) => findMode(mode)?.text || mode;
export const modeVariant = (mode) => findMode(mode)?.variant || 'neutral';
export const modeDescription = (mode) => findMode(mode)?.description || '';

export const statusLabel = (status) => STATUS[status]?.label || status;
export const statusVariant = (status) => STATUS[status]?.variant || 'neutral';

// An unscoped policy applies everywhere, so a zero count means "all", not "none".
export const scopeLabel = (scope) =>
  scope ? n__('%d project', '%d projects', scope) : s__('PolicyStore|All projects');
