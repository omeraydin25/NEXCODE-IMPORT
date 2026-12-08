import { s__ } from '~/locale';

export const TABLE_TYPE_DEFAULT = 'default';
export const TABLE_TYPE_FREE = 'free';
export const TABLE_TYPE_TRIAL = 'trial';
export const TEMPORARY_EXTENSION_LABEL = s__(
  'SubscriptionTableRow|*Access temporarily extended until %{temporaryExtensionEndDate}',
);

// Premium plan list price in USD per user/month, billed annually.
export const PREMIUM_PLAN_PRICE = '29';

// Ultimate plan list price in USD per user/month, billed annually.
export const ULTIMATE_PLAN_PRICE = '99';

// Display thresholds from https://gitlab.com/gitlab-org/gitlab/-/work_items/625030
export const POST_TRIAL_USAGE_SEATS_THRESHOLD = 2;
export const POST_TRIAL_USAGE_COMPUTE_MINUTES_THRESHOLD = 200;
export const POST_TRIAL_USAGE_CREDITS_THRESHOLD = 5;
