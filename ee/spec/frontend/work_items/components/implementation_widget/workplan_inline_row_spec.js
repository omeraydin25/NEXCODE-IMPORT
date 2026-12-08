import { nextTick } from 'vue';
import { GlButton, GlButtonGroup, GlDisclosureDropdown, GlLink, GlSprintf } from '@gitlab/ui';
import { stubComponent, RENDER_ALL_SLOTS_TEMPLATE } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { assertProps } from 'helpers/assert_props';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import HelpPopover from '~/vue_shared/components/help_popover.vue';
import WorkplanInlineRow from 'ee/work_items/components/implementation_widget/workplan_inline_row.vue';
import ImplementationWidgetSegment from 'ee/vue_shared/components/work_items/implementation_widget_segment.vue';
import WorkplanQuestionNavigator from 'ee/work_items/components/implementation_widget/workplan_question_navigator.vue';
import WorkplanQuestionsMenu from 'ee/work_items/components/implementation_widget/workplan_questions_menu.vue';
import WorkplanStatusBar from 'ee/work_items/components/implementation_widget/workplan_status_bar.vue';
import WorkplanAvailabilityPopover from 'ee/work_items/components/implementation_widget/workplan_availability_popover.vue';
import DuoWorkItemToMrAction from 'ee/ai/shared/widgets/duo_work_item_to_mr_action.vue';
import DuoWorkItemToMrUpdateAction from 'ee/ai/shared/widgets/duo_work_item_to_mr_update_action.vue';
import ViewSessionButton from 'ee/ai/shared/widgets/view_session_button.vue';
import WorkplanBuildSegment from 'ee/work_items/components/implementation_widget/workplan_build_segment.vue';
import { isValidReadinessScore } from 'ee/work_items/components/implementation_widget/utils';
import {
  BUILD_STATE,
  GENERATION_STATUS_FAILED,
  GENERATION_STATUS_NEEDS_INPUT,
  GENERATION_STATUSES_ACTIVE,
  WORKPLAN_SOURCE,
} from 'ee/work_items/components/implementation_widget/constants';

