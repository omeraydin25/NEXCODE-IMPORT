import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { isLoggedIn } from '~/lib/utils/common_utils';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { stubComponent } from 'helpers/stub_component';
import WorkItemDetailEE from 'ee/work_items/components/work_item_detail.vue';
import WorkItemDetailCE from '~/work_items/components/work_item_detail.vue';
import { WIDGET_TYPE_AI_SESSION, WIDGET_TYPE_WORKPLAN } from '~/work_items/constants';
import BaseLayout from '~/vue_shared/components/base_layout.vue';
import WorkItemTree from '~/work_items/components/work_item_links/work_item_tree.vue';
import DetailLayout from '~/vue_shared/components/detail_layout.vue';
import workItemByIidQuery from '~/work_items/graphql/work_item_by_iid.query.graphql';
import workItemUpdatedSubscription from '~/work_items/graphql/work_item_updated.subscription.graphql';
import workspacePermissionsQuery from '~/work_items/graphql/workspace_permissions.query.graphql';
import getAllowedWorkItemChildTypes from '~/work_items/graphql/work_item_allowed_children.query.graphql';
import DuoWorkItemToMrAction from 'ee_component/ai/shared/widgets/duo_work_item_to_mr_action.vue';
import WorkItemPlanCta from 'ee_component/work_items/components/work_item_plan_cta.vue';
import WorkItemSendToSoftwareFactory from 'ee_component/work_items/components/work_item_send_to_software_factory.vue';
import ImplementationWidget from 'ee/work_items/components/implementation_widget/implementation_widget.vue';
import WorkItemDecisionLog from 'ee/work_items/components/decision_log/work_item_decision_log.vue';
import WorkItemAgentSessions from 'ee/work_items/components/agent_sessions/index.vue';
import WorkItemSoftwareFactory from 'ee/work_items/components/software_factory/work_item_software_factory.vue';
import WorkplanStickyHeaderQuestions from 'ee/work_items/components/implementation_widget/workplan_sticky_header_questions.vue';
import WorkplanCreditsAlert from 'ee/work_items/components/workplan_credits_alert.vue';

import {
  buildAgentPlanWidgetMock,
  workItemByIidResponseFactory,
  workItemResponseFactory,
  mockProjectPermissionsQueryResponse,
  allowedChildrenTypesResponse,
} from 'ee_else_ce_jest/work_items/mock_data';

jest.mock('~/lib/utils/common_utils');

