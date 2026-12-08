import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlEmptyState, GlTab, GlTabs } from '@gitlab/ui';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import GovernanceApp from 'ee/ai/governance/components/governance_app.vue';
import AiGovernanceDashboardApp from 'ee/ai/governance/components/dashboard/dashboard_app.vue';
import AgentArtifactsApp from 'ee/agent_artifacts/components/agent_artifacts_app.vue';
import AiToolManagementApp from 'ee/ai/governance/components/ai_tool_management/ai_tool_management_app.vue';
import ConnectedAgentsApp from 'ee/ai/governance/components/connected_agents/connected_agents_app.vue';
import getMcpServersQuery from 'ee/ai/governance/graphql/queries/get_mcp_servers.query.graphql';
import getAiAgentIdentitiesQuery from 'ee/ai/governance/graphql/queries/get_ai_agent_identities.query.graphql';
import PageHeading from '~/vue_shared/components/page_heading.vue';

Vue.use(VueApollo);

const ALL_TABS = [
  'dashboard',
  'tool-management',
  'agent-artifacts',
  'mcp-registry',
  'connected-agents',
];

describe('GovernanceApp', () => {
  let wrapper;

  const createComponent = ({
    glFeatures = {},
    permittedTabs = ALL_TABS,
    mountFn = shallowMountExtended,
  } = {}) => {
    // The lazy tabs resolve their async components after waitForPromises; provide a
    // client so the Apollo-backed MCP registry tab does not error when it mounts.
    const apolloProvider = createMockApollo([
      [
        getMcpServersQuery,
        jest.fn().mockResolvedValue({
          data: {
            aiCatalogMcpServers: {
              nodes: [],
              pageInfo: { hasNextPage: false, hasPreviousPage: false, __typename: 'PageInfo' },
              __typename: 'AiCatalogMcpServerConnection',
            },
          },
        }),
      ],
      [
        getAiAgentIdentitiesQuery,
        jest.fn().mockResolvedValue({
          data: {
            group: {
              id: 'gid://gitlab/Group/1',
              aiAgentIdentities: {
                nodes: [],
                pageInfo: {
                  hasNextPage: false,
                  hasPreviousPage: false,
                  startCursor: null,
                  endCursor: null,
                  __typename: 'PageInfo',
                },
                __typename: 'AiAgentIdentityConnection',
              },
              __typename: 'Group',
            },
          },
        }),
      ],
    ]);

    wrapper = mountFn(GovernanceApp, {
      apolloProvider,
      provide: {
        glFeatures,
        groupFullPath: 'gitlab-org',
        permittedTabs,
      },
    });
  };

  const findPageHeading = () => wrapper.findComponent(PageHeading);
  const findTabs = () => wrapper.findComponent(GlTabs);
  const findToolManagementTab = () => wrapper.findByTestId('tool-management-tab');
  const findAgentArtifactsTab = () => wrapper.findByTestId('agent-artifacts-tab');
  const findDashboardTab = () => wrapper.findByTestId('dashboard-tab');
  const findMcpRegistryTab = () => wrapper.findByTestId('mcp-registry-tab');
  const findConnectedAgentsTab = () => wrapper.findByTestId('connected-agents-tab');

  describe('page heading', () => {
    it('renders the page heading', () => {
      createComponent();

      expect(findPageHeading().exists()).toBe(true);
      expect(findPageHeading().text()).toContain('Control how your AI-powered features are used.');
    });
  });

  describe('GA layout names', () => {
    const tabTitle = (testId) => wrapper.findByTestId(testId).attributes('title');
    const heading = () => findPageHeading().props('heading');
    const openTab = async (index) => {
      findTabs().vm.$emit('input', index);
      await nextTick();
    };

    it('keeps the tab names and the page heading when the flag is off', async () => {
      createComponent({ glFeatures: { aiGovernanceDashboard: true } });

      expect(tabTitle('tool-management-tab')).toBe('Tool management');
      expect(tabTitle('agent-artifacts-tab')).toBe('Audit events');
      expect(heading()).toBe('AI Governance');

      await openTab(2);

      expect(heading()).toBe('AI Governance');
    });

    describe('with the flag on', () => {
      const glFeatures = {
        aiGovernanceDashboard: true,
        aiGovernanceSessionsApi: true,
        aiGovernanceConnectedAgents: true,
        aiGovernanceDashboardGaLayout: true,
      };

      it('renames the Audit events tab and keeps the other tab names', () => {
        createComponent({ glFeatures });

        expect(tabTitle('dashboard-tab')).toBe('Dashboard');
        expect(tabTitle('tool-management-tab')).toBe('Tool management');
        expect(tabTitle('agent-artifacts-tab')).toBe('Audit log');
        expect(tabTitle('connected-agents-tab')).toBe('Connected agents');
        expect(tabTitle('mcp-registry-tab')).toBe('MCP registry');
      });

      it.each`
        index | expected
        ${0}  | ${'AI Controls Dashboard'}
        ${1}  | ${'Tool management'}
        ${2}  | ${'Audit log'}
        ${3}  | ${'Connected agents'}
        ${4}  | ${'MCP registry'}
      `('heads the page with $expected when tab $index is open', async ({ index, expected }) => {
        createComponent({ glFeatures });

        await openTab(index);

        expect(heading()).toBe(expected);
      });

      // Guards the tab list the heading reads from against the tabs the template renders.
      it('heads the page with the label of the open tab after the Dashboard', async () => {
        createComponent({ glFeatures });
        const labels = wrapper
          .findAllComponents(GlTab)
          .wrappers.map((tab) => tab.attributes('title'));
        const headings = [];

        for (let index = 1; index < labels.length; index += 1) {
          // eslint-disable-next-line no-await-in-loop
          await openTab(index);
          headings.push(heading());
        }

        expect(headings).toEqual(labels.slice(1));
      });

      it('names the tab opened from the tab query param', async () => {
        setWindowLocation('?tab=agent-artifacts');
        createComponent({ glFeatures, permittedTabs: [], mountFn: mountExtended });
        await waitForPromises();

        expect(heading()).toBe('Audit log');
      });

      it('finds the open tab when the Dashboard and Connected agents tabs are hidden', async () => {
        createComponent({ glFeatures: { aiGovernanceDashboardGaLayout: true } });

        expect(heading()).toBe('Tool management');

        await openTab(2);

        expect(heading()).toBe('MCP registry');
      });
    });
  });

  describe('tabs', () => {
    it('renders the GlTabs component', () => {
      createComponent();

      expect(findTabs().exists()).toBe(true);
    });

    it('renders the Tool management tab', () => {
      createComponent();

      expect(findToolManagementTab().exists()).toBe(true);
    });

    it('renders the MCP registry tab', () => {
      createComponent();

      expect(findMcpRegistryTab().exists()).toBe(true);
    });
  });

  describe('Audit events tab', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the Audit events tab', () => {
      expect(findAgentArtifactsTab().exists()).toBe(true);
    });

    it('renders AgentArtifactsApp when the Audit events tab is active', async () => {
      await findTabs().vm.$emit('input', 1);
      await waitForPromises();

      expect(wrapper.findComponent(AgentArtifactsApp).exists()).toBe(true);
    });
  });

  describe('when aiGovernanceDashboard feature flag is enabled', () => {
    beforeEach(() => {
      createComponent({ glFeatures: { aiGovernanceDashboard: true } });
    });

    it('renders the Dashboard tab', () => {
      expect(findDashboardTab().exists()).toBe(true);
    });

    it('renders AiGovernanceDashboardApp when the Dashboard tab is active', async () => {
      await waitForPromises();

      expect(wrapper.findComponent(AiGovernanceDashboardApp).exists()).toBe(true);
    });
  });

  describe('when aiGovernanceDashboard feature flag is disabled', () => {
    beforeEach(() => {
      createComponent({ glFeatures: { aiGovernanceDashboard: false } });
    });

    it('does not render the Dashboard tab', () => {
      expect(findDashboardTab().exists()).toBe(false);
    });
  });

  describe('Connected agents tab', () => {
    const bothFlags = { aiGovernanceSessionsApi: true, aiGovernanceConnectedAgents: true };

    it.each`
      aiGovernanceSessionsApi | aiGovernanceConnectedAgents
      ${false}                | ${false}
      ${true}                 | ${false}
      ${false}                | ${true}
    `(
      'does not render the tab when aiGovernanceSessionsApi is $aiGovernanceSessionsApi and aiGovernanceConnectedAgents is $aiGovernanceConnectedAgents',
      (glFeatures) => {
        createComponent({ glFeatures });

        expect(findConnectedAgentsTab().exists()).toBe(false);
      },
    );

    it('renders the tab when both feature flags are enabled', () => {
      createComponent({ glFeatures: bothFlags });

      expect(findConnectedAgentsTab().exists()).toBe(true);
    });

    it('renders ConnectedAgentsApp when the Connected agents tab is active', async () => {
      createComponent({ glFeatures: bothFlags });
      await findTabs().vm.$emit('input', 2);
      await waitForPromises();

      expect(wrapper.findComponent(ConnectedAgentsApp).exists()).toBe(true);
    });

    it('opens the tab from the tab query param when both feature flags are enabled', async () => {
      setWindowLocation('?tab=connected-agents');
      createComponent({ glFeatures: bothFlags, mountFn: mountExtended });
      await waitForPromises();

      expect(findTabs().props('value')).toBe(2);
      expect(wrapper.findComponent(ConnectedAgentsApp).exists()).toBe(true);
    });

    it('opens the first tab from the tab query param when aiGovernanceConnectedAgents is disabled', async () => {
      setWindowLocation('?tab=connected-agents');
      createComponent({
        glFeatures: { aiGovernanceSessionsApi: true },
        mountFn: mountExtended,
      });
      await waitForPromises();

      expect(findTabs().props('value')).toBe(0);
      expect(findConnectedAgentsTab().exists()).toBe(false);
      expect(wrapper.findComponent(ConnectedAgentsApp).exists()).toBe(false);
      expect(wrapper.findComponent(AiToolManagementApp).exists()).toBe(true);
    });
  });

  describe('tab permissions', () => {
    it('renders the tab app when the tab is permitted', async () => {
      createComponent({ permittedTabs: ['tool-management'] });
      await waitForPromises();

      expect(wrapper.findComponent(AiToolManagementApp).exists()).toBe(true);
      expect(findToolManagementTab().findComponent(GlEmptyState).exists()).toBe(false);
    });

    it('renders the empty state instead of the tab app when the tab is not permitted', async () => {
      createComponent({ permittedTabs: [] });
      await waitForPromises();

      expect(findToolManagementTab().exists()).toBe(true);
      expect(wrapper.findComponent(AiToolManagementApp).exists()).toBe(false);
      expect(findToolManagementTab().findComponent(GlEmptyState).props('title')).toBe(
        "You don't have access to this tab",
      );
    });

    it('still renders every tab whose feature flag is on', () => {
      createComponent({
        glFeatures: {
          aiGovernanceDashboard: true,
          aiGovernanceSessionsApi: true,
          aiGovernanceConnectedAgents: true,
        },
        permittedTabs: [],
      });

      expect(findDashboardTab().exists()).toBe(true);
      expect(findToolManagementTab().exists()).toBe(true);
      expect(findAgentArtifactsTab().exists()).toBe(true);
      expect(findMcpRegistryTab().exists()).toBe(true);
      expect(findConnectedAgentsTab().exists()).toBe(true);
    });

    it('opens an unpermitted tab from the tab query param with the empty state', async () => {
      setWindowLocation('?tab=agent-artifacts');

      createComponent({
        permittedTabs: ['tool-management'],
        mountFn: mountExtended,
      });
      await waitForPromises();

      expect(findTabs().props('value')).toBe(1);
      expect(wrapper.findComponent(AiToolManagementApp).exists()).toBe(false);
      expect(wrapper.findComponent(AgentArtifactsApp).exists()).toBe(false);
      expect(findAgentArtifactsTab().findComponent(GlEmptyState).exists()).toBe(true);
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    beforeEach(() => {
      createComponent({
        glFeatures: {
          aiGovernanceDashboard: true,
          aiGovernanceSessionsApi: true,
          aiGovernanceConnectedAgents: true,
        },
      });
    });

    it.each`
      testId                    | label
      ${'dashboard-tab'}        | ${'dashboard'}
      ${'tool-management-tab'}  | ${'tool_management'}
      ${'agent-artifacts-tab'}  | ${'audit_events'}
      ${'mcp-registry-tab'}     | ${'mcp_registry'}
      ${'connected-agents-tab'} | ${'connected_agents'}
    `('tracks a click on the $label tab', ({ testId, label }) => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      wrapper.findComponentByTestId(testId).vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith(
        'click_tab_on_ai_governance_page',
        { label },
        undefined,
      );
    });

    it('does not track the tab opened on load', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findTabs().vm.$emit('input', 1);

      expect(trackEventSpy).not.toHaveBeenCalledWith(
        'click_tab_on_ai_governance_page',
        expect.anything(),
        undefined,
      );
    });
  });
});