describe('WorkplanInlineRow', () => {
  let wrapper;

  const duoMrActionProps = {
    projectPath: 'group/project',
    workItemIid: '42',
    workItemType: 'Epic',
    workItemWebUrl: '/group/project/-/work_items/42',
    generateMrButtonOptions: { size: 'medium', variant: 'confirm', category: 'primary' },
  };

  const duoMrActionComponentProps = {
    hasContent: true,
    canUpdate: true,
    ...duoMrActionProps,
  };

  const defaultProps = {
    workItemId: 'gid://gitlab/WorkItem/42',
    workItemIid: '42',
    workItemFullPath: 'group/project',
    isLoading: false,
    canImplement: true,
    canRunWorkplan: true,
    isRetryingImplementation: false,
    isEditing: false,
    build: { state: BUILD_STATE.NONE, mergeRequests: [], sessionId: null },
    canStartWorkplan: true,
  };

  // Takes the run state flat and assembles the `generation` prop, so each test reads as
  // the scenario it describes rather than as an object literal.
  const createComponent = (
    {
      generationStatus = null,
      hasAwaitedInput = false,
      isRunning = GENERATION_STATUSES_ACTIVE.includes(generationStatus),
      isStarting = isRunning && !GENERATION_STATUSES_ACTIVE.includes(generationStatus),
      openQuestionsCount = null,
      hasQuestions = false,
      questions = [],
      latestWorkflowId = null,
      ...props
    } = {},
    provide = {},
    { stubs = {}, ...mountOptions } = {},
  ) => {
    wrapper = shallowMountExtended(WorkplanInlineRow, {
      ...mountOptions,
      propsData: {
        ...defaultProps,
        generation: {
          status: generationStatus,
          hasAwaitedInput,
          isRunning,
          isStarting,
          openQuestionsCount,
          hasQuestions,
          questions,
          latestWorkflowId,
        },
        ...props,
      },
      provide: { glFeatures: {}, ...provide },
      stubs: {
        DuoWorkItemToMrAction: true,
        ImplementationWidgetSegment,
        HelpPopover,
        GlSprintf,
        GlDisclosureDropdown: stubComponent(GlDisclosureDropdown, {
          template: RENDER_ALL_SLOTS_TEMPLATE,
        }),
        ...stubs,
      },
    });
  };

  const findRow = () => wrapper.findByTestId('workplan-inline-row');
  const findStatus = () => wrapper.findByTestId('workplan-status');
  const findOpenButton = () => wrapper.findComponentByTestId('open-workplan-button');
  const findDuoWorkItemToMrAction = () => wrapper.findComponent(DuoWorkItemToMrAction);
  const findButtonGroup = () => wrapper.findComponent(GlButtonGroup);
  const findDisclosureDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findViewDropdown = () => wrapper.findComponentByTestId('view-workplan-dropdown');
  const findRegenerateItem = () =>
    wrapper.findComponentByTestId('regenerate-workplan-dropdown-item');
  const findGenerateButton = () => wrapper.findComponentByTestId('inline-generate-button');
  const findHelpPopover = () => wrapper.findComponent(HelpPopover);
  const findHelpPopoverLink = () => findHelpPopover().findComponent(GlLink);
  const findWorkplanStatusBar = () => wrapper.findComponent(WorkplanStatusBar);
  const findQuestionNavigator = () => wrapper.findComponent(WorkplanQuestionNavigator);
  const findQuestionsMenu = () => wrapper.findComponent(WorkplanQuestionsMenu);
  const findAwaitingInputIcon = () => wrapper.findComponentByTestId('awaiting-input-icon');
  const findRetryButton = () => wrapper.findComponentByTestId('retry-workplan-button');
  const findContinueButton = () => wrapper.findComponentByTestId('continue-workplan-button');
  const findContinueHint = () => wrapper.findByTestId('workplan-continue-hint');
  const findStatusLoadingIcon = () => wrapper.findByTestId('workplan-status-loading');
  const findSessionButton = () => wrapper.findComponent(ViewSessionButton);

  describe('help popover', () => {
    it('is shown before a workplan exists', () => {
      createComponent({ hasContent: false });
      expect(findHelpPopover().exists()).toBe(true);
    });

    it('is hidden once a workplan exists', () => {
      createComponent({ hasContent: true });
      expect(findHelpPopover().exists()).toBe(false);
    });

    it('explains what a workplan is and links to the docs', () => {
      createComponent({ hasContent: false });
      expect(findHelpPopover().props('options').title).toBe('What is a workplan?');
      expect(findHelpPopover().text()).toContain('breaks a work item into clear, ordered steps');
      expect(findHelpPopoverLink().text()).toBe('Learn more');
      expect(findHelpPopoverLink().attributes('href')).toBe('/help/user/work_items/workplan');
    });

    it('offers to create or generate a workplan', () => {
      createComponent({ hasContent: false, canUpdate: true });
      expect(findHelpPopover().text()).toContain('Create one manually, or generate it');
    });

    it.each`
      case                                       | props
      ${'the user cannot update the work item'}  | ${{ canUpdate: false }}
      ${'the user cannot start a workplan flow'} | ${{ canUpdate: true, canStartWorkplan: false }}
    `('does not offer to create or generate a workplan when $case', ({ props }) => {
      createComponent({ hasContent: false, ...props });
      expect(findHelpPopover().text()).toContain('breaks a work item into clear, ordered steps');
      expect(findHelpPopover().text()).not.toContain('Create one manually');
    });
  });

  describe.each([
    ['Generate', 'NOT_STARTED', 'inline-generate-button'],
    ['Try again', 'FAILED', 'retry-workplan-button'],
    ['Continue', 'NEEDS_INPUT', 'continue-workplan-button'],
  ])('Duo action icon on %s', (label, generationStatus, testId) => {
    it('shows the Duo icon', () => {
      createComponent({ canUpdate: true, generationStatus });

      expect(wrapper.findComponentByTestId(testId).props('icon')).toBe('tanuki-ai');
    });

    it('keeps the Duo icon when the action is unavailable', () => {
      createComponent({
        canUpdate: true,
        generationStatus,
        generationDisabledReason: 'Unavailable.',
      });

      expect(wrapper.findComponentByTestId(testId).props('icon')).toBe('tanuki-ai');
    });
  });

  describe('actions that do not start a Duo flow', () => {
    it('does not put the Duo icon on View', () => {
      createComponent({ hasContent: true, canUpdate: true });

      expect(findOpenButton().props('icon')).toBe('');
    });

    it('does not put the Duo icon on the Create manually dropdown item', () => {
      createComponent({ hasContent: false, canUpdate: true });

      expect(findDisclosureDropdown().props('items')).toEqual([
        expect.not.objectContaining({ icon: expect.anything() }),
      ]);
    });
  });

  describe.each([
    ['Generate', 'NOT_STARTED', 'inline-generate-button'],
    ['Try again', 'FAILED', 'retry-workplan-button'],
    ['Continue', 'NEEDS_INPUT', 'continue-workplan-button'],
  ])('when %s is unavailable', (label, generationStatus, testId) => {
    const reason = "Workplan generation isn't turned on for this project.";

    beforeEach(() => {
      createComponent({ canUpdate: true, generationStatus, generationDisabledReason: reason });
    });

    it('keeps the action visible and accessibly disabled', () => {
      expect(wrapper.findComponentByTestId(testId).props()).toMatchObject({
        disabled: true,
        accessibleDisabled: true,
      });
    });

    it('explains why in the popover', () => {
      expect(wrapper.findComponent(WorkplanAvailabilityPopover).props('reason')).toBe(reason);
    });
  });

  describe.each([
    ['Generate', 'NOT_STARTED', 'inline-generate-button'],
    ['Try again', 'FAILED', 'retry-workplan-button'],
    ['Continue', 'NEEDS_INPUT', 'continue-workplan-button'],
  ])('when %s is available', (label, generationStatus, testId) => {
    beforeEach(() => {
      createComponent({ canUpdate: true, generationStatus });
    });

    it('enables the action', () => {
      expect(wrapper.findComponentByTestId(testId).props('disabled')).toBe(false);
    });

    it('does not render the popover', () => {
      expect(wrapper.findComponent(WorkplanAvailabilityPopover).exists()).toBe(false);
    });
  });

  describe('when generation is unavailable and there is no action', () => {
    it('does not render the popover', () => {
      createComponent({ canUpdate: false, generationDisabledReason: 'Unavailable.' });

      expect(wrapper.findComponent(WorkplanAvailabilityPopover).exists()).toBe(false);
    });
  });

  describe('status label', () => {
    describe('when there is no content', () => {
      describe('and user can update', () => {
        beforeEach(() => {
          createComponent({ hasContent: false, canUpdate: true });
        });

        it('shows "Not yet created"', () => {
          expect(findRow().text()).toContain('Workplan');
          expect(findRow().text()).toContain('Not yet created');
        });
      });

      describe('and user cannot update', () => {
        beforeEach(() => {
          createComponent({ hasContent: false, canUpdate: false });
        });

        it('shows "No workplan"', () => {
          expect(findRow().text()).toContain('No workplan');
        });
      });

      describe('and user cannot start a workplan flow', () => {
        beforeEach(() => {
          createComponent({ hasContent: false, canUpdate: true, canStartWorkplan: false });
        });

        it('shows "No workplan"', () => {
          expect(findRow().text()).toContain('No workplan');
        });
      });

      describe('while loading', () => {
        beforeEach(() => {
          createComponent({
            hasContent: false,
            canUpdate: true,
            canStartWorkplan: false,
            isLoading: true,
          });
        });

        it('shows a loading icon instead of a status', () => {
          expect(wrapper.findByTestId('workplan-status-loading').exists()).toBe(true);
          expect(findRow().text()).not.toContain('No workplan');
          expect(findRow().text()).not.toContain('Not yet created');
        });
      });

      describe('while loading and user cannot update', () => {
        beforeEach(() => {
          createComponent({ hasContent: false, canUpdate: false, isLoading: true });
        });

        it('shows "No workplan" without a loading icon', () => {
          expect(wrapper.findByTestId('workplan-status-loading').exists()).toBe(false);
          expect(findRow().text()).toContain('No workplan');
        });
      });
    });

    describe('when there is content', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true });
      });

      it('shows "Ready for review"', () => {
        expect(findRow().text()).toContain('Ready for review');
      });
    });
  });

  describe('when a run starts', () => {
    const startRun = async () => {
      await wrapper.setProps({
        generation: { ...wrapper.props('generation'), isRunning: true, isStarting: true },
      });
      await nextTick();
    };

    it.each`
      action          | props
      ${'Regenerate'} | ${{ hasContent: true }}
      ${'Generate'}   | ${{ hasContent: false }}
      ${'Retry'}      | ${{ generationStatus: 'FAILED' }}
      ${'Continue'}   | ${{ hasContent: true, generationStatus: 'NEEDS_INPUT' }}
    `('moves focus to the status after $action', async ({ props }) => {
      createComponent({ canUpdate: true, ...props }, {}, { attachTo: document.body });

      await startRun();

      expect(document.activeElement).toBe(findStatus().element);
      expect(findStatus().text()).toBe('Preparing...');
    });

    describe('while focus is elsewhere on the page', () => {
      let input;

      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true }, {}, { attachTo: document.body });
        input = document.createElement('input');
        document.body.appendChild(input);
        input.focus();
      });

      afterEach(() => {
        input.remove();
      });

      it('keeps focus where it is', async () => {
        await startRun();

        expect(document.activeElement).toBe(input);
      });
    });
  });

  describe('when a background run finishes while a run is still expected', () => {
    it('does not move focus', async () => {
      createComponent(
        { hasContent: true, canUpdate: true, generationStatus: 'GENERATING' },
        {},
        { attachTo: document.body },
      );

      await wrapper.setProps({
        generation: {
          ...wrapper.props('generation'),
          status: 'COMPLETED',
          isRunning: true,
          isStarting: true,
        },
      });
      await nextTick();

      expect(document.activeElement).toBe(document.body);
    });
  });

  describe('create actions (empty state)', () => {
    describe('when user cannot update', () => {
      beforeEach(() => {
        createComponent({ hasContent: false, canUpdate: false });
      });

      it('does not show a create action', () => {
        expect(findOpenButton().exists()).toBe(false);
        expect(findButtonGroup().exists()).toBe(false);
      });
    });

    describe('while the plan is still loading', () => {
      beforeEach(() => {
        createComponent({ hasContent: false, canUpdate: true, isLoading: true });
      });

      it('does not offer the create action until the fetch settles', () => {
        expect(findDisclosureDropdown().exists()).toBe(false);
      });
    });

    describe.each`
      scenario                      | generationStatus
      ${'before a workplan exists'} | ${null}
      ${'after generation failed'}  | ${'FAILED'}
    `('when the user cannot start a workplan flow $scenario', ({ generationStatus }) => {
      beforeEach(() => {
        createComponent({
          generationStatus,
          hasContent: false,
          canUpdate: true,
          canStartWorkplan: false,
          generationDisabledReason: "Workplan generation isn't turned on for this project.",
        });
      });

      it('renders no create action', () => {
        expect(findButtonGroup().exists()).toBe(false);
        expect(findGenerateButton().exists()).toBe(false);
        expect(findRetryButton().exists()).toBe(false);
        expect(findDisclosureDropdown().exists()).toBe(false);
      });

      it('does not render the availability popover', () => {
        expect(wrapper.findComponent(WorkplanAvailabilityPopover).exists()).toBe(false);
      });
    });
  });

  describe('Split button with dropdown', () => {
    describe('when there is no content and user can update', () => {
      beforeEach(() => {
        createComponent({
          hasContent: false,
          canUpdate: true,
        });
      });

      it('shows the button group', () => {
        expect(findButtonGroup().exists()).toBe(true);
      });

      it('shows the disclosure dropdown', () => {
        expect(findDisclosureDropdown().exists()).toBe(true);
      });

      it('dropdown contains "Create manually" option', () => {
        const dropdownItems = findDisclosureDropdown().props('items');
        expect(dropdownItems).toHaveLength(1);
        expect(dropdownItems[0].text).toBe('Create manually');
      });

      it('emits "create-manually" when dropdown action is triggered', async () => {
        await findDisclosureDropdown().vm.$emit('action');
        expect(wrapper.emitted('create-manually')).toHaveLength(1);
        expect(wrapper.emitted('open')).toBeUndefined();
      });
    });

    describe('when generation failed without content', () => {
      beforeEach(() => {
        createComponent({ generationStatus: 'FAILED', hasContent: false, canUpdate: true });
      });

      it('offers Try again with the Create manually dropdown', () => {
        expect(findButtonGroup().exists()).toBe(true);
        expect(findRetryButton().text()).toBe('Try again');
        expect(findDisclosureDropdown().props('items')).toMatchObject([
          { text: 'Create manually' },
        ]);
      });

      it('emits create-manually from the dropdown', async () => {
        await findDisclosureDropdown().vm.$emit('action');

        expect(wrapper.emitted('create-manually')).toHaveLength(1);
      });
    });

    describe('when retrying a failed run', () => {
      const reason = "Workplan generation isn't turned on for this project.";

      beforeEach(() => {
        createComponent({
          generationStatus: 'FAILED',
          hasContent: false,
          canUpdate: true,
          generationDisabledReason: reason,
        });
      });

      it('keeps the retry disabled, with the availability popover anchored to it', () => {
        expect(findRetryButton().props()).toMatchObject({
          loading: false,
          disabled: true,
          accessibleDisabled: true,
        });
        expect(wrapper.findComponent(WorkplanAvailabilityPopover).props()).toMatchObject({
          reason,
          target: expect.any(Function),
        });
        expect(wrapper.findComponent(WorkplanAvailabilityPopover).props('target')()).toBe(
          findRetryButton().element,
        );
      });
    });

    describe('when content exists', () => {
      beforeEach(() => {
        createComponent({
          hasContent: true,
          canUpdate: true,
        });
      });

      it('shows View as a split button', () => {
        expect(findButtonGroup().exists()).toBe(true);
        expect(findOpenButton().exists()).toBe(true);
        expect(findViewDropdown().exists()).toBe(true);
      });
    });
  });

  describe('when the work item is in the Software Factory', () => {
    describe.each`
      scenario                                   | props
      ${'before a workplan exists'}              | ${{ hasContent: false }}
      ${'after a run failed without a workplan'} | ${{ hasContent: false, generationStatus: GENERATION_STATUS_FAILED }}
    `('$scenario', ({ props }) => {
      beforeEach(() => {
        createComponent({ ...props, canUpdate: true, isInSoftwareFactory: true });
      });

      it('offers neither Generate, Try again, nor Create manually', () => {
        expect(findGenerateButton().exists()).toBe(false);
        expect(findRetryButton().exists()).toBe(false);
        expect(wrapper.findComponentByTestId('create-workplan-dropdown').exists()).toBe(false);
      });
    });

    describe('with a saved workplan', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true, isInSoftwareFactory: true });
      });

      it('keeps View', () => {
        expect(findOpenButton().exists()).toBe(true);
      });

      it('does not offer Regenerate', () => {
        expect(findViewDropdown().exists()).toBe(false);
      });
    });

    describe('when a run is waiting on the user', () => {
      beforeEach(() => {
        createComponent({
          generationStatus: GENERATION_STATUS_NEEDS_INPUT,
          canUpdate: true,
          isInSoftwareFactory: true,
        });
      });

      it('keeps Continue', () => {
        expect(findContinueButton().exists()).toBe(true);
      });
    });
  });

  describe('View dropdown', () => {
    describe('when the user can update the work item', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true });
      });

      it('offers Regenerate', () => {
        expect(findRegenerateItem().props('item')).toMatchObject({
          text: 'Regenerate',
          icon: 'tanuki-ai',
        });
      });

      it('positions the menu as fixed, so the workplan panel does not cover it', () => {
        expect(findViewDropdown().props('positioningStrategy')).toBe('fixed');
      });

      it('emits regenerate when Regenerate is selected', () => {
        findRegenerateItem().props('item').action();

        expect(wrapper.emitted('regenerate')).toHaveLength(1);
      });
    });

    describe('when the workplan cannot be generated', () => {
      beforeEach(() => {
        createComponent({
          hasContent: true,
          canUpdate: true,
          generationDisabledReason: 'GitLab Duo is not available.',
        });
      });

      it('marks Regenerate as disabled', () => {
        expect(findRegenerateItem().props('item').extraAttrs['aria-disabled']).toBe(true);
      });

      it('does not emit regenerate when Regenerate is selected', () => {
        findRegenerateItem().props('item').action();

        expect(wrapper.emitted('regenerate')).toBeUndefined();
      });

      it('explains why in a popover on Regenerate only', () => {
        expect(wrapper.findAllComponents(WorkplanAvailabilityPopover)).toHaveLength(1);
        expect(findViewDropdown().findComponent(WorkplanAvailabilityPopover).props('reason')).toBe(
          'GitLab Duo is not available.',
        );
      });

      it('opens the popover to the left, so it does not cover Regenerate', () => {
        expect(
          findViewDropdown().findComponent(WorkplanAvailabilityPopover).props('placement'),
        ).toBe('left');
      });
    });

    describe('when the user cannot update the work item', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: false });
      });

      it('renders a plain View button', () => {
        expect(findViewDropdown().exists()).toBe(false);
        expect(findOpenButton().exists()).toBe(true);
      });
    });

    describe('while the workplan is being edited', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true, isEditing: true });
      });

      it('renders a plain View button, so Regenerate cannot discard the draft', () => {
        expect(findViewDropdown().exists()).toBe(false);
        expect(findOpenButton().exists()).toBe(true);
      });
    });

    describe('when the work item is closed', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true, canRunWorkplan: false });
      });

      it('renders a plain View button', () => {
        expect(findViewDropdown().exists()).toBe(false);
        expect(findOpenButton().exists()).toBe(true);
      });
    });

    describe('when the user cannot start a workplan flow', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true, canStartWorkplan: false });
      });

      it('renders a plain View button', () => {
        expect(findViewDropdown().exists()).toBe(false);
        expect(findOpenButton().exists()).toBe(true);
      });
    });

    describe.each`
      state                  | description
      ${BUILD_STATE.MERGED}  | ${'the implementation is merged, so Regenerate no longer changes what ships'}
      ${BUILD_STATE.PENDING} | ${'the Build state is loading, so Regenerate does not vanish once it settles'}
    `('when $description', ({ state }) => {
      beforeEach(() => {
        createComponent({
          hasContent: true,
          canUpdate: true,
          build: { ...defaultProps.build, state },
        });
      });

      it('renders a plain View button', () => {
        expect(findViewDropdown().exists()).toBe(false);
        expect(findOpenButton().text()).toBe('View');
      });
    });

    describe('when the implementation is in review', () => {
      beforeEach(() => {
        createComponent({
          hasContent: true,
          canUpdate: true,
          build: { ...defaultProps.build, state: BUILD_STATE.IN_REVIEW },
        });
      });

      it('offers Regenerate', () => {
        expect(findRegenerateItem().props('item')).toMatchObject({ text: 'Regenerate' });
      });
    });
  });

  describe('View toggle button', () => {
    describe('when content exists', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: true });
      });

      it('shows "View" button', () => {
        expect(findOpenButton().text()).toBe('View');
      });

      it('emits "open" when clicked', async () => {
        await findOpenButton().vm.$emit('click');
        expect(wrapper.emitted('open')).toHaveLength(1);
      });
    });

    describe('when user cannot update', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, canUpdate: false });
      });

      it('still shows the button (read-only viewers can view)', () => {
        expect(findOpenButton().exists()).toBe(true);
      });
    });

    describe('when panel is open', () => {
      beforeEach(() => {
        createComponent({ hasContent: true, isPanelOpen: true });
      });

      it('reflects the panel-open state via aria-pressed', () => {
        expect(findOpenButton().attributes('aria-pressed')).toBe('true');
      });
    });
  });

  describe('Duo actions', () => {
    describe('when content is missing', () => {
      beforeEach(() => {
        createComponent({
          hasContent: false,
          canUpdate: true,
        });
      });

      it('shows Generate-workplan action', () => {
        expect(findGenerateButton().exists()).toBe(true);
      });

      it('does not show Generate-MR action', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(false);
      });
    });

    describe('when content exists', () => {
      describe('and the user can update', () => {
        beforeEach(() => {
          createComponent({
            ...duoMrActionComponentProps,
            canUpdate: true,
          });
        });

        it('does not show Generate-workplan action', () => {
          expect(findGenerateButton().exists()).toBe(false);
        });

        it('shows Generate-MR action', () => {
          expect(findDuoWorkItemToMrAction().exists()).toBe(true);
        });

        it('passes correct props to Generate-MR action', () => {
          expect(findDuoWorkItemToMrAction().props()).toMatchObject({
            ...duoMrActionProps,
            source: WORKPLAN_SOURCE,
          });
        });
      });
    });
  });

  describe('Duo "Generate MR" button', () => {
    describe('when content exists and the user can update', () => {
      beforeEach(() => {
        createComponent(duoMrActionComponentProps);
      });

      it('is shown', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(true);
      });

      it('passes correct props', () => {
        expect(findDuoWorkItemToMrAction().props()).toMatchObject({
          ...duoMrActionProps,
          source: WORKPLAN_SOURCE,
        });
      });
    });

    describe('when content is empty', () => {
      beforeEach(() => {
        createComponent({
          hasContent: false,
        });
      });

      it('is not shown', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(false);
      });
    });

    describe('when user cannot update', () => {
      beforeEach(() => {
        createComponent({
          hasContent: true,
          canUpdate: false,
        });
      });

      it('is not shown', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(false);
      });
    });

    describe('when the work item cannot be implemented', () => {
      beforeEach(() => {
        createComponent({ ...duoMrActionComponentProps, canImplement: false });
      });

      it('is not shown', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(false);
      });

      it('still shows the View button', () => {
        expect(findOpenButton().exists()).toBe(true);
      });
    });

    describe('tracking', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      it.each`
        readinessScore | expectedProperties
        ${75}          | ${{ property: 'inline_row', value: 75 }}
        ${0}           | ${{ property: 'inline_row', value: 0 }}
        ${null}        | ${{ property: 'inline_row' }}
      `(
        'tracks the Implement click when the readiness score is $readinessScore',
        ({ readinessScore, expectedProperties }) => {
          createComponent({ ...duoMrActionComponentProps, readinessScore });
          const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

          findDuoWorkItemToMrAction().vm.$emit('triggering');

          expect(trackEventSpy).toHaveBeenCalledTimes(1);
          expect(trackEventSpy).toHaveBeenCalledWith(
            'click_work_item_workplan_implement',
            expectedProperties,
          );
        },
      );
    });

    describe('when the Developer flow starts', () => {
      it('emits implementation-started', () => {
        createComponent(duoMrActionComponentProps);

        findDuoWorkItemToMrAction().vm.$emit('agent-flow-started', { id: 1 });

        expect(wrapper.emitted('implementation-started')).toHaveLength(1);
      });
    });

    it('passes correct props', () => {
      createComponent({
        hasContent: true,
        canUpdate: true,
        projectPath: 'group/project',
        workItemIid: '42',
        workItemType: 'Epic',
        workItemWebUrl: '/group/project/-/work_items/42',
      });
      expect(findDuoWorkItemToMrAction().props()).toMatchObject({
        projectPath: 'group/project',
        workItemIid: '42',
        workItemType: 'Epic',
        workItemWebUrl: '/group/project/-/work_items/42',
      });
      expect(findDuoWorkItemToMrAction().attributes()).toMatchObject({
        'disabled-flow-message': "Implementation with GitLab Duo isn't turned on for this project.",
        'disabled-flow-help-path':
          '/help/user/work_items/workplan#implement-a-workplan-with-gitlab-duo',
      });
    });
  });

  describe('signal bar', () => {
    describe('when content exists', () => {
      beforeEach(() => {
        createComponent({ hasContent: true });
      });

      it('uses the success variant', () => {
        expect(findWorkplanStatusBar().props('variant')).toBe('success');
      });

      it('does not label the bar, since the status text is visible next to it', () => {
        expect(findWorkplanStatusBar().attributes('aria-label')).toBeUndefined();
      });
    });

    describe('when content is missing', () => {
      beforeEach(() => {
        createComponent({ hasContent: false });
      });

      it('uses the placeholder variant', () => {
        expect(findWorkplanStatusBar().props('variant')).toBe('placeholder');
      });
    });
  });

  describe('async generation states', () => {
    describe.each`
      scenario                              | generationStatus | hasAwaitedInput | hasContent | label                       | variant
      ${'a run is reviewing the work item'} | ${'GENERATING'}  | ${false}        | ${false}   | ${'Reviewing work item...'} | ${'duo'}
      ${'a resumed run is writing a plan'}  | ${'GENERATING'}  | ${true}         | ${false}   | ${'Generating workplan...'} | ${'duo'}
      ${'a run is waiting on the user'}     | ${'NEEDS_INPUT'} | ${false}        | ${false}   | ${'Awaiting input'}         | ${'warning'}
      ${'a run ended without a plan'}       | ${'FAILED'}      | ${false}        | ${false}   | ${'Generation failed'}      | ${'error'}
      ${'a user canceled the run'}          | ${'CANCELED'}    | ${false}        | ${false}   | ${'Generation canceled'}    | ${'neutral'}
      ${'a run is writing over a plan'}     | ${'GENERATING'}  | ${false}        | ${true}    | ${'Generating workplan...'} | ${'duo'}
      ${'a resumed run has a saved plan'}   | ${'GENERATING'}  | ${true}         | ${true}    | ${'Generating workplan...'} | ${'duo'}
      ${'a run with a plan wants input'}    | ${'NEEDS_INPUT'} | ${false}        | ${true}    | ${'Awaiting input'}         | ${'warning'}
      ${'a plan outlives a failed run'}     | ${'FAILED'}      | ${false}        | ${true}    | ${'Ready for review'}       | ${'success'}
      ${'a plan outlives a canceled run'}   | ${'CANCELED'}    | ${false}        | ${true}    | ${'Ready for review'}       | ${'success'}
    `('when $scenario', ({ generationStatus, hasAwaitedInput, hasContent, label, variant }) => {
      beforeEach(() => {
        createComponent({ generationStatus, hasAwaitedInput, hasContent, canUpdate: true });
      });

      it(`reports "${label}"`, () => {
        expect(findRow().text()).toContain(label);
      });

      it(`marks the status bar ${variant}`, () => {
        expect(findWorkplanStatusBar().props('variant')).toBe(variant);
      });
    });

    describe.each`
      scenario                              | generationStatus | hasContent | generate | retry    | continueRun
      ${'a run is reviewing the work item'} | ${'GENERATING'}  | ${false}   | ${false} | ${false} | ${false}
      ${'a run is waiting on the user'}     | ${'NEEDS_INPUT'} | ${false}   | ${false} | ${false} | ${true}
      ${'a regenerate wants input'}         | ${'NEEDS_INPUT'} | ${true}    | ${false} | ${false} | ${true}
      ${'a run ended without a plan'}       | ${'FAILED'}      | ${false}   | ${false} | ${true}  | ${false}
      ${'a plan outlives a failed run'}     | ${'FAILED'}      | ${true}    | ${false} | ${false} | ${false}
      ${'a user canceled the run'}          | ${'CANCELED'}    | ${false}   | ${true}  | ${false} | ${false}
      ${'a plan outlives a canceled run'}   | ${'CANCELED'}    | ${true}    | ${false} | ${false} | ${false}
      ${'no run is in progress'}            | ${'COMPLETED'}   | ${false}   | ${true}  | ${false} | ${false}
    `('when $scenario', ({ generationStatus, hasContent, generate, retry, continueRun }) => {
      beforeEach(() => {
        createComponent({ generationStatus, hasContent, canUpdate: true });
      });

      it(`${generate ? 'offers' : 'withholds'} the Generate action`, () => {
        expect(findGenerateButton().exists()).toBe(generate);
      });

      it(`${retry ? 'offers' : 'withholds'} Try again`, () => {
        expect(findRetryButton().exists()).toBe(retry);
      });

      it(`${continueRun ? 'offers' : 'withholds'} Continue`, () => {
        expect(findContinueButton().exists()).toBe(continueRun);
      });
    });

    describe('when a run is waiting on the user and no plan exists yet', () => {
      beforeEach(() => {
        createComponent({ generationStatus: 'NEEDS_INPUT', hasContent: false, canUpdate: true });
      });

      it('marks the status with the awaiting-input icon', () => {
        expect(findAwaitingInputIcon().props()).toMatchObject({
          name: 'status',
          variant: 'warning',
        });
      });

      it('hides the help popover, leaving the status as the only claim about the plan', () => {
        expect(findHelpPopover().exists()).toBe(false);
      });
    });

    describe('open questions count', () => {
      it.each`
        scenario                               | generationStatus | openQuestionsCount | hasQuestions | label
        ${'several questions are open'}        | ${'NEEDS_INPUT'} | ${2}               | ${true}      | ${'Awaiting input (2 questions)'}
        ${'one question is open'}              | ${'NEEDS_INPUT'} | ${1}               | ${true}      | ${'Awaiting input (1 question)'}
        ${'every question is answered'}        | ${'NEEDS_INPUT'} | ${0}               | ${true}      | ${'All questions resolved'}
        ${'the run paused without asking'}     | ${'NEEDS_INPUT'} | ${0}               | ${false}     | ${'Awaiting input'}
        ${'the count does not apply'}          | ${'NEEDS_INPUT'} | ${null}            | ${false}     | ${'Awaiting input'}
        ${'the run is no longer paused'}       | ${'GENERATING'}  | ${2}               | ${true}      | ${'Reviewing work item...'}
        ${'the run resumed with nothing left'} | ${'GENERATING'}  | ${0}               | ${true}      | ${'Reviewing work item...'}
      `(
        'reports "$label" when $scenario',
        ({ generationStatus, openQuestionsCount, hasQuestions, label }) => {
          createComponent({ generationStatus, openQuestionsCount, hasQuestions, canUpdate: true });

          expect(findRow().text()).toContain(label);
        },
      );

      it('keeps the awaiting-input icon once every question is answered', () => {
        createComponent({
          generationStatus: 'NEEDS_INPUT',
          openQuestionsCount: 0,
          hasQuestions: true,
          canUpdate: true,
        });

        expect(findAwaitingInputIcon().exists()).toBe(true);
        expect(findWorkplanStatusBar().props('variant')).toBe('warning');
      });

      it('offers Continue once every question is answered', () => {
        createComponent({
          generationStatus: 'NEEDS_INPUT',
          openQuestionsCount: 0,
          hasQuestions: true,
          canUpdate: true,
        });

        expect(findContinueButton().exists()).toBe(true);
      });
    });

    describe('open questions menu', () => {
      const questions = [
        {
          noteId: 'gid://gitlab/DiscussionNote/1',
          answered: false,
          userPermissions: { resolveNote: true },
        },
      ];

      describe('when the run is awaiting input with open questions', () => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'NEEDS_INPUT',
            openQuestionsCount: 1,
            hasQuestions: true,
            questions,
            canUpdate: true,
          });
        });

        it('renders the menu with the work item and its questions', () => {
          expect(findQuestionsMenu().props()).toEqual({
            workItemId: 'gid://gitlab/WorkItem/42',
            workItemIid: '42',
            workItemFullPath: 'group/project',
            questions,
          });
        });

        it('replaces Continue', () => {
          expect(findContinueButton().exists()).toBe(false);
        });
      });

      describe('when the user cannot resolve the open questions', () => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'NEEDS_INPUT',
            openQuestionsCount: 1,
            hasQuestions: true,
            questions: [{ ...questions[0], userPermissions: { resolveNote: false } }],
            canUpdate: true,
          });
        });

        it('does not render the menu', () => {
          expect(findQuestionsMenu().exists()).toBe(false);
        });

        it('keeps Continue', () => {
          expect(findContinueButton().exists()).toBe(true);
        });
      });

      describe('when the workplan cannot run', () => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'NEEDS_INPUT',
            openQuestionsCount: 1,
            hasQuestions: true,
            questions,
            canUpdate: true,
            canRunWorkplan: false,
          });
        });

        it('does not render the menu, since Continue could not follow it', () => {
          expect(findQuestionsMenu().exists()).toBe(false);
        });
      });

      describe('focus once the questions are resolved', () => {
        const resolveQuestions = async () => {
          await wrapper.setProps({
            generation: { ...wrapper.props('generation'), openQuestionsCount: 0 },
          });
          await nextTick();
        };

        beforeEach(() => {
          createComponent(
            {
              generationStatus: 'NEEDS_INPUT',
              openQuestionsCount: 1,
              hasQuestions: true,
              questions,
              canUpdate: true,
            },
            {},
            { stubs: { GlButton }, attachTo: document.body },
          );
        });

        it('moves focus to Continue when the menu resolved them', async () => {
          findQuestionsMenu().vm.$emit('resolved');
          await resolveQuestions();

          expect(document.activeElement).toBe(findContinueButton().element);
        });

        it('moves focus to Continue when asked to by the parent', async () => {
          wrapper.vm.focusContinueOnceShown();
          await resolveQuestions();

          expect(document.activeElement).toBe(findContinueButton().element);
        });

        it('leaves focus alone when the questions were resolved elsewhere', async () => {
          await resolveQuestions();

          expect(findContinueButton().exists()).toBe(true);
          expect(document.activeElement).toBe(document.body);
        });

        describe('when the user cannot start a workplan flow', () => {
          beforeEach(() => {
            createComponent(
              {
                generationStatus: 'NEEDS_INPUT',
                openQuestionsCount: 1,
                hasQuestions: true,
                questions,
                canUpdate: true,
                canStartWorkplan: false,
              },
              {},
              { stubs: { GlButton }, attachTo: document.body },
            );
          });

          it('still renders the menu', () => {
            expect(findQuestionsMenu().exists()).toBe(true);
          });

          it('moves focus to the status when the menu resolved them', async () => {
            findQuestionsMenu().vm.$emit('resolved');
            await resolveQuestions();

            expect(findContinueButton().exists()).toBe(false);
            expect(document.activeElement).toBe(findStatus().element);
          });
        });
      });

      it('is withheld from a user who cannot update the work item', () => {
        createComponent({
          generationStatus: 'NEEDS_INPUT',
          openQuestionsCount: 1,
          questions,
          canUpdate: false,
        });

        expect(findQuestionsMenu().exists()).toBe(false);
        expect(findContinueButton().exists()).toBe(false);
      });

      it.each`
        scenario                         | generationStatus | openQuestionsCount
        ${'every question is answered'}  | ${'NEEDS_INPUT'} | ${0}
        ${'the count does not apply'}    | ${'NEEDS_INPUT'} | ${null}
        ${'the run is no longer paused'} | ${'GENERATING'}  | ${1}
      `('is hidden when $scenario', ({ generationStatus, openQuestionsCount }) => {
        createComponent({ generationStatus, openQuestionsCount, questions, canUpdate: true });

        expect(findQuestionsMenu().exists()).toBe(false);
      });
    });

    describe('open questions navigation', () => {
      const questions = [{ noteId: 'gid://gitlab/DiscussionNote/1', answered: false }];

      describe('when the run is awaiting input with open questions', () => {
        beforeEach(() => {
          createComponent({ generationStatus: 'NEEDS_INPUT', openQuestionsCount: 1, questions });
        });

        it('renders the navigator with the questions for the inline row', () => {
          expect(findQuestionNavigator().props()).toMatchObject({
            questions,
            surface: 'inline_row',
          });
        });
      });

      it.each`
        scenario                         | generationStatus | openQuestionsCount
        ${'every question is answered'}  | ${'NEEDS_INPUT'} | ${0}
        ${'the count does not apply'}    | ${'NEEDS_INPUT'} | ${null}
        ${'the run is no longer paused'} | ${'GENERATING'}  | ${1}
      `('hides the navigator when $scenario', ({ generationStatus, openQuestionsCount }) => {
        createComponent({ generationStatus, openQuestionsCount, questions });

        expect(findQuestionNavigator().exists()).toBe(false);
      });
    });

    it('keeps the awaiting-input icon when a regenerate wants input over a saved plan', () => {
      createComponent({ generationStatus: 'NEEDS_INPUT', hasContent: true, canUpdate: true });

      expect(findAwaitingInputIcon().exists()).toBe(true);
    });

    it('offers Continue over View, so a paused regenerate can be answered', () => {
      createComponent({ generationStatus: 'NEEDS_INPUT', hasContent: true, canUpdate: true });

      expect(findContinueButton().exists()).toBe(true);
      expect(findOpenButton().exists()).toBe(false);
    });

    it('reads as ready the moment a first run lands its plan, before the status catches up', () => {
      createComponent({
        generationStatus: 'GENERATING',
        hasContent: true,
        isRunning: false,
        canUpdate: true,
      });

      expect(findRow().text()).toContain('Ready for review');
      expect(findWorkplanStatusBar().props('variant')).toBe('success');
    });

    it('reports the run before its status arrives, so a click is acknowledged at once', () => {
      createComponent({
        generationStatus: 'COMPLETED',
        hasContent: true,
        isRunning: true,
        canUpdate: true,
      });

      expect(findRow().text()).toContain('Preparing...');
      expect(findWorkplanStatusBar().props('variant')).toBe('duo');
    });

    it('drops the preparing status once the run reports itself', () => {
      createComponent({
        generationStatus: 'GENERATING',
        hasContent: true,
        canUpdate: true,
      });

      expect(findRow().text()).toContain('Generating workplan...');
    });

    describe('while a run is regenerating the plan', () => {
      beforeEach(() => {
        createComponent({
          generationStatus: 'GENERATING',
          hasContent: true,
          canUpdate: true,
        });
      });

      it('hides View, since the plan is about to be replaced', () => {
        expect(findOpenButton().exists()).toBe(false);
      });

      it('hides Implement, so Duo cannot start from a plan on its way out', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(false);
      });
    });

    it('drops the awaiting-input icon when no run is waiting', () => {
      createComponent({ generationStatus: 'GENERATING', hasContent: false, canUpdate: true });

      expect(findAwaitingInputIcon().exists()).toBe(false);
    });

    describe('when a run is waiting on the user', () => {
      it('asks the parent to resume the run', () => {
        createComponent({ generationStatus: 'NEEDS_INPUT', canUpdate: true });

        findContinueButton().vm.$emit('click');

        expect(wrapper.emitted('continue')).toHaveLength(1);
      });

      it('withholds Continue from a user who cannot update the work item', () => {
        createComponent({ generationStatus: 'NEEDS_INPUT', canUpdate: false });

        expect(findContinueButton().exists()).toBe(false);
      });

      it('withholds Continue when the workplan cannot run', () => {
        createComponent({
          generationStatus: 'NEEDS_INPUT',
          canUpdate: true,
          canRunWorkplan: false,
        });

        expect(findContinueButton().exists()).toBe(false);
      });

      describe.each`
        scenario                      | hasContent
        ${'before a workplan exists'} | ${false}
        ${'with a saved workplan'}    | ${true}
      `('when the user cannot start a workplan flow $scenario', ({ hasContent }) => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'NEEDS_INPUT',
            hasContent,
            canUpdate: true,
            canStartWorkplan: false,
            openQuestionsCount: 2,
            hasQuestions: true,
          });
        });

        it('withholds Continue and offers no other action', () => {
          expect(findContinueButton().exists()).toBe(false);
          expect(findOpenButton().exists()).toBe(false);
          expect(findButtonGroup().exists()).toBe(false);
        });

        it('still shows the open questions', () => {
          expect(findRow().text()).toContain('Awaiting input (2 questions)');
          expect(findAwaitingInputIcon().exists()).toBe(true);
          expect(findQuestionNavigator().exists()).toBe(true);
        });

        it('says who can continue the run', () => {
          expect(findContinueHint().text()).toBe(
            "You don't have permission to continue this run. Someone who can start GitLab Duo flows can continue it.",
          );
        });
      });

      it.each`
        scenario                                  | props
        ${'the user can start a workplan flow'}   | ${{ canUpdate: true }}
        ${'the user cannot update the work item'} | ${{ canUpdate: false, canStartWorkplan: false }}
        ${'the workplan cannot run'}              | ${{ canUpdate: true, canStartWorkplan: false, canRunWorkplan: false }}
        ${'the permission is still loading'}      | ${{ canUpdate: true, canStartWorkplan: false, isLoading: true }}
      `('does not say who can continue the run when $scenario', ({ props }) => {
        createComponent({ generationStatus: 'NEEDS_INPUT', ...props });

        expect(findContinueHint().exists()).toBe(false);
      });

      it('does not say who can continue a run that is not waiting', () => {
        createComponent({
          generationStatus: 'GENERATING',
          canUpdate: true,
          canStartWorkplan: false,
        });

        expect(findContinueHint().exists()).toBe(false);
      });

      describe('while the permission to continue is loading', () => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'NEEDS_INPUT',
            canUpdate: true,
            canStartWorkplan: false,
            isLoading: true,
            openQuestionsCount: 2,
            hasQuestions: true,
          });
        });

        it('shows a loading status instead of the paused run', () => {
          expect(findStatusLoadingIcon().exists()).toBe(true);
          expect(findRow().text()).not.toContain('Awaiting input');
          expect(findAwaitingInputIcon().exists()).toBe(false);
          expect(findQuestionNavigator().exists()).toBe(false);
          expect(findContinueButton().exists()).toBe(false);
        });

        it('shows the paused run and Continue together once it loads', async () => {
          await wrapper.setProps({ isLoading: false, canStartWorkplan: true });

          expect(findStatusLoadingIcon().exists()).toBe(false);
          expect(findRow().text()).toContain('Awaiting input (2 questions)');
          expect(findQuestionNavigator().exists()).toBe(true);
          expect(findContinueButton().exists()).toBe(true);
        });
      });

      it('never shows Continue as loading', () => {
        createComponent({ generationStatus: 'NEEDS_INPUT', canUpdate: true });

        expect(findContinueButton().props('loading')).toBe(false);
      });

      describe('once Continue is clicked and the run is starting', () => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'NEEDS_INPUT',
            canUpdate: true,
            isRunning: true,
            isStarting: true,
            openQuestionsCount: 2,
            hasQuestions: true,
          });
        });

        it('shows the Preparing... status', () => {
          expect(findRow().text()).toContain('Preparing...');
          expect(findWorkplanStatusBar().props('variant')).toBe('duo');
        });

        it('hides Continue, the awaiting-input icon and the question navigator', () => {
          expect(findContinueButton().exists()).toBe(false);
          expect(findAwaitingInputIcon().exists()).toBe(false);
          expect(findQuestionNavigator().exists()).toBe(false);
        });
      });
    });

    describe('when a run ended without a plan', () => {
      it('asks the parent to retry', () => {
        createComponent({ generationStatus: 'FAILED', canUpdate: true });

        findRetryButton().vm.$emit('click');

        expect(wrapper.emitted('retry')).toHaveLength(1);
      });

      it('never shows Try again as loading', () => {
        createComponent({ generationStatus: 'FAILED', canUpdate: true });

        expect(findRetryButton().props('loading')).toBe(false);
      });

      describe('while the new run is starting', () => {
        beforeEach(() => {
          createComponent({
            generationStatus: 'FAILED',
            canUpdate: true,
            isRunning: true,
            isStarting: true,
          });
        });

        it('shows the Preparing... status', () => {
          expect(findRow().text()).toContain('Preparing...');
        });

        it('hides Try again', () => {
          expect(findRetryButton().exists()).toBe(false);
        });
      });

      it('withholds Try again from a user who cannot update the work item', () => {
        createComponent({ generationStatus: 'FAILED', canUpdate: false });

        expect(findRetryButton().exists()).toBe(false);
      });
    });
  });

  describe('session button', () => {
    const latestWorkflowId = 'gid://gitlab/Ai::DuoWorkflows::Workflow/123';

    describe.each`
      scenario                                   | generationStatus | state                                            | shown
      ${'a run is reviewing the work item'}      | ${'GENERATING'}  | ${{}}                                            | ${true}
      ${'a resumed run is writing a plan'}       | ${'GENERATING'}  | ${{ hasAwaitedInput: true }}                     | ${true}
      ${'a run is writing over a plan'}          | ${'GENERATING'}  | ${{ hasContent: true }}                          | ${true}
      ${'a run ended without a plan'}            | ${'FAILED'}      | ${{}}                                            | ${true}
      ${'a run is waiting on the user'}          | ${'NEEDS_INPUT'} | ${{}}                                            | ${false}
      ${'every question is answered'}            | ${'NEEDS_INPUT'} | ${{ openQuestionsCount: 0, hasQuestions: true }} | ${false}
      ${'a run is preparing over a live status'} | ${'GENERATING'}  | ${{ isStarting: true }}                          | ${false}
      ${'a new run is preparing'}                | ${'FAILED'}      | ${{ isRunning: true }}                           | ${false}
      ${'a plan is ready for review'}            | ${'COMPLETED'}   | ${{ hasContent: true }}                          | ${false}
      ${'a plan outlives a failed run'}          | ${'FAILED'}      | ${{ hasContent: true }}                          | ${false}
      ${'a plan landed before its status'}       | ${'GENERATING'}  | ${{ hasContent: true, isRunning: false }}        | ${false}
      ${'a user canceled the run'}               | ${'CANCELED'}    | ${{}}                                            | ${false}
      ${'no run has started'}                    | ${'NOT_STARTED'} | ${{}}                                            | ${false}
    `('when $scenario', ({ generationStatus, state, shown }) => {
      beforeEach(() => {
        createComponent({ generationStatus, latestWorkflowId, canUpdate: true, ...state });
      });

      it(`${shown ? 'shows' : 'hides'} the session button`, () => {
        expect(findSessionButton().exists()).toBe(shown);
      });
    });

    describe('when no workplan session exists', () => {
      beforeEach(() => {
        createComponent({ generationStatus: 'GENERATING', latestWorkflowId: null });
      });

      it('hides the session button', () => {
        expect(findSessionButton().exists()).toBe(false);
      });
    });

    describe('when the session button is shown', () => {
      beforeEach(() => {
        createComponent({ generationStatus: 'GENERATING', latestWorkflowId });
      });

      it('renders a small icon-only toggle for the latest workplan session', () => {
        expect(findSessionButton().props()).toMatchObject({
          sessionId: 123,
          size: 'small',
          iconOnly: true,
          toggle: true,
        });
      });
    });
  });

  describe('when no workplan exists', () => {
    beforeEach(() => {
      createComponent({ hasContent: false, canUpdate: true });
    });

    it('offers Generate', () => {
      expect(findGenerateButton().exists()).toBe(true);
    });

    it('asks the parent to start a run', () => {
      findGenerateButton().vm.$emit('click');

      expect(wrapper.emitted('generate')).toHaveLength(1);
    });

    it('keeps the Create manually option alongside it', () => {
      expect(findDisclosureDropdown().exists()).toBe(true);
    });

    it('never shows Generate as loading', () => {
      expect(findGenerateButton().props('loading')).toBe(false);
    });
  });

  describe('when no workplan exists and the first run is starting', () => {
    beforeEach(() => {
      createComponent({
        hasContent: false,
        canUpdate: true,
        isRunning: true,
        isStarting: true,
      });
    });

    it('shows the Preparing... status', () => {
      expect(findRow().text()).toContain('Preparing...');
    });

    it('hides Generate', () => {
      expect(findGenerateButton().exists()).toBe(false);
    });
  });

  it('validates readinessScore with isValidReadinessScore', () => {
    expect(WorkplanInlineRow.props.readinessScore.validator).toBe(isValidReadinessScore);
  });

  describe('generation prop validation', () => {
    it.each(['NOT_STARTED', 'GENERATING', 'NEEDS_INPUT', 'COMPLETED', 'CANCELED', 'FAILED', null])(
      'accepts the %s status',
      (status) => {
        expect(() =>
          assertProps(WorkplanInlineRow, { ...defaultProps, generation: { status } }),
        ).not.toThrow();
      },
    );

    it('rejects a status the backend enum cannot return', () => {
      expect(() =>
        assertProps(WorkplanInlineRow, { ...defaultProps, generation: { status: 'PENDING' } }),
      ).toThrow();
    });
  });

  describe('when the work item has an implementation', () => {
    const buildFor = (state, overrides = {}) => ({
      state,
      mergeRequests: [],
      sessionId: 11,
      sessionCreatedAt: '2026-01-15T09:00:00Z',
      workplanSessionId: null,
      hasError: false,
      ...overrides,
    });

    const createImplementedComponent = ({ state = BUILD_STATE.DEVELOPING, build, ...props } = {}) =>
      createComponent({
        hasContent: true,
        canUpdate: true,
        build: build ?? buildFor(state),
        ...props,
      });

    const findBuildSegment = () => wrapper.findComponent(WorkplanBuildSegment);

    describe.each`
      state                           | label                           | variant
      ${BUILD_STATE.DEVELOPING}       | ${'Implementation in progress'} | ${'duo'}
      ${BUILD_STATE.AWAITING_INPUT}   | ${'Implementation in progress'} | ${'warning'}
      ${BUILD_STATE.UPDATING}         | ${'Implementation in progress'} | ${'duo'}
      ${BUILD_STATE.READY_FOR_REVIEW} | ${'Implementation in progress'} | ${'success'}
      ${BUILD_STATE.IN_REVIEW}        | ${'Implementation in progress'} | ${'info'}
      ${BUILD_STATE.FAILED}           | ${'Implementation failed'}      | ${'error'}
      ${BUILD_STATE.CANCELED}         | ${'Implementation canceled'}    | ${'neutral'}
      ${BUILD_STATE.MERGED}           | ${'Implementation complete'}    | ${'merged'}
    `('when the Build state is $state', ({ state, label, variant }) => {
      beforeEach(() => {
        createImplementedComponent({ state });
      });

      it(`renders "${label}" with the ${variant} bar`, () => {
        expect(findRow().text()).toContain(label);
        expect(findWorkplanStatusBar().props('variant')).toBe(variant);
      });
    });

    describe('when the workplan regenerates', () => {
      beforeEach(() => {
        createImplementedComponent({
          build: buildFor(BUILD_STATE.READY_FOR_REVIEW, { workplanSessionId: 21 }),
          generationStatus: 'GENERATING',
          latestWorkflowId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/21',
        });
      });

      it('shows that it is regenerating with the Duo bar', () => {
        expect(findRow().text()).toContain('Regenerating...');
        expect(findWorkplanStatusBar().props('variant')).toBe('duo');
      });

      it('links to the workplan session', () => {
        expect(findSessionButton().props()).toMatchObject({ sessionId: 21, iconOnly: true });
      });

      it('keeps showing the Build segment', () => {
        expect(findBuildSegment().props('state')).toBe(BUILD_STATE.READY_FOR_REVIEW);
      });
    });

    describe('when the regenerated workplan awaits input', () => {
      beforeEach(() => {
        createImplementedComponent({
          build: buildFor(BUILD_STATE.READY_FOR_REVIEW, { workplanSessionId: 21 }),
          generationStatus: 'NEEDS_INPUT',
          openQuestionsCount: 2,
          hasQuestions: true,
        });
      });

      it('renders the awaiting input label with the warning bar', () => {
        expect(findRow().text()).not.toContain('Regenerating...');
        expect(findRow().text()).toContain('2 questions');
        expect(findWorkplanStatusBar().props('variant')).toBe('warning');
      });
    });

    describe('when the user continues the regenerated workplan', () => {
      beforeEach(() => {
        createImplementedComponent({
          build: buildFor(BUILD_STATE.READY_FOR_REVIEW, { workplanSessionId: 21 }),
          generationStatus: 'NEEDS_INPUT',
          isStarting: true,
          openQuestionsCount: 2,
          hasQuestions: true,
        });
      });

      it('shows that it is regenerating with the Duo bar', () => {
        expect(findRow().text()).not.toContain('2 questions');
        expect(findRow().text()).toContain('Regenerating...');
        expect(findWorkplanStatusBar().props('variant')).toBe('duo');
      });
    });

    describe('when the Build state is pending', () => {
      beforeEach(() => {
        createImplementedComponent({ state: BUILD_STATE.PENDING });
      });

      it('renders the workplan status', () => {
        expect(findRow().text()).toContain('Ready for review');
      });

      it('does not render the session button next to the status', () => {
        expect(findSessionButton().exists()).toBe(false);
      });

      it('does not render the Build segment', () => {
        expect(findBuildSegment().exists()).toBe(false);
      });
    });

    describe('Try again', () => {
      const findRetryImplementationButton = () =>
        wrapper.findComponentByTestId('retry-implementation-button');

      describe('when the Build state is failed', () => {
        beforeEach(() => {
          createImplementedComponent({ build: buildFor(BUILD_STATE.FAILED, { canRestart: true }) });
        });

        it('renders Try again', () => {
          expect(findRetryImplementationButton().text()).toBe('Try again');
          expect(findRetryImplementationButton().props('loading')).toBe(false);
        });

        it('emits retry-implementation when Try again is selected', () => {
          findRetryImplementationButton().vm.$emit('click');

          expect(wrapper.emitted('retry-implementation')).toHaveLength(1);
        });
      });

      describe('while the failed implementation restarts', () => {
        it('renders Try again as loading', () => {
          createImplementedComponent({
            build: buildFor(BUILD_STATE.FAILED, { canRestart: true }),
            isRetryingImplementation: true,
          });

          expect(findRetryImplementationButton().props('loading')).toBe(true);
        });
      });

      describe.each`
        scenario                                        | props
        ${'the Build state is canceled'}                | ${{ build: buildFor(BUILD_STATE.CANCELED, { canRestart: true }) }}
        ${'the Build state is ready for review'}        | ${{ build: buildFor(BUILD_STATE.READY_FOR_REVIEW, { canRestart: true }) }}
        ${'the user cannot restart the session'}        | ${{ build: buildFor(BUILD_STATE.FAILED, { canRestart: false }) }}
        ${'the workplan regenerates after the failure'} | ${{ build: buildFor(BUILD_STATE.FAILED, { canRestart: true }), generationStatus: 'GENERATING' }}
      `('when $scenario', ({ props }) => {
        it('does not render Try again', () => {
          createImplementedComponent(props);

          expect(findRetryImplementationButton().exists()).toBe(false);
        });
      });
    });

    describe('implementation actions menu', () => {
      const mergeRequests = [
        {
          id: 'gid://gitlab/MergeRequest/8',
          iid: '8',
          state: 'merged',
          sourceBranch: 'duo/merged',
        },
        { id: 'gid://gitlab/MergeRequest/7', iid: '7', state: 'opened', sourceBranch: 'duo/open' },
      ];
      const workplanUpdatedAt = '2026-01-15T10:00:00Z';
      const findImplementationMenu = () =>
        wrapper.findComponentByTestId('implementation-actions-dropdown');
      const findUpdateImplementationAction = () =>
        wrapper.findComponent(DuoWorkItemToMrUpdateAction);

      describe.each`
        state
        ${BUILD_STATE.READY_FOR_REVIEW}
        ${BUILD_STATE.IN_REVIEW}
      `(
        'when the Build state is $state and the workplan changed after the latest session',
        ({ state }) => {
          beforeEach(() => {
            createImplementedComponent({
              projectPath: 'group/project',
              workItemWebUrl: 'http://gdk.test/group/project/-/work_items/42',
              workplanUpdatedAt,
              build: buildFor(state, { mergeRequests }),
            });
          });

          it('renders the menu with Update implementation', () => {
            expect(findImplementationMenu().exists()).toBe(true);
            expect(findUpdateImplementationAction().exists()).toBe(true);
          });

          it('passes the work item and its merge requests to Update implementation', () => {
            expect(findUpdateImplementationAction().props()).toMatchObject({
              projectPath: 'group/project',
              workItemIid: '42',
              workItemWebUrl: 'http://gdk.test/group/project/-/work_items/42',
              mergeRequests,
            });
          });

          it('emits implementation-started when the session starts', () => {
            findUpdateImplementationAction().vm.$emit('agent-flow-started', { id: 1 });

            expect(wrapper.emitted('implementation-started')).toHaveLength(1);
          });
        },
      );

      describe('tracking', () => {
        const { bindInternalEventDocument } = useMockInternalEventsTracking();

        it.each`
          readinessScore | expectedProperties
          ${75}          | ${{ property: 'inline_row', value: 75 }}
          ${0}           | ${{ property: 'inline_row', value: 0 }}
          ${null}        | ${{ property: 'inline_row' }}
        `(
          'tracks the Update implementation click when the readiness score is $readinessScore',
          ({ readinessScore, expectedProperties }) => {
            createImplementedComponent({
              state: BUILD_STATE.READY_FOR_REVIEW,
              workplanUpdatedAt,
              readinessScore,
            });
            const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

            findUpdateImplementationAction().vm.$emit('triggering');

            expect(trackEventSpy).toHaveBeenCalledTimes(1);
            expect(trackEventSpy).toHaveBeenCalledWith(
              'click_work_item_workplan_update_implementation',
              expectedProperties,
            );
          },
        );
      });

      describe.each`
        state
        ${BUILD_STATE.DEVELOPING}
        ${BUILD_STATE.AWAITING_INPUT}
        ${BUILD_STATE.UPDATING}
        ${BUILD_STATE.NEEDS_ATTENTION}
        ${BUILD_STATE.FAILED}
        ${BUILD_STATE.CANCELED}
        ${BUILD_STATE.MERGED}
      `('when the Build state is $state', ({ state }) => {
        it('does not render the menu', () => {
          createImplementedComponent({ state, workplanUpdatedAt });

          expect(findImplementationMenu().exists()).toBe(false);
        });
      });

      describe.each`
        scenario                                                  | props
        ${'the user cannot update the work item'}                 | ${{ canUpdate: false }}
        ${'the work item is closed'}                              | ${{ canRunWorkplan: false }}
        ${'the workplan regenerates'}                             | ${{ generationStatus: 'GENERATING' }}
        ${'the workplan did not change after the latest session'} | ${{ workplanUpdatedAt: '2026-01-15T08:00:00Z' }}
        ${'the workplan has no updatedAt'}                        | ${{ workplanUpdatedAt: null }}
        ${'the sessions refetch after a session starts'}          | ${{ isRetryingImplementation: true }}
      `('when $scenario', ({ props }) => {
        it('does not render the menu', () => {
          createImplementedComponent({
            state: BUILD_STATE.READY_FOR_REVIEW,
            workplanUpdatedAt,
            ...props,
          });

          expect(findImplementationMenu().exists()).toBe(false);
        });
      });

      describe('when the menu renders', () => {
        beforeEach(() => {
          createImplementedComponent({ state: BUILD_STATE.READY_FOR_REVIEW, workplanUpdatedAt });
        });

        describe('before Update implementation reports whether it renders', () => {
          it('hides the menu', () => {
            expect(findImplementationMenu().classes()).toContain('gl-hidden');
          });
        });

        describe('when Update implementation reports that it renders', () => {
          beforeEach(async () => {
            findUpdateImplementationAction().vm.$emit('render-mode-change', true);
            await nextTick();
          });

          it('shows the menu', () => {
            expect(findImplementationMenu().classes()).not.toContain('gl-hidden');
          });
        });

        describe('when Update implementation reports that it renders nothing', () => {
          beforeEach(async () => {
            findUpdateImplementationAction().vm.$emit('render-mode-change', false);
            await nextTick();
          });

          it('hides the menu', () => {
            expect(findImplementationMenu().classes()).toContain('gl-hidden');
          });
        });
      });
    });

    describe('Build segment', () => {
      describe.each`
        state
        ${BUILD_STATE.DEVELOPING}
        ${BUILD_STATE.READY_FOR_REVIEW}
        ${BUILD_STATE.MERGED}
      `('when the Build state is $state', ({ state }) => {
        beforeEach(() => {
          createImplementedComponent({ state });
        });

        it('renders the Build segment', () => {
          expect(findBuildSegment().exists()).toBe(true);
        });
      });

      describe.each`
        state
        ${BUILD_STATE.FAILED}
        ${BUILD_STATE.CANCELED}
      `('when the Build state is $state', ({ state }) => {
        beforeEach(() => {
          createImplementedComponent({ state });
        });

        it('does not render the Build segment', () => {
          expect(findBuildSegment().exists()).toBe(false);
        });
      });

      describe('when the Build state has merge requests', () => {
        const mergeRequests = [{ id: 'gid://gitlab/MergeRequest/1' }];

        beforeEach(() => {
          createImplementedComponent({
            build: buildFor(BUILD_STATE.IN_REVIEW, { mergeRequests }),
          });
        });

        it('receives the merge requests and the session', () => {
          expect(findBuildSegment().props()).toMatchObject({
            state: BUILD_STATE.IN_REVIEW,
            mergeRequests,
            sessionId: 11,
            hasError: false,
          });
        });
      });

      describe.each`
        state
        ${BUILD_STATE.PENDING}
        ${BUILD_STATE.IN_REVIEW}
        ${BUILD_STATE.FAILED}
      `('when the build status could not be loaded in the $state state', ({ state }) => {
        beforeEach(() => {
          createImplementedComponent({ build: buildFor(state, { hasError: true }) });
        });

        it('renders the Build segment with the error', () => {
          expect(findBuildSegment().props('hasError')).toBe(true);
        });

        describe('when the Build segment asks to retry', () => {
          beforeEach(() => {
            findBuildSegment().vm.$emit('retry');
          });

          it('emits retry-build', () => {
            expect(wrapper.emitted('retry-build')).toHaveLength(1);
          });
        });
      });
    });

    describe('when the Build state is failed', () => {
      describe('when the session is known', () => {
        beforeEach(() => {
          createImplementedComponent({ state: BUILD_STATE.FAILED });
        });

        it('renders the session button next to the status', () => {
          expect(findSessionButton().props()).toMatchObject({
            sessionId: 11,
            iconOnly: true,
          });
        });
      });

      describe('when the session is not known', () => {
        beforeEach(() => {
          createImplementedComponent({ build: buildFor(BUILD_STATE.FAILED, { sessionId: null }) });
        });

        it('renders no session button', () => {
          expect(findSessionButton().exists()).toBe(false);
        });
      });
    });

    describe.each`
      state
      ${BUILD_STATE.CANCELED}
      ${BUILD_STATE.READY_FOR_REVIEW}
    `('when the Build state is $state', ({ state }) => {
      beforeEach(() => {
        createImplementedComponent({ state });
      });

      it('does not render the session button next to the status', () => {
        expect(findSessionButton().exists()).toBe(false);
      });
    });

    describe('when the implementation was canceled', () => {
      beforeEach(() => {
        createImplementedComponent({
          ...duoMrActionComponentProps,
          state: BUILD_STATE.CANCELED,
          canImplement: true,
        });
      });

      it('shows Implement again', () => {
        expect(findDuoWorkItemToMrAction().exists()).toBe(true);
      });
    });
  });
});
