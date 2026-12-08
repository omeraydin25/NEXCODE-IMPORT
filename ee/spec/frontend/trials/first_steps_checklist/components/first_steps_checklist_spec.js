import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { makeMockUserGroupCalloutDismisser } from 'helpers/mock_user_group_callout_dismisser';
import { mockTracking, unmockTracking } from 'helpers/tracking_helper';
import { stubExperiments } from 'helpers/experimentation_helper';
import { TRACKING_CONTEXT_SCHEMA } from '~/experimentation/constants';
import UserGroupCalloutDismisser from '~/vue_shared/components/user_group_callout_dismisser.vue';
import FirstStepsChecklist from 'ee/trials/first_steps_checklist/components/first_steps_checklist.vue';

describe('FirstStepsChecklist', () => {
  let wrapper;
  let dismissSpy;
  let trackingSpy;

  const experimentContext = {
    schema: TRACKING_CONTEXT_SCHEMA,
    data: { experiment: 'trial_first_steps_checklist', variant: 'candidate' },
  };

  const createComponent = ({ shouldShowCallout = true } = {}) => {
    dismissSpy = jest.fn();
    trackingSpy = mockTracking(undefined, undefined, jest.spyOn);

    wrapper = shallowMountExtended(FirstStepsChecklist, {
      propsData: {
        groupId: 7,
        dismissFeatureName: 'trial_first_steps_checklist',
      },
      stubs: {
        UserGroupCalloutDismisser: makeMockUserGroupCalloutDismisser({
          dismiss: dismissSpy,
          shouldShowCallout,
        }),
      },
    });
  };

  const findCard = () => wrapper.findByTestId('trial-first-steps-checklist');
  const findCloseButton = () => wrapper.findComponentByTestId('trial-first-steps-checklist-close');
  const findDismisser = () => wrapper.findComponent(UserGroupCalloutDismisser);

  beforeEach(() => {
    stubExperiments({ trial_first_steps_checklist: 'candidate' });
  });

  afterEach(() => {
    unmockTracking();
  });

  it('passes the group, callout name and skipQuery to the dismisser', () => {
    createComponent();

    expect(findDismisser().props()).toMatchObject({
      groupId: 7,
      featureName: 'trial_first_steps_checklist',
      skipQuery: true,
    });
  });

  describe('when the callout should show', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the card with its heading', () => {
      expect(findCard().exists()).toBe(true);
      expect(findCard().text()).toContain('Get started with your trial');
    });

    it('renders a labelled close button', () => {
      expect(findCloseButton().attributes('aria-label')).toBe('Dismiss');
    });

    it('tracks render_checklist once, with the experiment context', () => {
      const renderCalls = trackingSpy.mock.calls.filter(
        ([, action]) => action === 'render_checklist',
      );

      expect(renderCalls).toHaveLength(1);
      expect(trackingSpy).toHaveBeenCalledWith(
        'trial_first_steps_checklist',
        'render_checklist',
        expect.objectContaining({ context: experimentContext }),
      );
    });

    describe('when the close button is clicked', () => {
      beforeEach(() => {
        findCloseButton().vm.$emit('click');
      });

      it('tracks dismiss_checklist with the experiment context', () => {
        expect(trackingSpy).toHaveBeenCalledWith(
          'trial_first_steps_checklist',
          'dismiss_checklist',
          expect.objectContaining({ context: experimentContext }),
        );
      });

      it('dismisses the callout', () => {
        expect(dismissSpy).toHaveBeenCalledTimes(1);
      });
    });
  });

  describe('when the callout was dismissed in this session', () => {
    beforeEach(() => {
      createComponent({ shouldShowCallout: false });
    });

    it('does not render the card', () => {
      expect(findCard().exists()).toBe(false);
    });

    it('does not track render_checklist', () => {
      expect(trackingSpy).not.toHaveBeenCalledWith(
        expect.anything(),
        'render_checklist',
        expect.anything(),
      );
    });
  });
});
