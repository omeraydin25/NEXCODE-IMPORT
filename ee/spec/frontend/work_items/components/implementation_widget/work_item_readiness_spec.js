import { GlButton } from '@gitlab/ui';
import { assertProps } from 'helpers/assert_props';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WorkItemReadiness from 'ee/work_items/components/implementation_widget/work_item_readiness.vue';
import ReadinessBar from 'ee/work_items/components/implementation_widget/readiness_bar.vue';
import ReadinessDrawer from 'ee/work_items/components/implementation_widget/readiness_drawer.vue';
import { PLAN_READINESS_LEVELS } from 'ee/work_items/components/implementation_widget/constants';
import ImplementationWidgetSegment from 'ee/vue_shared/components/work_items/implementation_widget_segment.vue';

describe('WorkItemReadiness', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(WorkItemReadiness, {
      propsData: {
        workItemId: 'gid://gitlab/WorkItem/42',
        status: 'EVALUATED',
        score: 85,
        canRegenerate: true,
        feedbackHtml: null,
        isDrawerOpen: false,
        isLoading: false,
        hasError: false,
        ...props,
      },
      stubs: { ImplementationWidgetSegment, GlButton },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
      attachTo: document.body,
    });
  };

  const findToggle = () => wrapper.findByTestId('readiness-details-button');
  const findDrawer = () => wrapper.findComponent(ReadinessDrawer);
  const findBar = () => wrapper.findComponent(ReadinessBar);
  const findStatusInfo = () => wrapper.findByTestId('readiness-status-info-button');

  describe('status prop validator', () => {
    const requiredProps = {
      workItemId: 'gid://gitlab/WorkItem/42',
      isDrawerOpen: false,
      isLoading: false,
      hasError: false,
      canRegenerate: true,
    };

    it.each(['EVALUATED', 'EVALUATING', 'FAILED', 'CANCELED', 'NOT_EVALUATED'])(
      'accepts %s',
      (status) => {
        expect(() => assertProps(WorkItemReadiness, { ...requiredProps, status })).not.toThrow();
      },
    );

    it('rejects an unknown status', () => {
      expect(() =>
        assertProps(WorkItemReadiness, { ...requiredProps, status: 'UNKNOWN' }),
      ).toThrow();
    });
  });

  describe('while the score is evaluating', () => {
    beforeEach(() => createComponent({ status: 'EVALUATING', score: 85 }));

    it('shows the evaluating label with an empty bar instead of the previous score', () => {
      expect(wrapper.findByRole('img').attributes('aria-label')).toBe('Readiness: Evaluating...');
      expect(wrapper.findByText('Evaluating...').classes()).toContain('gl-text-subtle');
      expect(wrapper.text()).not.toContain('High');
      expect(findBar().props()).toMatchObject({ readinessLevel: null, score: null });
    });

    it('does not offer the readiness details', () => {
      expect(findToggle().exists()).toBe(false);
      expect(findDrawer().exists()).toBe(false);
    });
  });

  describe.each`
    status             | label                    | tooltip
    ${'FAILED'}        | ${'Evaluation failed'}   | ${'Readiness could not be evaluated. To try again, regenerate the workplan.'}
    ${'CANCELED'}      | ${'Evaluation canceled'} | ${'Readiness was not evaluated because the session was canceled. To try again, regenerate the workplan.'}
    ${'NOT_EVALUATED'} | ${'Not evaluated'}       | ${'Readiness was not evaluated. To try again, regenerate the workplan.'}
  `('when the status is $status', ({ status, label, tooltip }) => {
    beforeEach(() => createComponent({ status, score: null }));

    it('shows the status label without a bar', () => {
      expect(wrapper.findByText(label).classes()).toContain('gl-text-subtle');
      expect(findBar().exists()).toBe(false);
    });

    it('explains how to try again in an accessible tooltip', () => {
      expect(getBinding(findStatusInfo().element, 'gl-tooltip')).toBeDefined();
      expect(findStatusInfo().attributes()).toMatchObject({
        title: tooltip,
        'aria-label': tooltip,
      });
    });

    it('does not offer the readiness details', () => {
      expect(findToggle().exists()).toBe(false);
      expect(findDrawer().exists()).toBe(false);
    });
  });

  describe.each`
    status             | tooltip
    ${'FAILED'}        | ${'Readiness could not be evaluated.'}
    ${'CANCELED'}      | ${'Readiness was not evaluated because the session was canceled.'}
    ${'NOT_EVALUATED'} | ${'Readiness was not evaluated.'}
  `('when the status is $status and the workplan cannot be regenerated', ({ status, tooltip }) => {
    beforeEach(() => createComponent({ status, score: null, canRegenerate: false }));

    it('leaves out the regenerate hint', () => {
      expect(findStatusInfo().attributes()).toMatchObject({
        title: tooltip,
        'aria-label': tooltip,
      });
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    beforeEach(() => createComponent({ score: 72 }));

    it('does not track an event on render', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      expect(trackEventSpy).not.toHaveBeenCalled();
    });

    it('tracks the score only the first time the drawer opens', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      findDrawer().vm.$emit('opened');
      findDrawer().vm.$emit('opened');
      expect(trackEventSpy).toHaveBeenCalledTimes(1);
      expect(trackEventSpy).toHaveBeenCalledWith(
        'view_work_item_agent_plan_readiness_score',
        { value: 72, work_item_id: 42 },
        undefined,
      );
    });
  });

  it('passes the score and readiness level to the bar', () => {
    createComponent({ score: 85 });

    expect(wrapper.findComponent(ReadinessBar).props()).toMatchObject({
      score: 85,
      readinessLevel: PLAN_READINESS_LEVELS.HIGH,
    });
  });

  describe.each([
    [0, 'Low'],
    [39, 'Low'],
    [40, 'Medium'],
    [79, 'Medium'],
    [80, 'High'],
    [100, 'High'],
  ])('with a score of %s', (score, level) => {
    beforeEach(() => createComponent({ score }));

    it('shows the readiness level', () => {
      expect(wrapper.findByRole('img').attributes('aria-label')).toBe(`Readiness: ${level}`);
      expect(wrapper.text()).toContain(level);
    });
  });

  describe('with the drawer closed', () => {
    beforeEach(() => createComponent());

    it('exposes an accessible collapsed button', () => {
      expect(findToggle().attributes('aria-expanded')).toBe('false');
      expect(findDrawer().props('isOpen')).toBe(false);
    });

    it('requests the panel on click', async () => {
      await findToggle().trigger('click');
      expect(wrapper.emitted('toggle')).toHaveLength(1);
    });
  });

  describe('with the drawer open', () => {
    beforeEach(() =>
      createComponent({
        isDrawerOpen: true,
        feedbackHtml: '<p><strong>Improve</strong> the plan</p>',
      }),
    );

    it('passes the feedback and display state to the drawer', () => {
      expect(findToggle().attributes('aria-expanded')).toBe('true');
      expect(findDrawer().props()).toEqual({
        isOpen: true,
        feedbackHtml: '<p><strong>Improve</strong> the plan</p>',
        isLoading: false,
        hasError: false,
      });
    });

    it('returns focus to the trigger after closing', async () => {
      await findDrawer().vm.$emit('close');
      expect(wrapper.emitted('close')).toHaveLength(1);
      expect(document.activeElement).toBe(findToggle().element);
    });
  });
});
