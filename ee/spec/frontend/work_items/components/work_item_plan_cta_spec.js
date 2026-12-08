import {
  GlButton,
  GlDisclosureDropdown,
  GlDisclosureDropdownGroup,
  GlDisclosureDropdownItem,
} from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import WorkplanAvailabilityPopover from 'ee/work_items/components/implementation_widget/workplan_availability_popover.vue';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import { visitUrl } from '~/lib/utils/url_utility';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import WorkItemPlanCta from 'ee/work_items/components/work_item_plan_cta.vue';
import DuoWorkItemToMrAction from 'ee/ai/shared/widgets/duo_work_item_to_mr_action.vue';
import workItemEnableAiPlanningMutation from 'ee/work_items/graphql/work_item_enable_ai_planning.mutation.graphql';
import workItemGenerateWorkplanMutation from 'ee/work_items/graphql/work_item_generate_workplan.mutation.graphql';
import workplanFlowAvailabilityQuery from 'ee/work_items/graphql/workplan_flow_availability.query.graphql';
import getGitlabCreditsStatusQuery from 'ee/ai/graphql/get_gitlab_credits_status.query.graphql';
import {
  buildAgentPlanWidgetMock,
  buildGitlabCreditsStatusResponse,
  buildWorkplanFlowAvailabilityResponse,
  buildWorkplanFlowMutationResponse,
} from 'ee_else_ce_jest/work_items/mock_data';
import { consumeWorkplanStartRequest } from 'ee/work_items/components/implementation_widget/workplan_start_request';

jest.mock('~/sentry/sentry_browser_wrapper');
// Mocked so the drawer redirect does not navigate jsdom.
jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

Vue.use(VueApollo);

