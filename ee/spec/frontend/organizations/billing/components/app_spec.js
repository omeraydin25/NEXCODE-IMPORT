import Vue from 'vue';
import VueApollo from 'vue-apollo';
import MockAdapter from 'axios-mock-adapter';
import { GlBadge, GlButton, GlSkeletonLoader } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import axios from '~/lib/utils/axios_utils';
import OrganizationBillingApp from 'ee/organizations/billing/components/app.vue';
import organizationBillingGroupsQuery from 'ee/organizations/billing/graphql/organization_billing_groups.query.graphql';

Vue.use(VueApollo);

jest.mock('~/alert');

const organizationGid = 'gid://gitlab/Organizations::Organization/1';

const createGroup = ({ id, fullPath }) => ({
  __typename: 'Group',
  id,
  fullPath,
});

const engineeringGroup = createGroup({
  id: 'gid://gitlab/Group/10',
  fullPath: 'acme-engineering',
});

const designGroup = createGroup({
  id: 'gid://gitlab/Group/11',
  fullPath: 'acme-design',
});

const createSubscription = (plan) => ({ plan });

const ultimateSubscription = createSubscription({ name: 'ultimate', title: 'Ultimate' });
const premiumSubscription = createSubscription({ name: 'premium', title: 'Premium' });
const freeSubscription = createSubscription({ name: 'free', title: 'Free' });

const upgradePlans = {
  upgradeToPremiumUrl: 'https://customers.gitlab.com/premium',
  upgradeToPremiumTrackingUrl: '/track/premium',
  upgradeToUltimateUrl: 'https://customers.gitlab.com/ultimate',
  upgradeToUltimateTrackingUrl: '/track/ultimate',
  eligibleForTrial: true,
  trialActive: false,
  startTrialPath: '/-/trials/new?namespace_id=10',
};

const groupsResponse = (nodes, name) => ({
  data: {
    organization: {
      __typename: 'Organization',
      id: organizationGid,
      name,
      path: 'acme-corporation',
      groups: { __typename: 'GroupConnection', nodes },
    },
  },
});

