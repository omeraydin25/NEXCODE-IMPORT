import { initCreditsDashboard } from 'ee/usage_quotas/init_credits_dashboard';
import { createAlert } from '~/alert';
import { initGitlabCreditsDashboard } from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index';
import { initUsageBillingDashboard } from 'ee/usage_quotas/usage_billing/index';

jest.mock('ee/usage_quotas/wallet_agnostic_credits_dashboard/index', () => ({
  initGitlabCreditsDashboard: jest.fn(),
}));
jest.mock('ee/usage_quotas/usage_billing/index', () => ({
  initUsageBillingDashboard: jest.fn(),
}));
jest.mock('~/alert');

describe('initCreditsDashboard', () => {
  const createElement = (dataset = {}) => {
    const el = document.createElement('div');
    Object.assign(el.dataset, dataset);
    return el;
  };

  describe('when isFree is "true"', () => {
    it('initializes the usage billing dashboard', async () => {
      const el = createElement({ isFree: 'true' });

      await initCreditsDashboard(el);

      expect(initUsageBillingDashboard).toHaveBeenCalledWith(el);
      expect(initGitlabCreditsDashboard).not.toHaveBeenCalled();
    });
  });

  describe.each(['false', undefined])('when isFree is %s', (isFree) => {
    it('initializes the GitLab Credits dashboard', async () => {
      const el = createElement(isFree === undefined ? {} : { isFree });

      await initCreditsDashboard(el);

      expect(initGitlabCreditsDashboard).toHaveBeenCalledWith(el);
      expect(initUsageBillingDashboard).not.toHaveBeenCalled();
    });
  });

  describe('when the dashboard fails to load', () => {
    it('shows an alert and reports the error', async () => {
      const error = new Error('Loading chunk failed');
      initUsageBillingDashboard.mockImplementationOnce(() => {
        throw error;
      });

      await expect(initCreditsDashboard(createElement({ isFree: 'true' }))).resolves.toBeNull();

      expect(createAlert).toHaveBeenCalledWith({
        message: 'An error occurred while loading a section of this page.',
        captureError: true,
        error,
      });
    });
  });

  describe('when the element is missing', () => {
    it('passes null to the GitLab Credits dashboard', async () => {
      await initCreditsDashboard(null);

      expect(initGitlabCreditsDashboard).toHaveBeenCalledWith(null);
      expect(initUsageBillingDashboard).not.toHaveBeenCalled();
    });
  });
});
