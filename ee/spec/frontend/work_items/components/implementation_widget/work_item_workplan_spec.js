import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlDisclosureDropdown } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent, RENDER_ALL_SLOTS_TEMPLATE } from 'helpers/stub_component';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { config } from '~/graphql_shared/issuable_client';
import { expectCacheHit } from 'helpers/apollo_cache_helper';
import workItemAgentPlanQuery from 'ee/work_items/graphql/work_item_agent_plan.query.graphql';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import WorkItemWorkplan from 'ee/work_items/components/implementation_widget/work_item_workplan.vue';
import WorkplanInlineRow from 'ee/work_items/components/implementation_widget/workplan_inline_row.vue';
import WorkplanPanel from 'ee/work_items/components/implementation_widget/workplan_panel.vue';
import { eventHub, REFETCH_SESSIONS, SHOW_SESSION } from 'ee/ai/events/panel';
import updateWorkItemAgentPlanMutation from 'ee/work_items/graphql/update_work_item_agent_plan.mutation.graphql';
import workItemGenerateWorkplanMutation from 'ee/work_items/graphql/work_item_generate_workplan.mutation.graphql';
import workItemResumeWorkplanMutation from 'ee/work_items/graphql/work_item_resume_workplan.mutation.graphql';
import workplanFlowAvailabilityQuery from 'ee/work_items/graphql/workplan_flow_availability.query.graphql';
import getGitlabCreditsStatusQuery from 'ee/ai/graphql/get_gitlab_credits_status.query.graphql';
import duoChatAvailableQuery from 'ee/ai/graphql/duo_chat_available.query.graphql';
import workItemAgentPlanContentQuery from 'ee/work_items/graphql/work_item_agent_plan_content.query.graphql';
import workItemSoftwareFactoryQuery from 'ee/work_items/graphql/work_item_software_factory.query.graphql';
import workItemSendToSoftwareFactoryMutation from 'ee/work_items/graphql/work_item_send_to_software_factory.mutation.graphql';
import { writeAgentPlanToCache } from 'ee/work_items/graphql/cache_utils';
import {
  BUILD_STATE,
  FLOW_ACTION_TIMEOUT_MS,
  TERMINAL_STATUS_CONFIRM_MS,
} from 'ee/work_items/components/implementation_widget/constants';
import {
  consumeWorkplanStartRequest,
  requestWorkplanStart,
} from 'ee/work_items/components/implementation_widget/workplan_start_request';
import { createAlert } from '~/alert';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { confirmAction } from '~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal';
import * as urlUtility from '~/lib/utils/url_utility';
import { getDraft, updateDraft, clearDraft } from '~/lib/utils/autosave';
import {
  buildAgentPlanWidgetMock,
  buildSendToSoftwareFactoryResponse,
  buildSoftwareFactoryResponse,
  buildGitlabCreditsStatusResponse,
  buildWorkplanFlowAvailabilityResponse,
  buildWorkplanFlowMutationResponse,
  workItemResponseFactory,
} from 'ee_jest/work_items/mock_data';

jest.mock('ee/work_items/graphql/cache_utils');
jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('~/lib/utils/autosave');
jest.mock('~/alert');
jest.mock('~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal', () => ({
  confirmAction: jest.fn(),
}));

Vue.use(VueApollo);

const QUESTIONS = {
  __typename: 'WorkItemAgentPlanQuestionConnection',
  nodes: [
    { __typename: 'WorkItemAgentPlanQuestion', noteId: 'gid://gitlab/Note/1', answered: false },
  ],
};
const ANSWERED_QUESTIONS = {
  __typename: 'WorkItemAgentPlanQuestionConnection',
  nodes: [
    { __typename: 'WorkItemAgentPlanQuestion', noteId: 'gid://gitlab/Note/1', answered: true },
  ],
};
const NO_QUESTIONS = { __typename: 'WorkItemAgentPlanQuestionConnection', nodes: [] };
const LATEST_WORKFLOW_ID = 'gid://gitlab/Ai::DuoWorkflows::Workflow/123';
const DUO_CHAT_AVAILABLE_RESPONSE = {
  data: {
    currentUser: {
      __typename: 'CurrentUser',
      id: 'gid://gitlab/User/1',
      duoChatAvailable: true,
    },
  },
};

