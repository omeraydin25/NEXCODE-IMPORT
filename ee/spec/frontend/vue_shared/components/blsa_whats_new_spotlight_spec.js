import { GlAlert, GlButton, GlLink } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { makeMockUserGroupCalloutDismisser } from 'helpers/mock_user_group_callout_dismisser';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import UserGroupCalloutDismisser from '~/vue_shared/components/user_group_callout_dismisser.vue';
import BlsaWhatsNewSpotlight from 'ee/vue_shared/components/blsa_whats_new_spotlight.vue';

describe('BlsaWhatsNewSpotlight', () => {
  let wrapper;
  let dismissSpy;

  const createComponent = ({ canAct = true, shouldShowCallout = true } = {}) => {
    dismissSpy = jest.fn();

    wrapper = shallowMountExtended(BlsaWhatsNewSpotlight, {
      propsData: { canAct },
      provide: {
        rootGroupId: 7,
      },
      stubs: {
        GlAlert,
        UserGroupCalloutDismisser: makeMockUserGroupCalloutDismisser({
          dismiss: dismissSpy,
          shouldShowCallout,
        }),
      },
    });
  };

  const findDismisser = () => wrapper.findComponent(UserGroupCalloutDismisser);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findRequestAccessButton = () => wrapper.findComponent(GlButton);
  const findLearnMoreLink = () => wrapper.findComponent(GlLink);
  const findNoPermissionNote = () => wrapper.findByTestId('blsa-spotlight-no-permission');

  it('passes the feature name, root group id, and skip-query to the dismisser', () => {
    createComponent();

    expect(findDismisser().props()).toMatchObject({
      featureName: 'blsa_mythos_access_spotlight',
      groupId: 7,
      skipQuery: true,
    });
  });

  it('renders the locked title and body copy', () => {
    createComponent();

    expect(findAlert().props('title')).toBe('Business Logic Security Analyzer');
    expect(wrapper.text()).toContain('Claude Mythos');
    expect(wrapper.text()).toContain('Mythos access is enabled per group on request');
    expect(wrapper.text()).toContain('Open beta for Ultimate groups on GitLab.com');
  });

  it('renders the Request Claude Mythos access button pointing at the Early Access Preview form', () => {
    createComponent();

    expect(findRequestAccessButton().attributes('href')).toBe(
      'https://about.gitlab.com/early-access-preview/#form',
    );
    expect(findRequestAccessButton().text()).toBe('Request Claude Mythos access');
  });

  it('renders the Learn more link pointing at the BLSA docs page', () => {
    createComponent();

    expect(findLearnMoreLink().attributes('href')).toContain(
      'user/application_security/business_logic_scanning',
    );
    expect(findLearnMoreLink().text()).toBe('Learn more');
  });

  describe('when the user can act (is a group Owner)', () => {
    it('does not render the no-permission note', () => {
      createComponent({ canAct: true });

      expect(findNoPermissionNote().exists()).toBe(false);
    });
  });

  describe('when the user cannot act', () => {
    it('renders the no-permission note, but keeps the request-access CTA', () => {
      createComponent({ canAct: false });

      expect(findNoPermissionNote().exists()).toBe(true);
      expect(findRequestAccessButton().exists()).toBe(true);
    });
  });

  describe('when the dismisser reports the callout should not be shown', () => {
    it('keeps the dismisser mounted but hides the alert', () => {
      createComponent({ shouldShowCallout: false });

      expect(findDismisser().exists()).toBe(true);
      expect(findAlert().exists()).toBe(false);
    });
  });

  it('calls through to the dismisser dismiss function when the alert is dismissed', () => {
    createComponent();

    findAlert().vm.$emit('dismiss');

    expect(dismissSpy).toHaveBeenCalled();
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    it('tracks a view event when the spotlight becomes visible', () => {
      const { trackEventSpy } = bindInternalEventDocument();
      createComponent();

      expect(trackEventSpy).toHaveBeenCalledWith('view_blsa_whats_new_spotlight', {}, undefined);
    });

    it('does not track a view event when the callout should not be shown', () => {
      const { trackEventSpy } = bindInternalEventDocument();
      createComponent({ shouldShowCallout: false });

      expect(trackEventSpy).not.toHaveBeenCalled();
    });

    it('tracks a click event when Request Claude Mythos access is clicked', () => {
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findRequestAccessButton().vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith(
        'click_request_early_access_blsa_spotlight',
        {},
        undefined,
      );
    });

    it('tracks a click event when Learn more is clicked', () => {
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findLearnMoreLink().vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith('click_learn_more_blsa_spotlight', {}, undefined);
    });

    it('tracks a hide event before dismissing', () => {
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findAlert().vm.$emit('dismiss');

      expect(trackEventSpy).toHaveBeenCalledWith('hide_blsa_whats_new_spotlight', {}, undefined);
      expect(dismissSpy).toHaveBeenCalled();
    });
  });
});
