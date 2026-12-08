import { GlLink } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ViewSessionButton from 'ee/ai/shared/widgets/view_session_button.vue';
import ImplementationWidgetSegment from 'ee/vue_shared/components/work_items/implementation_widget_segment.vue';
import WorkplanBuildSegment from 'ee/work_items/components/implementation_widget/workplan_build_segment.vue';
import { BUILD_STATE } from 'ee/work_items/components/implementation_widget/constants';

describe('WorkplanBuildSegment', () => {
  let wrapper;

  const buildMergeRequest = (iid) => ({
    id: `gid://gitlab/MergeRequest/${iid}`,
    iid: `${iid}`,
    webPath: `/group/project/-/merge_requests/${iid}`,
    state: 'opened',
  });

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(WorkplanBuildSegment, {
      propsData: {
        state: BUILD_STATE.DEVELOPING,
        mergeRequests: [],
        sessionId: 11,
        hasError: false,
        ...props,
      },
      stubs: { ImplementationWidgetSegment },
    });
  };

  const findStatus = () => wrapper.findByTestId('build-status');
  const findWarningIcon = () => wrapper.findComponentByTestId('build-warning-icon');
  const findSessionButton = () => wrapper.findComponent(ViewSessionButton);
  const findMergeRequestLink = () => wrapper.findComponent(GlLink);
  const findError = () => wrapper.findByTestId('build-error');
  const findRetryButton = () => wrapper.findComponentByTestId('build-retry-button');

  describe('by default', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the Build label', () => {
      expect(wrapper.findComponent(ImplementationWidgetSegment).props('label')).toBe('Build');
    });

    it('renders a small icon-only toggle for the active session', () => {
      expect(findSessionButton().props()).toMatchObject({
        sessionId: 11,
        size: 'small',
        iconOnly: true,
        toggle: true,
      });
    });

    it('does not render the error', () => {
      expect(findError().exists()).toBe(false);
    });
  });

  describe.each`
    state                           | label
    ${BUILD_STATE.DEVELOPING}       | ${'Developing...'}
    ${BUILD_STATE.AWAITING_INPUT}   | ${'Awaiting input'}
    ${BUILD_STATE.UPDATING}         | ${'Updating...'}
    ${BUILD_STATE.NEEDS_ATTENTION}  | ${'Needs attention'}
    ${BUILD_STATE.READY_FOR_REVIEW} | ${'Ready for review'}
    ${BUILD_STATE.IN_REVIEW}        | ${'In review'}
    ${BUILD_STATE.MERGED}           | ${'Merged'}
  `('when the state is $state', ({ state, label }) => {
    beforeEach(() => {
      createComponent({ state });
    });

    it(`renders "${label}"`, () => {
      expect(findStatus().text()).toBe(label);
    });
  });

  describe.each`
    state                          | icon
    ${BUILD_STATE.AWAITING_INPUT}  | ${'status'}
    ${BUILD_STATE.NEEDS_ATTENTION} | ${'warning'}
  `('when the state is $state', ({ state, icon }) => {
    beforeEach(() => {
      createComponent({ state });
    });

    it(`renders the ${icon} icon`, () => {
      expect(findWarningIcon().props('name')).toBe(icon);
    });
  });

  describe.each`
    state
    ${BUILD_STATE.DEVELOPING}
    ${BUILD_STATE.READY_FOR_REVIEW}
  `('when the state is $state', ({ state }) => {
    beforeEach(() => {
      createComponent({ state });
    });

    it('does not render the warning icon', () => {
      expect(findWarningIcon().exists()).toBe(false);
    });
  });

  describe('session button', () => {
    describe.each`
      state
      ${BUILD_STATE.DEVELOPING}
      ${BUILD_STATE.AWAITING_INPUT}
      ${BUILD_STATE.UPDATING}
      ${BUILD_STATE.NEEDS_ATTENTION}
    `('when the state is $state', ({ state }) => {
      describe('when there is a session', () => {
        beforeEach(() => {
          createComponent({ state, sessionId: 11 });
        });

        it('renders the session button', () => {
          expect(findSessionButton().exists()).toBe(true);
        });
      });

      describe('when there is no session', () => {
        beforeEach(() => {
          createComponent({ state, sessionId: null });
        });

        it('does not render the session button', () => {
          expect(findSessionButton().exists()).toBe(false);
        });
      });
    });

    describe.each`
      state
      ${BUILD_STATE.READY_FOR_REVIEW}
      ${BUILD_STATE.MERGED}
    `('when the state is $state', ({ state }) => {
      beforeEach(() => {
        createComponent({ state, sessionId: 11 });
      });

      it('does not render the session button', () => {
        expect(findSessionButton().exists()).toBe(false);
      });
    });
  });

  describe('merge request link', () => {
    describe('when there is one merge request', () => {
      beforeEach(() => {
        createComponent({
          state: BUILD_STATE.READY_FOR_REVIEW,
          mergeRequests: [buildMergeRequest(1)],
        });
      });

      it('links straight to the merge request', () => {
        expect(findMergeRequestLink().attributes('href')).toBe('/group/project/-/merge_requests/1');
        expect(findMergeRequestLink().text()).toBe('View merge request');
      });
    });

    describe('when there is more than one merge request', () => {
      beforeEach(() => {
        createComponent({
          state: BUILD_STATE.IN_REVIEW,
          mergeRequests: [buildMergeRequest(1), buildMergeRequest(2)],
        });
      });

      it('links to the Development widget with the count', () => {
        expect(findMergeRequestLink().attributes('href')).toBe('#developmentitems');
        expect(findMergeRequestLink().text()).toBe('2 merge requests');
      });
    });

    describe.each`
      state                          | mergeRequests
      ${BUILD_STATE.DEVELOPING}      | ${[buildMergeRequest(1)]}
      ${BUILD_STATE.UPDATING}        | ${[buildMergeRequest(1)]}
      ${BUILD_STATE.NEEDS_ATTENTION} | ${[]}
    `('when the state is $state', ({ state, mergeRequests }) => {
      beforeEach(() => {
        createComponent({ state, mergeRequests });
      });

      it('does not render the link', () => {
        expect(findMergeRequestLink().exists()).toBe(false);
      });
    });
  });

  describe('when the build status could not be loaded', () => {
    beforeEach(() => {
      createComponent({
        state: BUILD_STATE.IN_REVIEW,
        mergeRequests: [buildMergeRequest(1)],
        hasError: true,
      });
    });

    it('renders the error', () => {
      expect(findError().text()).toContain('Build status could not be loaded.');
    });

    it('does not render the status, session button or merge request link', () => {
      expect(findStatus().exists()).toBe(false);
      expect(findSessionButton().exists()).toBe(false);
      expect(findMergeRequestLink().exists()).toBe(false);
    });

    describe('when Try again is clicked', () => {
      beforeEach(() => {
        findRetryButton().vm.$emit('click');
      });

      it('emits retry', () => {
        expect(wrapper.emitted('retry')).toHaveLength(1);
      });
    });
  });
});