describe('WorkItemPlanCta component', () => {
  let wrapper;
  const { bindInternalEventDocument } = useMockInternalEventsTracking();

  const mockWorkItemId = 'gid://gitlab/WorkItem/1';

  const mockProjectPath = 'gitlab-org/gitlab';

  const mockWebUrl = '/gitlab-org/gitlab/-/work_items/1';

  const buildWorkItem = () => ({
    id: mockWorkItemId,
    iid: '1',
    webUrl: mockWebUrl,
    workItemType: { name: 'Issue' },
    namespace: { id: 'gid://gitlab/Namespaces::ProjectNamespace/1', fullPath: mockProjectPath },
    features: { agentPlan: buildAgentPlanWidgetMock() },
  });

  const successMutationHandler = jest.fn().mockResolvedValue({
    data: {
      workItemEnableAiPlanning: {
        __typename: 'WorkItemEnableAiPlanningPayload',
        workItem: null,
        errors: [],
      },
    },
  });

  const generateHandlerFor = (options) =>
    jest
      .fn()
      .mockResolvedValue(buildWorkplanFlowMutationResponse('workItemGenerateWorkplan', options));

  const createComponent = async ({
    workItem = buildWorkItem(),
    mutationHandler = successMutationHandler,
    generateHandler = generateHandlerFor(),
    availabilityHandler = jest.fn().mockResolvedValue(buildWorkplanFlowAvailabilityResponse()),
    creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse()),
    isInDrawer = false,
    openDetailPanelItemPage = null,
    setWorkplanCreditsProblem = jest.fn(),
    stubs = {
      GlDisclosureDropdown: stubComponent(GlDisclosureDropdown),
      GlDisclosureDropdownGroup: stubComponent(GlDisclosureDropdownGroup),
    },
  } = {}) => {
    wrapper = shallowMountExtended(WorkItemPlanCta, {
      apolloProvider: createMockApollo([
        [workItemEnableAiPlanningMutation, mutationHandler],
        [workItemGenerateWorkplanMutation, generateHandler],
        [workplanFlowAvailabilityQuery, availabilityHandler],
        [getGitlabCreditsStatusQuery, creditsHandler],
      ]),
      propsData: { workItem, isInDrawer },
      provide: { openDetailPanelItemPage, setWorkplanCreditsProblem },
      stubs,
    });
    await waitForPromises();
  };

  const findPlanButton = () => wrapper.findComponent(GlButton);
  const findPopover = () => wrapper.findComponent(WorkplanAvailabilityPopover);
  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findDropdownGroup = () => findDropdown().findComponent(GlDisclosureDropdownGroup);
  const findCreateManuallyItem = () => findDropdown().findComponent(GlDisclosureDropdownItem);
  const findImplementAction = () => findDropdown().findComponent(DuoWorkItemToMrAction);
  const selectCreateManually = () => findCreateManuallyItem().vm.$emit('action');

  beforeEach(() => {
    successMutationHandler.mockClear();
    consumeWorkplanStartRequest(mockWorkItemId);
  });

  describe('plan action tracking', () => {
    describe.each`
      outcome                    | mutationHandler
      ${'planning is enabled'}   | ${successMutationHandler}
      ${'enabling is refused'}   | ${jest.fn().mockResolvedValue({ data: { workItemEnableAiPlanning: { __typename: 'WorkItemEnableAiPlanningPayload', workItem: null, errors: ['Not allowed'] } } })}
      ${'the enable call fails'} | ${jest.fn().mockRejectedValue(new Error('Network error'))}
    `('when $outcome', ({ mutationHandler }) => {
      let trackEventSpy;

      beforeEach(async () => {
        ({ trackEventSpy } = bindInternalEventDocument());
        await createComponent({ mutationHandler });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('tracks the plan action once', () => {
        expect(trackEventSpy).toHaveBeenCalledTimes(1);
        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_work_item_workplan_action',
          { label: 'plan', property: 'plan_cta' },
          undefined,
        );
      });
    });
  });

  describe('when clicking the button', () => {
    beforeEach(async () => {
      await createComponent();
      findPlanButton().vm.$emit('click');
      await waitForPromises();
    });

    it('fires the mutation with the work item id', () => {
      expect(successMutationHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          input: { id: mockWorkItemId },
        }),
      );
    });

    describe('when the mutation returns errors', () => {
      beforeEach(async () => {
        const mutationHandler = jest.fn().mockResolvedValue({
          data: {
            workItemEnableAiPlanning: {
              __typename: 'WorkItemEnableAiPlanningPayload',
              workItem: null,
              errors: ['AI planning is not available for this work item'],
            },
          },
        });
        await createComponent({ mutationHandler });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('emits the backend reason', () => {
        expect(wrapper.emitted('error')).toEqual([
          ['AI planning is not available for this work item'],
        ]);
        expect(Sentry.captureException).not.toHaveBeenCalled();
      });
    });

    describe('when the mutation rejects', () => {
      beforeEach(async () => {
        const mutationHandler = jest.fn().mockRejectedValue(new Error('network error'));
        await createComponent({ mutationHandler });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('emits the generic error and reports to Sentry', () => {
        expect(wrapper.emitted('error')).toEqual([
          ['Something went wrong while enabling planning for this item. Please try again.'],
        ]);
        expect(Sentry.captureException).toHaveBeenCalled();
      });
    });

    describe('when the mutation fails without a message', () => {
      beforeEach(async () => {
        const mutationHandler = jest.fn().mockRejectedValue(new Error());
        await createComponent({ mutationHandler });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('emits the generic fallback and reports to Sentry', () => {
        expect(wrapper.emitted('error')).toEqual([
          ['Something went wrong while enabling planning for this item. Please try again.'],
        ]);
        expect(Sentry.captureException).toHaveBeenCalled();
      });
    });
  });

  describe('while enabling planning is pending', () => {
    let mutationHandler;

    beforeEach(async () => {
      mutationHandler = jest.fn().mockReturnValue(new Promise(() => {}));
      await createComponent({ mutationHandler });
      findPlanButton().vm.$emit('click');
      await nextTick();
    });

    it('disables the button, without a loading state', () => {
      expect(findPlanButton().props('loading')).toBe(false);
      expect(findPlanButton().props('disabled')).toBe(true);
    });

    describe('when clicked again', () => {
      beforeEach(async () => {
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('does not enable planning twice', () => {
        expect(mutationHandler).toHaveBeenCalledTimes(1);
      });
    });
  });

  describe('starting the workplan run', () => {
    describe('when planning is enabled', () => {
      let generateHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        await createComponent({ generateHandler });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('does not start the run itself', () => {
        expect(generateHandler).not.toHaveBeenCalled();
      });

      it('leaves a start request for the workplan widget', () => {
        expect(consumeWorkplanStartRequest(mockWorkItemId)).toBe(true);
      });
    });

    describe('while planning is being enabled', () => {
      let requestedBeforeEnable;

      beforeEach(async () => {
        await createComponent({
          mutationHandler: jest.fn().mockImplementation(() => {
            requestedBeforeEnable = consumeWorkplanStartRequest(mockWorkItemId);
            return successMutationHandler();
          }),
        });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('has already registered the start request', () => {
        expect(requestedBeforeEnable).toBe(true);
      });
    });

    describe.each`
      outcome      | mutationHandler
      ${'refused'} | ${jest.fn().mockResolvedValue({ data: { workItemEnableAiPlanning: { __typename: 'WorkItemEnableAiPlanningPayload', workItem: null, errors: ['Not allowed'] } } })}
      ${'fails'}   | ${jest.fn().mockRejectedValue(new Error('network error'))}
    `('when enabling planning $outcome', ({ mutationHandler }) => {
      beforeEach(async () => {
        await createComponent({ mutationHandler });
        findPlanButton().vm.$emit('click');
        await waitForPromises();
      });

      it('cancels the start request', () => {
        expect(consumeWorkplanStartRequest(mockWorkItemId)).toBe(false);
      });
    });

    describe('when creating manually', () => {
      beforeEach(async () => {
        setWindowLocation('http://test.host/gitlab-org/gitlab/-/work_items/1');
        await createComponent();
        selectCreateManually();
        await waitForPromises();
      });

      it('does not register a start request', () => {
        expect(consumeWorkplanStartRequest(mockWorkItemId)).toBe(false);
      });
    });
  });

  describe('availability', () => {
    it('requests availability with the project path and the work item ID', async () => {
      const availabilityHandler = jest
        .fn()
        .mockResolvedValue(buildWorkplanFlowAvailabilityResponse());
      await createComponent({ availabilityHandler });

      expect(availabilityHandler).toHaveBeenCalledWith({
        fullPath: mockProjectPath,
        workItemId: mockWorkItemId,
      });
    });

    it('keeps Plan enabled when the project is configured', async () => {
      await createComponent();

      expect(findPlanButton().props('disabled')).toBe(false);
      expect(findPopover().exists()).toBe(false);
    });

    describe.each`
      setting                 | overrides
      ${'GitLab Duo'}         | ${{ duoFeaturesEnabled: false, generateWorkItemAgentPlan: false }}
      ${'flow execution'}     | ${{ remoteFlowsEnabled: false }}
      ${'foundational flows'} | ${{ foundationalFlowsEnabled: false }}
      ${'Generate Workplan'}  | ${{ enabledFoundationalFlows: ['developer/v1'] }}
    `('when $setting is off for the project', ({ overrides }) => {
      let generateHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        await createComponent({
          generateHandler,
          availabilityHandler: jest
            .fn()
            .mockResolvedValue(buildWorkplanFlowAvailabilityResponse(overrides)),
        });
      });

      it('disables Plan and explains the project configuration', () => {
        expect(findPlanButton().props()).toMatchObject({
          disabled: true,
          accessibleDisabled: true,
        });
        expect(findPopover().props('reason')).toBe(
          "Workplan generation isn't turned on for this project.",
        );
      });

      it('does not start a flow or enable planning', async () => {
        findPlanButton().vm.$emit('click');
        await waitForPromises();

        expect(generateHandler).not.toHaveBeenCalled();
        expect(successMutationHandler).not.toHaveBeenCalled();
      });
    });

    describe('when the user cannot start a workplan flow', () => {
      beforeEach(async () => {
        await createComponent({
          availabilityHandler: jest
            .fn()
            .mockResolvedValue(
              buildWorkplanFlowAvailabilityResponse({ generateWorkItemAgentPlan: false }),
            ),
        });
      });

      it('hides Plan, its dropdown and the popover', () => {
        expect(findPlanButton().exists()).toBe(false);
        expect(findDropdown().exists()).toBe(false);
        expect(findPopover().exists()).toBe(false);
      });
    });

    describe('while the availability query is loading', () => {
      beforeEach(async () => {
        await createComponent({
          availabilityHandler: jest.fn().mockReturnValue(new Promise(() => {})),
        });
      });

      it('hides Plan and its dropdown', () => {
        expect(findPlanButton().exists()).toBe(false);
        expect(findDropdown().exists()).toBe(false);
      });
    });

    describe('when the availability query fails', () => {
      beforeEach(async () => {
        await createComponent({
          availabilityHandler: jest.fn().mockRejectedValue(new Error('Network error')),
        });
      });

      it('keeps Plan enabled', () => {
        expect(findPlanButton().props('disabled')).toBe(false);
        expect(findPopover().exists()).toBe(false);
      });

      it('reports the error to Sentry', () => {
        expect(Sentry.captureException).toHaveBeenCalled();
      });
    });
  });

  describe('credits', () => {
    const clickPlan = async () => {
      findPlanButton().vm.$emit('click');
      await waitForPromises();
    };

    it('does not check credits before Plan is clicked', async () => {
      const creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
      await createComponent({ creditsHandler });

      expect(creditsHandler).not.toHaveBeenCalled();
      expect(findPlanButton().props()).toMatchObject({ disabled: false, loading: false });
    });

    describe('when credits are available', () => {
      let creditsHandler;
      let setWorkplanCreditsProblem;

      beforeEach(async () => {
        creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
        setWorkplanCreditsProblem = jest.fn();
        await createComponent({ creditsHandler, setWorkplanCreditsProblem });
        await clickPlan();
      });

      it('checks credits for the project namespace on click', () => {
        expect(creditsHandler).toHaveBeenCalledWith({ namespaceId: 'gid://gitlab/Group/1' });
      });

      it('clears the credits alert and enables planning', () => {
        expect(setWorkplanCreditsProblem).toHaveBeenCalledWith(mockWorkItemId, null);
        expect(successMutationHandler).toHaveBeenCalled();
      });
    });

    describe('while the credits check is running', () => {
      beforeEach(async () => {
        await createComponent({
          creditsHandler: jest.fn().mockReturnValue(new Promise(() => {})),
        });
        findPlanButton().vm.$emit('click');
        await nextTick();
      });

      it('holds Plan and its dropdown, so the click cannot repeat', () => {
        expect(findPlanButton().props('disabled')).toBe(true);
        expect(findDropdown().props('disabled')).toBe(true);
      });

      it('does not enable planning yet', () => {
        expect(successMutationHandler).not.toHaveBeenCalled();
      });
    });

    describe.each`
      state                      | response                                                                                        | problem
      ${'credits are exhausted'} | ${{ gitlabCreditsAvailable: false }}                                                            | ${'exhausted'}
      ${'billing is forbidden'}  | ${{ gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: 'USAGE_BILLING_FORBIDDEN' }} | ${'billing_forbidden'}
    `('when $state', ({ response, problem }) => {
      let generateHandler;
      let setWorkplanCreditsProblem;
      let trackEventSpy;

      beforeEach(async () => {
        ({ trackEventSpy } = bindInternalEventDocument());
        generateHandler = generateHandlerFor();
        setWorkplanCreditsProblem = jest.fn();
        await createComponent({
          generateHandler,
          setWorkplanCreditsProblem,
          creditsHandler: jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse(response)),
        });
      });

      it('keeps Plan enabled without a popover', () => {
        expect(findPlanButton().props('disabled')).toBe(false);
        expect(findPopover().exists()).toBe(false);
      });

      describe('when Plan is clicked', () => {
        beforeEach(async () => {
          await clickPlan();
        });

        it('shows the credits alert for this work item', () => {
          expect(setWorkplanCreditsProblem).toHaveBeenCalledWith(mockWorkItemId, problem);
        });

        it('does not start a flow or enable planning', () => {
          expect(generateHandler).not.toHaveBeenCalled();
          expect(successMutationHandler).not.toHaveBeenCalled();
          expect(consumeWorkplanStartRequest(mockWorkItemId)).toBe(false);
        });

        it('does not track a plan action', () => {
          expect(trackEventSpy).not.toHaveBeenCalledWith(
            'click_work_item_workplan_action',
            expect.anything(),
            undefined,
          );
        });

        it('releases Plan', () => {
          expect(findPlanButton().props('disabled')).toBe(false);
        });
      });
    });

    it('skips the credits check when the project is not configured', async () => {
      const creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
      await createComponent({
        creditsHandler,
        availabilityHandler: jest
          .fn()
          .mockResolvedValue(buildWorkplanFlowAvailabilityResponse({ remoteFlowsEnabled: false })),
      });
      await clickPlan();

      expect(creditsHandler).not.toHaveBeenCalled();
    });

    describe('when the credits check fails', () => {
      beforeEach(async () => {
        await createComponent({
          creditsHandler: jest.fn().mockRejectedValue(new Error('Network error')),
        });
        await clickPlan();
      });

      it('still enables planning', () => {
        expect(successMutationHandler).toHaveBeenCalled();
      });

      it('reports the error to Sentry', () => {
        expect(Sentry.captureException).toHaveBeenCalled();
      });
    });
  });

  describe('more planning options dropdown', () => {
    it('renders a split dropdown next to Plan, in the default button style', async () => {
      await createComponent();

      expect(findPlanButton().props()).toMatchObject({ category: 'primary', variant: 'default' });
      expect(findDropdown().props()).toMatchObject({
        toggleText: 'More planning options',
        textSrOnly: true,
        category: 'primary',
        variant: 'default',
        size: 'small',
        disabled: false,
        loading: false,
      });
      expect(findCreateManuallyItem().props('item')).toMatchObject({
        text: 'Create workplan manually',
        icon: 'doc-new',
      });
    });

    it('disables the dropdown while Plan is in flight', async () => {
      await createComponent({ mutationHandler: jest.fn().mockReturnValue(new Promise(() => {})) });

      findPlanButton().vm.$emit('click');
      await nextTick();

      expect(findDropdown().props('disabled')).toBe(true);
    });
  });

  describe('create manually', () => {
    beforeEach(() => {
      setWindowLocation('http://test.host/gitlab-org/gitlab/-/work_items/1');
    });

    describe('when planning turns on', () => {
      let generateHandler;
      let trackEventSpy;

      beforeEach(async () => {
        ({ trackEventSpy } = bindInternalEventDocument());
        generateHandler = generateHandlerFor();
        await createComponent({ generateHandler });
        selectCreateManually();
        await waitForPromises();
      });

      it('enables planning without generating a workplan', () => {
        expect(successMutationHandler).toHaveBeenCalledWith(
          expect.objectContaining({ input: { id: mockWorkItemId } }),
        );
        expect(generateHandler).not.toHaveBeenCalled();
      });

      it('asks the widget to open the workplan in edit mode', () => {
        expect(window.location.search).toBe('?show=workplan&workplan_state=edit');
        expect(visitUrl).not.toHaveBeenCalled();
      });

      it('tracks Create manually from the Plan dropdown, but no plan action', () => {
        expect(trackEventSpy).toHaveBeenCalledTimes(1);
        expect(trackEventSpy).toHaveBeenCalledWith('click_work_item_workplan_create_manually', {
          property: 'plan_cta',
        });
      });

      it('does not emit an error', () => {
        expect(wrapper.emitted('error')).toBeUndefined();
      });
    });

    it('writes the edit intent before enabling planning mounts the widget', async () => {
      let searchWhenEnabling;
      const mutationHandler = jest.fn().mockImplementation(() => {
        searchWhenEnabling = window.location.search;
        return successMutationHandler();
      });
      await createComponent({ mutationHandler });

      selectCreateManually();
      await waitForPromises();

      expect(searchWhenEnabling).toBe('?show=workplan&workplan_state=edit');
    });

    it('shows the dropdown as loading and disables Plan while in flight', async () => {
      await createComponent({ mutationHandler: jest.fn().mockReturnValue(new Promise(() => {})) });

      selectCreateManually();
      await nextTick();

      expect(findDropdown().props('loading')).toBe(true);
      expect(findPlanButton().props()).toMatchObject({ disabled: true, loading: false });
    });

    it('stays available when workplan generation is off for the project', async () => {
      await createComponent({
        availabilityHandler: jest
          .fn()
          .mockResolvedValue(buildWorkplanFlowAvailabilityResponse({ remoteFlowsEnabled: false })),
      });

      expect(findPlanButton().props('disabled')).toBe(true);
      expect(findDropdown().props('disabled')).toBe(false);

      selectCreateManually();
      await waitForPromises();

      expect(successMutationHandler).toHaveBeenCalled();
    });

    describe('when in the drawer', () => {
      beforeEach(async () => {
        setWindowLocation('http://test.host/gitlab-org/gitlab/-/work_items?show=abc');
        await createComponent({ isInDrawer: true });
        selectCreateManually();
        await waitForPromises();
      });

      it('keeps the drawer URL', () => {
        expect(window.location.search).toBe('?show=abc');
      });

      it('opens the workplan in edit mode on the work item page', () => {
        expect(visitUrl).toHaveBeenCalledWith(
          '/gitlab-org/gitlab/-/work_items/1?show=workplan&workplan_state=edit',
        );
      });
    });

    describe('when in a drawer that can open the work item page', () => {
      let openDetailPanelItemPage;

      beforeEach(async () => {
        setWindowLocation('http://test.host/gitlab-org/gitlab/-/work_items?show=abc');
        openDetailPanelItemPage = jest.fn();
        await createComponent({ isInDrawer: true, openDetailPanelItemPage });
        selectCreateManually();
        await waitForPromises();
      });

      it('asks the drawer to open the workplan in edit mode, without a reload', () => {
        expect(openDetailPanelItemPage).toHaveBeenCalledWith({
          show: 'workplan',
          workplan_state: 'edit',
        });
        expect(visitUrl).not.toHaveBeenCalled();
      });
    });

    describe('when enabling planning returns errors', () => {
      beforeEach(async () => {
        const mutationHandler = jest.fn().mockResolvedValue({
          data: {
            workItemEnableAiPlanning: {
              __typename: 'WorkItemEnableAiPlanningPayload',
              workItem: null,
              errors: ['AI planning is not available for this work item'],
            },
          },
        });
        await createComponent({ mutationHandler });
        selectCreateManually();
        await waitForPromises();
      });

      it('emits the backend reason', () => {
        expect(wrapper.emitted('error')).toEqual([
          ['AI planning is not available for this work item'],
        ]);
      });

      it('removes the edit intent from the URL', () => {
        expect(window.location.search).toBe('');
      });
    });

    describe('when enabling planning rejects', () => {
      beforeEach(async () => {
        await createComponent({
          mutationHandler: jest.fn().mockRejectedValue(new Error('network error')),
        });
        selectCreateManually();
        await waitForPromises();
      });

      it('emits the generic error and reports to Sentry', () => {
        expect(wrapper.emitted('error')).toEqual([
          ['Something went wrong while enabling planning for this item. Please try again.'],
        ]);
        expect(Sentry.captureException).toHaveBeenCalled();
      });

      it('removes the edit intent from the URL', () => {
        expect(window.location.search).toBe('');
      });
    });

    describe('when in the drawer and enabling planning fails', () => {
      beforeEach(async () => {
        setWindowLocation('http://test.host/gitlab-org/gitlab/-/work_items?show=abc');
        await createComponent({
          isInDrawer: true,
          mutationHandler: jest.fn().mockRejectedValue(new Error('network error')),
        });
        selectCreateManually();
        await waitForPromises();
      });

      it('stays in the drawer', () => {
        expect(visitUrl).not.toHaveBeenCalled();
        expect(window.location.search).toBe('?show=abc');
      });
    });
  });

  describe('implement', () => {
    it('does not track anything before Implement is clicked', async () => {
      const { trackEventSpy } = bindInternalEventDocument();
      await createComponent();

      expect(trackEventSpy).not.toHaveBeenCalled();
    });

    it('offers Implement for the work item, with the unavailable reason and help link', async () => {
      await createComponent();

      expect(findImplementAction().props()).toMatchObject({
        projectPath: mockProjectPath,
        workItemIid: '1',
        workItemType: 'Issue',
        workItemWebUrl: mockWebUrl,
      });
      expect(findImplementAction().attributes()).toMatchObject({
        'render-as': 'dropdown-item',
        'disabled-flow-message': "Implementation with GitLab Duo isn't turned on for this project.",
        'disabled-flow-help-path': expect.stringContaining(
          'user/work_items/workplan#implement-a-work-item-without-a-workplan',
        ),
      });
    });

    it('lists Create workplan manually first and Implement last', async () => {
      await createComponent();

      expect([...findDropdownGroup().element.children]).toEqual([
        findCreateManuallyItem().element,
        findImplementAction().element,
      ]);
    });

    it('wraps both items in a single plain group that is the only child of the dropdown', async () => {
      await createComponent();

      expect([...findDropdown().element.children]).toEqual([findDropdownGroup().element]);
      expect(wrapper.findAllComponents(GlDisclosureDropdownGroup)).toHaveLength(1);
      expect(findDropdownGroup().props('bordered')).toBe(false);
      expect(findDropdownGroup().props('group')).toBeNull();
    });

    it('renders the items as a list for screen readers', async () => {
      await createComponent({ stubs: { GlDisclosureDropdown, GlDisclosureDropdownGroup } });

      const contents = findDropdown().find('.gl-new-dropdown-contents');

      expect(contents.element.tagName).toBe('UL');
      expect(contents.findAll(':scope > li')).toHaveLength(1);
      expect(contents.find(':scope > li > ul').findAll(':scope > *')).toHaveLength(2);
    });

    it('stays offered when workplan generation is off for the project', async () => {
      await createComponent({
        availabilityHandler: jest
          .fn()
          .mockResolvedValue(buildWorkplanFlowAvailabilityResponse({ duoFeaturesEnabled: false })),
      });

      expect(findPlanButton().props('disabled')).toBe(true);
      expect(findImplementAction().exists()).toBe(true);
    });

    describe('while the flow starts', () => {
      let trackEventSpy;

      beforeEach(async () => {
        ({ trackEventSpy } = bindInternalEventDocument());
        await createComponent();
        findImplementAction().vm.$emit('triggering');
        await nextTick();
      });

      it('tracks the Implement click from the Plan dropdown without a readiness score', () => {
        expect(trackEventSpy).toHaveBeenCalledTimes(1);
        expect(trackEventSpy).toHaveBeenCalledWith('click_work_item_workplan_implement', {
          property: 'plan_cta',
        });
      });

      it('shows the dropdown as loading and disables Plan', () => {
        expect(findDropdown().props('loading')).toBe(true);
        expect(findPlanButton().props()).toMatchObject({ disabled: true, loading: false });
      });
    });

    describe.each`
      outcome                    | events
      ${'the flow starts'}       | ${['triggering', 'agent-flow-started', 'triggered']}
      ${'the flow cannot start'} | ${['triggering', 'triggered']}
    `('when $outcome', ({ events }) => {
      let generateHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        await createComponent({ generateHandler });
        events.forEach((event) => findImplementAction().vm.$emit(event, { id: 7 }));
        await waitForPromises();
      });

      // Turning planning on would hide Plan and Implement, so a failed run couldn't be retried.
      it('leaves planning off and does not generate a workplan', () => {
        expect(successMutationHandler).not.toHaveBeenCalled();
        expect(generateHandler).not.toHaveBeenCalled();
      });

      it('releases the dropdown and Plan', () => {
        expect(findDropdown().props('loading')).toBe(false);
        expect(findPlanButton().props('disabled')).toBe(false);
      });
    });
  });
});
