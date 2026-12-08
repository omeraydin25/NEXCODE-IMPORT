import { GlSprintf } from '@gitlab/ui';
import { useFakeDate } from 'helpers/fake_date';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PeriodBanner from 'ee/usage_quotas/requests/components/period_banner.vue';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';

describe('RequestsUsagePeriodBanner', () => {
  useFakeDate(2026, 11, 2, 12);

  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(PeriodBanner, {
      propsData: { updatedAt: '2026-12-02T11:55:00.000Z', ...props },
      stubs: { GlSprintf, TimeAgoTooltip },
    });
  };

  const findPeriod = () => wrapper.findByTestId('requests-period');
  const findDates = () => wrapper.findByTestId('requests-period-dates');
  const findUpdated = () => wrapper.findByTestId('requests-updated');
  const findLoading = () => wrapper.findByTestId('requests-period-loading');
  const findBanner = () => wrapper.findByTestId('requests-period-banner');

  describe('when loaded', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the period', () => {
      expect(findPeriod().text()).toBe('Last 14 days');
    });

    it('shows today and the 13 days before it', () => {
      expect(findDates().text()).toBe('Nov 19\u2009–\u2009Dec 2, 2026');
    });

    it('shows when the data was last updated', () => {
      expect(findUpdated().text()).toBe('Updated 5 minutes ago');
    });
  });

  describe('without an update time', () => {
    beforeEach(() => {
      createComponent({ updatedAt: '' });
    });

    it('shows the period but not the update time', () => {
      expect(findPeriod().exists()).toBe(true);
      expect(findUpdated().exists()).toBe(false);
    });
  });

  describe('while loading', () => {
    beforeEach(() => {
      createComponent({ loading: true, updatedAt: '' });
    });

    it('shows a skeleton instead of the period and the update time', () => {
      expect(findLoading().exists()).toBe(true);
      expect(findBanner().attributes('aria-busy')).toBe('true');
      expect(findPeriod().exists()).toBe(false);
      expect(findUpdated().exists()).toBe(false);
    });
  });
});
