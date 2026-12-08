import { mountExtended } from 'helpers/vue_test_utils_helper';
import { makeMockUserCalloutDismisser } from 'helpers/mock_user_callout_dismisser';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import RebasedPromo from 'ee/vue_shared/components/rebased_promo/rebased_promo.vue';
import UserCalloutDismisser from '~/vue_shared/components/user_callout_dismisser.vue';

describe('RebasedPromo', () => {
  let wrapper;
  let userCalloutDismissSpy;

  const findPromo = () => wrapper.findByTestId('rebased-promo');
  const findViewButton = () => wrapper.findComponentByTestId('rebased-promo-view-button');
  const findDismissButton = () => wrapper.findComponentByTestId('rebased-promo-dismiss-button');

  const createComponent = ({ placement = 'homepage', shouldShowCallout = true } = {}) => {
    userCalloutDismissSpy = jest.fn();

    wrapper = mountExtended(RebasedPromo, {
      propsData: { placement },
      stubs: {
        UserCalloutDismisser: makeMockUserCalloutDismisser({
          dismiss: userCalloutDismissSpy,
          shouldShowCallout,
        }),
      },
    });
  };

  beforeEach(() => {
    createComponent();
  });

  it('uses the rebased_2026_promo callout', () => {
    expect(wrapper.findComponent(UserCalloutDismisser).props()).toMatchObject({
      featureName: 'rebased_2026_promo',
      skipQuery: true,
    });
  });

  it('renders the title and tagline', () => {
    expect(wrapper.findByRole('heading', { name: 'Rebased 2026' }).exists()).toBe(true);
    expect(findPromo().text()).toContain('Your year, one bright point at a time');
  });

  it('links View your year to Rebased in the same tab', () => {
    expect(findViewButton().attributes('href')).toBe('https://rebased.gitlab.com/');
    expect(findViewButton().attributes('target')).toBeUndefined();
  });

  it('does not dismiss when View your year is clicked', () => {
    findViewButton().vm.$emit('click');

    expect(userCalloutDismissSpy).not.toHaveBeenCalled();
  });

  it('dismisses the callout when Dismiss is clicked', () => {
    findDismissButton().vm.$emit('click');

    expect(userCalloutDismissSpy).toHaveBeenCalledTimes(1);
  });

  it.each`
    placement     | hasMargin
    ${'homepage'} | ${false}
    ${'profile'}  | ${true}
  `('adds vertical margin when placement is $placement: $hasMargin', ({ placement, hasMargin }) => {
    createComponent({ placement });

    expect(findPromo().classes('gl-mt-2')).toBe(hasMargin);
    expect(findPromo().classes('gl-mb-4')).toBe(hasMargin);
  });

  it('does not render when the callout should not be shown', () => {
    createComponent({ shouldShowCallout: false });

    expect(findPromo().exists()).toBe(false);
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    it.each(['homepage', 'profile'])('tracks the %s view on mount', (placement) => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      createComponent({ placement });

      expect(trackEventSpy).toHaveBeenCalledWith(
        'view_rebased_2026_promo',
        { label: placement },
        undefined,
      );
    });

    it('tracks clicking View your year', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findViewButton().vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith(
        'click_rebased_2026_promo',
        { label: 'homepage' },
        undefined,
      );
    });

    it('tracks dismissing', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findDismissButton().vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith(
        'dismiss_rebased_2026_promo',
        { label: 'homepage' },
        undefined,
      );
    });
  });
});
