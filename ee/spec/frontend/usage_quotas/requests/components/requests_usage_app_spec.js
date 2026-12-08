import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useFakeDate } from 'helpers/fake_date';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import RequestsUsageApp from 'ee/usage_quotas/requests/components/requests_usage_app.vue';
import PeriodBanner from 'ee/usage_quotas/requests/components/period_banner.vue';
import StatusCard from 'ee/usage_quotas/requests/components/status_card.vue';
import { createMockResolvers } from 'ee/usage_quotas/requests/graphql/mock_resolvers';
import { getMockRequestsUsage } from 'ee/usage_quotas/requests/mock_data';

Vue.use(VueApollo);

describe('RequestsUsageApp', () => {
  useFakeDate(2026, 11, 2, 12);

  let wrapper;

  const createComponent = ({ getUsage = getMockRequestsUsage } = {}) => {
    wrapper = shallowMountExtended(RequestsUsageApp, {
      apolloProvider: createMockApollo([], createMockResolvers(getUsage)),
      provide: { fullPath: 'my-group' },
    });
  };

  const findPeriodBanner = () => wrapper.findComponent(PeriodBanner);
  const findStatusCard = () => wrapper.findComponent(StatusCard);

  describe('while loading', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the period banner and the status card as skeletons', () => {
      expect(findPeriodBanner().props('loading')).toBe(true);
      expect(findStatusCard().props('loading')).toBe(true);
    });
  });

  describe('when loaded', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('shows when the usage was last updated', () => {
      expect(findPeriodBanner().props()).toEqual({
        loading: false,
        updatedAt: '2026-12-02T11:55:00.000Z',
      });
    });

    it('shows the status of the requests', () => {
      expect(findStatusCard().props()).toEqual({
        loading: false,
        error: false,
        planName: 'Ultimate',
        requestCount: 39700000,
        wouldBlockCount: 389000,
        busiestMinute: { used: 10600, startedAt: '2026-11-22T14:32:10Z', limit: 10000 },
        busiestHour: { used: 238000, startedAt: '2026-11-22T14:17:23Z', limit: null },
      });
    });
  });

  describe('when the usage fails to load', () => {
    beforeEach(async () => {
      createComponent({
        getUsage: () => {
          throw new Error('Network error');
        },
      });
      await waitForPromises();
    });

    it('shows the error in the status card, and the period without an update time', () => {
      expect(findStatusCard().props('error')).toBe(true);
      expect(findPeriodBanner().props()).toEqual({ loading: false, updatedAt: '' });
    });
  });
});
