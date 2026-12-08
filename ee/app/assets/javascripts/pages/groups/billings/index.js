import { shouldQrtlyReconciliationMount } from 'ee/billings/qrtly_reconciliation';
import initSubscriptions from 'ee/billings/subscriptions';
import { initSimpleApp } from '~/helpers/init_simple_app_helper';
import FreeTrialBillingWithDapMonthlyCommitApp from 'ee/groups/billing/components/app_with_dap_monthly_commit.vue';

initSubscriptions();
shouldQrtlyReconciliationMount();
initSimpleApp(
  '#js-free-trial-plan-billing-with-dap-monthly-commit',
  FreeTrialBillingWithDapMonthlyCommitApp,
  {
    // Apollo is required by the re-trial card's UserGroupCalloutDismisser mutation.
    withApolloProvider: true,
    additionalProvide: { glFeatures: window.gon?.features || {} },
  },
);
