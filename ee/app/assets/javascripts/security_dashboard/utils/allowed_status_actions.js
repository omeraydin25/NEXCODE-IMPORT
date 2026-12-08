import { parseBoolean } from '@gitlab/frontend-utils';

const STATUS_ACTION_DATA_KEYS = {
  revert: 'canRevertVulnerability',
  confirm: 'canConfirmVulnerability',
  resolve: 'canResolveVulnerability',
  dismiss: 'canDismissVulnerability',
};

export const getAllowedStatusActions = (data) =>
  Object.keys(STATUS_ACTION_DATA_KEYS).filter((action) =>
    parseBoolean(data[STATUS_ACTION_DATA_KEYS[action]]),
  );