describe('WorkItemWorkplan component (orchestrator)', () => {
  let wrapper;
  let apolloProvider;
  let latestWorkplan;
  let contentQueryHandler;
  const { bindInternalEventDocument } = useMockInternalEventsTracking();

  const mockWorkItemId = 'gid://gitlab/WorkItem/1';
  const mockWorkItemWebUrl = 'http://gdk.test/gitlab-org/gitlab/-/issues/1';
  const planStorageKey = `work-plan-draft-${mockWorkItemId}`;

  const buildWorkItem = ({ workItemId = mockWorkItemId, workItemType = 'Epic' } = {}) => {
    const base = workItemResponseFactory({ id: workItemId }).data.workItem;
    return {
      ...base,
      workItemType: { ...base.workItemType, name: workItemType },
    };
  };

  const paragraphHtml = (text) => {
    const p = document.createElement('p');
    p.textContent = text;
    return p.outerHTML;
  };

  const generateHandlerFor = (options) =>
    jest
      .fn()
      .mockResolvedValue(buildWorkplanFlowMutationResponse('workItemGenerateWorkplan', options));

  const resumeHandlerFor = (options) =>
    jest
      .fn()
      .mockResolvedValue(buildWorkplanFlowMutationResponse('workItemResumeWorkplan', options));

  const buildWorkplan = ({
    content = '',
    contentHtml = null,
    aiPlanningEnabled = true,
    readinessScore = null,
    readinessScoreStatus = null,
    generationStatus = null,
    latestWorkflowId = null,
    openQuestionsCount = null,
    questions = null,
    updatedAt = null,
  } = {}) =>
    buildAgentPlanWidgetMock({
      content,
      contentHtml: contentHtml ?? (content ? paragraphHtml(content) : ''),
      aiPlanningEnabled,
      readinessScore,
      readinessScoreStatus,
      generationStatus,
      latestWorkflowId,
      openQuestionsCount,
      questions,
      updatedAt,
    });

  const savedPlanUpdatedAt = '2026-01-03T09:00:00Z';

  const successMutationHandler = jest.fn().mockImplementation(({ input }) =>
    Promise.resolve({
      data: {
        workItemUpdate: {
          __typename: 'WorkItemUpdatePayload',
          workItem: {
            __typename: 'WorkItem',
            id: mockWorkItemId,
            iid: '1',
            features: {
              __typename: 'WorkItemFeatures',
              agentPlan: buildWorkplan({
                content: input.agentPlanWidget.content,
                updatedAt: savedPlanUpdatedAt,
              }),
            },
          },
          errors: [],
        },
      },
    }),
  );

  const buildContentResponse = ({ variables: { id } }) => ({
    data: {
      workItem: {
        __typename: 'WorkItem',
        id,
        features: {
          __typename: 'WorkItemFeatures',
          agentPlan: {
            __typename: 'WorkItemWidgetAgentPlan',
            type: 'AGENT_PLAN',
            content: latestWorkplan?.content ?? null,
            contentHtml: latestWorkplan?.contentHtml ?? null,
          },
        },
      },
    },
  });

  const pushWorkplan = (options) => {
    latestWorkplan = buildWorkplan(options);
    return wrapper.setProps({ workplan: latestWorkplan });
  };

  const pushWorkplanContent = (content) => pushWorkplan({ content });

  const createComponent = ({
    canUpdate = true,
    content = '',
    workplan = buildWorkplan({ content }),
    isLoading = false,
    workItem = buildWorkItem(),
    workItemWebUrl = mockWorkItemWebUrl,
    isInDrawer = false,
    isPanelOpen = false,
    canImplement = true,
    canRunWorkplan = true,
    build = { state: 'none', mergeRequests: [], sessionId: null },
    isRetryingImplementation = false,
    mutationHandler = successMutationHandler,
    generateHandler = generateHandlerFor(),
    resumeHandler = resumeHandlerFor(),
    availabilityHandler = jest.fn().mockResolvedValue(buildWorkplanFlowAvailabilityResponse()),
    creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse()),
    duoChatAvailableHandler = jest.fn().mockResolvedValue(DUO_CHAT_AVAILABLE_RESPONSE),
    softwareFactoryHandler = jest.fn().mockResolvedValue(buildSoftwareFactoryResponse()),
    sendHandler = jest
      .fn()
      .mockResolvedValue(buildSendToSoftwareFactoryResponse({ id: mockWorkItemId })),
    duoRemoteFlowsAvailability = false,
    fullPath = 'group/project',
    glFeatures = {},
    cacheOptions = config.cacheConfig,
    contentHandler = jest
      .fn()
      .mockImplementation((variables) => Promise.resolve(buildContentResponse({ variables }))),
    openDetailPanelItemPage = null,
    setWorkplanCreditsProblem = jest.fn(),
    stubs = {},
  } = {}) => {
    latestWorkplan = workplan;
    contentQueryHandler = contentHandler;
    apolloProvider = createMockApollo(
      [
        [workItemAgentPlanContentQuery, contentQueryHandler],
        [updateWorkItemAgentPlanMutation, mutationHandler],
        [workItemGenerateWorkplanMutation, generateHandler],
        [workItemResumeWorkplanMutation, resumeHandler],
        [workplanFlowAvailabilityQuery, availabilityHandler],
        [getGitlabCreditsStatusQuery, creditsHandler],
        [duoChatAvailableQuery, duoChatAvailableHandler],
        [workItemSoftwareFactoryQuery, softwareFactoryHandler],
        [workItemSendToSoftwareFactoryMutation, sendHandler],
      ],
      {},
      cacheOptions,
    );
    wrapper = shallowMountExtended(WorkItemWorkplan, {
      apolloProvider,
      stubs,
      propsData: {
        workItem,
        canUpdate,
        workItemWebUrl,
        isInDrawer,
        isPanelOpen,
        canImplement,
        canRunWorkplan,
        build,
        isRetryingImplementation,
        workplan,
        isLoading,
      },
      provide: {
        fullPath,
        duoRemoteFlowsAvailability,
        glFeatures,
        openDetailPanelItemPage,
        setWorkplanCreditsProblem,
      },
    });
  };

  const findInlineRow = () => wrapper.findComponent(WorkplanInlineRow);
  const findPanel = () => wrapper.findComponent(WorkplanPanel);

  const setSearch = (search) => {
    Object.defineProperty(window, 'location', {
      configurable: true,
      value: { ...window.location, search },
    });
  };

  const triggerPopstate = () => window.dispatchEvent(new PopStateEvent('popstate'));

  beforeEach(() => {
    consumeWorkplanStartRequest(mockWorkItemId);
    getDraft.mockReturnValue(null);
    successMutationHandler.mockClear();
    confirmAction.mockReset();
  });

  describe('workplan view tracking', () => {
    let trackEventSpy;

    beforeEach(() => {
      ({ trackEventSpy } = bindInternalEventDocument());
      setSearch('');
    });

    afterEach(() => {
      setSearch('');
    });

    describe.each([
      ['closed panel', { isPanelOpen: false }],
      ['loading plan', { isLoading: true }],
      ['empty plan', { content: '' }],
      ['whitespace-only plan', { content: '   ' }],
      [
        'missing rendered content',
        { workplan: buildWorkplan({ content: 'plan', contentHtml: '' }) },
      ],
      [
        'active generation',
        { workplan: buildWorkplan({ content: 'plan', generationStatus: 'GENERATING' }) },
      ],
    ])('with %s', (description, props) => {
      beforeEach(async () => {
        createComponent({ content: 'plan', isPanelOpen: true, ...props });
        await waitForPromises();
      });

      it('does not track a view', () => {
        expect(trackEventSpy).not.toHaveBeenCalled();
      });
    });

    describe('when a saved plan is displayed', () => {
      beforeEach(async () => {
        createComponent({ content: 'plan', isPanelOpen: true });
        await waitForPromises();
      });

      it('tracks one UI view', () => {
        expect(trackEventSpy).toHaveBeenCalledTimes(1);
        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_work_item_workplan',
          { work_item_id: 1 },
          undefined,
        );
      });

      it('does not track content updates or loading transitions again', async () => {
        await pushWorkplanContent('updated plan');
        await wrapper.setProps({ isLoading: true });
        await wrapper.setProps({ isLoading: false });
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });

      it('does not track an edit and save cycle again', async () => {
        findPanel().vm.$emit('start-edit');
        await nextTick();
        findPanel().vm.$emit('save', 'updated plan');
        await waitForPromises();

        expect(findPanel().props('isEditing')).toBe(false);
        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });

      it('tracks another view after closing and reopening', async () => {
        await wrapper.setProps({ isPanelOpen: false });
        await wrapper.setProps({ isPanelOpen: true });
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(2);
      });

      it('tracks a view for another work item', async () => {
        await wrapper.setProps({
          workItem: buildWorkItem({ workItemId: 'gid://gitlab/WorkItem/2' }),
          workplan: buildWorkplan({ content: 'another plan' }),
        });
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(2);
        expect(trackEventSpy).toHaveBeenLastCalledWith(
          'view_work_item_workplan',
          { work_item_id: 2 },
          undefined,
        );
      });
    });

    describe('when opening a direct link', () => {
      beforeEach(async () => {
        setSearch('?show=workplan');
        createComponent({ content: 'plan', isPanelOpen: true, isLoading: true });
        await waitForPromises();
      });

      it('waits for the plan to finish loading', async () => {
        expect(trackEventSpy).not.toHaveBeenCalled();

        await wrapper.setProps({ isLoading: false });
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });
    });

    describe('when opening a direct edit link', () => {
      beforeEach(async () => {
        setSearch('?show=workplan&workplan_state=edit');
        createComponent({ content: 'plan', isPanelOpen: true });
        await waitForPromises();
      });

      it('does not track an editor-only visit', () => {
        expect(findPanel().props('isEditing')).toBe(true);
        expect(trackEventSpy).not.toHaveBeenCalled();
      });

      it('tracks the first display after leaving the editor', async () => {
        findPanel().vm.$emit('cancel-edit');
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });
    });

    describe('when content arrives in an empty open panel', () => {
      beforeEach(async () => {
        createComponent({ isPanelOpen: true });
        await waitForPromises();
      });

      it('tracks only after content is displayed', async () => {
        expect(trackEventSpy).not.toHaveBeenCalled();
        await pushWorkplanContent('generated plan');
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });
    });

    describe('when a generated plan lands while the panel is closed', () => {
      beforeEach(async () => {
        createComponent({
          workplan: buildWorkplan({ generationStatus: 'GENERATING' }),
        });
        await waitForPromises();
      });

      it('tracks once the panel is opened', async () => {
        await pushWorkplan({
          content: 'generated plan',
          generationStatus: 'GENERATING',
          readinessScoreStatus: 'EVALUATING',
        });
        expect(trackEventSpy).not.toHaveBeenCalled();

        await wrapper.setProps({ isPanelOpen: true });
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });
    });

    describe('when browser navigation opens the panel', () => {
      beforeEach(() => {
        createComponent({ content: 'plan' });
      });

      it('tracks after the requested panel is displayed', async () => {
        setSearch('?show=workplan');
        triggerPopstate();
        expect(wrapper.emitted('request-panel')).toContainEqual(['workplan']);
        expect(trackEventSpy).not.toHaveBeenCalled();

        await wrapper.setProps({ isPanelOpen: true });
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });
    });
  });

  describe('workplan action tracking', () => {
    beforeEach(() => {
      confirmAction.mockResolvedValue(true);
    });

    it.each`
      event           | findSource       | label           | property
      ${'generate'}   | ${findInlineRow} | ${'generate'}   | ${'inline_row'}
      ${'retry'}      | ${findInlineRow} | ${'retry'}      | ${'inline_row'}
      ${'continue'}   | ${findInlineRow} | ${'continue'}   | ${'inline_row'}
      ${'regenerate'} | ${findInlineRow} | ${'regenerate'} | ${'inline_row'}
      ${'generate'}   | ${findPanel}     | ${'generate'}   | ${'panel'}
      ${'regenerate'} | ${findPanel}     | ${'regenerate'} | ${'panel'}
    `('tracks $label from $property once', async ({ event, findSource, label, property }) => {
      const { trackEventSpy } = bindInternalEventDocument();
      createComponent({ generateHandler: generateHandlerFor(), resumeHandler: resumeHandlerFor() });

      findSource().vm.$emit(event);
      await waitForPromises();

      expect(trackEventSpy).toHaveBeenCalledTimes(1);
      expect(trackEventSpy).toHaveBeenCalledWith(
        'click_work_item_workplan_action',
        { label, property },
        undefined,
      );
    });
  });

  describe('Duo Chat availability', () => {
    let duoChatAvailableHandler;

    beforeEach(async () => {
      duoChatAvailableHandler = jest.fn().mockResolvedValue(DUO_CHAT_AVAILABLE_RESPONSE);
      createComponent({ duoChatAvailableHandler, workplan: null, isLoading: true });
      await waitForPromises();
    });

    it('requests Duo Chat availability before the plan has loaded', () => {
      expect(duoChatAvailableHandler).toHaveBeenCalledTimes(1);
    });

    it('caches the result for the session button', () => {
      expect(
        apolloProvider.defaultClient.readQuery({ query: duoChatAvailableQuery }),
      ).toMatchObject({ currentUser: { duoChatAvailable: true } });
    });
  });

  describe('Duo Chat availability failure', () => {
    beforeEach(async () => {
      createComponent({
        duoChatAvailableHandler: jest.fn().mockRejectedValue(new Error('Network error')),
      });
      await waitForPromises();
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(
        expect.objectContaining({ message: expect.stringContaining('Network error') }),
      );
    });

    it('still renders the inline row', () => {
      expect(findInlineRow().exists()).toBe(true);
    });
  });

  describe('inline row wiring', () => {
    describe('when generation is unavailable', () => {
      let generateHandler;
      let resumeHandler;
      let creditsHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        resumeHandler = resumeHandlerFor();
        creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
        createComponent({
          generateHandler,
          resumeHandler,
          creditsHandler,
          availabilityHandler: jest
            .fn()
            .mockResolvedValue(
              buildWorkplanFlowAvailabilityResponse({ remoteFlowsEnabled: false }),
            ),
        });
        await waitForPromises();
      });

      it.each(['generate', 'retry', 'continue'])('blocks the %s action', async (action) => {
        findInlineRow().vm.$emit(action);
        await waitForPromises();

        expect(generateHandler).not.toHaveBeenCalled();
        expect(resumeHandler).not.toHaveBeenCalled();
        expect(findInlineRow().props('generationDisabledReason')).toBe(
          "Workplan generation isn't turned on for this project.",
        );
      });

      it('blocks Regenerate without closing the panel', async () => {
        findPanel().vm.$emit('regenerate');
        await waitForPromises();

        expect(confirmAction).not.toHaveBeenCalled();
        expect(generateHandler).not.toHaveBeenCalled();
        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });

      it('passes the reason to the panel', () => {
        expect(findPanel().props('generationDisabledReason')).toBe(
          "Workplan generation isn't turned on for this project.",
        );
      });

      it('skips the credits check', () => {
        expect(creditsHandler).not.toHaveBeenCalled();
      });
    });

    describe('credits', () => {
      const pausedPlan = () =>
        buildWorkplan({ generationStatus: 'NEEDS_INPUT', openQuestionsCount: 1 });

      it('does not check credits before an action is clicked', async () => {
        const creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
        createComponent({ creditsHandler });
        await waitForPromises();

        expect(creditsHandler).not.toHaveBeenCalled();
        expect(findInlineRow().props()).toMatchObject({
          generationDisabledReason: '',
          canStartWorkplan: true,
          isLoading: false,
        });
      });

      describe('when credits are available', () => {
        let creditsHandler;
        let generateHandler;
        let setWorkplanCreditsProblem;

        beforeEach(async () => {
          creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
          generateHandler = generateHandlerFor();
          setWorkplanCreditsProblem = jest.fn();
          createComponent({ creditsHandler, generateHandler, setWorkplanCreditsProblem });
          await waitForPromises();
          findInlineRow().vm.$emit('generate');
          await waitForPromises();
        });

        it('checks credits for the project namespace on click', () => {
          expect(creditsHandler).toHaveBeenCalledWith({ namespaceId: 'gid://gitlab/Group/1' });
        });

        it('clears the credits alert and starts the run', () => {
          expect(setWorkplanCreditsProblem).toHaveBeenCalledWith(mockWorkItemId, null);
          expect(generateHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
        });
      });

      describe('while the credits check is running', () => {
        let generateHandler;

        beforeEach(async () => {
          generateHandler = generateHandlerFor();
          createComponent({
            generateHandler,
            creditsHandler: jest.fn().mockReturnValue(new Promise(() => {})),
          });
          await waitForPromises();
          findInlineRow().vm.$emit('generate');
          await nextTick();
        });

        it('marks the action as pending, so it cannot repeat', () => {
          expect(wrapper.emitted('action-pending')).toEqual([[true]]);
          expect(findPanel().props('isActionInFlight')).toBe(true);
        });

        it('ignores a second click', async () => {
          findInlineRow().vm.$emit('generate');
          await waitForPromises();

          expect(generateHandler).not.toHaveBeenCalled();
        });
      });

      describe.each`
        state                      | response                                                                                        | problem
        ${'credits are exhausted'} | ${{ gitlabCreditsAvailable: false }}                                                            | ${'exhausted'}
        ${'billing is forbidden'}  | ${{ gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: 'USAGE_BILLING_FORBIDDEN' }} | ${'billing_forbidden'}
      `('when $state', ({ response, problem }) => {
        let generateHandler;
        let resumeHandler;
        let setWorkplanCreditsProblem;

        const create = async (options = {}) => {
          generateHandler = generateHandlerFor();
          resumeHandler = resumeHandlerFor();
          setWorkplanCreditsProblem = jest.fn();
          createComponent({
            generateHandler,
            resumeHandler,
            setWorkplanCreditsProblem,
            isPanelOpen: true,
            creditsHandler: jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse(response)),
            ...options,
          });
          await waitForPromises();
        };

        it('keeps the actions enabled without a reason', async () => {
          await create();

          expect(findInlineRow().props('generationDisabledReason')).toBe('');
          expect(findPanel().props('generationDisabledReason')).toBe('');
        });

        it.each`
          action        | findComponent            | workplan
          ${'generate'} | ${() => findInlineRow()} | ${undefined}
          ${'retry'}    | ${() => findInlineRow()} | ${undefined}
          ${'continue'} | ${() => findInlineRow()} | ${pausedPlan()}
          ${'generate'} | ${() => findPanel()}     | ${undefined}
        `(
          'shows the credits alert instead of starting a session on $action',
          async ({ action, findComponent, workplan }) => {
            await create(workplan ? { workplan } : {});
            findComponent().vm.$emit(action);
            await waitForPromises();

            expect(setWorkplanCreditsProblem).toHaveBeenCalledWith(mockWorkItemId, problem);
            expect(generateHandler).not.toHaveBeenCalled();
            expect(resumeHandler).not.toHaveBeenCalled();
            expect(findPanel().props('isActionInFlight')).toBe(false);
          },
        );

        it.each`
          surface         | findComponent
          ${'inline row'} | ${() => findInlineRow()}
          ${'panel'}      | ${() => findPanel()}
        `(
          'closes the panel and shows the credits alert on Regenerate from the $surface',
          async ({ findComponent }) => {
            await create();
            findComponent().vm.$emit('regenerate');
            await waitForPromises();

            expect(wrapper.emitted('request-panel')).toEqual([[null]]);
            expect(setWorkplanCreditsProblem).toHaveBeenCalledWith(mockWorkItemId, problem);
            expect(confirmAction).not.toHaveBeenCalled();
            expect(generateHandler).not.toHaveBeenCalled();
          },
        );

        it('keeps an unsaved draft when Regenerate is blocked', async () => {
          await create();
          findPanel().vm.$emit('start-edit');
          await nextTick();
          clearDraft.mockClear();
          findPanel().vm.$emit('regenerate');
          await waitForPromises();

          expect(clearDraft).not.toHaveBeenCalled();
        });
      });

      it('checks credits only once for Regenerate', async () => {
        const creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
        const generateHandler = generateHandlerFor();
        confirmAction.mockResolvedValue(true);
        createComponent({ creditsHandler, generateHandler, isPanelOpen: true });
        await waitForPromises();
        findPanel().vm.$emit('regenerate');
        await waitForPromises();

        expect(creditsHandler).toHaveBeenCalledTimes(1);
        expect(generateHandler).toHaveBeenCalledTimes(1);
      });

      describe.each`
        description                                | props                   | availability
        ${'the user cannot update the work item'}  | ${{ canUpdate: false }} | ${{}}
        ${'the user cannot start a workplan flow'} | ${{}}                   | ${{ generateWorkItemAgentPlan: false }}
      `('when $description', ({ props, availability }) => {
        it('skips the credits check', async () => {
          const creditsHandler = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());
          createComponent({
            ...props,
            creditsHandler,
            availabilityHandler: jest
              .fn()
              .mockResolvedValue(buildWorkplanFlowAvailabilityResponse(availability)),
          });
          await waitForPromises();
          findInlineRow().vm.$emit('generate');
          await waitForPromises();

          expect(creditsHandler).not.toHaveBeenCalled();
        });
      });

      describe('when the credits check fails', () => {
        let generateHandler;

        beforeEach(async () => {
          generateHandler = generateHandlerFor();
          createComponent({
            generateHandler,
            creditsHandler: jest.fn().mockRejectedValue(new Error('Network error')),
          });
          await waitForPromises();
          findInlineRow().vm.$emit('generate');
          await waitForPromises();
        });

        it('still starts the run', () => {
          expect(generateHandler).toHaveBeenCalled();
        });

        it('reports the error to Sentry', () => {
          expect(Sentry.captureException).toHaveBeenCalled();
        });
      });
    });

    describe('when generation is available', () => {
      let availabilityHandler;

      beforeEach(async () => {
        availabilityHandler = jest.fn().mockResolvedValue(buildWorkplanFlowAvailabilityResponse());
        createComponent({ availabilityHandler });
        await waitForPromises();
      });

      it('queries availability for the work item and its project', () => {
        expect(availabilityHandler).toHaveBeenCalledWith({
          fullPath: 'test-project-path',
          workItemId: mockWorkItemId,
        });
      });

      it('passes no reason to the inline row', () => {
        expect(findInlineRow().props('generationDisabledReason')).toBe('');
      });

      it('lets the inline row and the panel start a workplan flow', () => {
        expect(findInlineRow().props('canStartWorkplan')).toBe(true);
        expect(findPanel().props('canStartWorkplan')).toBe(true);
      });
    });

    describe('when the user cannot start a workplan flow', () => {
      let generateHandler;
      let resumeHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        resumeHandler = resumeHandlerFor();
        createComponent({
          generateHandler,
          resumeHandler,
          availabilityHandler: jest
            .fn()
            .mockResolvedValue(
              buildWorkplanFlowAvailabilityResponse({ generateWorkItemAgentPlan: false }),
            ),
        });
        await waitForPromises();
      });

      it('tells the inline row and the panel', () => {
        expect(findInlineRow().props('canStartWorkplan')).toBe(false);
        expect(findPanel().props('canStartWorkplan')).toBe(false);
      });

      it.each(['generate', 'retry'])('blocks the %s action', async (action) => {
        findInlineRow().vm.$emit(action);
        await waitForPromises();

        expect(generateHandler).not.toHaveBeenCalled();
      });

      it('blocks Generate from the panel', async () => {
        findPanel().vm.$emit('generate');
        await waitForPromises();

        expect(generateHandler).not.toHaveBeenCalled();
      });

      it('blocks Regenerate without closing the panel', async () => {
        findPanel().vm.$emit('regenerate');
        await waitForPromises();

        expect(confirmAction).not.toHaveBeenCalled();
        expect(generateHandler).not.toHaveBeenCalled();
        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });

      it('still lets the user continue a run', async () => {
        findInlineRow().vm.$emit('continue');
        await waitForPromises();

        expect(resumeHandler).toHaveBeenCalledTimes(1);
      });
    });

    describe('when GitLab Duo is off for the project', () => {
      beforeEach(async () => {
        createComponent({
          availabilityHandler: jest.fn().mockResolvedValue(
            buildWorkplanFlowAvailabilityResponse({
              duoFeaturesEnabled: false,
              generateWorkItemAgentPlan: false,
            }),
          ),
        });
        await waitForPromises();
      });

      it('keeps the actions and explains the project configuration', () => {
        expect(findInlineRow().props('canStartWorkplan')).toBe(true);
        expect(findPanel().props('canStartWorkplan')).toBe(true);
        expect(findInlineRow().props('generationDisabledReason')).toBe(
          "Workplan generation isn't turned on for this project.",
        );
      });
    });

    describe('when the availability query fails', () => {
      beforeEach(async () => {
        createComponent({
          availabilityHandler: jest.fn().mockRejectedValue(new Error('Network error')),
        });
        await waitForPromises();
      });

      it('keeps generation enabled', () => {
        expect(findInlineRow().props('generationDisabledReason')).toBe('');
        expect(findInlineRow().props('canStartWorkplan')).toBe(true);
      });
    });

    describe('while availability is loading', () => {
      beforeEach(() => {
        createComponent({ availabilityHandler: jest.fn().mockReturnValue(new Promise(() => {})) });
      });

      it('passes no reason, but holds back the start actions', () => {
        expect(findInlineRow().props('generationDisabledReason')).toBe('');
        expect(findInlineRow().props('canStartWorkplan')).toBe(false);
        expect(findPanel().props('canStartWorkplan')).toBe(false);
      });

      it('shows the inline row and the panel as loading', () => {
        expect(findInlineRow().props('isLoading')).toBe(true);
        expect(findPanel().props('isLoading')).toBe(true);
      });
    });

    describe('when there is no saved content', () => {
      beforeEach(() => {
        createComponent({ content: '' });
      });

      it('passes hasContent=false', () => {
        expect(findInlineRow().props('hasContent')).toBe(false);
      });
    });

    describe('when content is set on the work item', () => {
      beforeEach(async () => {
        createComponent({ content: 'some plan' });
        await waitForPromises();
      });

      it('passes hasContent=true', () => {
        expect(findInlineRow().props('hasContent')).toBe(true);
      });
    });

    describe('when canUpdate is false', () => {
      beforeEach(() => {
        createComponent({ canUpdate: false });
      });

      it('forwards canUpdate to the inline row', () => {
        expect(findInlineRow().props('canUpdate')).toBe(false);
      });
    });

    describe.each`
      scenario                             | openQuestionsCount | questions             | hasQuestions
      ${'the plan reports open questions'} | ${1}               | ${QUESTIONS}          | ${true}
      ${'every question is answered'}      | ${0}               | ${ANSWERED_QUESTIONS} | ${true}
      ${'the run asked nothing'}           | ${0}               | ${NO_QUESTIONS}       | ${false}
      ${'the count does not apply'}        | ${null}            | ${null}               | ${false}
    `('when $scenario', ({ openQuestionsCount, questions, hasQuestions }) => {
      beforeEach(() => {
        createComponent({
          workplan: buildWorkplan({
            generationStatus: 'NEEDS_INPUT',
            openQuestionsCount,
            questions,
          }),
        });
      });

      it('passes the open questions count and the questions asked to the inline row', () => {
        expect(findInlineRow().props('generation')).toMatchObject({
          openQuestionsCount,
          hasQuestions,
          questions: questions?.nodes ?? [],
        });
      });
    });

    describe('when the plan has not loaded yet', () => {
      beforeEach(() => {
        createComponent({ workplan: null });
      });

      it('passes no count and no questions to the inline row', () => {
        expect(findInlineRow().props('generation')).toMatchObject({
          openQuestionsCount: undefined,
          hasQuestions: false,
        });
      });
    });
  });

  describe('focusContinueOnceShown', () => {
    it('asks the inline row to focus Continue once it shows', () => {
      const focusContinueOnceShown = jest.fn();
      createComponent({
        stubs: {
          WorkplanInlineRow: stubComponent(WorkplanInlineRow, {
            methods: { focusContinueOnceShown },
          }),
        },
      });

      wrapper.vm.focusContinueOnceShown();

      expect(focusContinueOnceShown).toHaveBeenCalledTimes(1);
    });
  });

  it('passes the work item ID to the inline row', () => {
    createComponent();

    expect(findInlineRow().props('workItemId')).toBe(mockWorkItemId);
  });

  describe.each([true, false])('when canImplement is %s', (canImplement) => {
    beforeEach(() => {
      createComponent({ canImplement });
    });

    it('forwards canImplement to the inline row and the panel', () => {
      expect(findInlineRow().props('canImplement')).toBe(canImplement);
      expect(findPanel().props('canImplement')).toBe(canImplement);
    });
  });

  describe('when the work item has an implementation', () => {
    const build = { state: 'ready_for_review', mergeRequests: [], sessionId: 7 };

    beforeEach(() => {
      createComponent({ build });
    });

    it('forwards the build to the inline row', () => {
      expect(findInlineRow().props('build')).toEqual(build);
    });

    describe('when the inline row asks to retry the build', () => {
      beforeEach(() => {
        findInlineRow().vm.$emit('retry-build');
      });

      it('emits retry-build', () => {
        expect(wrapper.emitted('retry-build')).toHaveLength(1);
      });
    });

    describe('when the inline row asks to retry the implementation', () => {
      beforeEach(() => {
        findInlineRow().vm.$emit('retry-implementation');
      });

      it('emits retry-implementation', () => {
        expect(wrapper.emitted('retry-implementation')).toHaveLength(1);
      });
    });
  });

  describe.each([true, false])(
    'when isRetryingImplementation is %s',
    (isRetryingImplementation) => {
      it('forwards isRetryingImplementation to the inline row', () => {
        createComponent({ isRetryingImplementation });

        expect(findInlineRow().props('isRetryingImplementation')).toBe(isRetryingImplementation);
      });
    },
  );

  it.each`
    state                    | isRegenerateHidden
    ${BUILD_STATE.PENDING}   | ${true}
    ${BUILD_STATE.MERGED}    | ${true}
    ${BUILD_STATE.IN_REVIEW} | ${false}
  `(
    'passes isRegenerateHidden $isRegenerateHidden to the panel when the Build state is $state',
    ({ state, isRegenerateHidden }) => {
      createComponent({ build: { state, mergeRequests: [], sessionId: null } });

      expect(findPanel().props('isRegenerateHidden')).toBe(isRegenerateHidden);
    },
  );

  describe('Software Factory state', () => {
    const softwareFactoryHandlerFor = (softwareFactory) =>
      jest.fn().mockResolvedValue(buildSoftwareFactoryResponse({ softwareFactory }));

    const expectInSoftwareFactory = (isInSoftwareFactory) => {
      expect(findInlineRow().props('isInSoftwareFactory')).toBe(isInSoftwareFactory);
      expect(findPanel().props('isInSoftwareFactory')).toBe(isInSoftwareFactory);
    };

    describe('while the state loads', () => {
      beforeEach(() => {
        createComponent();
      });

      it('treats the work item as in the Software Factory', () => {
        expectInSoftwareFactory(true);
      });
    });

    describe.each`
      description                                   | softwareFactory                         | isInSoftwareFactory
      ${'the Software Factory is not available'}    | ${null}                                 | ${false}
      ${'the work item cannot be sent'}             | ${{ canSend: false, inFactory: false }} | ${false}
      ${'the work item can be sent'}                | ${{ canSend: true, inFactory: false }}  | ${false}
      ${'the work item is in the Software Factory'} | ${{ canSend: false, inFactory: true }}  | ${true}
    `('when $description', ({ softwareFactory, isInSoftwareFactory }) => {
      let softwareFactoryHandler;

      beforeEach(async () => {
        softwareFactoryHandler = softwareFactoryHandlerFor(softwareFactory);
        createComponent({ softwareFactoryHandler });
        await waitForPromises();
      });

      it('requests the state of the work item', () => {
        expect(softwareFactoryHandler).toHaveBeenCalledWith({ id: mockWorkItemId });
      });

      it(`passes isInSoftwareFactory ${isInSoftwareFactory}`, () => {
        expectInSoftwareFactory(isInSoftwareFactory);
      });
    });

    describe('when the state cannot be loaded', () => {
      beforeEach(async () => {
        createComponent({
          softwareFactoryHandler: jest.fn().mockRejectedValue(new Error('Gitaly error')),
        });
        await waitForPromises();
      });

      it('does not treat the work item as in the Software Factory', () => {
        expectInSoftwareFactory(false);
      });

      it('reports the error to Sentry', () => {
        expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error));
      });
    });

    describe('when the work item is sent from the header', () => {
      beforeEach(async () => {
        createComponent({
          softwareFactoryHandler: softwareFactoryHandlerFor({ canSend: true, inFactory: false }),
        });
        await waitForPromises();
        await apolloProvider.defaultClient.mutate({
          mutation: workItemSendToSoftwareFactoryMutation,
          variables: { input: { id: mockWorkItemId } },
        });
        // Apollo delivers a cache write to the other watching queries on a timer.
        jest.runOnlyPendingTimers();
        await nextTick();
      });

      it('treats the work item as in the Software Factory', () => {
        expectInSoftwareFactory(true);
      });
    });

    describe.each`
      description                               | props
      ${'the user cannot update the work item'} | ${{ canUpdate: false }}
      ${'the workplan cannot run'}              | ${{ canRunWorkplan: false }}
    `('when $description', ({ props }) => {
      let softwareFactoryHandler;

      beforeEach(async () => {
        softwareFactoryHandler = softwareFactoryHandlerFor({ canSend: false, inFactory: true });
        createComponent({ ...props, softwareFactoryHandler });
        await waitForPromises();
      });

      it('does not request the state', () => {
        expect(softwareFactoryHandler).not.toHaveBeenCalled();
      });
    });
  });

  describe.each([true, false])('when canRunWorkplan is %s', (canRunWorkplan) => {
    beforeEach(() => {
      createComponent({ canRunWorkplan });
    });

    it('forwards canRunWorkplan to the inline row and the panel', () => {
      expect(findInlineRow().props('canRunWorkplan')).toBe(canRunWorkplan);
      expect(findPanel().props('canRunWorkplan')).toBe(canRunWorkplan);
    });
  });

  it.each`
    source          | findSource
    ${'inline row'} | ${() => findInlineRow()}
    ${'panel'}      | ${() => findPanel()}
  `('when the $source starts an implementation, emits implementation-started', ({ findSource }) => {
    createComponent();

    findSource().vm.$emit('implementation-started');

    expect(wrapper.emitted('implementation-started')).toHaveLength(1);
  });

  describe('panel wiring', () => {
    describe('when the content request fails', () => {
      beforeEach(async () => {
        createComponent({
          content: 'Saved plan',
          isPanelOpen: true,
          contentHandler: jest
            .fn()
            .mockRejectedValueOnce(new Error('Network error'))
            .mockImplementation((variables) =>
              Promise.resolve(buildContentResponse({ variables })),
            ),
        });
        await waitForPromises();
      });

      it('keeps the panel in its error state after loading stops', () => {
        expect(findPanel().props()).toMatchObject({ hasContentError: true, isLoading: false });
      });

      it('clears the error and loads the saved plan on retry', async () => {
        findPanel().vm.$emit('retry');
        await waitForPromises();

        expect(contentQueryHandler).toHaveBeenCalledTimes(2);
        expect(findPanel().props()).toMatchObject({
          hasContentError: false,
          isLoading: false,
          savedContent: 'Saved plan',
        });
      });
    });

    describe('when the panel is open', () => {
      beforeEach(() => {
        createComponent({ isPanelOpen: true });
      });

      it('passes isPanelOpen down as the panel open prop', () => {
        expect(findPanel().props('open')).toBe(true);
      });
    });

    describe('when a saved plan exists and the panel is open', () => {
      beforeEach(async () => {
        createComponent({ content: 'saved plan', isPanelOpen: true });
        await waitForPromises();
      });

      it('queries the content', () => {
        expect(contentQueryHandler).toHaveBeenCalledTimes(1);
        expect(contentQueryHandler).toHaveBeenCalledWith({ id: mockWorkItemId });
      });

      it('passes the queried content as savedContent', () => {
        expect(findPanel().props('savedContent')).toBe('saved plan');
      });

      it('passes the queried contentHtml as savedContentHtml', () => {
        expect(findPanel().props('savedContentHtml')).toBe(paragraphHtml('saved plan'));
      });

      describe('when the plan is removed elsewhere', () => {
        beforeEach(async () => {
          await pushWorkplan({ content: '' });
        });

        it('stops showing the removed plan', () => {
          expect(findPanel().props('savedContent')).toBe('');
          expect(findPanel().props('savedContentHtml')).toBe('');
        });
      });

      describe('when the panel is closed and reopened', () => {
        beforeEach(async () => {
          await wrapper.setProps({ isPanelOpen: false });
          await wrapper.setProps({ isPanelOpen: true });
          await waitForPromises();
        });

        it('reads the content from the cache', () => {
          expect(contentQueryHandler).toHaveBeenCalledTimes(1);
          expect(findPanel().props('savedContent')).toBe('saved plan');
        });
      });
    });

    describe('when the content is still loading', () => {
      beforeEach(async () => {
        createComponent({
          content: 'a plan',
          isPanelOpen: true,
          contentHandler: jest.fn().mockReturnValue(new Promise(() => {})),
        });
        await nextTick();
      });

      it('shows the panel as loading', () => {
        expect(findPanel().props('isLoading')).toBe(true);
      });
    });

    describe('when a saved plan exists and the panel is closed', () => {
      beforeEach(async () => {
        createComponent({ content: 'a plan' });
        await waitForPromises();
      });

      it('does not query the content', () => {
        expect(contentQueryHandler).not.toHaveBeenCalled();
      });

      it('passes hasContent=true to the inline row', () => {
        expect(findInlineRow().props('hasContent')).toBe(true);
      });
    });

    describe('when no plan exists and the panel is open', () => {
      beforeEach(async () => {
        createComponent({ content: '', isPanelOpen: true });
        await waitForPromises();
      });

      it('does not query the content', () => {
        expect(contentQueryHandler).not.toHaveBeenCalled();
      });
    });

    describe('when a run finishes', () => {
      const generating = { content: 'Old plan', generationStatus: 'GENERATING' };
      const finished = { content: 'Fresh plan', generationStatus: 'COMPLETED' };

      describe('while editing an existing plan', () => {
        beforeEach(async () => {
          createComponent({ content: 'Old plan', isPanelOpen: true });
          await waitForPromises();
          findPanel().vm.$emit('start-edit');
          findPanel().vm.$emit('draft-change', 'My draft');
          await nextTick();
          await pushWorkplan(generating);
          await pushWorkplan(finished);
          await waitForPromises();
        });

        it('keeps the editor visible without refreshing its content', () => {
          expect(contentQueryHandler).toHaveBeenCalledTimes(1);
          expect(findPanel().props()).toMatchObject({
            isEditing: true,
            isLoading: false,
            hasContentError: false,
            draftContent: 'My draft',
          });
        });

        it('refreshes the generated plan after canceling the edit', async () => {
          findPanel().vm.$emit('cancel-edit');
          await waitForPromises();

          expect(contentQueryHandler).toHaveBeenCalledTimes(2);
          expect(findPanel().props('savedContent')).toBe('Fresh plan');
        });

        it('does not refresh after saving the draft', async () => {
          findPanel().vm.$emit('save', 'My draft');
          await waitForPromises();

          expect(successMutationHandler).toHaveBeenCalled();
          expect(contentQueryHandler).toHaveBeenCalledTimes(1);
          expect(findPanel().props('isEditing')).toBe(false);
        });
      });

      describe('when refreshing the content fails', () => {
        beforeEach(async () => {
          createComponent({
            workplan: buildWorkplan(generating),
            isPanelOpen: true,
            contentHandler: jest
              .fn()
              .mockImplementationOnce((variables) =>
                Promise.resolve(buildContentResponse({ variables })),
              )
              .mockRejectedValueOnce(new Error('Network error'))
              .mockImplementation((variables) =>
                Promise.resolve(buildContentResponse({ variables })),
              ),
          });
          await waitForPromises();
          await pushWorkplan(finished);
          await waitForPromises();
        });

        it('shows an error without repeatedly requesting the content', () => {
          expect(contentQueryHandler).toHaveBeenCalledTimes(2);
          expect(findPanel().props()).toMatchObject({ hasContentError: true, isLoading: false });
        });

        it('loads the regenerated plan on retry', async () => {
          findPanel().vm.$emit('retry');
          await waitForPromises();

          expect(contentQueryHandler).toHaveBeenCalledTimes(3);
          expect(findPanel().props()).toMatchObject({
            hasContentError: false,
            savedContent: 'Fresh plan',
          });
        });
      });

      describe('during the initial content request', () => {
        let resolveContent;
        let oldResponse;

        beforeEach(async () => {
          createComponent({
            workplan: buildWorkplan(generating),
            isPanelOpen: true,
            contentHandler: jest
              .fn()
              .mockImplementationOnce((variables) => {
                oldResponse = buildContentResponse({ variables });
                return new Promise((resolve) => {
                  resolveContent = resolve;
                });
              })
              .mockImplementation((variables) =>
                Promise.resolve(buildContentResponse({ variables })),
              ),
          });
          await waitForPromises();
          await pushWorkplan(finished);
          resolveContent(oldResponse);
          await waitForPromises();
        });

        it('fetches again and displays the new plan', () => {
          expect(contentQueryHandler).toHaveBeenCalledTimes(2);
          expect(findPanel().props()).toMatchObject({
            savedContent: 'Fresh plan',
            isLoading: false,
          });
        });
      });

      describe('with the issuable cache', () => {
        beforeEach(async () => {
          createComponent({
            workplan: buildWorkplan(generating),
            isPanelOpen: true,
            cacheOptions: config.cacheConfig,
          });
          await waitForPromises();
          jest.requireActual('ee/work_items/graphql/cache_utils').writeAgentPlanToCache({
            cache: apolloProvider.defaultClient.cache,
            workItemId: mockWorkItemId,
            workItemIid: '1',
            content: 'Old plan',
            contentHtml: '<p>Old plan</p>',
          });
          await pushWorkplan(finished);
          await waitForPromises();
        });

        it('preserves metadata when refreshing the content', () => {
          expect(findPanel().props('savedContent')).toBe('Fresh plan');
          expectCacheHit(apolloProvider.defaultClient.cache, {
            query: workItemAgentPlanQuery,
            variables: { id: mockWorkItemId },
          });
        });
      });

      describe('while the panel is open', () => {
        beforeEach(async () => {
          createComponent({ workplan: buildWorkplan(generating), isPanelOpen: true });
          await waitForPromises();
          await pushWorkplan(finished);
        });

        it('shows the panel as loading instead of the outdated plan', () => {
          expect(findPanel().props('isLoading')).toBe(true);
        });

        it('refetches the content', async () => {
          await waitForPromises();

          expect(findPanel().props('isLoading')).toBe(false);
          expect(contentQueryHandler).toHaveBeenCalledTimes(2);
          expect(findPanel().props('savedContent')).toBe('Fresh plan');
        });
      });

      describe('while the panel is closed', () => {
        beforeEach(async () => {
          createComponent({ workplan: buildWorkplan(generating), isPanelOpen: true });
          await waitForPromises();
          await wrapper.setProps({ isPanelOpen: false });
          await pushWorkplan(finished);
          await waitForPromises();
        });

        it('does not query the content until the panel opens', async () => {
          expect(contentQueryHandler).toHaveBeenCalledTimes(1);

          await wrapper.setProps({ isPanelOpen: true });
          await waitForPromises();

          expect(contentQueryHandler).toHaveBeenCalledTimes(2);
          expect(findPanel().props('savedContent')).toBe('Fresh plan');
        });
      });
    });

    describe('when the parent provides the plan update time', () => {
      const updatedAt = '2026-01-02T12:00:00Z';

      beforeEach(() => {
        createComponent({ workplan: buildWorkplan({ content: 'plan', updatedAt }) });
      });

      it('passes the update time to the panel', () => {
        expect(findPanel().props('updatedAt')).toBe(updatedAt);
      });

      it('passes the update time to the inline row', () => {
        expect(findInlineRow().props('workplanUpdatedAt')).toBe(updatedAt);
      });
    });

    describe('when the parent provides no workplan', () => {
      beforeEach(() => {
        createComponent({ workplan: null });
      });

      it('passes a null update time to the panel', () => {
        expect(findPanel().props('updatedAt')).toBe(null);
      });
    });

    describe('cache write on save', () => {
      const lastCacheWrite = () => writeAgentPlanToCache.mock.calls.at(-1)[0];

      const save = async (options) => {
        createComponent(options);
        await findPanel().vm.$emit('save', 'new plan');
        await waitForPromises();
      };

      describe('when the plan has a readiness score', () => {
        const scoredMutationHandler = jest.fn().mockImplementation(async (variables) => {
          const response = await successMutationHandler(variables);
          response.data.workItemUpdate.workItem.features.agentPlan.readinessScore = 85;
          return response;
        });

        beforeEach(() =>
          save({
            workplan: buildWorkplan({
              content: 'old plan',
              readinessScore: 72,
              latestWorkflowId: LATEST_WORKFLOW_ID,
              openQuestionsCount: 3,
              questions: QUESTIONS,
            }),
            mutationHandler: scoredMutationHandler,
          }),
        );

        it('writes the new content and the saved readiness score', () => {
          expect(lastCacheWrite()).toMatchObject({
            latestWorkflowId: LATEST_WORKFLOW_ID,
            openQuestionsCount: 3,
            questions: QUESTIONS,
            workItemId: mockWorkItemId,
            workItemIid: '1',
            content: 'new plan',
            contentHtml: '<p>new plan</p>',
            aiPlanningEnabled: true,
            readinessScore: 85,
          });
        });
      });

      describe('when the save discards the existing score', () => {
        const discardedMutationHandler = jest.fn().mockImplementation(async (variables) => {
          const response = await successMutationHandler(variables);
          response.data.workItemUpdate.workItem.features.agentPlan.readinessScoreStatus =
            'NOT_EVALUATED';
          return response;
        });

        beforeEach(() =>
          save({
            workplan: buildWorkplan({
              content: 'old plan',
              readinessScore: 72,
              readinessScoreStatus: 'EVALUATED',
            }),
            mutationHandler: discardedMutationHandler,
          }),
        );

        it('writes the score and status the save returned', () => {
          expect(lastCacheWrite()).toMatchObject({
            readinessScore: null,
            readinessScoreStatus: 'NOT_EVALUATED',
          });
        });
      });

      describe('when the mutation returns the plan update time', () => {
        beforeEach(() => save({ workplan: buildWorkplan({ content: 'old plan' }) }));

        it('writes the returned update time', () => {
          expect(lastCacheWrite()).toMatchObject({ updatedAt: savedPlanUpdatedAt });
        });
      });
    });

    describe('when rendered with defaults', () => {
      beforeEach(() => {
        createComponent({ canUpdate: true });
      });

      it('forwards canUpdate to the panel', () => {
        expect(findPanel().props('canUpdate')).toBe(true);
      });
    });
  });

  describe('openPanel', () => {
    describe('when the inline row opens', () => {
      beforeEach(async () => {
        createComponent({ content: 'existing' });
        await findInlineRow().vm.$emit('open');
      });

      it('emits request-panel with the workplan key', () => {
        expect(wrapper.emitted('request-panel')).toEqual([['workplan']]);
      });
    });

    describe('when opening with no content and the user can update', () => {
      beforeEach(async () => {
        createComponent({ content: '', canUpdate: true });
        await findInlineRow().vm.$emit('open');
      });

      it('opens in view mode (empty state)', () => {
        expect(findPanel().props('isEditing')).toBe(false);
      });

      describe('when the panel empty state requests edit ("Create manually")', () => {
        beforeEach(async () => {
          await findPanel().vm.$emit('start-edit');
        });

        it('enters edit mode', () => {
          expect(findPanel().props('isEditing')).toBe(true);
        });

        it('tells the inline row the workplan is being edited', () => {
          expect(findInlineRow().props('isEditing')).toBe(true);
        });
      });
    });

    describe('when opening with existing content', () => {
      beforeEach(async () => {
        createComponent({ content: 'existing', canUpdate: true });
        await findInlineRow().vm.$emit('open');
      });

      it('stays in view mode', () => {
        expect(findPanel().props('isEditing')).toBe(false);
      });
    });

    describe('when the user cannot update', () => {
      beforeEach(async () => {
        createComponent({ content: '', canUpdate: false });
        await findInlineRow().vm.$emit('open');
      });

      it('stays in view mode', () => {
        expect(findPanel().props('isEditing')).toBe(false);
      });
    });

    describe('when a leftover draft exists', () => {
      beforeEach(async () => {
        getDraft.mockImplementation((key) => (key === planStorageKey ? 'half-typed' : null));
        createComponent({ content: 'existing', canUpdate: true });
        await findInlineRow().vm.$emit('open');
      });

      it('opens in view mode (View workplan must not force edit)', () => {
        expect(findPanel().props('isEditing')).toBe(false);
      });
    });

    describe('when the inline row re-emits open while already open (toggle)', () => {
      let updateHistorySpy;
      let originalSearch;

      beforeEach(async () => {
        originalSearch = window.location.search;
        setSearch('?show=workplan');
        updateHistorySpy = jest.spyOn(urlUtility, 'updateHistory').mockImplementation(() => {});
        createComponent({ content: 'existing', isPanelOpen: true });
        await findInlineRow().vm.$emit('open');
      });

      afterEach(() => {
        setSearch(originalSearch);
        updateHistorySpy.mockRestore();
      });

      it('closes the panel', () => {
        expect(wrapper.emitted('request-panel')).toEqual([[null]]);
      });

      it('strips the workplan params from the URL', () => {
        expect(updateHistorySpy).toHaveBeenCalledTimes(1);
        expect(updateHistorySpy.mock.calls[0][0].url).not.toMatch(/show=/);
      });
    });

    describe('when the inline row emits "create-manually"', () => {
      let trackEventSpy;

      beforeEach(async () => {
        ({ trackEventSpy } = bindInternalEventDocument());
        createComponent({ content: '', canUpdate: true });
        await findInlineRow().vm.$emit('create-manually');
      });

      it('opens the panel directly in edit mode', () => {
        expect(wrapper.emitted('request-panel')).toEqual([['workplan']]);
        expect(findPanel().props('isEditing')).toBe(true);
      });

      it('tracks Create manually from the inline row', () => {
        expect(trackEventSpy).toHaveBeenCalledTimes(1);
        expect(trackEventSpy).toHaveBeenCalledWith('click_work_item_workplan_create_manually', {
          property: 'inline_row',
        });
      });
    });

    describe('when the inline row emits "create-manually" after generation failed', () => {
      beforeEach(async () => {
        createComponent({
          workplan: buildWorkplan({ generationStatus: 'FAILED' }),
          canUpdate: true,
        });
        await findInlineRow().vm.$emit('create-manually');
      });

      it('opens the failed workplan directly in edit mode', () => {
        expect(wrapper.emitted('request-panel')).toEqual([['workplan']]);
        expect(findPanel().props('isEditing')).toBe(true);
      });

      it('closes without saving when editing is canceled', () => {
        findPanel().vm.$emit('cancel-edit');

        expect(wrapper.emitted('request-panel')).toEqual([['workplan'], [null]]);
        expect(successMutationHandler).not.toHaveBeenCalled();
        expect(findInlineRow().props('hasContent')).toBe(false);
      });
    });

    describe('when rendered inside a drawer', () => {
      let visitUrlSpy;

      beforeEach(() => {
        visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});
        createComponent({
          isInDrawer: true,
          workItemWebUrl: '/group/project/-/work_items/42',
        });
      });

      afterEach(() => {
        visitUrlSpy.mockRestore();
      });

      describe('when the inline row opens', () => {
        beforeEach(async () => {
          await findInlineRow().vm.$emit('open');
        });

        it('navigates to the full work-item page with ?show=workplan', () => {
          expect(visitUrlSpy).toHaveBeenCalledWith('/group/project/-/work_items/42?show=workplan');
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      });

      describe('when creating manually', () => {
        beforeEach(async () => {
          await findInlineRow().vm.$emit('create-manually');
        });

        it('navigates to the full page with the edit deep-link so the state survives the jump', () => {
          expect(visitUrlSpy).toHaveBeenCalledWith(
            '/group/project/-/work_items/42?show=workplan&workplan_state=edit',
          );
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      });
    });

    describe('when the drawer can open the work item page', () => {
      let openDetailPanelItemPage;
      let visitUrlSpy;

      beforeEach(() => {
        visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});
        openDetailPanelItemPage = jest.fn();
        createComponent({
          isInDrawer: true,
          workItemWebUrl: '/group/project/-/work_items/42',
          openDetailPanelItemPage,
        });
      });

      it.each`
        event                | query
        ${'open'}            | ${{ show: 'workplan' }}
        ${'create-manually'} | ${{ show: 'workplan', workplan_state: 'edit' }}
      `('asks the drawer to open the page with $query on $event', async ({ event, query }) => {
        await findInlineRow().vm.$emit(event);

        expect(openDetailPanelItemPage).toHaveBeenCalledWith(query);
        expect(visitUrlSpy).not.toHaveBeenCalled();
        expect(wrapper.emitted('request-panel')).toBeUndefined();
      });
    });
  });

  describe('Duo "Generate" path', () => {
    describe('when Duo generates a plan', () => {
      let updateHistorySpy;

      beforeEach(async () => {
        updateHistorySpy = jest.spyOn(urlUtility, 'updateHistory').mockImplementation(() => {});
        createComponent({ content: '', canUpdate: true });
        await waitForPromises();
      });

      afterEach(() => {
        updateHistorySpy.mockRestore();
      });

      describe('when the generated plan is saved', () => {
        beforeEach(async () => {
          pushWorkplanContent('generated plan');
          await waitForPromises();
        });

        it('leaves the panel closed and the URL untouched', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
          expect(updateHistorySpy).not.toHaveBeenCalled();
        });

        it('tells the inline row the plan now exists', () => {
          expect(findInlineRow().props('hasContent')).toBe(true);
        });
      });
    });
  });

  describe('closePanel', () => {
    describe('when the panel emits close', () => {
      let updateHistorySpy;
      let originalSearch;

      beforeEach(async () => {
        originalSearch = window.location.search;
        setSearch('?show=workplan&workplan_state=edit');
        updateHistorySpy = jest.spyOn(urlUtility, 'updateHistory').mockImplementation(() => {});
        createComponent({ isPanelOpen: true });
        await findPanel().vm.$emit('close');
      });

      afterEach(() => {
        setSearch(originalSearch);
        updateHistorySpy.mockRestore();
      });

      it('emits request-panel null', () => {
        expect(wrapper.emitted('request-panel')).toEqual([[null]]);
      });

      it('strips both workplan params from the URL', () => {
        expect(updateHistorySpy).toHaveBeenCalledTimes(1);
        expect(updateHistorySpy.mock.calls[0][0].url).not.toMatch(/show=/);
        expect(updateHistorySpy.mock.calls[0][0].url).not.toMatch(/workplan_state/);
      });

      it('resets editing so a later reopen starts in view mode', () => {
        expect(findPanel().props('isEditing')).toBe(false);
      });
    });
  });

  describe('URL sync', () => {
    let originalSearch;

    beforeEach(() => {
      originalSearch = window.location.search;
    });

    afterEach(() => {
      setSearch(originalSearch);
    });

    describe('on load', () => {
      describe('when ?show=workplan is present', () => {
        beforeEach(() => {
          setSearch('?show=workplan');
          createComponent({ isPanelOpen: false });
        });

        it('opens the panel', () => {
          expect(wrapper.emitted('request-panel')).toEqual([['workplan']]);
        });

        it('opens in view mode', () => {
          expect(findPanel().props('isEditing')).toBe(false);
        });
      });

      describe('when the edit deep-link is present', () => {
        beforeEach(() => {
          setSearch('?show=workplan&workplan_state=edit');
          createComponent({ isPanelOpen: false });
        });

        it('opens the panel directly in edit mode', () => {
          expect(wrapper.emitted('request-panel')).toEqual([['workplan']]);
          expect(findPanel().props('isEditing')).toBe(true);
        });
      });

      describe('when the param is absent', () => {
        beforeEach(() => {
          setSearch('');
          createComponent({ isPanelOpen: false });
        });

        it('does not open the panel', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      });
    });

    describe('on popstate', () => {
      describe('when the param is (re)added and the panel is closed', () => {
        beforeEach(() => {
          setSearch('');
          createComponent({ isPanelOpen: false });

          setSearch('?show=workplan');
          triggerPopstate();
        });

        it('re-opens the panel', () => {
          expect(wrapper.emitted('request-panel')).toEqual([['workplan']]);
        });
      });

      describe('when the param is removed and the panel is open', () => {
        beforeEach(() => {
          setSearch('?show=workplan');
          createComponent({ isPanelOpen: true });

          setSearch('');
          triggerPopstate();
        });

        it('closes the panel', () => {
          expect(wrapper.emitted('request-panel')).toEqual([[null]]);
        });
      });

      describe('when the panel state already matches the URL', () => {
        beforeEach(() => {
          setSearch('?show=workplan');
          createComponent({ isPanelOpen: true });

          triggerPopstate();
        });

        it('does not re-emit', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      });

      describe('when rendered inside a drawer', () => {
        beforeEach(() => {
          setSearch('?show=workplan');
          createComponent({ isInDrawer: true, isPanelOpen: false });

          triggerPopstate();
        });

        it('ignores popstate', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      });

      describe('when the component has been destroyed', () => {
        beforeEach(() => {
          setSearch('');
          createComponent({ isPanelOpen: false });
          wrapper.destroy();

          setSearch('?show=workplan');
          triggerPopstate();
        });

        it('stops listening to popstate', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });
      });
    });
  });

  describe('while the parent reports the agent plan as loading', () => {
    beforeEach(() => {
      createComponent({ isLoading: true, workplan: null });
    });

    it('marks the inline row and panel as loading', () => {
      expect(findInlineRow().props('isLoading')).toBe(true);
      expect(findPanel().props('isLoading')).toBe(true);
    });

    it('reports no saved content until the plan arrives', () => {
      expect(findInlineRow().props('hasContent')).toBe(false);
    });
  });

  describe('handleSave', () => {
    describe('when the save succeeds', () => {
      beforeEach(() => {
        createComponent({ isPanelOpen: true });
      });

      describe('with fresh content', () => {
        beforeEach(async () => {
          await findPanel().vm.$emit('save', 'fresh plan');
          await waitForPromises();
        });

        it('sends the new content to the mutation', () => {
          expect(successMutationHandler).toHaveBeenCalledWith(
            expect.objectContaining({
              input: { id: mockWorkItemId, agentPlanWidget: { content: 'fresh plan' } },
            }),
          );
        });

        it('writes the content and contentHtml from the mutation response to the cache', () => {
          expect(writeAgentPlanToCache).toHaveBeenCalledWith(
            expect.objectContaining({
              content: 'fresh plan',
              contentHtml: paragraphHtml('fresh plan'),
            }),
          );
        });
      });

      describe('with persisted content', () => {
        beforeEach(async () => {
          await findPanel().vm.$emit('save', 'persisted');
          await waitForPromises();
        });

        it('clears the draft on successful save', () => {
          expect(clearDraft).toHaveBeenCalledWith(planStorageKey);
        });
      });
    });

    describe('when the save fails', () => {
      const failingHandler = jest
        .fn()
        .mockResolvedValue({ data: { workItemUpdate: { errors: ['boom'] } } });

      describe('with no saved content', () => {
        beforeEach(async () => {
          createComponent({ isPanelOpen: true, mutationHandler: failingHandler });
          await findPanel().vm.$emit('save', 'broken');
          await waitForPromises();
        });

        it('surfaces a mutation error via createAlert and Sentry', () => {
          expect(createAlert).toHaveBeenCalled();
        });
      });

      describe('and content was already saved', () => {
        const typedFailingHandler = jest.fn().mockResolvedValue({
          data: { workItemUpdate: { __typename: 'WorkItemUpdatePayload', errors: ['boom'] } },
        });

        beforeEach(async () => {
          createComponent({
            content: 'saved plan',
            isPanelOpen: true,
            mutationHandler: typedFailingHandler,
          });
          await waitForPromises();

          await findPanel().vm.$emit('save', 'unsaved edit');
          await waitForPromises();
        });

        it('does not write the attempted content to the cache', () => {
          expect(findPanel().props('savedContent')).toBe('saved plan');
          expect(findPanel().props('savedContentHtml')).toBe(paragraphHtml('saved plan'));
        });
      });
    });
  });

  describe('handleDelete', () => {
    describe('when confirmed', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValueOnce(true);
        createComponent({ content: 'old plan', isPanelOpen: true });
        await findPanel().vm.$emit('delete');
        await waitForPromises();
      });

      it('clears the saved plan via the mutation', () => {
        expect(successMutationHandler).toHaveBeenCalledWith(
          expect.objectContaining({
            input: { id: mockWorkItemId, agentPlanWidget: { content: '' } },
          }),
        );
      });

      it('clears the draft', () => {
        expect(clearDraft).toHaveBeenCalledWith(planStorageKey);
      });
    });

    describe('when the confirm modal is dismissed', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValueOnce(false);
        createComponent({ content: 'old plan', isPanelOpen: true });
        await findPanel().vm.$emit('delete');
        await waitForPromises();
      });

      it('aborts', () => {
        expect(successMutationHandler).not.toHaveBeenCalled();
      });
    });
  });

  describe('handleDraftChange', () => {
    describe('when the panel emits a value', () => {
      beforeEach(async () => {
        createComponent({ isPanelOpen: true });
        await findPanel().vm.$emit('draft-change', 'half-typed plan');
      });

      it('persists the draft to storage on every keystroke', () => {
        expect(updateDraft).toHaveBeenCalledWith(planStorageKey, 'half-typed plan');
      });
    });

    describe('when the panel emits an empty value', () => {
      beforeEach(async () => {
        createComponent({ isPanelOpen: true });
        await findPanel().vm.$emit('draft-change', '');
      });

      it('clears the draft', () => {
        expect(clearDraft).toHaveBeenCalledWith(planStorageKey);
      });
    });
  });

  describe('Generate MR with Duo wiring', () => {
    describe('when remote flows are disabled', () => {
      beforeEach(async () => {
        createComponent({
          duoRemoteFlowsAvailability: false,
          content: 'A plan',
          isPanelOpen: true,
        });
        await waitForPromises();
      });

      it('keeps the saved workplan available in the row and panel', () => {
        expect(findInlineRow().props('hasContent')).toBe(true);
        expect(findPanel().props('savedContent')).toBe('A plan');
      });
    });

    describe('when no plan exists', () => {
      beforeEach(() => {
        createComponent({ duoRemoteFlowsAvailability: true, content: '' });
      });

      it('passes hasContent=false', () => {
        expect(findInlineRow().props('hasContent')).toBe(false);
      });
    });

    describe('when remote flows are enabled', () => {
      beforeEach(() => {
        createComponent({ duoRemoteFlowsAvailability: true, content: 'A plan' });
      });

      it('forwards the work-item identifiers the MR button needs', () => {
        expect(findInlineRow().props()).toMatchObject({
          projectPath: 'group/project',
          workItemIid: '1',
          workItemType: 'Epic',
          workItemWebUrl: mockWorkItemWebUrl,
        });
      });

      it('forwards the work-item identifiers to the panel', () => {
        expect(findPanel().props()).toMatchObject({
          workItemIid: '1',
          workItemType: 'Epic',
          workItemWebUrl: mockWorkItemWebUrl,
        });
      });
    });
  });

  describe('async generation status', () => {
    it('forwards the status, reporting the refinement phase until the flow pauses', () => {
      createComponent({ workplan: buildWorkplan({ generationStatus: 'GENERATING' }) });

      expect(findInlineRow().props('generation')).toMatchObject({
        status: 'GENERATING',
        hasAwaitedInput: false,
      });
    });

    it('forwards the latest workplan session', () => {
      createComponent({
        workplan: buildWorkplan({
          generationStatus: 'GENERATING',
          latestWorkflowId: LATEST_WORKFLOW_ID,
        }),
      });

      expect(findInlineRow().props('generation').latestWorkflowId).toBe(LATEST_WORKFLOW_ID);
    });

    it('forwards no session before the plan loads', () => {
      createComponent({ workplan: null });

      expect(findInlineRow().props('generation').latestWorkflowId).toBe(null);
    });

    it('remembers that the flow paused, so a later run is the plan-writing pass', async () => {
      createComponent({ workplan: buildWorkplan({ generationStatus: 'GENERATING' }) });

      expect(findInlineRow().props('generation').hasAwaitedInput).toBe(false);

      await pushWorkplan({ generationStatus: 'NEEDS_INPUT' });
      await pushWorkplan({ generationStatus: 'GENERATING' });

      expect(findInlineRow().props('generation').hasAwaitedInput).toBe(true);
    });

    it('keeps the panel closed once a running flow lands its plan', async () => {
      createComponent({ workplan: buildWorkplan({ generationStatus: 'GENERATING' }) });

      expect(wrapper.emitted('request-panel')).toBeUndefined();

      await pushWorkplan({ content: 'the plan', generationStatus: 'COMPLETED' });

      expect(wrapper.emitted('request-panel')).toBeUndefined();
      expect(findInlineRow().props('hasContent')).toBe(true);
    });
  });

  describe('starting a run from the widget', () => {
    const failedPlan = buildWorkplan({ generationStatus: 'FAILED' });

    describe.each`
      trigger        | findSource
      ${'the row'}   | ${() => findInlineRow()}
      ${'the panel'} | ${() => findPanel()}
    `('when $trigger asks to generate', ({ findSource }) => {
      let generateHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        createComponent({ generateHandler });

        findSource().vm.$emit('generate');
        await waitForPromises();
      });

      it('starts a run for the work item', () => {
        expect(generateHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
      });
    });

    describe('when retrying a run that failed', () => {
      let generateHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        createComponent({ workplan: failedPlan, generateHandler });

        findInlineRow().vm.$emit('retry');
        await waitForPromises();
      });

      it('starts a run for the work item', () => {
        expect(generateHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
      });

      it('asks the parent to re-read the plan, since it owns the query', () => {
        expect(wrapper.emitted('refetch-plan')).toHaveLength(1);
      });
    });

    describe('when resuming a run that is waiting on the user', () => {
      const pausedPlan = buildWorkplan({ generationStatus: 'NEEDS_INPUT' });
      let resumeHandler;

      beforeEach(async () => {
        resumeHandler = resumeHandlerFor();
        createComponent({ workplan: pausedPlan, resumeHandler });

        findInlineRow().vm.$emit('continue');
        await waitForPromises();
      });

      it('resumes the run for the work item', () => {
        expect(resumeHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
      });

      it('asks the parent to re-read the plan, since it owns the query', () => {
        expect(wrapper.emitted('refetch-plan')).toHaveLength(1);
      });

      it('alerts the service message verbatim when the resume is refused', async () => {
        createComponent({
          workplan: pausedPlan,
          resumeHandler: resumeHandlerFor({
            errors: ['Workplan generation is not awaiting input'],
          }),
        });

        findInlineRow().vm.$emit('continue');
        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith({
          message: 'Workplan generation is not awaiting input',
        });
      });

      it('alerts a generic message and captures the error when the mutation rejects', async () => {
        createComponent({
          workplan: pausedPlan,
          resumeHandler: jest.fn().mockRejectedValue(new Error('network error')),
        });

        findInlineRow().vm.$emit('continue');
        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong while resuming workplan generation.',
          captureError: true,
          error: expect.any(Error),
        });
      });
    });

    describe('once the mutation has returned', () => {
      const pausedPlan = buildWorkplan({ generationStatus: 'NEEDS_INPUT' });

      const resume = async () => {
        findInlineRow().vm.$emit('continue');
        await waitForPromises();
      };
      const actionInFlight = () => findPanel().props('isActionInFlight');

      // The run keeps reporting NEEDS_INPUT for seconds after the resume is accepted,
      // so releasing the action on the mutation alone re-offers Continue in that gap.
      it('keeps the action pending while the run still reports its old status', async () => {
        createComponent({ workplan: pausedPlan });

        await resume();

        expect(actionInFlight()).toBe(true);
        expect(wrapper.emitted('action-pending').at(-1)).toEqual([true]);
      });

      it('releases the action once the run reports a new status', async () => {
        createComponent({ workplan: pausedPlan });
        await resume();

        await pushWorkplan({ generationStatus: 'GENERATING' });

        expect(actionInFlight()).toBe(false);
        expect(wrapper.emitted('action-pending').at(-1)).toEqual([false]);
      });

      it('releases the action when the run never reports a new status', async () => {
        createComponent({ workplan: pausedPlan });
        await resume();

        jest.advanceTimersByTime(FLOW_ACTION_TIMEOUT_MS);
        await nextTick();

        expect(actionInFlight()).toBe(false);
      });

      // Without this, a watchdog armed by an earlier action outlives it and releases
      // whichever action happens to be pending when it finally fires.
      it('drops the watchdog once the run reports a new status', async () => {
        createComponent({ workplan: pausedPlan });
        await resume();
        await pushWorkplan({ generationStatus: 'GENERATING' });

        findInlineRow().vm.$emit('continue');
        await waitForPromises();
        jest.advanceTimersByTime(FLOW_ACTION_TIMEOUT_MS - 1);
        await nextTick();

        expect(actionInFlight()).toBe(true);
      });

      it('drops the watchdog when the component is destroyed', async () => {
        const clearTimeoutSpy = jest.spyOn(global, 'clearTimeout');
        createComponent({ workplan: pausedPlan });
        await resume();
        // Only calls made while tearing down count, since arming clears too.
        clearTimeoutSpy.mockClear();

        wrapper.destroy();

        expect(clearTimeoutSpy).toHaveBeenCalled();
      });

      it('releases the action right away when the service refuses the resume', async () => {
        createComponent({
          workplan: pausedPlan,
          resumeHandler: resumeHandlerFor({ errors: ['Not awaiting input'] }),
        });

        await resume();

        expect(actionInFlight()).toBe(false);
      });

      it('releases the action right away when the mutation rejects', async () => {
        createComponent({
          workplan: pausedPlan,
          resumeHandler: jest.fn().mockRejectedValue(new Error('network error')),
        });

        await resume();

        expect(actionInFlight()).toBe(false);
      });
    });

    it('marks the action as in flight while the mutation runs', async () => {
      const actionInFlight = () => findPanel().props('isActionInFlight');
      createComponent({
        workplan: failedPlan,
        generateHandler: jest.fn().mockReturnValue(new Promise(() => {})),
      });

      expect(actionInFlight()).toBe(false);

      findInlineRow().vm.$emit('retry');
      await nextTick();

      expect(actionInFlight()).toBe(true);
    });

    describe('when the run cannot be started', () => {
      it('alerts the service message verbatim', async () => {
        createComponent({
          workplan: failedPlan,
          generateHandler: generateHandlerFor({
            errors: ['Async workplan generation is not enabled for this project'],
          }),
        });

        findInlineRow().vm.$emit('retry');
        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith({
          message: 'Async workplan generation is not enabled for this project',
        });
      });

      it('alerts a generic message and captures the error when the mutation rejects', async () => {
        createComponent({
          workplan: failedPlan,
          generateHandler: jest.fn().mockRejectedValue(new Error('network error')),
        });

        findInlineRow().vm.$emit('retry');
        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong while starting workplan generation.',
          captureError: true,
          error: expect.any(Error),
        });
      });
    });
  });

  describe('the Preparing... placeholder', () => {
    const isStarting = () => findInlineRow().props('generation').isStarting;
    const pausedPlan = buildWorkplan({ generationStatus: 'NEEDS_INPUT' });
    const failedPlan = buildWorkplan({ generationStatus: 'FAILED' });
    const hangingHandler = () => jest.fn().mockReturnValue(new Promise(() => {}));

    beforeEach(() => {
      jest.useFakeTimers();
    });

    afterEach(() => {
      jest.useRealTimers();
    });

    describe('before any action', () => {
      beforeEach(() => {
        createComponent({ workplan: pausedPlan });
      });

      it('is not shown', () => {
        expect(isStarting()).toBe(false);
      });
    });

    describe.each`
      action         | event         | workplan      | handlerKey
      ${'Generate'}  | ${'generate'} | ${undefined}  | ${'generateHandler'}
      ${'Try again'} | ${'retry'}    | ${failedPlan} | ${'generateHandler'}
      ${'Continue'}  | ${'continue'} | ${pausedPlan} | ${'resumeHandler'}
    `('on $action', ({ event, workplan, handlerKey }) => {
      beforeEach(async () => {
        createComponent({ ...(workplan && { workplan }), [handlerKey]: hangingHandler() });
        findInlineRow().vm.$emit(event);
        await nextTick();
      });

      it('is shown at once', () => {
        expect(isStarting()).toBe(true);
      });
    });

    describe('on Regenerate from the panel', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValue(true);
        createComponent({ content: 'A plan', generateHandler: hangingHandler() });
        findPanel().vm.$emit('regenerate');
        await nextTick();
      });

      it('is shown at once', () => {
        expect(isStarting()).toBe(true);
      });
    });

    describe('while the resume is in flight', () => {
      beforeEach(async () => {
        createComponent({ workplan: pausedPlan, resumeHandler: hangingHandler() });
        findInlineRow().vm.$emit('continue');
        await nextTick();
      });

      it('keeps the run reported as active, so polling continues', () => {
        expect(wrapper.emitted('run-active').at(-1)).toEqual([true]);
      });
    });

    describe('after the resume is accepted', () => {
      beforeEach(async () => {
        createComponent({ workplan: pausedPlan });
        findInlineRow().vm.$emit('continue');
        await waitForPromises();
      });

      describe('when the run re-reports the same status', () => {
        beforeEach(async () => {
          await pushWorkplan({ generationStatus: 'NEEDS_INPUT' });
        });

        it('stays', () => {
          expect(isStarting()).toBe(true);
        });
      });

      describe('when the status changes', () => {
        beforeEach(async () => {
          await pushWorkplan({ generationStatus: 'GENERATING' });
        });

        it('clears', () => {
          expect(isStarting()).toBe(false);
        });
      });

      describe('when the status never changes', () => {
        beforeEach(async () => {
          jest.advanceTimersByTime(FLOW_ACTION_TIMEOUT_MS);
          await nextTick();
        });

        it('clears on the watchdog', () => {
          expect(isStarting()).toBe(false);
        });
      });
    });

    describe('when Try again is still in flight at the terminal confirm', () => {
      beforeEach(async () => {
        createComponent({ workplan: failedPlan, generateHandler: hangingHandler() });
        findInlineRow().vm.$emit('retry');
        await nextTick();
        jest.advanceTimersByTime(TERMINAL_STATUS_CONFIRM_MS);
        await nextTick();
      });

      it('stays', () => {
        expect(isStarting()).toBe(true);
      });

      it('keeps the run reported as active, so polling continues', () => {
        expect(wrapper.emitted('run-active').at(-1)).toEqual([true]);
      });

      describe('when the watchdog fires', () => {
        beforeEach(async () => {
          jest.advanceTimersByTime(FLOW_ACTION_TIMEOUT_MS);
          await nextTick();
        });

        it('clears', () => {
          expect(isStarting()).toBe(false);
        });

        it('reports the run as no longer active', () => {
          expect(wrapper.emitted('run-active').at(-1)).toEqual([false]);
        });
      });
    });

    describe('when the service refuses the action', () => {
      beforeEach(async () => {
        createComponent({
          workplan: pausedPlan,
          resumeHandler: resumeHandlerFor({ errors: ['Not awaiting input'] }),
        });
        findInlineRow().vm.$emit('continue');
        await waitForPromises();
      });

      it('clears', () => {
        expect(isStarting()).toBe(false);
      });
    });

    describe('when the mutation rejects', () => {
      beforeEach(async () => {
        createComponent({
          workplan: failedPlan,
          generateHandler: jest.fn().mockRejectedValue(new Error('network error')),
        });
        findInlineRow().vm.$emit('retry');
        await waitForPromises();
      });

      it('clears', () => {
        expect(isStarting()).toBe(false);
      });
    });

    describe('when the first read after the request already has the written plan', () => {
      beforeEach(async () => {
        createComponent({ workplan: buildWorkplan({ generationStatus: 'NOT_STARTED' }) });
        findInlineRow().vm.$emit('generate');
        await waitForPromises();
        await pushWorkplan({
          content: 'the plan',
          generationStatus: 'GENERATING',
          readinessScoreStatus: 'EVALUATING',
        });
      });

      it('clears', () => {
        expect(isStarting()).toBe(false);
      });
    });

    describe('without a request from the Plan button', () => {
      let generateHandler;

      beforeEach(async () => {
        generateHandler = generateHandlerFor();
        createComponent({ generateHandler });
        await waitForPromises();
      });

      it('does not start a run', () => {
        expect(generateHandler).not.toHaveBeenCalled();
      });

      it('is not shown', () => {
        expect(isStarting()).toBe(false);
      });
    });

    describe('when mounted after the Plan button enabled planning', () => {
      let generateHandler;

      const mountWithRequest = async (handler, { availabilityHandler } = {}) => {
        requestWorkplanStart(mockWorkItemId);
        generateHandler = handler;
        createComponent({ workplan: null, generateHandler, availabilityHandler });
        await waitForPromises();
      };

      describe('while the availability query is loading', () => {
        beforeEach(async () => {
          await mountWithRequest(generateHandlerFor(), {
            availabilityHandler: jest.fn().mockReturnValue(new Promise(() => {})),
          });
        });

        it('still starts the run', () => {
          expect(generateHandler).toHaveBeenCalledTimes(1);
          expect(generateHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
        });
      });

      describe('while the run is starting', () => {
        beforeEach(async () => {
          await mountWithRequest(hangingHandler());
        });

        it('is shown', () => {
          expect(isStarting()).toBe(true);
        });

        it('starts one run for the work item', () => {
          expect(generateHandler).toHaveBeenCalledTimes(1);
          expect(generateHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
        });
      });

      describe('once the run is started', () => {
        beforeEach(async () => {
          await mountWithRequest(generateHandlerFor());
        });

        describe('when remounted', () => {
          beforeEach(async () => {
            wrapper.destroy();
            createComponent({ workplan: null, generateHandler });
            await waitForPromises();
          });

          it('does not start a second run', () => {
            expect(generateHandler).toHaveBeenCalledTimes(1);
          });
        });

        describe('when the first read is NOT_STARTED', () => {
          beforeEach(async () => {
            await pushWorkplan({ generationStatus: 'NOT_STARTED' });
          });

          it('stays', () => {
            expect(isStarting()).toBe(true);
          });

          describe('when the run then reports itself', () => {
            beforeEach(async () => {
              await pushWorkplan({ generationStatus: 'GENERATING' });
            });

            it('clears', () => {
              expect(isStarting()).toBe(false);
            });
          });
        });

        describe('when the first read is already generating', () => {
          beforeEach(async () => {
            await pushWorkplan({ generationStatus: 'GENERATING' });
          });

          it('clears', () => {
            expect(isStarting()).toBe(false);
          });
        });
      });
    });
  });

  describe('while Generate is pending beyond terminal confirmation', () => {
    let generateHandler;

    beforeEach(async () => {
      jest.useFakeTimers();
      generateHandler = jest.fn().mockReturnValue(new Promise(() => {}));
      createComponent({
        workplan: buildWorkplan({ generationStatus: 'NOT_STARTED' }),
        generateHandler,
        stubs: { WorkplanInlineRow },
      });
      await waitForPromises();
      wrapper.findComponentByTestId('inline-generate-button').vm.$emit('click');
      await waitForPromises();
      jest.advanceTimersByTime(TERMINAL_STATUS_CONFIRM_MS);
      await nextTick();
    });

    afterEach(() => {
      jest.useRealTimers();
    });

    it('keeps Preparing visible and Generate hidden', () => {
      expect(findInlineRow().text()).toContain('Preparing...');
      expect(wrapper.findByTestId('inline-generate-button').exists()).toBe(false);
    });

    it('ignores another action from either surface', async () => {
      findInlineRow().vm.$emit('generate');
      findPanel().vm.$emit('generate');
      await waitForPromises();

      expect(generateHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe('opening workplan sessions', () => {
    let emitSpy;

    const triggerWorkplanAction = async (event, findSource = findInlineRow) => {
      findSource().vm.$emit(event);
      await waitForPromises();
    };

    const buildFailedGenerationHandler = ({ errors = [] } = {}) => {
      const response = buildWorkplanFlowMutationResponse('workItemGenerateWorkplan', { errors });
      response.data.workItemGenerateWorkplan.workflow = null;
      return jest.fn().mockResolvedValue(response);
    };

    beforeEach(() => {
      confirmAction.mockResolvedValue(true);
      emitSpy = jest.spyOn(eventHub, '$emit');
    });

    afterEach(() => {
      emitSpy.mockRestore();
    });

    it.each([
      ['inline generate', 'generate', findInlineRow],
      ['panel generate', 'generate', findPanel],
      ['try again', 'retry', findInlineRow],
      ['regenerate', 'regenerate', findPanel],
    ])('opens the returned session after %s', async (name, event, findSource) => {
      createComponent();
      await triggerWorkplanAction(event, findSource);

      expect(emitSpy).toHaveBeenCalledWith(SHOW_SESSION, { id: 7 });
    });

    it('opens the session returned by each successive generation', async () => {
      const secondResponse = buildWorkplanFlowMutationResponse('workItemGenerateWorkplan');
      secondResponse.data.workItemGenerateWorkplan.workflow.id =
        'gid://gitlab/Ai::DuoWorkflows::Workflow/8';
      const generateHandler = generateHandlerFor().mockResolvedValueOnce(secondResponse);
      createComponent({ generateHandler });

      await triggerWorkplanAction('generate');
      expect(emitSpy).toHaveBeenCalledWith(SHOW_SESSION, { id: 8 });

      await pushWorkplan({ generationStatus: 'GENERATING' });
      await pushWorkplan({ generationStatus: 'FAILED' });

      emitSpy.mockClear();
      await triggerWorkplanAction('generate');
      expect(emitSpy).toHaveBeenCalledWith(SHOW_SESSION, { id: 7 });
    });

    describe('when Continue is clicked on a freshly loaded paused workplan', () => {
      let resolveResume;
      let response;

      beforeEach(() => {
        response = buildWorkplanFlowMutationResponse('workItemResumeWorkplan');
        response.data.workItemResumeWorkplan.workflow.id =
          'gid://gitlab/Ai::DuoWorkflows::Workflow/42';
        createComponent({
          workplan: buildWorkplan({ generationStatus: 'NEEDS_INPUT' }),
          resumeHandler: jest.fn().mockReturnValue(
            new Promise((resolve) => {
              resolveResume = resolve;
            }),
          ),
        });
      });

      it('opens the returned session only after Continue succeeds', async () => {
        await triggerWorkplanAction('continue');

        expect(emitSpy).not.toHaveBeenCalledWith(SHOW_SESSION, expect.anything());

        resolveResume(response);
        await waitForPromises();

        expect(emitSpy).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
      });
    });

    describe.each(['service error', 'network error', 'missing workflow'])(
      'when Continue returns a %s',
      (failure) => {
        beforeEach(() => {
          const response = buildWorkplanFlowMutationResponse('workItemResumeWorkplan', {
            errors: failure === 'service error' ? ['Cannot resume'] : [],
          });
          if (failure === 'missing workflow') {
            response.data.workItemResumeWorkplan.workflow = null;
          }
          const resumeHandler =
            failure === 'network error'
              ? jest.fn().mockRejectedValue(new Error('network error'))
              : jest.fn().mockResolvedValue(response);
          createComponent({
            workplan: buildWorkplan({ generationStatus: 'NEEDS_INPUT' }),
            resumeHandler,
          });
        });

        it('does not open a session', async () => {
          await triggerWorkplanAction('continue');

          expect(emitSpy).not.toHaveBeenCalledWith(SHOW_SESSION, expect.anything());
        });
      },
    );

    it.each([
      ['service', () => buildFailedGenerationHandler({ errors: ['Cannot start'] })],
      ['network', () => jest.fn().mockRejectedValue(new Error('network error'))],
      ['missing workflow', () => buildFailedGenerationHandler()],
    ])('does not open a session after %s failure', async (failure, buildHandler) => {
      createComponent({ generateHandler: buildHandler() });
      await triggerWorkplanAction('retry');

      expect(emitSpy).not.toHaveBeenCalledWith(SHOW_SESSION, expect.anything());
    });
  });

  describe('refetching the agent sessions list', () => {
    let emitSpy;

    beforeEach(() => {
      emitSpy = jest.spyOn(eventHub, '$emit');
    });

    afterEach(() => {
      emitSpy.mockRestore();
    });

    describe('when a run starts successfully', () => {
      beforeEach(async () => {
        createComponent({ generateHandler: generateHandlerFor() });

        findInlineRow().vm.$emit('generate');
        await waitForPromises();
      });

      it('signals that the sessions list is stale', () => {
        expect(emitSpy).toHaveBeenCalledWith(REFETCH_SESSIONS);
      });
    });

    describe('when the run cannot be started', () => {
      beforeEach(async () => {
        createComponent({
          generateHandler: generateHandlerFor({ errors: ['nope'] }),
        });

        findInlineRow().vm.$emit('generate');
        await waitForPromises();
      });

      it('does not signal that the sessions list is stale', () => {
        expect(emitSpy).not.toHaveBeenCalledWith(REFETCH_SESSIONS);
      });
    });
  });

  describe('when the running flow has written its plan', () => {
    const evaluating = {
      content: 'A fresh plan',
      generationStatus: 'GENERATING',
      readinessScoreStatus: 'EVALUATING',
    };
    const scored = {
      content: 'A fresh plan',
      generationStatus: 'COMPLETED',
      readinessScore: 80,
      readinessScoreStatus: 'EVALUATED',
    };

    const expectRunActive = (active) => {
      expect(findInlineRow().props('generation').isRunning).toBe(active);
      expect(findPanel().props('isFlowActive')).toBe(active);
      expect(wrapper.emitted('run-active').at(-1)).toEqual([active]);
    };

    beforeEach(() => {
      jest.useFakeTimers();
      confirmAction.mockResolvedValue(true);
    });

    afterEach(() => {
      jest.useRealTimers();
    });

    describe('on page load', () => {
      beforeEach(() => {
        createComponent({ workplan: buildWorkplan(evaluating), stubs: { WorkplanInlineRow } });
      });

      it('reports the run as finished while the plan is scored', () => {
        expectRunActive(false);
      });

      it('shows the plan as ready to implement', () => {
        expect(findInlineRow().text()).toContain('Ready for review');
        expect(findInlineRow().text()).not.toContain('Generating workplan...');
        expect(wrapper.findByTestId('generate-mr-with-duo').exists()).toBe(true);
      });
    });

    describe('during a first run', () => {
      beforeEach(async () => {
        createComponent({ workplan: buildWorkplan({ generationStatus: 'NOT_STARTED' }) });
        findInlineRow().vm.$emit('generate');
        await waitForPromises();
        await pushWorkplan({ generationStatus: 'GENERATING' });
      });

      it('reports the run as active until the plan is written', () => {
        expectRunActive(true);
      });

      it('reports the run as finished once the plan is written', async () => {
        await pushWorkplan(evaluating);

        expectRunActive(false);
      });

      it('stays finished once the score arrives', async () => {
        await pushWorkplan(evaluating);
        const emitsBeforeScore = wrapper.emitted('run-active').length;

        await pushWorkplan(scored);
        jest.advanceTimersByTime(TERMINAL_STATUS_CONFIRM_MS);
        await nextTick();

        expect(wrapper.emitted('run-active').slice(emitsBeforeScore)).not.toContainEqual([true]);
        expectRunActive(false);
      });
    });

    describe('during a regenerate', () => {
      beforeEach(async () => {
        createComponent({
          workplan: buildWorkplan({
            content: 'Old plan',
            generationStatus: 'COMPLETED',
            readinessScore: 70,
            readinessScoreStatus: 'EVALUATED',
          }),
        });
        findPanel().vm.$emit('regenerate');
        await waitForPromises();
        await pushWorkplan({
          content: 'Old plan',
          generationStatus: 'GENERATING',
          readinessScore: 70,
          readinessScoreStatus: 'EVALUATED',
        });
      });

      it('reports the run as active until the new plan is written', () => {
        expectRunActive(true);
      });

      it('reports the run as finished once the new plan is written', async () => {
        await pushWorkplan(evaluating);

        expectRunActive(false);
      });
    });

    describe('when another run is started', () => {
      it('ignores the previous run status while the action is in flight', async () => {
        createComponent({
          workplan: buildWorkplan(evaluating),
          generateHandler: jest.fn().mockReturnValue(new Promise(() => {})),
        });

        findPanel().vm.$emit('regenerate');
        await waitForPromises();

        expectRunActive(true);
      });
    });
  });

  describe.each`
    generationStatus
    ${'GENERATING'}
    ${'NEEDS_INPUT'}
  `('when the page loads while a regenerate is $generationStatus', ({ generationStatus }) => {
    // The parent's query has not resolved on mount, so the saved plan arrives as a change.
    beforeEach(async () => {
      createComponent({ workplan: null });
      await pushWorkplan({ content: 'Old plan', generationStatus });
    });

    it('reports the run as active', () => {
      expect(findInlineRow().props('generation').isRunning).toBe(true);
      expect(findPanel().props('isFlowActive')).toBe(true);
      expect(wrapper.emitted('run-active').at(-1)).toEqual([true]);
    });

    it('keeps reporting the run as active when the new plan lands', async () => {
      await pushWorkplan({ content: 'Fresh plan', generationStatus });

      expect(findInlineRow().props('generation').isRunning).toBe(true);
    });

    it('reports the run as finished once the status settles', async () => {
      await pushWorkplan({ content: 'Fresh plan', generationStatus: 'COMPLETED' });

      expect(findInlineRow().props('generation').isRunning).toBe(false);
      expect(wrapper.emitted('run-active').at(-1)).toEqual([false]);
    });
  });

  describe('the panel across a regenerate', () => {
    const generating = buildWorkplan({ content: 'Old plan', generationStatus: 'GENERATING' });

    beforeEach(() => {
      confirmAction.mockResolvedValue(true);
    });

    it('closes, rather than sitting empty for the length of the run', async () => {
      createComponent({
        content: 'Old plan',
        isPanelOpen: true,
      });

      findPanel().vm.$emit('regenerate');
      await waitForPromises();

      expect(wrapper.emitted('request-panel').at(-1)).toEqual([null]);
    });

    it('stays closed once the new plan lands', async () => {
      createComponent({
        workplan: generating,
        isPanelOpen: true,
      });
      findPanel().vm.$emit('regenerate');
      await waitForPromises();
      await wrapper.setProps({ isPanelOpen: false });

      await pushWorkplan({ content: 'Fresh plan', generationStatus: 'GENERATING' });

      expect(wrapper.emitted('request-panel')).toEqual([[null]]);
    });
  });

  describe('when a run momentarily reads as finished', () => {
    const generating = buildWorkplan({ content: 'Old plan', generationStatus: 'GENERATING' });
    const settled = { content: 'Old plan', generationStatus: 'COMPLETED' };
    const settledPlan = buildWorkplan(settled);

    beforeEach(() => {
      confirmAction.mockResolvedValue(true);
      jest.useFakeTimers();
    });

    afterEach(() => {
      jest.useRealTimers();
    });

    describe('with the inline row rendered during terminal confirmation', () => {
      beforeEach(async () => {
        createComponent({ workplan: generating, stubs: { WorkplanInlineRow } });
        findPanel().vm.$emit('regenerate');
        await waitForPromises();
        await pushWorkplan(settled);
      });

      it('shows Preparing until the terminal status is confirmed', async () => {
        expect(findInlineRow().text()).toContain('Preparing...');

        jest.advanceTimersByTime(TERMINAL_STATUS_CONFIRM_MS);
        await nextTick();

        expect(findInlineRow().text()).toContain('Ready for review');
        expect(findInlineRow().text()).not.toContain('Preparing...');
      });
    });

    // A stale read must not end the run, or it stops the polling that would correct it.
    it('keeps reporting the run as active', async () => {
      createComponent({ workplan: generating });
      findPanel().vm.$emit('regenerate');
      await waitForPromises();

      expect(wrapper.emitted('run-active').at(-1)).toEqual([true]);

      await pushWorkplan(settled);

      expect(wrapper.emitted('run-active').at(-1)).toEqual([true]);
    });

    it('stops expecting a run once the action is released and the status never moved', async () => {
      createComponent({ workplan: settledPlan });
      findPanel().vm.$emit('regenerate');
      await waitForPromises();

      expect(wrapper.emitted('run-active').at(-1)).toEqual([true]);

      jest.advanceTimersByTime(FLOW_ACTION_TIMEOUT_MS + TERMINAL_STATUS_CONFIRM_MS);
      await nextTick();

      expect(wrapper.emitted('run-active').at(-1)).toEqual([false]);
    });

    it('accepts the terminal status once a later read still agrees', async () => {
      createComponent({ workplan: generating });
      findPanel().vm.$emit('regenerate');
      await waitForPromises();
      await pushWorkplan(settled);

      jest.advanceTimersByTime(TERMINAL_STATUS_CONFIRM_MS);
      await nextTick();

      expect(wrapper.emitted('run-active').at(-1)).toEqual([false]);
    });
  });

  describe('regenerating an existing workplan', () => {
    const savedPlanContent = 'An existing plan';
    let generateHandler;

    describe.each`
      surface         | findSource       | menuTestId
      ${'inline row'} | ${findInlineRow} | ${'view-workplan-dropdown'}
      ${'panel'}      | ${findPanel}     | ${'panel-edit-more-actions'}
    `('from the $surface', ({ findSource, menuTestId }) => {
      let focusedMenus;

      beforeEach(() => {
        generateHandler = generateHandlerFor();
        focusedMenus = [];
        createComponent({
          content: savedPlanContent,
          isPanelOpen: true,
          generateHandler,
          stubs: {
            WorkplanInlineRow,
            WorkplanPanel,
            MountingPortal: { template: '<div><slot /></div>' },
            DynamicPanel: { template: '<div><slot name="actions" /><slot /></div>' },
            GlDisclosureDropdown: stubComponent(GlDisclosureDropdown, {
              template: RENDER_ALL_SLOTS_TEMPLATE,
              methods: {
                focusToggle() {
                  focusedMenus.push(this.$attrs['data-testid']);
                },
              },
            }),
          },
        });
      });

      describe('when confirmed', () => {
        beforeEach(async () => {
          confirmAction.mockResolvedValueOnce(true);
          findSource().vm.$emit('regenerate');
          await waitForPromises();
        });

        it('asks for confirmation', () => {
          expect(confirmAction).toHaveBeenCalledWith(
            'This replaces the current workplan, including any edits. This action cannot be undone.',
            {
              title: 'Regenerate workplan',
              primaryBtnText: 'Regenerate',
            },
          );
        });

        it('starts a run for the work item', () => {
          expect(generateHandler).toHaveBeenCalledWith({ input: { id: mockWorkItemId } });
        });

        it('closes the panel', () => {
          expect(wrapper.emitted('request-panel').at(-1)).toEqual([null]);
        });
      });

      describe('when canceled', () => {
        beforeEach(async () => {
          confirmAction.mockResolvedValueOnce(false);
          findSource().vm.$emit('regenerate');
          await waitForPromises();
        });

        it('does not start a run', () => {
          expect(generateHandler).not.toHaveBeenCalled();
        });

        it('leaves the panel open', () => {
          expect(wrapper.emitted('request-panel')).toBeUndefined();
        });

        it('returns focus to the menu it was opened from', () => {
          expect(focusedMenus).toEqual([menuTestId]);
        });
      });
    });

    describe('when generation is not available', () => {
      it('does not ask for confirmation', async () => {
        createComponent({
          content: savedPlanContent,
          availabilityHandler: jest
            .fn()
            .mockResolvedValue(
              buildWorkplanFlowAvailabilityResponse({ remoteFlowsEnabled: false }),
            ),
        });
        await waitForPromises();
        findPanel().vm.$emit('regenerate');
        await waitForPromises();

        expect(confirmAction).not.toHaveBeenCalled();
      });
    });

    describe('when the Plan button requested the first generation', () => {
      it('generates without asking for confirmation', async () => {
        generateHandler = generateHandlerFor();
        requestWorkplanStart(mockWorkItemId);
        createComponent({ workplan: null, generateHandler });
        await waitForPromises();

        expect(generateHandler).toHaveBeenCalled();
        expect(confirmAction).not.toHaveBeenCalled();
      });
    });
  });
});
