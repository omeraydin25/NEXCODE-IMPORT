import { GlAlert } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import WorkplanCreditsAlert from 'ee/work_items/components/workplan_credits_alert.vue';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';

jest.mock('ee/ai/utils/chat_panel_config');

describe('WorkplanCreditsAlert', () => {
  let wrapper;

  const purchaseCreditsPath = 'https://customers.gitlab.com/purchase';

  const createComponent = ({ problem = 'exhausted', billing = null } = {}) => {
    getChatPanelConfig.mockReturnValue(billing ? { defaultProps: billing } : null);
    wrapper = mountExtended(WorkplanCreditsAlert, {
      propsData: { problem },
      attachTo: document.body,
    });
  };

  const findAlert = () => wrapper.findComponent(GlAlert);
  const findPurchaseButton = () => wrapper.findByTestId('workplan-purchase-credits');
  const findLearnMore = () => wrapper.findByTestId('workplan-credits-learn-more');

  describe('when credits are exhausted', () => {
    it.each`
      description                 | billing                             | title                                          | body
      ${'on a paid plan'}         | ${{}}                               | ${'No credits remain for this billing period'} | ${'To continue collaborating with GitLab Duo Agent Platform, purchase more credits.'}
      ${'on a trial'}             | ${{ isTrial: true }}                | ${'No credits remaining'}                      | ${'To continue collaborating with GitLab Duo Agent Platform, purchase credits.'}
      ${'on free add-on credits'} | ${{ isFreeAddonCreditsUser: true }} | ${'No credits remaining'}                      | ${'To continue collaborating with GitLab Duo Agent Platform, purchase more credits.'}
    `('matches the Duo Chat message $description', ({ billing, title, body }) => {
      createComponent({ billing });

      expect(findAlert().props()).toMatchObject({
        title,
        variant: 'warning',
        dismissible: false,
      });
      expect(findAlert().text()).toContain(body);
    });

    it('links to the GitLab Duo Agent Platform documentation', () => {
      createComponent();

      expect(findLearnMore().attributes('href')).toBe('/help/user/duo_agent_platform/_index');
    });

    it.each`
      description               | billing                                                      | text
      ${'the user can buy'}     | ${{ canBuyAddon: true, purchaseCreditsPath }}                | ${'Purchase more credits'}
      ${'the user is on trial'} | ${{ canBuyAddon: true, purchaseCreditsPath, isTrial: true }} | ${'Purchase credits'}
    `('offers to purchase credits when $description', ({ billing, text }) => {
      createComponent({ billing });

      expect(findPurchaseButton().attributes('href')).toBe(purchaseCreditsPath);
      expect(findPurchaseButton().text()).toBe(text);
    });

    it.each`
      description                      | billing
      ${'the user cannot buy'}         | ${{ canBuyAddon: false, purchaseCreditsPath }}
      ${'there is no purchase path'}   | ${{ canBuyAddon: true, purchaseCreditsPath: '' }}
      ${'the Duo panel is not loaded'} | ${null}
    `('does not offer to purchase credits when $description', ({ billing }) => {
      createComponent({ billing });

      expect(findPurchaseButton().exists()).toBe(false);
    });
  });

  describe('when usage billing is forbidden', () => {
    beforeEach(() => {
      createComponent({
        problem: 'billing_forbidden',
        billing: { canBuyAddon: true, purchaseCreditsPath },
      });
    });

    it('asks the user to contact their administrator', () => {
      expect(findAlert().props('title')).toBe('Usage billing not available');
      expect(findAlert().text()).toContain(
        'Usage billing is not available for this account. To continue using GitLab Duo Agent Platform, contact your administrator.',
      );
    });

    it('does not offer to purchase credits', () => {
      expect(findPurchaseButton().exists()).toBe(false);
    });
  });

  it('moves focus to the alert', () => {
    createComponent();

    wrapper.vm.focus();

    expect(document.activeElement).toBe(wrapper.element);
  });
});