describe('EE WorkItemDetail component', () => {
  let wrapper;

  Vue.use(VueApollo);

  const workItemByIidQueryResponse = workItemByIidResponseFactory({
    canUpdate: true,
    canDelete: true,
  });
  const successHandler = jest.fn().mockResolvedValue(workItemByIidQueryResponse);
  const workItemUpdatedSubscriptionHandler = jest
    .fn()
    .mockResolvedValue({ data: { workItemUpdated: null } });
  const workspacePermissionsAllowedHandler = jest
    .fn()
    .mockResolvedValue(mockProjectPermissionsQueryResponse());
  const allowedChildrenTypesHandler = jest.fn().mockResolvedValue(allowedChildrenTypesResponse);
  const focusAlert = jest.fn();

  const createComponent = ({
    component = WorkItemDetailCE,
    workItemIid = '1',
    handler = successHandler,
    glFeatures = {},
    provide = {},
    workItem = {},
    activePanel = null,
    editMode = false,
    canUpdate = true,
    agentPlanWidget = null,
    isDetailPanel = false,
    onError = () => {},
    stubs = {},
  } = {}) => {
    wrapper = shallowMountExtended(component, {
      apolloProvider: createMockApollo([
        [workItemByIidQuery, handler],
        [workItemUpdatedSubscription, workItemUpdatedSubscriptionHandler],
        [getAllowedWorkItemChildTypes, allowedChildrenTypesHandler],
        [workspacePermissionsQuery, workspacePermissionsAllowedHandler],
      ]),
      isLoggedIn: isLoggedIn(),
      propsData: {
        workItemIid,
        workItemFullPath: 'group/project',
      },
      provide: {
        glFeatures: {
          ...glFeatures,
        },
        duoRemoteFlowsAvailability: true,
        hasSubepicsFeature: true,
        hasLinkedItemsEpicsFeature: true,
        fullPath: 'group/project',
        groupPath: 'group',
        reportAbusePath: '/report/abuse/path',
        isGroup: true,
        workItemTypesConfiguration: [
          { id: 'gid://gitlab/WorkItems::Type/1', name: 'Issue', isServiceDesk: false },
          { id: 'gid://gitlab/WorkItems::Type/9', name: 'Ticket', isServiceDesk: true },
        ],
        ...provide,
      },
      mocks: {
        $router: true,
      },
      stubs: {
        BaseLayout,
        DetailLayout,
        WorkItemDetail: stubComponent(WorkItemDetailCE, {
          inject: { setWorkplanCreditsProblem: { default: null } },
          template: `<div>
            <slot
              name="widgets-top"
              :work-item="workItem"
              :can-update="canUpdate"
              :is-detail-panel="false"
              :active-panel="activePanel"
              :edit-mode="editMode"
              :request-panel="() => {}"
            />
            <slot
              name="plan-cta"
              :work-item="workItem"
              :can-update="canUpdate"
              :edit-mode="editMode"
              :agent-plan-widget="agentPlanWidget"
              :is-detail-panel="inDetailPanel"
              :on-error="onError"
            />
            <slot
              name="header-actions"
              :work-item="workItem"
              :is-detail-panel="inDetailPanel"
              :active-panel="activePanel"
              :request-panel="() => {}"
            />
            <slot name="widgets" :work-item="workItem" />
            <slot name="sticky-header-append" :work-item="workItem" />
          </div>`,
          data() {
            return {
              workItem,
              activePanel,
              editMode,
              canUpdate,
              agentPlanWidget,
              inDetailPanel: isDetailPanel,
              onError,
            };
          },
        }),
        WorkItemVulnerabilities: true,
        DuoWorkItemToMrAction: true,
        ImplementationWidget: stubComponent(ImplementationWidget),
        WorkplanCreditsAlert: stubComponent(WorkplanCreditsAlert, {
          methods: { focus: focusAlert },
        }),
        WorkItemDecisionLog: stubComponent(WorkItemDecisionLog),
        WorkItemSoftwareFactory: stubComponent(WorkItemSoftwareFactory),
        WorkItemAgentSessions: stubComponent(WorkItemAgentSessions),
        ...stubs,
      },
    });
  };

  beforeEach(() => {
    isLoggedIn.mockReturnValue(true);
    focusAlert.mockClear();
  });

  const findCeComponent = () => wrapper.findComponent(WorkItemDetailCE);
  const findVulnerabilitiesWidget = () =>
    wrapper.findComponentByTestId('work-item-vulnerabilities');
  const findDuoWorkItemToMrAction = () => wrapper.findComponent(DuoWorkItemToMrAction);
  const findPlanCta = () => wrapper.findComponent(WorkItemPlanCta);
  const findSendToSoftwareFactory = () => wrapper.findComponent(WorkItemSendToSoftwareFactory);
  const findImplementationWidget = () => wrapper.findComponent(ImplementationWidget);
  const findCreditsAlert = () => wrapper.findComponent(WorkplanCreditsAlert);
  const findDecisionLog = () => wrapper.findComponent(WorkItemDecisionLog);
  const findSoftwareFactory = () => wrapper.findComponent(WorkItemSoftwareFactory);
  const findAgentSessions = () => wrapper.findComponent(WorkItemAgentSessions);
  const findHierarchyTree = () => wrapper.findComponent(WorkItemTree);

  describe('vulnerabilities widget', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('shows vulnerabilities widget', () => {
      expect(findVulnerabilitiesWidget().exists()).toBe(true);
    });
  });

  describe('Duo Work Item to MR Action', () => {
    beforeEach(async () => {
      createComponent({});
      await waitForPromises();
    });

    it('renders the component', () => {
      expect(findDuoWorkItemToMrAction().exists()).toBe(true);
    });

    it('passes correct props', () => {
      const { workItem } = workItemByIidQueryResponse.data.namespace;

      expect(findDuoWorkItemToMrAction().props()).toMatchObject({
        projectPath: 'group/project',
        workItemIid: workItem.iid,
        workItemType: workItem.workItemType.name,
        workItemWebUrl: workItem.webUrl,
      });
    });

    describe('when agent plan widget is present on the work item', () => {
      it('does not render the component', async () => {
        const response = workItemByIidResponseFactory();
        response.data.namespace.workItem.features.agentPlan = {
          __typename: 'WorkItemWidgetAgentPlan',
          type: WIDGET_TYPE_WORKPLAN,
          aiPlanningEnabled: false,
        };
        const handlerWithAgentPlan = jest.fn().mockResolvedValue(response);

        createComponent({
          handler: handlerWithAgentPlan,
          provide: { duoRemoteFlowsAvailability: true },
        });
        await waitForPromises();

        expect(findDuoWorkItemToMrAction().exists()).toBe(false);
      });
    });
  });

  describe('Plan CTA', () => {
    const agentPlanWidgetAiPlanningDisabled = buildAgentPlanWidgetMock({
      aiPlanningEnabled: false,
    });
    const agentPlanWidgetAiPlanningEnabled = buildAgentPlanWidgetMock({ aiPlanningEnabled: true });
    const workItemMock = workItemByIidQueryResponse.data.namespace.workItem;

    it.each`
      description                        | agentPlanWidget                      | canUpdate | editMode | expected
      ${'AI planning is disabled'}       | ${agentPlanWidgetAiPlanningDisabled} | ${true}   | ${false} | ${true}
      ${'AI planning is enabled'}        | ${agentPlanWidgetAiPlanningEnabled}  | ${true}   | ${false} | ${false}
      ${'agent plan is unavailable'}     | ${null}                              | ${true}   | ${false} | ${false}
      ${'the user cannot update'}        | ${agentPlanWidgetAiPlanningDisabled} | ${false}  | ${false} | ${false}
      ${'the work item is in edit mode'} | ${agentPlanWidgetAiPlanningDisabled} | ${true}   | ${true}  | ${false}
    `(
      'renders $expected when $description',
      ({ agentPlanWidget, canUpdate, editMode, expected }) => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: workItemMock,
          canUpdate,
          editMode,
          agentPlanWidget,
        });

        expect(findPlanCta().exists()).toBe(expected);
      },
    );

    describe('when the work item is closed', () => {
      beforeEach(() => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: { ...workItemMock, state: 'CLOSED' },
          canUpdate: true,
          editMode: false,
          agentPlanWidget: agentPlanWidgetAiPlanningDisabled,
        });
      });

      it('does not render', () => {
        expect(findPlanCta().exists()).toBe(false);
      });
    });

    describe('when the work item belongs to a group', () => {
      beforeEach(() => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: { ...workItemMock, project: null },
          agentPlanWidget: agentPlanWidgetAiPlanningDisabled,
        });
      });

      it('does not render', () => {
        expect(findPlanCta().exists()).toBe(false);
      });
    });

    it.each([true, false])('passes isInDrawer as %s from the detail panel state', (value) => {
      createComponent({
        component: WorkItemDetailEE,
        workItem: workItemMock,
        agentPlanWidget: agentPlanWidgetAiPlanningDisabled,
        isDetailPanel: value,
      });

      expect(findPlanCta().props('isInDrawer')).toBe(value);
    });
  });

  describe('Send to Software Factory', () => {
    const agentPlanWidgetAiPlanningDisabled = buildAgentPlanWidgetMock({
      aiPlanningEnabled: false,
    });
    const agentPlanWidgetAiPlanningEnabled = buildAgentPlanWidgetMock({ aiPlanningEnabled: true });
    const workItemMock = workItemByIidQueryResponse.data.namespace.workItem;

    it.each`
      description                        | agentPlanWidget                      | canUpdate | editMode | expected
      ${'AI planning is disabled'}       | ${agentPlanWidgetAiPlanningDisabled} | ${true}   | ${false} | ${true}
      ${'AI planning is enabled'}        | ${agentPlanWidgetAiPlanningEnabled}  | ${true}   | ${false} | ${true}
      ${'agent plan is unavailable'}     | ${null}                              | ${true}   | ${false} | ${false}
      ${'the user cannot update'}        | ${agentPlanWidgetAiPlanningDisabled} | ${false}  | ${false} | ${false}
      ${'the work item is in edit mode'} | ${agentPlanWidgetAiPlanningDisabled} | ${true}   | ${true}  | ${false}
    `(
      'renders $expected when $description',
      ({ agentPlanWidget, canUpdate, editMode, expected }) => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: workItemMock,
          canUpdate,
          editMode,
          agentPlanWidget,
        });

        expect(findSendToSoftwareFactory().exists()).toBe(expected);
      },
    );

    describe.each`
      description           | workItem
      ${'closed'}           | ${{ ...workItemMock, state: 'CLOSED' }}
      ${'owned by a group'} | ${{ ...workItemMock, project: null }}
    `('when the work item is $description', ({ workItem }) => {
      beforeEach(() => {
        createComponent({
          component: WorkItemDetailEE,
          workItem,
          agentPlanWidget: agentPlanWidgetAiPlanningDisabled,
        });
      });

      it('does not render', () => {
        expect(findSendToSoftwareFactory().exists()).toBe(false);
      });
    });

    describe('when it renders', () => {
      const onError = jest.fn();

      beforeEach(() => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: workItemMock,
          agentPlanWidget: agentPlanWidgetAiPlanningDisabled,
          onError,
        });
      });

      it('passes the work item id', () => {
        expect(findSendToSoftwareFactory().props('workItemId')).toBe(workItemMock.id);
      });

      it('shows its errors on the page', () => {
        findSendToSoftwareFactory().vm.$emit(
          'error',
          'The work item is already in the Software Factory.',
        );

        expect(onError).toHaveBeenCalledWith('The work item is already in the Software Factory.');
      });
    });
  });

  describe('Workplan credits alert', () => {
    const workItemMock = workItemByIidQueryResponse.data.namespace.workItem;
    const withPlanning = (aiPlanningEnabled) => ({
      ...workItemMock,
      features: { agentPlan: buildAgentPlanWidgetMock({ aiPlanningEnabled }) },
    });
    const closedWithWorkplan = {
      ...workItemMock,
      state: 'CLOSED',
      features: {
        agentPlan: buildAgentPlanWidgetMock({ aiPlanningEnabled: true, content: 'Plan' }),
      },
    };

    const reportCreditsProblem = async (workItemId, problem) => {
      await findCeComponent().vm.setWorkplanCreditsProblem(workItemId, problem);
    };

    it('does not render before an action reports a credits problem', () => {
      createComponent({ component: WorkItemDetailEE, workItem: withPlanning(false) });

      expect(findCreditsAlert().exists()).toBe(false);
    });

    describe('when an action reports a credits problem', () => {
      it.each`
        description                                     | workItem                                       | canUpdate | editMode | expected
        ${'the Plan CTA shows'}                         | ${withPlanning(false)}                         | ${true}   | ${false} | ${true}
        ${'the workplan widget shows'}                  | ${withPlanning(true)}                          | ${true}   | ${false} | ${true}
        ${'the work item is in edit mode'}              | ${withPlanning(false)}                         | ${true}   | ${true}  | ${false}
        ${'the user cannot update and planning is off'} | ${withPlanning(false)}                         | ${false}  | ${false} | ${false}
        ${'the work item is closed with a workplan'}    | ${closedWithWorkplan}                          | ${true}   | ${false} | ${false}
        ${'the work item is closed without a workplan'} | ${{ ...withPlanning(false), state: 'CLOSED' }} | ${true}   | ${false} | ${false}
      `(
        'renders $expected when $description',
        async ({ workItem, canUpdate, editMode, expected }) => {
          createComponent({ component: WorkItemDetailEE, workItem, canUpdate, editMode });
          await reportCreditsProblem(workItem.id, 'exhausted');

          expect(findCreditsAlert().exists()).toBe(expected);
        },
      );

      describe('for the work item on the page', () => {
        const workItem = withPlanning(true);

        beforeEach(async () => {
          createComponent({ component: WorkItemDetailEE, workItem });
          await reportCreditsProblem(workItem.id, 'billing_forbidden');
        });

        it('renders above the workplan widget, with the problem', () => {
          expect(findCreditsAlert().props('problem')).toBe('billing_forbidden');
          expect(findCreditsAlert().element.nextElementSibling).toBe(
            findImplementationWidget().element,
          );
        });

        it('moves focus to the alert', () => {
          expect(focusAlert).toHaveBeenCalledTimes(1);
        });

        it('hides the alert once credits are available again', async () => {
          await reportCreditsProblem(workItem.id, null);

          expect(findCreditsAlert().exists()).toBe(false);
        });
      });

      it('does not render for a different work item', async () => {
        createComponent({ component: WorkItemDetailEE, workItem: withPlanning(true) });
        await reportCreditsProblem('gid://gitlab/WorkItem/999', 'exhausted');

        expect(findCreditsAlert().exists()).toBe(false);
        expect(focusAlert).not.toHaveBeenCalled();
      });
    });
  });

  describe('AgentPlan', () => {
    const agentPlanWidget = {
      __typename: 'WorkItemWidgetAgentPlan',
      type: WIDGET_TYPE_WORKPLAN,
      aiPlanningEnabled: true,
    };

    const createWorkItemWithAgentPlanWidget = (options = {}) => {
      const {
        data: { workItem },
      } = workItemResponseFactory(options);
      workItem.features.agentPlan = agentPlanWidget;
      return workItem;
    };

    describe('CE component rendering', () => {
      it('renders the CE WorkItemDetail component', () => {
        createComponent({ component: WorkItemDetailEE });

        expect(findCeComponent().exists()).toBe(true);
      });
    });

    describe('when agent plan is not available', () => {
      it.each`
        description                                         | workItem                                                     | isAsync
        ${'features.agentPlan is missing'}                  | ${{ features: {} }}                                          | ${false}
        ${'workItem is not loaded'}                         | ${undefined}                                                 | ${true}
        ${'features.agentPlan has aiPlanningEnabled false'} | ${{ features: { agentPlan: { aiPlanningEnabled: false } } }} | ${false}
      `('does not render when $description', async ({ workItem, isAsync }) => {
        createComponent({ component: WorkItemDetailEE, workItem });
        if (isAsync) await waitForPromises();

        expect(findImplementationWidget().exists()).toBe(false);
        expect(wrapper.findComponent(WorkplanStickyHeaderQuestions).exists()).toBe(false);
      });

      it('ignores an answered Duo question, since there is no Workplan to refetch', () => {
        createComponent({ component: WorkItemDetailEE, workItem: { features: {} } });

        expect(() => findCeComponent().vm.$emit('duo-question-answered')).not.toThrow();
      });
    });

    describe('when agent plan is available and AI is enabled', () => {
      it('renders the implementation widget', () => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: {
            namespace: { fullPath: 'group/project' },
            features: { agentPlan: { aiPlanningEnabled: true } },
          },
        });

        expect(findImplementationWidget().exists()).toBe(true);
      });

      it('passes workItem object as a prop', () => {
        const workItem = createWorkItemWithAgentPlanWidget();
        createComponent({
          component: WorkItemDetailEE,
          workItem,
        });

        expect(findImplementationWidget().props('workItem')).toBe(workItem);
      });

      it.each([true, false])('passes canUpdate %s from the CE slot', (canUpdate) => {
        createComponent({
          component: WorkItemDetailEE,
          workItem: createWorkItemWithAgentPlanWidget(),
          canUpdate,
        });

        expect(findImplementationWidget().props('canUpdate')).toBe(canUpdate);
      });

      describe('when a Duo question is answered in the discussion', () => {
        it('refetches the Workplan', () => {
          const refetchWorkplan = jest.fn();
          createComponent({
            component: WorkItemDetailEE,
            workItem: createWorkItemWithAgentPlanWidget(),
            stubs: {
              ImplementationWidget: stubComponent(ImplementationWidget, {
                methods: { refetchWorkplan },
              }),
            },
          });

          findCeComponent().vm.$emit('duo-question-answered');

          expect(refetchWorkplan).toHaveBeenCalledTimes(1);
        });
      });

      it('renders the open questions in the sticky header', () => {
        const workItem = createWorkItemWithAgentPlanWidget();
        createComponent({ component: WorkItemDetailEE, workItem });

        expect(wrapper.findComponent(WorkplanStickyHeaderQuestions).props('workItemId')).toBe(
          workItem.id,
        );
      });

      it.each([true, false])(
        'passes canUpdate %s from the work item permissions to the sticky header',
        (canUpdate) => {
          createComponent({
            component: WorkItemDetailEE,
            workItem: createWorkItemWithAgentPlanWidget({ canUpdate }),
          });

          expect(wrapper.findComponent(WorkplanStickyHeaderQuestions).props('canUpdate')).toBe(
            canUpdate,
          );
        },
      );

      it.each`
        state       | canRunWorkplan
        ${'OPEN'}   | ${true}
        ${'CLOSED'} | ${false}
      `(
        'passes canRunWorkplan $canRunWorkplan to the sticky header when the work item is $state',
        ({ state, canRunWorkplan }) => {
          createComponent({
            component: WorkItemDetailEE,
            workItem: { ...createWorkItemWithAgentPlanWidget(), state },
          });

          expect(wrapper.findComponent(WorkplanStickyHeaderQuestions).props('canRunWorkplan')).toBe(
            canRunWorkplan,
          );
        },
      );

      describe('when the sticky header resolves the open questions', () => {
        const refetchWorkplan = jest.fn();
        const focusWorkplanContinueOnceShown = jest.fn();

        beforeEach(() => {
          createComponent({
            component: WorkItemDetailEE,
            workItem: createWorkItemWithAgentPlanWidget(),
            stubs: {
              ImplementationWidget: stubComponent(ImplementationWidget, {
                methods: { refetchWorkplan, focusWorkplanContinueOnceShown },
              }),
            },
          });

          wrapper.findComponent(WorkplanStickyHeaderQuestions).vm.$emit('questions-resolved');
        });

        it('does not refetch the Workplan, since the menu re-reads it', () => {
          expect(refetchWorkplan).not.toHaveBeenCalled();
        });

        it('asks the Workplan to focus Continue once it shows', () => {
          expect(focusWorkplanContinueOnceShown).toHaveBeenCalledTimes(1);
        });
      });

      describe('when the work item is closed', () => {
        const createClosedWorkItem = ({ hasContent = false } = {}) => {
          const workItem = createWorkItemWithAgentPlanWidget();

          return {
            ...workItem,
            state: 'CLOSED',
            features: {
              ...workItem.features,
              agentPlan: { ...workItem.features.agentPlan, hasContent },
            },
          };
        };

        describe('and no workplan exists', () => {
          describe('and the user can update the work item', () => {
            beforeEach(() => {
              createComponent({ component: WorkItemDetailEE, workItem: createClosedWorkItem() });
            });

            it('does not render the implementation widget', () => {
              expect(findImplementationWidget().exists()).toBe(false);
            });
          });

          describe('and the user cannot update the work item', () => {
            beforeEach(() => {
              createComponent({
                component: WorkItemDetailEE,
                workItem: createClosedWorkItem(),
                canUpdate: false,
              });
            });

            it('renders the read-only implementation widget', () => {
              expect(findImplementationWidget().exists()).toBe(true);
            });
          });
        });

        describe('and a workplan exists', () => {
          beforeEach(() => {
            createComponent({
              component: WorkItemDetailEE,
              workItem: createClosedWorkItem({ hasContent: true }),
            });
          });

          it('renders the implementation widget', () => {
            expect(findImplementationWidget().exists()).toBe(true);
          });
        });
      });
    });

    describe('decision log', () => {
      const decisionLogWidget = {
        __typename: 'WorkItemWidgetDecisionLog',
        type: 'DECISION_LOG',
        decisions: { __typename: 'WorkItemDecisionConnection', nodes: [] },
      };

      const withDecisionLogWidget = (workItem) => ({
        ...workItem,
        features: { ...workItem.features, decisionLog: decisionLogWidget },
      });

      const createWithDecisionLog = ({ decisionLog = true, ...options } = {}) =>
        createComponent({
          component: WorkItemDetailEE,
          workItem: withDecisionLogWidget(createWorkItemWithAgentPlanWidget()),
          glFeatures: { decisionLog },
          ...options,
        });

      describe('when the decisionLog flag is off', () => {
        beforeEach(() => {
          createWithDecisionLog({ decisionLog: false });
        });

        it('does not render the decision log', () => {
          expect(findDecisionLog().exists()).toBe(false);
        });
      });

      describe('when features.decisionLog is null', () => {
        beforeEach(() => {
          createWithDecisionLog({ workItem: { features: { decisionLog: null } } });
        });

        it('does not render the decision log', () => {
          expect(findDecisionLog().exists()).toBe(false);
        });
      });

      describe('when the widget list omits the decision log', () => {
        beforeEach(() => {
          createWithDecisionLog({ workItem: createWorkItemWithAgentPlanWidget() });
        });

        it('does not render the decision log', () => {
          expect(findDecisionLog().exists()).toBe(false);
        });
      });

      describe('when features.decisionLog holds no decisions yet', () => {
        beforeEach(() => {
          createWithDecisionLog({ workItem: { features: { decisionLog: decisionLogWidget } } });
        });

        it('renders the decision log', () => {
          expect(findDecisionLog().exists()).toBe(true);
        });
      });

      describe('when AI planning is off', () => {
        beforeEach(() => {
          const {
            data: { workItem },
          } = workItemResponseFactory();

          createWithDecisionLog({ workItem: withDecisionLogWidget(workItem) });
        });

        it('still renders the decision log, because decisions do not need a workplan', () => {
          expect(findDecisionLog().exists()).toBe(true);
        });
      });

      describe('when the flag is on', () => {
        let workItem;

        beforeEach(() => {
          workItem = withDecisionLogWidget(createWorkItemWithAgentPlanWidget());

          createWithDecisionLog({ workItem });
        });

        it('renders the decision log', () => {
          expect(findDecisionLog().exists()).toBe(true);
        });

        it('hands over the work item and the panel portal', () => {
          expect(findDecisionLog().props()).toMatchObject({
            workItem,
            workItemWebUrl: workItem.webUrl,
            hasPanelPortal: true,
          });
        });
      });

      describe('when the decision log is the active panel', () => {
        beforeEach(() => {
          createWithDecisionLog({ activePanel: 'decision-log' });
        });

        it('opens the panel', () => {
          expect(findDecisionLog().props('isPanelOpen')).toBe(true);
        });
      });

      describe.each(['workplan', null])('when the active panel is %s', (activePanel) => {
        beforeEach(() => {
          createWithDecisionLog({ activePanel });
        });

        it('leaves the panel closed', () => {
          expect(findDecisionLog().props('isPanelOpen')).toBe(false);
        });
      });
    });

    describe('software factory', () => {
      const createWithSoftwareFactory = ({
        dapSoftwareFactory = true,
        dapSoftwareFactorySidePanel = true,
        ...options
      } = {}) =>
        createComponent({
          component: WorkItemDetailEE,
          workItem: createWorkItemWithAgentPlanWidget(),
          glFeatures: { dapSoftwareFactory, dapSoftwareFactorySidePanel },
          ...options,
        });

      it('renders the software factory for a project work item with AI planning on', () => {
        const workItem = createWorkItemWithAgentPlanWidget();
        createWithSoftwareFactory({ workItem });

        expect(findSoftwareFactory().props()).toEqual({
          workItem,
          activePanel: null,
        });
      });

      describe.each(['software-factory', 'decision-log'])(
        'when the active panel is %s',
        (activePanel) => {
          beforeEach(() => {
            createWithSoftwareFactory({ activePanel });
          });

          it('tells it which panel is open', () => {
            expect(findSoftwareFactory().props('activePanel')).toBe(activePanel);
          });
        },
      );

      describe.each`
        description                      | options
        ${'the flag is off'}             | ${{ dapSoftwareFactory: false }}
        ${'the side panel flag is off'}  | ${{ dapSoftwareFactorySidePanel: false }}
        ${'AI planning is off'}          | ${{ workItem: workItemResponseFactory().data.workItem }}
        ${'the work item is in a group'} | ${{ workItem: { ...createWorkItemWithAgentPlanWidget(), project: null } }}
        ${'it is in the detail panel'}   | ${{ isDetailPanel: true }}
      `('when $description', ({ options }) => {
        beforeEach(() => {
          createWithSoftwareFactory(options);
        });

        it('does not render the software factory', () => {
          expect(findSoftwareFactory().exists()).toBe(false);
        });
      });
    });
  });

  describe('WorkItemAgentSessions', () => {
    const createWorkItemWithAiSession = (aiSession = {}) => {
      const {
        data: { workItem },
      } = workItemResponseFactory();
      workItem.features.aiSession = {
        __typename: 'WorkItemWidgetAiSession',
        type: WIDGET_TYPE_AI_SESSION,
        ...aiSession,
      };
      return workItem;
    };

    it.each`
      description                                   | aiSession
      ${'the user can read sessions'}               | ${{ canReadDuoWorkflows: true }}
      ${'the backend does not send the permission'} | ${{}}
      ${'the backend sends a null permission'}      | ${{ canReadDuoWorkflows: null }}
    `('renders when $description', ({ aiSession }) => {
      const workItem = createWorkItemWithAiSession(aiSession);
      createComponent({ component: WorkItemDetailEE, workItem });

      expect(findAgentSessions().props('workItemId')).toBe(workItem.id);
    });

    it.each`
      description                        | workItem
      ${'workItem is not loaded'}        | ${{}}
      ${'features.aiSession is missing'} | ${{ features: {} }}
      ${'features.aiSession is null'}    | ${{ features: { aiSession: null } }}
      ${'the user cannot read sessions'} | ${createWorkItemWithAiSession({ canReadDuoWorkflows: false })}
    `('does not render when $description', ({ workItem }) => {
      createComponent({ component: WorkItemDetailEE, workItem });

      expect(findAgentSessions().exists()).toBe(false);
    });
  });

  describe('showWidgets slot-presence check (regression)', () => {
    // Regression test: `showWidgets` reads `this.glSlots().widgets` purely
    // to check whether a "widgets" slot was provided. The other specs in
    // this file stub out the CE WorkItemDetail component with a hand-rolled
    // template, which hides how the real component actually resolves this
    // check under @vue/compat -- deep-mount the real CE component, plus the
    // real DetailLayout/BaseLayout it renders through, so the real
    // `showWidgets` computed and the real EE `#widgets="{ workItem }"`
    // slot participate. Before the glSlotsMixin fix, merely reading
    // `glSlots().widgets` auto-invoked that slot function with no
    // arguments and crashed on the `{ workItem }` destructure.
    it('does not throw when the real CE component and layout wrappers render the EE widgets slot', async () => {
      const {
        data: { workItem },
      } = workItemResponseFactory();

      createComponent({
        component: WorkItemDetailEE,
        workItem,
        stubs: {
          WorkItemDetail: false,
          BaseLayout: false,
          DetailLayout: false,
        },
      });
      await waitForPromises();

      // The assertion that matters is that mounting above didn't throw.
      // Also confirm the real (unstubbed) CE component actually
      // participated, so this isn't accidentally testing a stub.
      expect(findCeComponent().exists()).toBe(true);
    });
  });

  describe('iteration', () => {
    describe('when features.iteration is present', () => {
      const iteration = {
        id: 'gid://gitlab/Iteration/5',
        title: 'Features iteration',
        startDate: '2024-01-01',
        dueDate: '2024-01-31',
        webPath: '/iteration/5',
        iterationCadence: {
          id: 'gid://gitlab/Iterations::Cadence/9',
          title: 'Cadence',
          __typename: 'IterationCadence',
        },
      };

      beforeEach(async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(
            workItemByIidResponseFactory({
              canUpdate: true,
              canDelete: true,
              features: { iteration: { iteration } },
            }),
          ),
        });
        await waitForPromises();
      });

      it('passes the iteration from features as `parentIteration` to the work item tree', () => {
        expect(findHierarchyTree().props('parentIteration')).toEqual(iteration);
      });
    });
  });
});
