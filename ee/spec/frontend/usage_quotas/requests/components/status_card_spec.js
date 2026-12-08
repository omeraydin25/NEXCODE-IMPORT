import { GlCard, GlIcon, GlLink, GlSprintf } from '@gitlab/ui';
import { GlSingleStat } from '@gitlab/ui/src/charts';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import StatusCard from 'ee/usage_quotas/requests/components/status_card.vue';

describe('RequestsUsageStatusCard', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(StatusCard, {
      propsData: {
        planName: 'Ultimate',
        requestCount: 39700000,
        wouldBlockCount: 389000,
        busiestMinute: { used: 10600, startedAt: '2026-11-24T14:32:10Z', limit: 10000 },
        busiestHour: { used: 238000, startedAt: '2026-12-01T14:17:23Z', limit: null },
        ...props,
      },
      stubs: { GlCard, GlSprintf },
    });
  };

  const findPlan = () => wrapper.findByTestId('requests-plan');
  const findState = () => wrapper.findByTestId('requests-state');
  const findFigure = (id) => wrapper.findComponentByTestId(`requests-figure-${id}`);
  const figureProps = (id) => findFigure(id).props();

  describe('when requests would be blocked', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the title, and the plan with its per-minute limit', () => {
      expect(wrapper.find('h3').text()).toBe('Requests');
      expect(findPlan().text()).toBe(
        'Ultimate plan · Limit: 10,000 requests a minute for this group',
      );
    });

    it('explains the card in a help popover, with a link to the rate limits', () => {
      const help = wrapper.findByTestId('requests-help');

      expect(help.text()).toContain(
        'All requests to this group in the last 14 days, compared with the rate limits of its plan. Days and times are in UTC.',
      );
      expect(help.findComponent(GlLink).attributes('href')).toBe(
        '/help/user/gitlab_com/rate_limits',
      );
    });

    it('says requests would be blocked, with a warning icon', () => {
      expect(findState().text()).toBe('Would be blocked');
      expect(findState().findComponent(GlIcon).props()).toMatchObject({
        name: 'warning',
        variant: 'warning',
      });
    });

    it('shows all requests, those within the limit, and those that would be blocked', () => {
      expect(figureProps('requests')).toMatchObject({ title: 'Requests', value: '39.7M' });
      expect(figureProps('within')).toMatchObject({
        title: 'Within the limit',
        value: '39.3M',
        variant: 'neutral',
      });
      expect(figureProps('would-block')).toMatchObject({
        title: 'Would be blocked',
        value: '389K',
        variant: 'warning',
        metaIcon: 'warning',
      });
    });

    it('shows the exact busiest minute and current limit, as a warning above it', () => {
      expect(figureProps('busiest-minute')).toMatchObject({
        title: 'Busiest minute',
        value: '10,600',
        variant: 'warning',
        metaIcon: 'warning',
      });
      expect(wrapper.findByTestId('requests-busiest-minute-limit').text()).toBe(
        'Current limit: 10,000',
      );
    });

    it('shows when the busiest minute started, and the busiest hour from start to end', () => {
      expect(wrapper.findByTestId('requests-busiest-minute-time').text()).toBe(
        'Nov 24, 2:32 PM UTC',
      );
      expect(wrapper.findByTestId('requests-busiest-hour-time').text()).toBe(
        'Dec 1, 2:17\u2009–\u20093:17\u202fPM UTC',
      );
    });

    it('shows only the busiest hour, as its limit is not confirmed yet', () => {
      expect(figureProps('busiest-hour')).toMatchObject({
        title: 'Busiest hour',
        value: '238,000',
        variant: 'neutral',
        metaIcon: null,
      });
      expect(wrapper.findByTestId('requests-busiest-hour-limit').exists()).toBe(false);
    });
  });

  describe('when all requests are within the limit', () => {
    beforeEach(() => {
      createComponent({
        wouldBlockCount: 0,
        busiestMinute: { used: 4800, startedAt: '2026-11-24T14:32:10Z', limit: 10000 },
        busiestHour: { used: 4100, startedAt: '2026-12-01T14:17:23Z', limit: 5000 },
      });
    });

    it('says the group is within the limit, with a check icon', () => {
      expect(findState().text()).toBe('Within the limit');
      expect(findState().findComponent(GlIcon).props()).toMatchObject({
        name: 'check-circle',
        variant: 'success',
      });
    });

    it('shows no warnings on the figures', () => {
      expect(
        wrapper.findAllComponents(GlSingleStat).wrappers.map((w) => w.props('variant')),
      ).toEqual(['neutral', 'neutral', 'neutral', 'neutral', 'neutral']);
    });

    it('shows the exact busiest hour and current limit, once it is confirmed', () => {
      expect(figureProps('busiest-hour')).toMatchObject({ value: '4,100' });
      expect(wrapper.findByTestId('requests-busiest-hour-limit').text()).toBe(
        'Current limit: 5,000',
      );
    });
  });

  describe('with the 24-hour time format', () => {
    beforeEach(() => {
      window.gon = { ...window.gon, time_display_format: 2 };
      createComponent();
    });

    afterEach(() => {
      delete window.gon.time_display_format;
    });

    it('shows the busiest minute and hour in 24-hour time', () => {
      expect(wrapper.findByTestId('requests-busiest-minute-time').text()).toBe('Nov 24, 14:32 UTC');
      expect(wrapper.findByTestId('requests-busiest-hour-time').text()).toBe(
        'Dec 1, 14:17\u2009–\u200915:17 UTC',
      );
    });
  });

  describe('while loading', () => {
    beforeEach(() => {
      createComponent({ loading: true });
    });

    it('shows skeletons instead of the state and the figures', () => {
      expect(wrapper.findByTestId('requests-status-card').attributes('aria-busy')).toBe('true');
      expect(findState().exists()).toBe(false);
      expect(wrapper.findAllComponents(GlSingleStat)).toHaveLength(0);
    });
  });

  describe('when the usage fails to load', () => {
    beforeEach(() => {
      createComponent({ error: true });
    });

    it('shows the error inside the card, and no figures', () => {
      expect(wrapper.findByTestId('requests-status-error').text()).toBe(
        'Request usage could not be loaded. Refresh the page to try again.',
      );
      expect(findState().exists()).toBe(false);
      expect(wrapper.findAllComponents(GlSingleStat)).toHaveLength(0);
    });
  });
});
