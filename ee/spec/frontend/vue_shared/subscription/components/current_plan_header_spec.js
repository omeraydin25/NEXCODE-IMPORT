import { GlButton } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import CurrentPlanHeader from 'ee/vue_shared/subscription/components/current_plan_header.vue';
import { mockBillingPageAttributes } from '../../../groups/mock_data';

describe('CurrentPlanHeader', () => {
  let wrapper;

  const findGlButton = () => wrapper.findComponent(GlButton);
  const content = () => wrapper.text().replace(/\s+/g, ' ');

  const createComponent = (props = {}) => {
    wrapper = shallowMount(CurrentPlanHeader, {
      propsData: { ...mockBillingPageAttributes, ...props },
    });
  };

  describe('Saas', () => {
    it('renders component', () => {
      createComponent({ isSaas: true });

      expect(content()).toContain('Your group is on GitLab Free');
      expect(content()).toMatch('1/5 Seats in use');
      expect(findGlButton().props('href')).toBe(mockBillingPageAttributes.manageSeatsPath);
    });

    describe('when total seats is 0', () => {
      it('renders components', () => {
        createComponent({ isSaas: true, totalSeats: 0 });

        expect(content()).toMatch('1/Unlimited Seats in use');
      });
    });

    describe('when trial is active', () => {
      it('renders trial of Ultimate', () => {
        createComponent({ isSaas: true, trialActive: true });

        expect(content()).toContain('Your group is on a trial of Ultimate');
        expect(content()).toMatch('1 Seats in use');
      });
    });
  });

  describe('Self Managed', () => {
    it('renders component', () => {
      createComponent({ isSaas: false, totalGroups: 2, totalProjects: 5 });

      expect(content()).toContain('Your instance is on GitLab Free');
      expect(content()).toMatch('1 users');
      expect(content()).toMatch('2 groups');
      expect(content()).toMatch('5 projects');
      expect(findGlButton().exists()).toBe(false);
    });

    describe('when trial is active', () => {
      it('renders trial of Ultimate', () => {
        createComponent({ isSaas: false, trialActive: true });

        expect(content()).toContain('Your instance is on a trial of Ultimate');
        expect(content()).toMatch('1 users');
      });
    });

    describe('when the instance has only purchased GitLab Credits', () => {
      const manageSubscriptionPath = 'https://customers.gitlab.com/subscriptions';

      beforeEach(() => {
        createComponent({
          isSaas: false,
          totalGroups: 2,
          totalProjects: 6,
          monthlyCommitmentCredits: 15,
          manageSubscriptionPath,
        });
      });

      it('shows the monthly commitment credits instead of the user count', () => {
        expect(content()).toContain('Your instance is on GitLab Free');
        expect(content()).toMatch('15 GitLab Credits per month');
        expect(content()).toMatch('2 groups');
        expect(content()).toMatch('6 projects');
        expect(content()).not.toMatch('users');
      });

      it('renders Manage subscription', () => {
        expect(findGlButton().text()).toBe('Manage subscription');
        expect(findGlButton().props('href')).toBe(manageSubscriptionPath);
        expect(findGlButton().attributes()).toMatchObject({
          'data-track-action': 'click_button',
          'data-track-label': 'manage_subscription',
        });
      });
    });

    describe('when the monthly commitment is in the thousands', () => {
      beforeEach(() => {
        createComponent({ isSaas: false, monthlyCommitmentCredits: 15000 });
      });

      it('formats the credits', () => {
        expect(content()).toMatch('15,000 GitLab Credits per month');
      });
    });

    describe('when the monthly commitment is 0 credits', () => {
      beforeEach(() => {
        createComponent({ isSaas: false, monthlyCommitmentCredits: 0 });
      });

      it('still shows the credits', () => {
        expect(content()).toMatch('0 GitLab Credits per month');
        expect(content()).not.toMatch('users');
      });
    });
  });

  describe('Saas with a manage subscription path', () => {
    beforeEach(() => {
      createComponent({ isSaas: true, manageSubscriptionPath: 'https://example.com' });
    });

    it('keeps Manage seats', () => {
      expect(findGlButton().text()).toBe('Manage seats');
    });
  });
});
