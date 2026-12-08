import { nextTick } from 'vue';
import { GlAlert, GlDrawer } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { DRAWER_Z_INDEX } from '~/lib/utils/constants';
import { PanelBreakpointInstance } from '~/panel_breakpoint_instance';
import AgentFlowDetails from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_details.vue';
import AgentFlowHeader from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_header.vue';
import AgentFlowDetailsPanel from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_details_panel.vue';
import AgentFlowDetailsOverlay from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_details_overlay.vue';
import { toggleInfoToggle } from 'ee/ai/graphql';
import AgentTodos from 'ee/ai/duo_agents_platform/pages/show/components/agent_todos.vue';
import AgentActivityLogs from 'ee/ai/duo_agents_platform/pages/show/components/agent_activity_logs.vue';
import AgentFlowErrorAlert from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_error_alert.vue';
import AgentFlowLinkedItems from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_linked_items.vue';
import AgentSessionFollowUp from 'ee/ai/duo_agents_platform/pages/show/components/agent_session_follow_up.vue';
import DuoChatScrollRegion from 'ee/ai/duo_agentic_chat/components/duo_chat_scroll_region.vue';
import NoCreditsBanner from 'ee/ai/duo_agents_platform/components/common/no_credits_banner.vue';
import UsageBillingForbiddenBanner from 'ee/ai/duo_agents_platform/components/common/usage_billing_forbidden_banner.vue';

import getAgentFlowLinkedItemsFixture from 'test_fixtures/graphql/ai/duo_agents_platform/get_agent_flow_linked_items.query.graphql.json';
import {
  mockDuoMessages,
  mockUser1,
  mockWorkItem,
  mockMergeRequest,
  mockFlowTrigger,
  mockRestartedAs,
} from 'ee_jest/ai/mocks';

const linkedItemsNode = getAgentFlowLinkedItemsFixture.data.duoWorkflowWorkflows.edges[0].node;
const fixtureWorkItemLinks = linkedItemsNode.workItemLinks.nodes;
const fixtureMergeRequestLinks = linkedItemsNode.mergeRequestLinks.nodes;
const fixtureNoteLinks = linkedItemsNode.noteLinks.nodes;
const fixturePipelineLinks = linkedItemsNode.pipelineLinks.nodes;
const fixtureWorkflowLinks = linkedItemsNode.workflowLinks.nodes;

jest.mock('ee/ai/graphql', () => ({
  ...jest.requireActual('ee/ai/graphql'),
  toggleInfoToggle: jest.fn(),
}));

