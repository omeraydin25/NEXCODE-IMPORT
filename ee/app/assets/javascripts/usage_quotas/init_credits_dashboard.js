import { parseBoolean } from '@gitlab/frontend-utils';
import { createAlert } from '~/alert';
import { __ } from '~/locale';

const loadDashboard = async (el) => {
  const isFree = parseBoolean(el?.dataset?.isFree);

  if (!isFree) {
    const { initGitlabCreditsDashboard } = await import(
      /* webpackChunkName: 'gitlabCreditsDashboard' */ 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index'
    );

    return initGitlabCreditsDashboard(el);
  }

  const { initUsageBillingDashboard } = await import(
    /* webpackChunkName: 'usageBillingDashboard' */ 'ee/usage_quotas/usage_billing/index'
  );

  return initUsageBillingDashboard(el);
};

/**
 * Loads only the app the page renders, so free tier pages skip the
 * GitLab Credits dashboard and its chart. Shows an alert if the app
 * fails to load.
 *
 * @param {HTMLElement} el
 */
export async function initCreditsDashboard(el) {
  try {
    return await loadDashboard(el);
  } catch (error) {
    createAlert({
      message: __('An error occurred while loading a section of this page.'),
      captureError: true,
      error,
    });
    return null;
  }
}