describe('OrganizationBillingApp', () => {
  let wrapper;
  let handler;
  let resolveQuery;
  let rejectQuery;

  const createComponent = ({
    nodes = [],
    organizationName = 'Acme Corporation',
    gitlabSubscription = premiumSubscription,
    plans = upgradePlans,
  } = {}) => {
    handler = jest.fn().mockResolvedValue(groupsResponse(nodes, organizationName));
    const mockApollo = createControlledMockApollo([[organizationBillingGroupsQuery, handler]]);
    ({ resolveQuery, rejectQuery } = mockApollo);

    wrapper = mountExtended(OrganizationBillingApp, {
      apolloProvider: mockApollo.apolloProvider,
      provide: { organizationGid, gitlabSubscription, upgradePlans: plans },
    });
  };

  const createLoadedComponent = async (options) => {
    createComponent(options);
    await resolveQuery(organizationBillingGroupsQuery);
  };

  const findSubscriptionCard = () => wrapper.findComponentByTestId('subscription-card');
  const findSubscriptionTitle = () => findSubscriptionCard().findByTestId('crud-title');
  const findGroupsCard = () => wrapper.findComponentByTestId('groups-card');
  const findGroupsTitle = () => findGroupsCard().findByTestId('crud-title');
  const findGroupRows = () => wrapper.findAllByTestId('group-row');
  const findPlanHelp = () => wrapper.findByTestId('plan-help');
  const findExpiredAlert = () => wrapper.findComponentByTestId('expired-alert');
  const findPlans = () => wrapper.findByTestId('plans');
  const findPlan = (key) => wrapper.findByTestId(`plan-${key}`);
  const findPlanButton = (key, text) =>
    findPlan(key)
      .findAllComponents(GlButton)
      .wrappers.find((button) => button.text() === text);

  it('describes where billing is managed', () => {
    createComponent();

    expect(wrapper.text()).toContain('Billing is managed on each group in this organization.');
  });

  describe('while groups are loading', () => {
    beforeEach(() => {
      createComponent();
    });

    it('requests the top-level groups of the organization', () => {
      expect(handler).toHaveBeenCalledWith({ id: organizationGid });
    });

    it('shows both cards loading', () => {
      expect(findSubscriptionCard().props('isLoading')).toBe(true);
      expect(findGroupsCard().props('isLoading')).toBe(true);
    });

    it('shows a skeleton in place of both card titles', () => {
      expect(findSubscriptionTitle().findComponent(GlSkeletonLoader).exists()).toBe(true);
      expect(findGroupsTitle().findComponent(GlSkeletonLoader).exists()).toBe(true);
    });

    it('does not show the plans or the plan help', () => {
      expect(findPlans().exists()).toBe(false);
      expect(findPlanHelp().exists()).toBe(false);
    });
  });

  describe('when the organization has one group', () => {
    beforeEach(async () => {
      await createLoadedComponent({ nodes: [engineeringGroup] });
    });

    it('counts it in the title', () => {
      expect(findGroupsTitle().text()).toBe('Groups · 1');
    });

    it('links to its billing page', () => {
      const link = wrapper.findByRole('link', { name: 'Manage billing for acme-engineering' });

      expect(findGroupRows()).toHaveLength(1);
      expect(link.attributes('href')).toBe('/groups/acme-engineering/-/billings');
    });
  });

  describe('when the organization has several groups', () => {
    beforeEach(async () => {
      await createLoadedComponent({ nodes: [designGroup, engineeringGroup] });
    });

    it('lists each group with a link to its billing page', () => {
      expect(findGroupsTitle().text()).toBe('Groups · 2');
      expect(findGroupRows().at(0).text()).toContain('acme-design');
      expect(findGroupRows().at(1).text()).toContain('acme-engineering');
      expect(
        wrapper.findByRole('link', { name: 'Manage billing for acme-design' }).attributes('href'),
      ).toBe('/groups/acme-design/-/billings');
    });
  });

  describe('when the organization name contains HTML characters', () => {
    beforeEach(async () => {
      await createLoadedComponent({
        nodes: [engineeringGroup],
        organizationName: 'Acme & "Co"',
      });
    });

    it('shows it unescaped', () => {
      expect(findSubscriptionTitle().text()).toBe('Acme & "Co" is on Premium');
    });
  });

  describe('when the organization is on Ultimate', () => {
    beforeEach(async () => {
      await createLoadedComponent({
        nodes: [engineeringGroup],
        gitlabSubscription: ultimateSubscription,
        plans: null,
      });
    });

    it('shows the plan without naming the group that holds the subscription', () => {
      expect(findSubscriptionTitle().text()).toBe('Acme Corporation is on Ultimate');
      expect(findSubscriptionCard().text()).toContain(
        'Every group in this organization is on Ultimate.',
      );
      expect(findSubscriptionCard().text()).not.toContain('acme-engineering');
    });

    it('does not show the plans', () => {
      expect(findPlans().exists()).toBe(false);
    });

    it('links to the pricing page and support', () => {
      const links = findPlanHelp().findAll('a');

      expect(findPlanHelp().text()).toContain('to change your plan.');
      expect(links.at(0).attributes('href')).toBe('https://about.gitlab.com/pricing/');
      expect(links.at(1).attributes('href')).toBe(
        'https://about.gitlab.com/support/#contact-support',
      );
    });
  });

  describe('when the organization is on Premium', () => {
    let mockAxios;

    beforeEach(async () => {
      mockAxios = new MockAdapter(axios);
      await createLoadedComponent({ nodes: [engineeringGroup] });
    });

    afterEach(() => {
      mockAxios.restore();
    });

    it('shows the plan without naming the group that holds the subscription', () => {
      expect(findSubscriptionTitle().text()).toBe('Acme Corporation is on Premium');
      expect(findSubscriptionCard().text()).toContain(
        'Every group in this organization is on Premium.',
      );
      expect(findSubscriptionCard().text()).not.toContain('acme-engineering');
    });

    it('offers an upgrade to Ultimate only', () => {
      expect(findPlans().text()).toContain('Explore upgrade options');
      expect(findPlan('premium').exists()).toBe(false);
      expect(findPlan('ultimate').text()).toContain('Software Supply Chain Security');
    });

    it('makes the upgrade the primary action, next to the trial', () => {
      expect(findPlanButton('ultimate', 'Upgrade to Ultimate').props('variant')).toBe('confirm');
      expect(findPlanButton('ultimate', 'Upgrade to Ultimate').attributes('href')).toBe(
        'https://customers.gitlab.com/ultimate',
      );
      expect(findPlanButton('ultimate', 'Try for free').attributes('href')).toBe(
        '/-/trials/new?namespace_id=10',
      );
    });

    it('tracks the upgrade click', async () => {
      mockAxios.onPost('/track/ultimate').replyOnce(200);

      findPlanButton('ultimate', 'Upgrade to Ultimate').vm.$emit('click');
      await waitForPromises();

      expect(mockAxios.history.post.map(({ url }) => url)).toEqual(['/track/ultimate']);
    });

    it('shows the plan help', () => {
      expect(findPlanHelp().exists()).toBe(true);
    });

    it('does not show the expiry alert or the renew action', () => {
      expect(findExpiredAlert().exists()).toBe(false);
      expect(findSubscriptionCard().findComponent(GlButton).exists()).toBe(false);
    });
  });

  describe('when the subscription has expired', () => {
    beforeEach(async () => {
      await createLoadedComponent({
        nodes: [engineeringGroup],
        gitlabSubscription: {
          ...premiumSubscription,
          expired: true,
          endDate: '2026-11-16',
          renewUrl: 'https://customers.gitlab.com/renew',
        },
      });
    });

    it('says when it expired', () => {
      expect(findExpiredAlert().props('variant')).toBe('danger');
      expect(findExpiredAlert().props('dismissible')).toBe(false);
      expect(findExpiredAlert().text()).toBe(
        'This subscription expired on Nov 16, 2026. Paid features are unavailable.',
      );
    });

    it('marks the subscription expired and offers to renew it', () => {
      const renewButton = findSubscriptionCard().findComponent(GlButton);

      expect(findSubscriptionTitle().text()).toContain('Acme Corporation is on Premium');
      expect(findSubscriptionTitle().findComponent(GlBadge).text()).toBe('Expired');
      expect(renewButton.text()).toBe('Renew');
      expect(renewButton.attributes('href')).toBe('https://customers.gitlab.com/renew');
    });

    it('does not show the plans or the plan help', () => {
      expect(findPlans().exists()).toBe(false);
      expect(findPlanHelp().exists()).toBe(false);
    });
  });

  describe('when the subscription has expired without a renew URL', () => {
    beforeEach(async () => {
      await createLoadedComponent({
        nodes: [engineeringGroup],
        gitlabSubscription: { ...premiumSubscription, expired: true, endDate: '2026-11-16' },
      });
    });

    it('marks it expired without a renew action', () => {
      expect(findSubscriptionTitle().findComponent(GlBadge).text()).toBe('Expired');
      expect(findSubscriptionCard().findComponent(GlButton).exists()).toBe(false);
    });
  });

  describe.each([undefined, null])(
    'when the subscription has expired with an end date of %s',
    (endDate) => {
      beforeEach(async () => {
        await createLoadedComponent({
          nodes: [engineeringGroup],
          gitlabSubscription: { ...premiumSubscription, expired: true, endDate },
        });
      });

      it('does not show the expired state', () => {
        expect(findExpiredAlert().exists()).toBe(false);
        expect(findSubscriptionTitle().findComponent(GlBadge).exists()).toBe(false);
        expect(findPlans().exists()).toBe(true);
      });
    },
  );

  describe('when the organization is on Free', () => {
    beforeEach(async () => {
      await createLoadedComponent({
        nodes: [engineeringGroup],
        gitlabSubscription: freeSubscription,
      });
    });

    it('shows the plan without an inherited group', () => {
      expect(findSubscriptionTitle().text()).toBe('Acme Corporation is on Free');
      expect(findSubscriptionCard().text()).toContain(
        'Every group in this organization is on Free.',
      );
      expect(findSubscriptionCard().text()).not.toContain('Inherited from');
    });

    it('offers Premium as recommended, and Ultimate', () => {
      expect(findPlans().text()).toContain('Explore plans');
      expect(findPlan('premium').text()).toContain('Recommended');
      expect(findPlanButton('premium', 'Upgrade to Premium').props('variant')).toBe('confirm');
      expect(findPlanButton('premium', 'Upgrade to Premium').attributes('href')).toBe(
        'https://customers.gitlab.com/premium',
      );
      expect(findPlan('ultimate').text()).not.toContain('Recommended');
      expect(findPlan('ultimate').text()).toContain('Software Supply Chain Security');
      expect(findPlanButton('ultimate', 'Upgrade to Ultimate').props('variant')).toBe('default');
    });

    it('names each features link after its plan', () => {
      expect(findPlanButton('premium', 'See all features').attributes('aria-label')).toBe(
        'See all Premium features',
      );
      expect(findPlanButton('ultimate', 'See all features').attributes('aria-label')).toBe(
        'See all Ultimate features',
      );
    });

    it('does not show the plan help', () => {
      expect(findPlanHelp().exists()).toBe(false);
    });
  });

  describe.each`
    reason                   | plans
    ${'is not eligible'}     | ${{ ...upgradePlans, eligibleForTrial: false }}
    ${'already has a trial'} | ${{ ...upgradePlans, trialActive: true }}
  `('when the organization $reason for a trial', ({ plans }) => {
    beforeEach(async () => {
      await createLoadedComponent({ nodes: [engineeringGroup], plans });
    });

    it('offers only the upgrade', () => {
      expect(findPlanButton('ultimate', 'Try for free')).toBeUndefined();
      expect(findPlanButton('ultimate', 'Upgrade to Ultimate').props('block')).toBe(true);
    });
  });

  describe('when the organization has no subscription', () => {
    beforeEach(async () => {
      await createLoadedComponent({
        nodes: [engineeringGroup],
        gitlabSubscription: null,
        plans: null,
      });
    });

    it('shows only the groups', () => {
      expect(findSubscriptionCard().exists()).toBe(false);
      expect(findGroupRows()).toHaveLength(1);
      expect(findPlans().exists()).toBe(false);
      expect(findPlanHelp().exists()).toBe(false);
    });
  });

  describe('when the owner cannot see any groups', () => {
    beforeEach(async () => {
      await createLoadedComponent();
    });

    it('says so in the groups card', () => {
      expect(findGroupsTitle().text()).toBe('Groups · 0');
      expect(findGroupsCard().text()).toContain('No groups to show');
      expect(findGroupsCard().text()).toContain(
        "You don't have access to the groups in this organization.",
      );
      expect(findGroupRows()).toHaveLength(0);
    });

    it('still shows the subscription and the plans', () => {
      expect(findSubscriptionTitle().text()).toBe('Acme Corporation is on Premium');
      expect(findPlan('ultimate').exists()).toBe(true);
    });
  });

  describe('when loading groups fails', () => {
    const error = new Error('GraphQL error');
    let salesBlock;

    beforeEach(async () => {
      salesBlock = document.createElement('div');
      salesBlock.classList.add('js-organization-billing-sales-block');
      document.body.appendChild(salesBlock);

      createComponent();
      await rejectQuery(organizationBillingGroupsQuery, error);
    });

    afterEach(() => {
      salesBlock.remove();
    });

    it('hides the sales block', () => {
      expect(salesBlock.classList).toContain('gl-hidden');
    });

    it('does not show the cards or the plans', () => {
      expect(findSubscriptionCard().exists()).toBe(false);
      expect(findGroupsCard().exists()).toBe(false);
      expect(findPlans().exists()).toBe(false);
    });

    it('shows an alert and reports the error', () => {
      expect(createAlert).toHaveBeenCalledWith({
        message: 'An error occurred loading the groups. Please refresh the page to try again.',
        error,
        captureError: true,
      });
    });
  });
});