describe('AgentFlowDetails', () => {
  let wrapper;
  let breakpointHandler;

  const setBreakpoint = (current) => {
    jest
      .spyOn(PanelBreakpointInstance, 'isDesktop')
      .mockReturnValue(['lg', 'xl'].includes(current));
  };

  beforeEach(() => {
    setBreakpoint('xl');
    jest.spyOn(PanelBreakpointInstance, 'addBreakpointListener').mockImplementation((handler) => {
      breakpointHandler = handler;
    });
    jest.spyOn(PanelBreakpointInstance, 'removeBreakpointListener').mockImplementation(() => {});
  });

  const defaultProject = {
    id: 'gid://gitlab/Project/1',
    name: 'Test Project',
    fullPath: 'gitlab-org/test-project',
    namespace: {
      id: 'gid://gitlab/Group/1',
      name: 'gitlab-org',
    },
  };

  const defaultProps = {
    isLoading: false,
    status: 'RUNNING',
    humanStatus: 'Running',
    agentFlowDefinition: 'software_development',
    agentName: 'Planner',
    aiCatalogItemPath: '/explore/ai-catalog/flows/1799',
    title: '',
    duoMessages: mockDuoMessages,
    allExecutorUrls: ['https://gitlab.com/gitlab-org/gitlab/-/jobs/123'],
    createdAt: '2023-01-01T00:54:00Z',
    updatedAt: '2024-01-02T00:34:00Z',
    user: mockUser1,
    workflowId: '123',
    canUpdateWorkflow: true,
    workItem: mockWorkItem,
    mergeRequest: mockMergeRequest,
    workItemLinks: fixtureWorkItemLinks,
    mergeRequestLinks: fixtureMergeRequestLinks,
    noteLinks: fixtureNoteLinks,
    pipelineLinks: fixturePipelineLinks,
    workflowLinks: fixtureWorkflowLinks,
    triggerSource: 'SCHEDULED',
    flowTrigger: mockFlowTrigger,
    project: defaultProject,
    restartedAs: mockRestartedAs,
  };

  const createComponent = ({ props = {}, provide = {}, apolloData = {} } = {}) => {
    wrapper = shallowMountExtended(AgentFlowDetails, {
      propsData: {
        ...defaultProps,
        ...props,
      },
      provide: {
        isSidePanelView: false,
        creditsAvailable: true,
        ...provide,
      },
      data() {
        return {
          infoToggleStates: {},
          ...apolloData,
        };
      },
    });
  };

  const findAgentFlowHeader = () => wrapper.findComponent(AgentFlowHeader);
  const findAgentFlowDetailsPanel = () => wrapper.findComponent(AgentFlowDetailsPanel);
  const findAgentTodos = () => wrapper.findComponent(AgentTodos);
  const findAgentActivityLogs = () => wrapper.findComponent(AgentActivityLogs);
  const findAgentFlowLinkedItems = () => wrapper.findComponent(AgentFlowLinkedItems);
  const findErrorAlert = () => wrapper.findComponent(AgentFlowErrorAlert);
  const findNoCreditsBanner = () => wrapper.findComponent(NoCreditsBanner);
  const findUsageBillingForbiddenBanner = () => wrapper.findComponent(UsageBillingForbiddenBanner);
  const findContainer = () => wrapper.findByTestId('agent-flow-details-wrapper');
  const findDetailsOverlay = () => wrapper.findComponent(AgentFlowDetailsOverlay);
  const findFollowUp = () => wrapper.findComponent(AgentSessionFollowUp);

  describe('follow-up', () => {
    describe('when the viewer cannot send messages', () => {
      beforeEach(() => {
        createComponent();
      });

      it('does not render', () => {
        expect(findFollowUp().exists()).toBe(false);
      });
    });

    describe('while the session loads', () => {
      beforeEach(() => {
        createComponent({ props: { canSendMessage: true, isLoading: true } });
      });

      it('does not render', () => {
        expect(findFollowUp().exists()).toBe(false);
      });
    });

    describe('when the viewer can send messages', () => {
      beforeEach(() => {
        createComponent({
          props: { canSendMessage: true, status: 'IDLE', sessionUpdateCount: 4 },
        });
      });

      it('renders below the activity log', () => {
        expect(findFollowUp().props()).toEqual({
          workflowId: '123',
          status: 'IDLE',
          sessionUpdateCount: 4,
          storageKey: 'duoAgentSession.queuedPrompts.v1',
        });
        expect(
          findAgentActivityLogs().element.compareDocumentPosition(findFollowUp().element),
        ).toBe(Node.DOCUMENT_POSITION_FOLLOWING);
      });

      it('emits message-sent when a message was sent', () => {
        findFollowUp().vm.$emit('sent', 'hello');

        expect(wrapper.emitted('message-sent')).toEqual([['hello']]);
      });

      it('pins it to the bottom of the content column', () => {
        expect(findFollowUp().classes()).toContain('gl-sticky');
      });
    });

    describe('when the viewer can send messages in the side panel', () => {
      const findFooter = () => wrapper.findByTestId('side-panel-footer');

      beforeEach(() => {
        createComponent({
          props: { canSendMessage: true, status: 'IDLE', sessionUpdateCount: 4 },
          provide: { isSidePanelView: true },
        });
      });

      it('renders it in the pinned footer, above the session details', () => {
        expect(findContainer().findComponent(AgentSessionFollowUp).exists()).toBe(false);
        expect(findFooter().findComponent(AgentSessionFollowUp).props()).toEqual({
          workflowId: '123',
          status: 'IDLE',
          sessionUpdateCount: 4,
          storageKey: 'duoAgentSession.sidePanel.queuedPrompts.v1',
        });
        expect(findFollowUp().element.compareDocumentPosition(findDetailsOverlay().element)).toBe(
          Node.DOCUMENT_POSITION_FOLLOWING,
        );
      });

      it('emits message-sent when a message was sent', () => {
        findFollowUp().vm.$emit('sent', 'hello');

        expect(wrapper.emitted('message-sent')).toEqual([['hello']]);
      });
    });
  });

  describe('follow-up notice', () => {
    const findNotice = () => wrapper.findByTestId('follow-up-notice');

    const notice = 'Only the person who started this session can reply.';

    it('says why there is no follow-up input', () => {
      createComponent({ props: { followUpNotice: notice } });

      expect(findNotice().text()).toBe(notice);
    });

    it('does not render while the session loads', () => {
      createComponent({ props: { followUpNotice: notice, isLoading: true } });

      expect(findNotice().exists()).toBe(false);
    });

    it('does not render by default', () => {
      createComponent();

      expect(findNotice().exists()).toBe(false);
    });
  });

  describe('when not in side panel view', () => {
    beforeEach(() => {
      createComponent({ provide: { isSidePanelView: false } });
    });

    it('renders the agent flow header', () => {
      expect(findAgentFlowHeader().exists()).toBe(true);
    });

    it('renders the info and activity logs components', () => {
      expect(findAgentFlowDetailsPanel().exists()).toBe(true);
      expect(findAgentActivityLogs().exists()).toBe(true);
    });

    it('renders the agent todos component', () => {
      expect(findAgentTodos().exists()).toBe(true);
    });

    it('renders the agent todos above the activity log', () => {
      expect(
        findAgentTodos().element.compareDocumentPosition(findAgentActivityLogs().element),
      ).toBe(Node.DOCUMENT_POSITION_FOLLOWING);
    });
  });

  describe('when in side panel view', () => {
    beforeEach(() => {
      createComponent({ provide: { isSidePanelView: true } });
    });

    it('renders the agent flow header in side panel mode', () => {
      expect(findAgentFlowHeader().exists()).toBe(true);
      expect(findAgentFlowHeader().props('isSidePanelView')).toBe(true);
    });

    it('renders the activity logs component', () => {
      expect(findAgentActivityLogs().exists()).toBe(true);
    });

    it('renders the agent todos component', () => {
      expect(findAgentTodos().exists()).toBe(true);
    });

    it('passes isSidePanelView to AgentTodos', () => {
      expect(findAgentTodos().props('isSidePanelView')).toBe(true);
    });
  });

  describe('props passing', () => {
    beforeEach(() => {
      createComponent();
    });

    it('passes isStartingTurn to AgentActivityLogs', () => {
      createComponent({ props: { isStartingTurn: true } });

      expect(findAgentActivityLogs().props('isStartingTurn')).toBe(true);
    });

    it('passes duoMessages to AgentActivityLogs', () => {
      expect(findAgentActivityLogs().props('duoMessages')).toEqual(mockDuoMessages);
    });

    it('passes hasOlderMessages to AgentActivityLogs', () => {
      expect(findAgentActivityLogs().props('hasOlderMessages')).toBe(false);
    });

    it('passes duoMessages, status, and isSidePanelView to AgentTodos', () => {
      expect(findAgentTodos().props()).toEqual({
        duoMessages: [],
        status: defaultProps.status,
        isSidePanelView: false,
      });
    });

    it('passes linked item props to AgentFlowLinkedItems', () => {
      expect(findAgentFlowLinkedItems().props()).toMatchObject({
        workItemLinks: fixtureWorkItemLinks,
        mergeRequestLinks: fixtureMergeRequestLinks,
        noteLinks: fixtureNoteLinks,
        pipelineLinks: fixturePipelineLinks,
        workflowLinks: fixtureWorkflowLinks,
        workItem: mockWorkItem,
        mergeRequest: mockMergeRequest,
        triggerSource: 'SCHEDULED',
        flowTrigger: mockFlowTrigger,
      });
    });

    it('passes correct props to AgentFlowDetailsPanel', () => {
      expect(findAgentFlowDetailsPanel().props()).toMatchObject({
        isLoading: defaultProps.isLoading,
        agentFlowDefinition: defaultProps.agentFlowDefinition,
        aiCatalogItemPath: defaultProps.aiCatalogItemPath,
        flowVersion: '',
        agentName: defaultProps.agentName,
        modelName: '',
        modelIdentifier: '',
        createdAt: defaultProps.createdAt,
        updatedAt: defaultProps.updatedAt,
        allExecutorUrls: defaultProps.allExecutorUrls,
        project: defaultProps.project,
      });
    });

    it('passes correct props to AgentFlowHeader', () => {
      expect(findAgentFlowHeader().props()).toMatchObject({
        isLoading: defaultProps.isLoading,
        title: defaultProps.title,
        status: defaultProps.status,
        humanStatus: defaultProps.humanStatus,
        createdAt: defaultProps.createdAt,
        updatedAt: defaultProps.updatedAt,
        project: defaultProps.project,
        user: defaultProps.user,
        canUpdateWorkflow: defaultProps.canUpdateWorkflow,
        restartedAs: defaultProps.restartedAs,
      });
    });
  });

  describe('when older messages exist', () => {
    beforeEach(() => {
      createComponent({ props: { hasOlderMessages: true } });
    });

    it('passes hasOlderMessages to AgentActivityLogs', () => {
      expect(findAgentActivityLogs().props('hasOlderMessages')).toBe(true);
    });

    describe('when AgentActivityLogs emits load-older-messages', () => {
      beforeEach(() => {
        findAgentActivityLogs().vm.$emit('load-older-messages');
      });

      it('emits load-older-messages', () => {
        expect(wrapper.emitted('load-older-messages')).toHaveLength(1);
      });
    });
  });

  describe('when older messages are loading', () => {
    beforeEach(() => {
      createComponent({ props: { hasOlderMessages: true, isLoadingOlderMessages: true } });
    });

    it('passes isLoadingOlderMessages to AgentActivityLogs', () => {
      expect(findAgentActivityLogs().props('isLoadingOlderMessages')).toBe(true);
    });
  });

  describe('when the latest todo message is passed', () => {
    const latestTodoMessage = { ...mockDuoMessages[1], content: 'Latest todo' };

    beforeEach(() => {
      createComponent({ props: { latestTodoMessage } });
    });

    it('passes only the latest todo message to AgentTodos', () => {
      expect(findAgentTodos().props('duoMessages')).toEqual([latestTodoMessage]);
    });
  });

  describe('session details toggle', () => {
    const findRail = () => wrapper.findByTestId('session-details-rail');
    const findDrawer = () => wrapper.findComponent(GlDrawer);
    const findDrawerInfo = () => findDrawer().findComponent(AgentFlowDetailsPanel);
    const resizeTo = (breakpoint) => {
      setBreakpoint(breakpoint);
      breakpointHandler();
    };

    describe('when in side panel view', () => {
      beforeEach(() => {
        setBreakpoint('md');
        createComponent({
          provide: { isSidePanelView: true },
        });
      });

      it('does not offer the toggle or a drawer', () => {
        expect(findAgentFlowHeader().props('showDetailsToggle')).toBe(false);
        expect(findDrawer().exists()).toBe(false);
      });
    });

    describe('when the panel is at least lg', () => {
      beforeEach(() => {
        setBreakpoint('lg');
        createComponent();
      });

      it('does not offer the toggle', () => {
        expect(findAgentFlowHeader().props('showDetailsToggle')).toBe(false);
      });

      it('renders the rail beside the content and no drawer', () => {
        expect(findRail().exists()).toBe(true);
        expect(findDrawer().exists()).toBe(false);
      });
    });

    describe.each(['md', 'sm'])('when the panel is %s', (breakpoint) => {
      beforeEach(() => {
        setBreakpoint(breakpoint);
        createComponent();
      });

      it('offers the toggle', () => {
        expect(findAgentFlowHeader().props('showDetailsToggle')).toBe(true);
      });

      it('renders the details in a closed drawer instead of the layout', () => {
        expect(findRail().exists()).toBe(false);
        expect(findDrawer().props('open')).toBe(false);
        expect(findAgentFlowHeader().props('detailsExpanded')).toBe(false);
      });

      it('links the header toggle to the drawer', () => {
        expect(findDrawer().attributes('id')).toBe(findAgentFlowHeader().props('detailsDrawerId'));
      });

      it('passes sidebar drawer props', () => {
        expect(findDrawer().props()).toMatchObject({
          variant: 'sidebar',
          headerSticky: true,
          zIndex: DRAWER_Z_INDEX,
        });
        expect(findDrawer().attributes('aria-label')).toBe('Session details');
      });

      describe('when the header emits toggle-details', () => {
        beforeEach(async () => {
          findAgentFlowHeader().vm.$emit('toggle-details');
          await nextTick();
        });

        it('opens the drawer with the details inside', () => {
          expect(findDrawer().props('open')).toBe(true);
          expect(findDrawerInfo().exists()).toBe(true);
          expect(findAgentFlowHeader().props('detailsExpanded')).toBe(true);
        });

        describe('when the header emits toggle-details again', () => {
          beforeEach(async () => {
            findAgentFlowHeader().vm.$emit('toggle-details');
            await nextTick();
          });

          it('closes the drawer', () => {
            expect(findDrawer().props('open')).toBe(false);
            expect(findAgentFlowHeader().props('detailsExpanded')).toBe(false);
          });
        });

        describe('when the drawer emits close', () => {
          beforeEach(async () => {
            findDrawer().vm.$emit('close');
            await nextTick();
          });

          it('closes the drawer', () => {
            expect(findDrawer().props('open')).toBe(false);
            expect(findAgentFlowHeader().props('detailsExpanded')).toBe(false);
          });
        });
      });

      describe('when the drawer is opened from a focused element and closes itself', () => {
        let opener;

        beforeEach(async () => {
          opener = document.createElement('button');
          document.body.appendChild(opener);
          opener.focus();

          findAgentFlowHeader().vm.$emit('toggle-details');
          await nextTick();
          findDrawer().vm.$emit('close');
          await nextTick();
        });

        afterEach(() => {
          opener.remove();
        });

        it('returns focus to that element', () => {
          expect(document.activeElement).toBe(opener);
        });
      });
    });

    describe('when the panel is resized across the lg breakpoint', () => {
      beforeEach(() => {
        setBreakpoint('sm');
        createComponent();
      });

      it('replaces the drawer with the open rail and hides the toggle at lg', async () => {
        findAgentFlowHeader().vm.$emit('toggle-details');
        await nextTick();
        expect(findDrawer().props('open')).toBe(true);

        resizeTo('lg');
        await nextTick();

        expect(findDrawer().exists()).toBe(false);
        expect(findRail().exists()).toBe(true);
        expect(findAgentFlowHeader().props('showDetailsToggle')).toBe(false);
      });

      it('returns to a closed drawer once it shrinks below lg', async () => {
        resizeTo('lg');
        await nextTick();
        expect(findRail().exists()).toBe(true);

        resizeTo('md');
        await nextTick();

        expect(findRail().exists()).toBe(false);
        expect(findDrawer().props('open')).toBe(false);
        expect(findAgentFlowHeader().props('showDetailsToggle')).toBe(true);
      });
    });

    describe('when the panel is resized between two drawer breakpoints', () => {
      beforeEach(async () => {
        setBreakpoint('md');
        createComponent();
        findAgentFlowHeader().vm.$emit('toggle-details');
        await nextTick();

        resizeTo('sm');
        await nextTick();
      });

      it('keeps the drawer open', () => {
        expect(findDrawer().props('open')).toBe(true);
        expect(findAgentFlowHeader().props('detailsExpanded')).toBe(true);
      });
    });

    describe('when destroyed', () => {
      it('removes the breakpoint listener', () => {
        setBreakpoint('sm');
        createComponent();

        wrapper.destroy();

        expect(PanelBreakpointInstance.removeBreakpointListener).toHaveBeenCalledWith(
          breakpointHandler,
        );
      });
    });
  });

  describe('when AgentFlowHeader emits cancel-session', () => {
    beforeEach(() => {
      createComponent();
      findAgentFlowHeader().vm.$emit('cancel-session');
    });

    it('emits cancel-session', () => {
      expect(wrapper.emitted('cancel-session')).toEqual([[]]);
    });
  });

  describe('when AgentFlowHeader emits retry-session', () => {
    beforeEach(() => {
      createComponent();
      findAgentFlowHeader().vm.$emit('retry-session');
    });

    it('emits retry-session', () => {
      expect(wrapper.emitted('retry-session')).toEqual([[]]);
    });
  });

  describe('conversation scrolling', () => {
    const findScrollRegion = () => wrapper.findComponent(DuoChatScrollRegion);

    describe('in side panel view', () => {
      beforeEach(() => {
        createComponent({ provide: { isSidePanelView: true } });
      });

      it('scrolls the conversation the way web chat does, following the newest message', () => {
        expect(findScrollRegion().props('lastMessage')).toBe(mockDuoMessages.at(-1));
      });

      it('holds the activity log in the scroll region', () => {
        expect(findScrollRegion().findComponent(AgentActivityLogs).exists()).toBe(true);
      });

      it('keeps the session details below the scroll region', () => {
        expect(findScrollRegion().findComponent(AgentFlowDetailsOverlay).exists()).toBe(false);
        expect(findDetailsOverlay().exists()).toBe(true);
      });
    });

    describe('in page view', () => {
      beforeEach(() => {
        createComponent({ provide: { isSidePanelView: false } });
      });

      it('leaves the scrolling to the page', () => {
        expect(findScrollRegion().exists()).toBe(false);
        expect(findAgentActivityLogs().exists()).toBe(true);
      });
    });
  });

  describe('session details overlay', () => {
    describe('in side panel view', () => {
      beforeEach(() => {
        createComponent({ provide: { isSidePanelView: true } });
      });

      it('renders the info overlay', () => {
        expect(findDetailsOverlay().exists()).toBe(true);
      });

      it('does not render the full info list', () => {
        expect(findAgentFlowDetailsPanel().exists()).toBe(false);
      });

      it('passes the session details to the overlay', () => {
        expect(findDetailsOverlay().props()).toMatchObject({
          workflowId: defaultProps.workflowId,
          agentFlowDefinition: defaultProps.agentFlowDefinition,
          agentName: defaultProps.agentName,
          aiCatalogItemPath: defaultProps.aiCatalogItemPath,
          allExecutorUrls: defaultProps.allExecutorUrls,
        });
      });

      describe('when the overlay is toggled', () => {
        beforeEach(() => findDetailsOverlay().vm.$emit('toggle'));

        it('persists the toggled state for the session', () => {
          expect(toggleInfoToggle).toHaveBeenCalledWith(defaultProps.workflowId, 'ai_panel');
        });
      });

      it('renders the overlay outside the two-column layout wrapper', () => {
        expect(findContainer().findComponent(AgentFlowDetailsOverlay).exists()).toBe(false);
      });
    });

    describe('session information toggle', () => {
      describe('when session info is visible', () => {
        beforeEach(() => {
          createComponent({
            provide: { isSidePanelView: true },
            apolloData: { infoToggleStates: { 'ai_panel:123': true } },
          });
        });

        it('opens the overlay', () => {
          expect(findDetailsOverlay().props('visible')).toBe(true);
        });
      });

      describe('when session info is not visible', () => {
        beforeEach(() => {
          createComponent({ provide: { isSidePanelView: true } });
        });

        it('closes the overlay', () => {
          expect(findDetailsOverlay().props('visible')).toBe(false);
        });
      });
    });

    describe('in page view', () => {
      beforeEach(() => {
        createComponent({ provide: { isSidePanelView: false } });
      });

      it('does not render the overlay', () => {
        expect(findDetailsOverlay().exists()).toBe(false);
      });
    });
  });

  describe('read-only sessions', () => {
    const findBanner = () => wrapper.findComponent(GlAlert);

    describe('when the session is an idle CLI session', () => {
      beforeEach(() =>
        createComponent({ props: { status: 'INPUT_REQUIRED', sourceType: 'DUO_CLI_INTERACTIVE' } }),
      );

      it('renders the read-only banner', () => {
        expect(findBanner().props()).toMatchObject({
          title: 'Read-only on the web',
          dismissible: false,
          variant: 'info',
        });
        expect(findBanner().text()).toBe('This session is running in the CLI. Continue it there.');
      });

      it('passes the source type to the header', () => {
        expect(findAgentFlowHeader().props('sourceType')).toBe('DUO_CLI_INTERACTIVE');
      });

      it('passes the source type to the activity logs', () => {
        expect(findAgentActivityLogs().props('sourceType')).toBe('DUO_CLI_INTERACTIVE');
      });

      it('passes the read-only flag to the details panel', () => {
        expect(findAgentFlowDetailsPanel().props('isReadOnlySession')).toBe(true);
      });
    });

    describe('when the session is an IDE session waiting for approval', () => {
      beforeEach(() =>
        createComponent({
          props: { status: 'TOOL_CALL_APPROVAL_REQUIRED', sourceType: 'IDE_EXTENSION' },
        }),
      );

      it('tells the user to approve in the IDE', () => {
        expect(findBanner().text()).toBe('Approve this action in the IDE.');
      });
    });

    describe('when the session is in the side panel', () => {
      beforeEach(() =>
        createComponent({
          props: { status: 'RUNNING', sourceType: 'IDE_EXTENSION' },
          provide: { isSidePanelView: true },
        }),
      );

      it('passes the read-only flag to the details overlay', () => {
        expect(findDetailsOverlay().props('isReadOnlySession')).toBe(true);
      });
    });

    describe.each`
      description                 | status              | sourceType
      ${'a running CLI session'}  | ${'RUNNING'}        | ${'DUO_CLI_INTERACTIVE'}
      ${'a failed IDE session'}   | ${'FAILED'}         | ${'IDE_EXTENSION'}
      ${'a web session waiting'}  | ${'INPUT_REQUIRED'} | ${''}
      ${'a headless CLI session'} | ${'INPUT_REQUIRED'} | ${'DUO_CLI_RUN'}
    `('when the session is $description', ({ status, sourceType }) => {
      beforeEach(() => createComponent({ props: { status, sourceType } }));

      it('does not render the banner', () => {
        expect(findBanner().exists()).toBe(false);
      });
    });
  });

  describe('error alert', () => {
    describe('when status is not FAILED', () => {
      beforeEach(() => {
        createComponent({ props: { status: 'RUNNING' } });
      });

      it('does not render', () => {
        expect(findErrorAlert().exists()).toBe(false);
      });
    });

    describe('when status is FAILED', () => {
      beforeEach(() => {
        createComponent({ props: { status: 'FAILED' } });
      });

      it('renders', () => {
        expect(findErrorAlert().exists()).toBe(true);
      });

      it('hides after being dismissed', async () => {
        findErrorAlert().vm.$emit('dismiss');
        await nextTick();

        expect(findErrorAlert().exists()).toBe(false);
      });
    });

    describe.each`
      description                                 | duoMessages        | selectedKinds | searchTerm | hasMessages
      ${'the session recorded messages'}          | ${mockDuoMessages} | ${[]}         | ${''}      | ${true}
      ${'the session recorded no messages'}       | ${[]}              | ${[]}         | ${''}      | ${false}
      ${'a kinds filter hides every message'}     | ${[]}              | ${['STEP']}   | ${''}      | ${true}
      ${'a kinds filter leaves messages visible'} | ${mockDuoMessages} | ${['TOOL']}   | ${''}      | ${true}
      ${'a search term matches no message'}       | ${[]}              | ${[]}         | ${'spec'}  | ${true}
    `(
      'when status is FAILED and $description',
      ({ duoMessages, selectedKinds, searchTerm, hasMessages }) => {
        beforeEach(() => {
          createComponent({ props: { status: 'FAILED', duoMessages, selectedKinds, searchTerm } });
        });

        it(`passes hasMessages=${hasMessages} to the error alert`, () => {
          expect(findErrorAlert().props('hasMessages')).toBe(hasMessages);
        });
      },
    );

    describe('when status is FAILED with a failure cause and a summary', () => {
      beforeEach(() => {
        createComponent({
          props: {
            status: 'FAILED',
            failureCause: 'The model was unavailable',
            summary: 'The session ran out of time',
          },
        });
      });

      it('passes them to the alert', () => {
        expect(findErrorAlert().props()).toMatchObject({
          failureCause: 'The model was unavailable',
          errorSummary: 'The session ran out of time',
        });
      });
    });
    describe('when status is FAILED and billing is forbidden', () => {
      beforeEach(() => {
        createComponent({
          props: { status: 'FAILED' },
          provide: { creditsAvailable: false, billingForbidden: true },
        });
      });

      it('does not render the error alert', () => {
        expect(findErrorAlert().exists()).toBe(false);
      });

      it('renders the billing forbidden banner instead', () => {
        expect(findUsageBillingForbiddenBanner().exists()).toBe(true);
      });
    });
  });

  describe('no credits banner', () => {
    describe('when credits are available', () => {
      beforeEach(() => {
        createComponent({ provide: { creditsAvailable: true } });
      });

      it('does not render', () => {
        expect(findNoCreditsBanner().exists()).toBe(false);
      });
    });

    describe('when credits are not available', () => {
      beforeEach(() => {
        createComponent({ provide: { creditsAvailable: false } });
      });

      it('renders', () => {
        expect(findNoCreditsBanner().exists()).toBe(true);
      });
    });

    describe('when credits are not available and billing is forbidden', () => {
      beforeEach(() => {
        createComponent({ provide: { creditsAvailable: false, billingForbidden: true } });
      });

      it('does not render', () => {
        expect(findNoCreditsBanner().exists()).toBe(false);
      });
    });
  });

  describe('usage billing forbidden banner', () => {
    describe('when credits are available', () => {
      beforeEach(() => {
        createComponent({ provide: { creditsAvailable: true, billingForbidden: true } });
      });

      it('does not render', () => {
        expect(findUsageBillingForbiddenBanner().exists()).toBe(false);
      });
    });

    describe('when billing is not forbidden', () => {
      beforeEach(() => {
        createComponent({ provide: { creditsAvailable: false, billingForbidden: false } });
      });

      it('does not render', () => {
        expect(findUsageBillingForbiddenBanner().exists()).toBe(false);
      });
    });

    describe('when credits are unavailable and billing is forbidden', () => {
      beforeEach(() => {
        createComponent({ provide: { creditsAvailable: false, billingForbidden: true } });
      });

      it('renders', () => {
        expect(findUsageBillingForbiddenBanner().exists()).toBe(true);
      });
    });
  });

  describe('message kind filter', () => {
    beforeEach(() => {
      createComponent({ props: { selectedKinds: ['TOOL'] } });
    });

    it('passes selectedKinds to AgentActivityLogs', () => {
      expect(findAgentActivityLogs().props('selectedKinds')).toEqual(['TOOL']);
    });

    describe('when AgentActivityLogs emits kinds-change', () => {
      beforeEach(() => {
        findAgentActivityLogs().vm.$emit('kinds-change', ['PROMPT']);
      });

      it('re-emits kinds-change', () => {
        expect(wrapper.emitted('kinds-change')).toEqual([[['PROMPT']]]);
      });
    });
  });

  describe('find in log', () => {
    beforeEach(() => {
      createComponent({ props: { searchTerm: 'spec' } });
    });

    it('passes searchTerm to AgentActivityLogs', () => {
      expect(findAgentActivityLogs().props('searchTerm')).toBe('spec');
    });

    describe('when AgentActivityLogs emits search-change', () => {
      beforeEach(() => {
        findAgentActivityLogs().vm.$emit('search-change', 'specs');
      });

      it('re-emits search-change', () => {
        expect(wrapper.emitted('search-change')).toEqual([['specs']]);
      });
    });
  });
});
