import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlDashboardPanel } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo from 'helpers/mock_apollo_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import { updateHistory } from '~/lib/utils/url_utility';
import AiGovernanceDashboardApp from 'ee/ai/governance/components/dashboard/dashboard_app.vue';
import AuditTrailCard from 'ee/ai/governance/components/dashboard/cards/audit_trail_card.vue';
import AgentInventoryCard from 'ee/ai/governance/components/dashboard/cards/agent_inventory_card.vue';
import GovernanceSidePanel from 'ee/ai/governance/components/side_panel/governance_side_panel.vue';
import { cacheConfig } from 'ee/ai/governance/graphql/cache_config';
import getAiGovernanceMetricsQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_metrics.query.graphql';
import getSessionDistributionQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_session_distribution.query.graphql';
import getSkillguardSummaryQuery from 'ee/ai/governance/graphql/queries/get_skillguard_summary.query.graphql';
import getToolCallsByRiskQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls_by_risk.query.graphql';
import getViolationsCountQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_violations_count.query.graphql';
import SessionDistributionCard from 'ee/ai/governance/components/dashboard/cards/session_distribution_card.vue';
import SkillguardCard from 'ee/ai/governance/components/dashboard/cards/skillguard_card.vue';
import ToolCallsByRiskCard from 'ee/ai/governance/components/dashboard/cards/tool_calls_by_risk_card.vue';
import DashboardListCard from 'ee/ai/governance/components/dashboard/cards/dashboard_list_card.vue';
import DonutChart from 'ee/ai/governance/components/dashboard/charts/donut_chart.vue';
import DashboardSection from 'ee/ai/governance/components/dashboard/dashboard_section.vue';
import OverviewTile from 'ee/ai/governance/components/dashboard/overview_tile.vue';

Vue.use(VueApollo);

// setWindowLocation fakes `location`, so a replaceState cannot be read back from it.
jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  updateHistory: jest.fn(),
}));

const GROUP_FULL_PATH = 'gitlab-org';

const point = (c, i) => ({ bucketStart: `2026-07-2${i}T00:00:00Z`, count: c });

const kpi = (count, previousCount, counts) => ({
  count,
  previousCount,
  trend: counts.map(point),
  cumulativeTrend: null,
});

const withCumulativeTrend = (base, counts) => ({ ...base, cumulativeTrend: counts.map(point) });

// Typed, so the queries that read the same group share one cache entry, as they do in the app.
const GROUP = { __typename: 'Group', id: 'gid://gitlab/Group/1' };

const metricsResponse = {
  data: {
    group: {
      ...GROUP,
      aiGovernanceMetrics: {
        agents: kpi(12, 8, [8, 10, 12]),
        sessions: kpi(40, 55, [55, 48, 40]),
        toolCalls: null,
      },
    },
  },
};

const sessionDistributionResponse = {
  data: {
    group: {
      ...GROUP,
      aiGovernanceMetrics: {
        sessionDistribution: { totalSessions: 40, totalDevelopers: 1250, slices: [] },
      },
    },
  },
};

const skillguardResponse = {
  data: {
    group: {
      ...GROUP,
      vulnerabilitySeveritiesCount: {
        critical: 4,
        high: 10,
        medium: 8,
        low: 3,
        unknown: 1,
        info: 0,
      },
      vulnerabilities: { nodes: [] },
    },
  },
};

const toolCallsByRiskResponse = (byRisk) => ({
  data: { group: { ...GROUP, aiGovernanceToolCalls: { byRisk } } },
});

const byRisk = (slices) => ({
  total: slices.reduce((sum, { count }) => sum + count, 0),
  slices,
});

describe('AiGovernanceDashboardApp', () => {
  let wrapper;

  let sessionDistributionHandler;
  let skillguardHandler;
  let toolCallsByRiskHandler;
  let violationsCountHandler;

  const createComponent = ({
    handler = jest.fn().mockResolvedValue(metricsResponse),
    toolCallsByRiskData = byRisk([
      { risk: 'READ', count: 300 },
      { risk: 'WRITE', count: 40 },
      { risk: 'DESTROY', count: 12 },
    ]),
    glFeatures = {
      aiGovernanceMcpServerActivity: true,
      aiGovernanceConnectedAgentsFilter: true,
      aiGovernanceToolCalls: true,
    },
    provide = {},
    stubs = {},
    violationsCount = 3,
    violationsPending = false,
  } = {}) => {
    sessionDistributionHandler = jest.fn().mockResolvedValue(sessionDistributionResponse);
    violationsCountHandler = violationsPending
      ? jest.fn(() => new Promise(() => {}))
      : jest.fn().mockResolvedValue({
          data: {
            group: {
              id: 'gid://gitlab/Group/1',
              aiGovernanceMetrics: { violationsCount, __typename: 'AiGovernanceMetrics' },
              __typename: 'Group',
            },
          },
        });
    skillguardHandler = jest.fn().mockResolvedValue(skillguardResponse);
    toolCallsByRiskHandler = jest
      .fn()
      .mockResolvedValue(toolCallsByRiskResponse(toolCallsByRiskData));

    const apolloProvider = createMockApollo(
      [
        [getAiGovernanceMetricsQuery, handler],
        [getSessionDistributionQuery, sessionDistributionHandler],
        [getSkillguardSummaryQuery, skillguardHandler],
        [getToolCallsByRiskQuery, toolCallsByRiskHandler],
        [getViolationsCountQuery, violationsCountHandler],
      ],
      {},
      cacheConfig,
    );

    wrapper = shallowMountExtended(AiGovernanceDashboardApp, {
      apolloProvider,
      provide: {
        groupFullPath: GROUP_FULL_PATH,
        projectFullPath: '',
        projectId: null,
        glFeatures,
        ...provide,
      },
      stubs,
    });
  };

  const findSummaryMetric = (key) => wrapper.findComponentByTestId(`summary-metric-${key}`);
  const findCard = (key) => wrapper.findByTestId(`dashboard-card-${key}`);
  const findAgentClassFilter = () => wrapper.findComponentByTestId('agent-class-filter');
  const findTimeframeFilter = () => wrapper.findComponentByTestId('timeframe-filter');

  const toolCallsResponse = {
    data: {
      group: {
        ...metricsResponse.data.group,
        aiGovernanceMetrics: {
          ...metricsResponse.data.group.aiGovernanceMetrics,
          toolCalls: kpi(190, 122, [40, 60, 90]),
        },
      },
    },
  };

  const createWithTile = (handler = jest.fn().mockResolvedValue(toolCallsResponse)) =>
    createComponent({ handler, glFeatures: { aiGovernanceToolCalls: true } });

  describe('summary header', () => {
    beforeEach(() => createComponent());

    it.each(['agents', 'sessions'])('renders the %s summary metric', (key) => {
      expect(findSummaryMetric(key).exists()).toBe(true);
    });

    it('does not render a compliance posture tile', () => {
      expect(findSummaryMetric('posture').exists()).toBe(false);
    });
  });

  describe('AI tool calls tile', () => {
    it('is hidden and not requested when the feature flag is off', async () => {
      const handler = jest.fn().mockResolvedValue(metricsResponse);
      createComponent({ handler, glFeatures: {} });
      await waitForPromises();

      expect(findSummaryMetric('tool-calls').exists()).toBe(false);
      expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeToolCalls: false }));
    });

    it('leaves the dashboard as it was before tool calls when the feature flag is off', async () => {
      const handler = jest.fn().mockResolvedValue(metricsResponse);
      createComponent({ handler, glFeatures: { aiGovernanceMcpServerActivity: true } });
      await waitForPromises();

      const testIds = (prefix) =>
        wrapper
          .findAll(`[data-testid^="${prefix}"]`)
          .wrappers.map((w) => w.attributes('data-testid'));

      expect(testIds('summary-metric-')).toEqual([
        'summary-metric-agents',
        'summary-metric-sessions',
      ]);
      expect(testIds('dashboard-card-')).toEqual([
        'dashboard-card-agent-inventory',
        'dashboard-card-audit-trail',
        'dashboard-card-developer-activity',
        'dashboard-card-project-exposure',
        'dashboard-card-mcp-server-activity',
      ]);
      expect(handler).toHaveBeenCalledTimes(1);
      expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeToolCalls: false }));
    });

    it('explains each tile in a popover, in the words of the API field descriptions', async () => {
      createWithTile();
      await waitForPromises();

      expect(findSummaryMetric('agents').props('helpText')).toBe(
        'Distinct AI agents with at least one session in the time range. Agentic Chat conversations are not counted.',
      );
      expect(findSummaryMetric('sessions').props('helpText')).toBe(
        'AI sessions started in the time range, including Agentic Chat conversations.',
      );
      expect(findSummaryMetric('tool-calls').props('helpText')).toBe(
        'Every tool call made by AI agents in the time range.',
      );
    });

    it('requests the toolCalls field when the feature flag is on', async () => {
      const handler = jest.fn().mockResolvedValue(toolCallsResponse);
      createWithTile(handler);
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeToolCalls: true }));
    });

    it('renders the count, the change as a share of the previous period and the trend', async () => {
      createWithTile();
      await waitForPromises();

      const tile = findSummaryMetric('tool-calls');

      expect(tile.props()).toMatchObject({
        label: 'Total number of tool calls',
        value: '190',
        delta: '+56% this week',
        deltaDirection: 'up',
      });
      expect(tile.props('chartData')).toHaveLength(3);
    });

    it('charts cumulativeTrend in preference to trend', async () => {
      const cumulativeResponse = {
        data: {
          group: {
            ...metricsResponse.data.group,
            aiGovernanceMetrics: {
              ...metricsResponse.data.group.aiGovernanceMetrics,
              toolCalls: withCumulativeTrend(kpi(190, 122, [40, 60, 90]), [150, 170, 190]),
            },
          },
        },
      };
      createWithTile(jest.fn().mockResolvedValue(cumulativeResponse));
      await waitForPromises();

      expect(
        findSummaryMetric('tool-calls')
          .props('chartData')
          .map(([, count]) => count),
      ).toEqual([150, 170, 190]);
    });

    it('falls back to a placeholder when the KPI is missing', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(metricsResponse),
        glFeatures: { aiGovernanceToolCalls: true },
      });
      await waitForPromises();

      expect(findSummaryMetric('tool-calls').props('value')).toBe('\u2014');
    });
  });

  describe('metrics wiring', () => {
    it('requests group metrics with the default timeframe and agent class', async () => {
      const handler = jest.fn().mockResolvedValue(metricsResponse);
      createComponent({ handler });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(
        expect.objectContaining({
          groupFullPath: GROUP_FULL_PATH,
          isProject: false,
          timeframe: 'LAST_7_DAYS',
          agentClass: 'ALL',
        }),
      );
    });

    it('re-queries with the selected agent class when the filter changes', async () => {
      const handler = jest.fn().mockResolvedValue(metricsResponse);
      createComponent({ handler });
      await waitForPromises();

      findAgentClassFilter().vm.$emit('input', 'EXTERNAL');
      await waitForPromises();

      expect(handler).toHaveBeenLastCalledWith(expect.objectContaining({ agentClass: 'EXTERNAL' }));
    });

    it.each([
      'audit-trail',
      'agent-inventory',
      'developer-activity',
      'project-exposure',
      'tool-calls',
      'tool-calls-by-risk',
    ])('passes the selected agent class down to the %s card', async (key) => {
      createComponent();
      await waitForPromises();

      expect(wrapper.findComponentByTestId(`dashboard-card-${key}`).props('agentClass')).toBe(
        'ALL',
      );

      findAgentClassFilter().vm.$emit('input', 'INTERNAL_DAP');
      await waitForPromises();

      expect(wrapper.findComponentByTestId(`dashboard-card-${key}`).props('agentClass')).toBe(
        'INTERNAL_DAP',
      );
    });

    describe('date range filter', () => {
      it('offers only the 7 and 30 day windows', () => {
        createComponent();

        expect(findTimeframeFilter().props('options')).toEqual([
          { value: 'LAST_7_DAYS', text: 'Last 7 days' },
          { value: 'LAST_30_DAYS', text: 'Last 30 days' },
        ]);
      });

      it('queries the selected window', async () => {
        const handler = jest.fn().mockResolvedValue(metricsResponse);
        createComponent({ handler });
        await waitForPromises();

        expect(handler).toHaveBeenCalledWith(expect.objectContaining({ timeframe: 'LAST_7_DAYS' }));
      });

      it('re-queries with LAST_30_DAYS when picked', async () => {
        const handler = jest.fn().mockResolvedValue(metricsResponse);
        createComponent({ handler });
        await waitForPromises();

        findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
        await waitForPromises();

        expect(handler).toHaveBeenLastCalledWith(
          expect.objectContaining({ timeframe: 'LAST_30_DAYS' }),
        );
      });

      it.each(['developer-activity', 'project-exposure', 'tool-calls', 'tool-calls-by-risk'])(
        'passes the selected window down to the %s card',
        async (key) => {
          createComponent();
          await waitForPromises();

          expect(wrapper.findComponentByTestId(`dashboard-card-${key}`).props('timeframe')).toBe(
            'LAST_7_DAYS',
          );

          findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
          await waitForPromises();

          expect(wrapper.findComponentByTestId(`dashboard-card-${key}`).props('timeframe')).toBe(
            'LAST_30_DAYS',
          );
        },
      );

      it('relabels the tile delta for the selected window', async () => {
        createComponent();
        await waitForPromises();

        expect(findSummaryMetric('agents').props('delta')).toBe('+4 this week');

        findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
        await waitForPromises();

        expect(findSummaryMetric('agents').props('delta')).toBe('+4 this month');
      });
    });

    describe('with the connected agents filter disabled', () => {
      const dapOnly = { aiGovernanceMcpServerActivity: true, aiGovernanceToolCalls: true };

      it('offers DAP as the only agent class', () => {
        createComponent({ glFeatures: dapOnly });

        expect(findAgentClassFilter().props('options')).toEqual([
          { value: 'INTERNAL_DAP', text: 'DAP' },
        ]);
      });

      it('queries DAP metrics rather than all agents', async () => {
        const handler = jest.fn().mockResolvedValue(metricsResponse);
        createComponent({ glFeatures: dapOnly, handler });
        await waitForPromises();

        expect(handler).toHaveBeenCalledWith(
          expect.objectContaining({ agentClass: 'INTERNAL_DAP' }),
        );
      });

      it.each([
        'audit-trail',
        'agent-inventory',
        'developer-activity',
        'project-exposure',
        'tool-calls',
        'tool-calls-by-risk',
      ])('scopes the %s card to DAP', async (key) => {
        createComponent({ glFeatures: dapOnly });
        await waitForPromises();

        expect(wrapper.findComponentByTestId(`dashboard-card-${key}`).props('agentClass')).toBe(
          'INTERNAL_DAP',
        );
      });
    });

    it('maps a rising KPI to an up delta and a trend sparkline', async () => {
      createComponent();
      await waitForPromises();

      const agents = findSummaryMetric('agents');
      expect(agents.props('value')).toBe('12');
      expect(agents.props('delta')).toBe('+4 this week');
      expect(agents.props('deltaDirection')).toBe('up');

      // No cumulativeTrend in this fixture, so the tile falls back to `trend`.
      const chartData = agents.props('chartData');
      expect(chartData.map((p) => p[1])).toEqual([8, 10, 12]);
      // x-axis is a formatted date label (from bucketStart), not a bare index.
      expect(typeof chartData[0][0]).toBe('string');
    });

    it('charts cumulativeTrend in preference to trend when the backend returns it', async () => {
      const withCumulative = {
        data: {
          group: {
            id: 'gid://gitlab/Group/1',
            aiGovernanceMetrics: {
              agents: withCumulativeTrend(kpi(12, 8, [8, 10, 12]), [40, 44, 52]),
              sessions: withCumulativeTrend(kpi(40, 55, [55, 48, 40]), [100, 148, 188]),
              toolCalls: null,
            },
          },
        },
      };
      createComponent({ handler: jest.fn().mockResolvedValue(withCumulative) });
      await waitForPromises();

      expect(
        findSummaryMetric('agents')
          .props('chartData')
          .map((p) => p[1]),
      ).toEqual([40, 44, 52]);
      expect(
        findSummaryMetric('sessions')
          .props('chartData')
          .map((p) => p[1]),
      ).toEqual([100, 148, 188]);
    });

    it('falls back to trend when cumulativeTrend comes back empty', async () => {
      const emptyCumulative = {
        data: {
          group: {
            id: 'gid://gitlab/Group/1',
            aiGovernanceMetrics: {
              agents: withCumulativeTrend(kpi(12, 8, [8, 10, 12]), []),
              sessions: kpi(40, 55, [55, 48, 40]),
              toolCalls: null,
            },
          },
        },
      };
      createComponent({ handler: jest.fn().mockResolvedValue(emptyCumulative) });
      await waitForPromises();

      expect(
        findSummaryMetric('agents')
          .props('chartData')
          .map((p) => p[1]),
      ).toEqual([8, 10, 12]);
    });

    it('maps a falling KPI to a down delta', async () => {
      createComponent();
      await waitForPromises();

      const sessions = findSummaryMetric('sessions');
      expect(sessions.props('value')).toBe('40');
      expect(sessions.props('delta')).toBe('-27% this week');
      expect(sessions.props('deltaDirection')).toBe('down');
    });

    describe('sessions and tool calls tile change as a percentage', () => {
      const withSessions = (sessions) => ({
        data: {
          group: {
            id: 'gid://gitlab/Group/1',
            aiGovernanceMetrics: { ...metricsResponse.data.group.aiGovernanceMetrics, sessions },
          },
        },
      });

      it('shows the rise as a share of the previous period', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(withSessions(kpi(62, 50, [50, 56, 62]))),
        });
        await waitForPromises();

        expect(findSummaryMetric('sessions').props('delta')).toBe('+24% this week');
        expect(findSummaryMetric('sessions').props('deltaDirection')).toBe('up');
      });

      it('falls back to the count when the previous period had no sessions', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(withSessions(kpi(9, 0, [0, 4, 9]))),
        });
        await waitForPromises();

        expect(findSummaryMetric('sessions').props('delta')).toBe('+9 this week');
      });

      it('falls back to the count when the share rounds to zero', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(withSessions(kpi(1001, 1000, [1000, 1000, 1001]))),
        });
        await waitForPromises();

        expect(findSummaryMetric('sessions').props('delta')).toBe('+1 this week');
      });

      it('shows the tool calls rise as a share of the previous period', async () => {
        createWithTile();
        await waitForPromises();

        expect(findSummaryMetric('tool-calls').props('delta')).toBe('+56% this week');
        expect(findSummaryMetric('tool-calls').props('deltaDirection')).toBe('up');
      });

      it('keeps the count on the agents tile', async () => {
        createComponent();
        await waitForPromises();

        expect(findSummaryMetric('agents').props('delta')).toBe('+4 this week');
      });
    });

    it('falls back to a neutral placeholder when metrics are unavailable', async () => {
      const nullResponse = {
        data: { group: { id: 'gid://gitlab/Group/1', aiGovernanceMetrics: null } },
      };
      createComponent({ handler: jest.fn().mockResolvedValue(nullResponse) });
      await waitForPromises();

      const agents = findSummaryMetric('agents');
      expect(agents.props('value')).toBe('—');
    });
  });

  describe('session distribution card', () => {
    const findSessionDistributionCard = () =>
      wrapper.findComponentByTestId('dashboard-card-session-distribution');

    describe('with the charts feature flag on', () => {
      beforeEach(async () => {
        createComponent({
          glFeatures: {
            aiGovernanceDashboardCharts: true,
            aiGovernanceConnectedAgentsFilter: true,
          },
        });
        await waitForPromises();
      });

      it('renders the card', () => {
        expect(wrapper.findComponent(SessionDistributionCard).exists()).toBe(true);
      });

      it('renders the card right after the AI agent inventory card', () => {
        const order = wrapper
          .findAll('[data-testid^="dashboard-card-"]')
          .wrappers.map((w) => w.attributes('data-testid'));

        expect(order.indexOf('dashboard-card-session-distribution')).toBe(
          order.indexOf('dashboard-card-agent-inventory') + 1,
        );
      });

      it('passes the selected filters down to the card', async () => {
        expect(findSessionDistributionCard().props()).toMatchObject({
          agentClass: 'ALL',
          timeframe: 'LAST_7_DAYS',
        });

        findAgentClassFilter().vm.$emit('input', 'EXTERNAL');
        findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
        await waitForPromises();

        expect(findSessionDistributionCard().props()).toMatchObject({
          agentClass: 'EXTERNAL',
          timeframe: 'LAST_30_DAYS',
        });
      });
    });

    describe('with the charts feature flag off', () => {
      let handler;

      beforeEach(async () => {
        handler = jest.fn().mockResolvedValue(metricsResponse);
        createComponent({ handler, glFeatures: { aiGovernanceDashboardCharts: false } });
        await waitForPromises();
      });

      it('does not render the card', () => {
        expect(findSessionDistributionCard().exists()).toBe(false);
      });

      it('still renders the AI agent inventory card', () => {
        expect(findCard('agent-inventory').exists()).toBe(true);
      });

      it('does not send a session distribution variable with the metrics query', () => {
        expect(handler).toHaveBeenCalledTimes(1);
        expect(handler.mock.calls[0][0]).not.toHaveProperty('includeSessionDistribution');
      });
    });

    // A variable used only inside a node that @gl_introduced strips looks unused
    // to the backend validator, which then rejects the whole operation.
    it('keeps the session distribution out of the shared metrics query', () => {
      const [operation] = getAiGovernanceMetricsQuery.definitions;
      const variableNames = operation.variableDefinitions.map(
        ({ variable }) => variable.name.value,
      );

      expect(variableNames).not.toContain('includeSessionDistribution');
      expect(getAiGovernanceMetricsQuery.loc.source.body).not.toContain('sessionDistribution');
    });
  });

  describe('data-backed cards', () => {
    beforeEach(() => createComponent());

    it('renders the Audit logs card', () => {
      expect(wrapper.findComponent(AuditTrailCard).exists()).toBe(true);
      expect(findCard('audit-trail').exists()).toBe(true);
    });

    it('renders the AI agent inventory card', () => {
      expect(wrapper.findComponent(AgentInventoryCard).exists()).toBe(true);
      expect(findCard('agent-inventory').exists()).toBe(true);
    });

    it('renders the Developer activity card', () => {
      expect(findCard('developer-activity').exists()).toBe(true);
    });

    it('renders the MCP server activity card when its feature flag is on', () => {
      expect(findCard('mcp-server-activity').exists()).toBe(true);
    });

    it('hides the MCP server activity card when its feature flag is off', () => {
      createComponent({ glFeatures: { aiGovernanceMcpServerActivity: false } });

      expect(findCard('mcp-server-activity').exists()).toBe(false);
    });

    it('renders the Project exposure card', () => {
      expect(findCard('project-exposure').exists()).toBe(true);
    });

    it('does not segment the MCP servers card by agent class', () => {
      // The card declares no agentClass prop, so a stray template binding would
      // arrive as an attribute; asserting on props passes either way.
      const mcpCard = wrapper.findComponentByTestId('dashboard-card-mcp-server-activity');

      expect(mcpCard.attributes('agent-class')).toBeUndefined();
    });

    it('renders the SkillGuard card when its feature flag is on', () => {
      createComponent({ glFeatures: { aiGovernanceSkillguardWidget: true } });

      expect(findCard('skillguard').exists()).toBe(true);
    });

    it('hides the SkillGuard card when its feature flag is off', () => {
      createComponent({ glFeatures: { aiGovernanceSkillguardWidget: false } });

      expect(findCard('skillguard').exists()).toBe(false);
    });

    it('renders the SkillGuard card at project scope too', () => {
      createComponent({
        glFeatures: { aiGovernanceSkillguardWidget: true },
        provide: { projectId: '1', projectFullPath: 'gitlab-duo/test' },
      });

      expect(findCard('skillguard').exists()).toBe(true);
    });

    it('renders the Top tools by calls card when its feature flag is on', () => {
      expect(findCard('tool-calls').exists()).toBe(true);
    });

    it('hides the Top tools by calls card when its feature flag is off', () => {
      createComponent({ glFeatures: { aiGovernanceToolCalls: false } });

      expect(findCard('tool-calls').exists()).toBe(false);
    });

    it('renders the Tool calls by action card when the tool calls flag is on', () => {
      expect(findCard('tool-calls-by-risk').exists()).toBe(true);
    });

    it('hides the Tool calls by action card when the tool calls flag is off', () => {
      createComponent({ glFeatures: { aiGovernanceToolCalls: false } });

      expect(findCard('tool-calls-by-risk').exists()).toBe(false);
    });

    it('renders the MCP server activity card last', () => {
      const order = wrapper
        .findAll('[data-testid^="dashboard-card-"]')
        .wrappers.map((w) => w.attributes('data-testid'));

      expect(order.at(-1)).toBe('dashboard-card-mcp-server-activity');
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    it('tracks one dashboard view on mount', () => {
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      expect(trackEventSpy).toHaveBeenCalledTimes(1);
      expect(trackEventSpy).toHaveBeenCalledWith('view_ai_governance_dashboard', {}, undefined);
    });

    it.each`
      filter           | findFilter              | value             | property
      ${'agent_class'} | ${findAgentClassFilter} | ${'INTERNAL_DAP'} | ${'internal_dap'}
      ${'agent_class'} | ${findAgentClassFilter} | ${'EXTERNAL'}     | ${'external'}
      ${'timeframe'}   | ${findTimeframeFilter}  | ${'LAST_30_DAYS'} | ${'last_30_days'}
    `('tracks a $filter change to $property', ({ filter, findFilter, value, property }) => {
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findFilter().vm.$emit('input', value);

      expect(trackEventSpy).toHaveBeenCalledWith(
        'apply_filter_on_ai_governance_dashboard',
        { label: filter, property },
        undefined,
      );
    });

    it.each`
      filter           | findFilter              | value
      ${'agent_class'} | ${findAgentClassFilter} | ${'ALL'}
      ${'timeframe'}   | ${findTimeframeFilter}  | ${'LAST_7_DAYS'}
    `(
      'does not track a click on the $filter option that is already selected',
      ({ findFilter, value }) => {
        createComponent();
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        findFilter().vm.$emit('input', value);

        expect(trackEventSpy).not.toHaveBeenCalledWith(
          'apply_filter_on_ai_governance_dashboard',
          expect.anything(),
          undefined,
        );
      },
    );
  });

  describe('side panel', () => {
    const filters = { projectPath: 'gitlab-org/web-app', startTimeAfter: '2026-11-03' };
    const session = { id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/5', sessionId: '5' };
    const listEntry = { view: 'audit-events', props: { filters } };
    const sessionEntry = { view: 'session', props: { session } };

    // Stands in for a card: it opens the panel the way the Project exposure card does.
    const ProjectExposureCard = {
      name: 'ProjectExposureCard',
      inject: { openGovernancePanel: { default: null } },
      data: () => ({ filters }),
      template: `<button
        :data-has-opener="String(Boolean(openGovernancePanel))"
        data-testid="dashboard-card-project-exposure"
        @click="openGovernancePanel('audit-events', { filters })"
      />`,
    };

    const sidePanels = { aiGovernanceDashboardSidePanels: true };
    // The dashboard loads the panel asynchronously; a stub stands in for it here.
    const stubs = { ProjectExposureCard, GovernanceSidePanel: stubComponent(GovernanceSidePanel) };
    const findCardOpener = () => wrapper.findByTestId('dashboard-card-project-exposure');
    const findPanel = () => wrapper.findComponent(GovernanceSidePanel);
    const lastSave = () => updateHistory.mock.calls.at(-1)[0];
    const savedStack = () => lastSave().state.aiGovernanceSidePanel;

    beforeEach(() => {
      setWindowLocation('http://test.host/groups/gitlab-org/-/automate/governance?tab=dashboard');
    });

    afterEach(() => {
      window.history.replaceState(null, '');
    });

    describe('with the feature flag off', () => {
      it('gives the cards no panel to open, so they keep their links', () => {
        createComponent({ stubs });

        expect(findCardOpener().attributes('data-has-opener')).toBe('false');
      });

      it('does not reopen a panel saved on the page', () => {
        window.history.replaceState({ aiGovernanceSidePanel: [listEntry] }, '');
        createComponent({ stubs });

        expect(findPanel().exists()).toBe(false);
      });
    });

    describe('with the feature flag on', () => {
      beforeEach(() => {
        createComponent({ glFeatures: sidePanels, stubs });
      });

      it('has no panel open at first', () => {
        expect(findCardOpener().attributes('data-has-opener')).toBe('true');
        expect(findPanel().exists()).toBe(false);
      });

      it('opens the panel a card asks for and saves it on the page, not in the URL', async () => {
        await findCardOpener().trigger('click');

        expect(findPanel().props()).toEqual({ stack: [listEntry] });
        expect(lastSave()).toEqual({
          state: { aiGovernanceSidePanel: [listEntry] },
          replace: true,
        });
      });

      it('keeps anything else saved on the page', async () => {
        window.history.replaceState({ other: 1 }, '');
        await findCardOpener().trigger('click');

        expect(lastSave().state).toEqual({ other: 1, aiGovernanceSidePanel: [listEntry] });
      });

      describe('when a session is pushed', () => {
        beforeEach(async () => {
          await findCardOpener().trigger('click');
          findPanel().vm.$emit('push', sessionEntry);
          await nextTick();
        });

        it('shows it on top of the list and saves both', () => {
          expect(findPanel().props('stack')).toEqual([listEntry, sessionEntry]);
          expect(savedStack()).toEqual([listEntry, sessionEntry]);
        });

        it('goes back to the list', async () => {
          findPanel().vm.$emit('back');
          await nextTick();

          expect(findPanel().props('stack')).toEqual([listEntry]);
          expect(savedStack()).toEqual([listEntry]);
        });
      });

      it('closes the panel and forgets it', async () => {
        await findCardOpener().trigger('click');
        findPanel().vm.$emit('close');
        await nextTick();

        expect(findPanel().exists()).toBe(false);
        expect(savedStack()).toBeUndefined();
      });
    });

    describe('after a refresh, or Back from the full page', () => {
      beforeEach(() => {
        window.history.replaceState({ aiGovernanceSidePanel: [listEntry, sessionEntry] }, '');
        createComponent({ glFeatures: sidePanels, stubs });
      });

      it('reopens the panel as it was', () => {
        expect(findPanel().props('stack')).toEqual([listEntry, sessionEntry]);
      });
    });
  });

  describe('GA layout', () => {
    const gaFeatures = {
      aiGovernanceDashboardGaLayout: true,
      aiGovernanceMcpServerActivity: true,
      aiGovernanceConnectedAgentsFilter: true,
      aiGovernanceToolCalls: true,
    };
    const allSources = {
      aiGovernanceDashboardCharts: true,
      aiGovernanceSkillguardWidget: true,
    };

    const responseWith = (metrics) => ({
      data: {
        group: {
          ...metricsResponse.data.group,
          aiGovernanceMetrics: { ...metricsResponse.data.group.aiGovernanceMetrics, ...metrics },
        },
      },
    });

    const createGaComponent = ({ glFeatures = {}, ...options } = {}) =>
      createComponent({ glFeatures: { ...gaFeatures, ...glFeatures }, ...options });

    const findTiles = () => wrapper.findAllComponents(OverviewTile);
    const findTile = (id) => wrapper.findComponentByTestId(`overview-tile-${id}`);
    const findTilesGrid = () => wrapper.findByTestId('overview-tiles');
    const tileTitles = () => findTiles().wrappers.map((tile) => tile.props('title'));
    const findSections = () => wrapper.findAllComponents(DashboardSection);
    const findSection = (title) =>
      findSections().wrappers.find((section) => section.props('title') === title);
    const sectionColumns = () =>
      findSections().wrappers.map((section) => [section.props('title'), section.props('columns')]);
    const cardIds = (parent) =>
      parent
        .findAll('[data-testid^="dashboard-card-"]')
        .wrappers.map((card) => card.attributes('data-testid'));

    it('keeps the legacy layout when the feature flag is off', async () => {
      createComponent();
      await waitForPromises();

      expect(findTiles()).toHaveLength(0);
      expect(findSections()).toHaveLength(0);
      expect(findSummaryMetric('agents').exists()).toBe(true);
      expect(findCard('agent-inventory').exists()).toBe(true);
    });

    it.each`
      layout      | glFeatures                                  | labels                                       | labelClass
      ${'legacy'} | ${{ aiGovernanceDashboardGaLayout: false }} | ${['All agents', 'DAP', 'Connected']}        | ${'gl-text-subtle'}
      ${'GA'}     | ${{}}                                       | ${['All', 'DAP agents', 'Connected agents']} | ${'gl-sr-only'}
    `('labels the agent classes for the $layout layout', ({ glFeatures, labels, labelClass }) => {
      createGaComponent({ glFeatures });

      expect(
        findAgentClassFilter()
          .props('options')
          .map(({ text }) => text),
      ).toEqual(labels);
      expect(wrapper.find('#ai-gov-agent-class-label').classes()).toEqual([labelClass]);
    });

    describe('summary tiles', () => {
      it('shows the tiles that have a value in as many columns, each pointing at its section', async () => {
        createGaComponent({
          handler: jest
            .fn()
            .mockResolvedValue(responseWith({ toolCalls: kpi(190, 122, [40, 60, 90]) })),
        });
        await waitForPromises();

        expect(tileTitles()).toEqual(['Agent activity', 'MCP & tools']);
        expect(findTiles().wrappers.map((tile) => tile.props('sectionId'))).toEqual([
          'ai-governance-agent-activity',
          'ai-governance-mcp-tools',
        ]);
        expect(findTilesGrid().classes()).toEqual([
          'gl-grid',
          'gl-grid-cols-1',
          'gl-gap-5',
          '@sm/panel:gl-grid-cols-2',
        ]);
      });

      it('keeps the metrics tiles while they load, then leaves out every tile with no value', async () => {
        createGaComponent();

        expect(tileTitles()).toEqual(['Agent activity', 'MCP & tools']);
        expect(findTile('agent-activity').props('loading')).toBe(true);

        await waitForPromises();

        expect(tileTitles()).toEqual(['Agent activity']);
        expect(findTile('agent-activity').props('loading')).toBe(false);
        expect(findTilesGrid().classes()).toEqual(['gl-grid', 'gl-grid-cols-1', 'gl-gap-5']);
      });

      it('holds no place for the MCP & tools tile when the tool calls flag is off', () => {
        createGaComponent({ glFeatures: { aiGovernanceToolCalls: false } });

        expect(tileTitles()).toEqual(['Agent activity']);
      });

      it('renders no tile row when no tile has a value', async () => {
        createGaComponent({
          handler: jest.fn().mockResolvedValue(responseWith({ agents: null })),
        });
        await waitForPromises();

        expect(findTilesGrid().exists()).toBe(false);
      });

      it('shows the agents count and its change as a share of the previous period', async () => {
        createGaComponent();
        await waitForPromises();

        expect(findTile('agent-activity').props()).toMatchObject({
          value: '12',
          delta: '50%',
          deltaDirection: 'up',
          deltaVariant: 'info',
        });
      });

      it('shows no change badge when the previous period had no agents', async () => {
        createGaComponent({
          handler: jest.fn().mockResolvedValue(responseWith({ agents: kpi(5, 0, [0, 2, 5]) })),
        });
        await waitForPromises();

        expect(findTile('agent-activity').props()).toMatchObject({ value: '5', delta: '' });
      });

      it('shows no change badge when the change rounds to 0%', async () => {
        createGaComponent({
          handler: jest
            .fn()
            .mockResolvedValue(responseWith({ agents: kpi(1001, 1000, [0, 1001]) })),
        });
        await waitForPromises();

        expect(findTile('agent-activity').props()).toMatchObject({ value: '1,001', delta: '' });
      });

      it('abbreviates the tool calls count on the MCP & tools tile', async () => {
        createGaComponent({
          handler: jest
            .fn()
            .mockResolvedValue(responseWith({ toolCalls: kpi(1530, 1700, [600, 500, 430]) })),
        });
        await waitForPromises();

        expect(findTile('mcp-tools').props()).toMatchObject({
          value: '1.5K',
          delta: '10%',
          deltaDirection: 'down',
        });
      });

      it('leaves out the user activity and AI security tiles when their flags are off', async () => {
        createGaComponent();
        await waitForPromises();

        expect(findTile('user-activity').exists()).toBe(false);
        expect(findTile('ai-security').exists()).toBe(false);
        expect(sessionDistributionHandler).not.toHaveBeenCalled();
        expect(skillguardHandler).not.toHaveBeenCalled();
      });

      describe('summary tile data', () => {
        const destroyAlert = (count) => ({
          key: 'destroy-tool-calls',
          icon: 'remove',
          count,
          text: count === 1 ? '%{count} destructive tool call' : '%{count} destructive tool calls',
        });
        // The MCP & tools tile is left out without a tool calls count.
        const toolCallsHandler = () =>
          jest.fn().mockResolvedValue(responseWith({ toolCalls: kpi(190, 122, [40, 60, 90]) }));

        it('shows the users with sessions in the range on the User activity tile, without a change badge', async () => {
          createGaComponent({ glFeatures: { aiGovernanceDashboardCharts: true } });
          await waitForPromises();

          expect(findTile('user-activity').props()).toMatchObject({
            value: '1,250',
            delta: '',
            alerts: [{ key: 'users-to-review', count: null }],
            loading: false,
          });
          expect(sessionDistributionHandler).toHaveBeenCalledWith({
            groupFullPath: GROUP_FULL_PATH,
            projectFullPath: '',
            isProject: false,
            agentClass: 'ALL',
            timeframe: 'LAST_7_DAYS',
          });
        });

        it('counts the users again for the selected filters', async () => {
          createGaComponent({ glFeatures: { aiGovernanceDashboardCharts: true } });
          await waitForPromises();

          findAgentClassFilter().vm.$emit('input', 'EXTERNAL');
          findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
          await waitForPromises();

          expect(sessionDistributionHandler).toHaveBeenLastCalledWith(
            expect.objectContaining({ agentClass: 'EXTERNAL', timeframe: 'LAST_30_DAYS' }),
          );
        });

        it('shows the flagged skills and the malicious skills alert on the AI security tile', async () => {
          createGaComponent({ glFeatures: { aiGovernanceSkillguardWidget: true } });
          await waitForPromises();

          expect(findTile('ai-security').props()).toMatchObject({
            value: '26',
            delta: '',
            deltaVariant: 'danger',
            alerts: [
              { key: 'malicious-skills', icon: 'bug', count: 4, text: '%{count} malicious skills' },
            ],
            loading: false,
          });
          expect(skillguardHandler).toHaveBeenCalledWith({
            groupFullPath: GROUP_FULL_PATH,
            projectFullPath: '',
            isProject: false,
            scanner: ['skillguard'],
            limit: 5,
          });
        });

        it('shows the destructive tool calls next to the blocked MCP alert, which has no data yet', async () => {
          createGaComponent({ handler: toolCallsHandler() });
          await waitForPromises();

          expect(findTile('mcp-tools').props('alerts')).toEqual([
            { key: 'blocked-mcp', count: null },
            destroyAlert(12),
          ]);
          expect(toolCallsByRiskHandler).toHaveBeenCalledWith({
            groupFullPath: GROUP_FULL_PATH,
            projectFullPath: '',
            isProject: false,
            agentClass: 'ALL',
            timeframe: 'LAST_7_DAYS',
          });
        });

        it.each`
          state                               | data                                       | alert
          ${'has no destroy slice'}           | ${byRisk([{ risk: 'READ', count: 3 }])}    | ${destroyAlert(0)}
          ${'has one destructive tool call'}  | ${byRisk([{ risk: 'DESTROY', count: 1 }])} | ${destroyAlert(1)}
          ${'is null, as without ClickHouse'} | ${null}                                    | ${{ key: 'destroy-tool-calls', count: null }}
        `(
          'reports the destructive tool calls when the risk breakdown $state',
          async ({ data, alert }) => {
            createGaComponent({ toolCallsByRiskData: data, handler: toolCallsHandler() });
            await waitForPromises();

            expect(findTile('mcp-tools').props('alerts')[1]).toEqual(alert);
          },
        );

        it('passes the Agent activity and User activity alerts without a count, as they need AI policy data', async () => {
          createGaComponent({ glFeatures: { aiGovernanceDashboardCharts: true } });
          await waitForPromises();

          expect(findTile('agent-activity').props('alerts')).toEqual([
            { key: 'violations', count: null },
            { key: 'blocked', count: null },
          ]);
          expect(findTile('user-activity').props('alerts')).toEqual([
            { key: 'users-to-review', count: null },
          ]);
          expect(violationsCountHandler).not.toHaveBeenCalled();
        });

        describe('with the violations flag on', () => {
          const violationsAlert = (count) => ({
            key: 'violations',
            icon: 'warning',
            count,
            text: count === 1 ? '%{count} violation' : '%{count} violations',
          });

          it('counts the violations in the range on the Agent activity tile', async () => {
            createGaComponent({ glFeatures: { aiGovernanceViolations: true } });
            await waitForPromises();

            expect(findTile('agent-activity').props('alerts')).toEqual([
              violationsAlert(3),
              { key: 'blocked', count: null },
            ]);
            expect(violationsCountHandler).toHaveBeenCalledWith({
              groupFullPath: GROUP_FULL_PATH,
              projectFullPath: '',
              isProject: false,
              agentClass: 'ALL',
              timeframe: 'LAST_7_DAYS',
            });
          });

          it('counts them again for the selected filters', async () => {
            createGaComponent({ glFeatures: { aiGovernanceViolations: true } });
            await waitForPromises();

            findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
            await waitForPromises();

            expect(violationsCountHandler).toHaveBeenLastCalledWith(
              expect.objectContaining({ timeframe: 'LAST_30_DAYS' }),
            );
          });

          it('keeps the Agent activity tile loading until the count arrives', async () => {
            createGaComponent({
              glFeatures: { aiGovernanceViolations: true },
              violationsPending: true,
            });
            await waitForPromises();

            expect(findTile('agent-activity').props('loading')).toBe(true);
          });

          it('keeps the alert without a count when there is none, as without ClickHouse', async () => {
            createGaComponent({
              glFeatures: { aiGovernanceViolations: true },
              violationsCount: null,
            });
            await waitForPromises();

            expect(findTile('agent-activity').props('alerts')[0]).toEqual({
              key: 'violations',
              count: null,
            });
          });
        });

        it('shows each tile as loading until its own data arrives', async () => {
          createGaComponent({
            glFeatures: { aiGovernanceDashboardCharts: true, aiGovernanceSkillguardWidget: true },
            handler: toolCallsHandler(),
          });

          expect(findTiles().wrappers.map((tile) => tile.props('loading'))).toEqual([
            true,
            true,
            true,
            true,
          ]);

          await waitForPromises();

          expect(findTiles().wrappers.map((tile) => tile.props('loading'))).toEqual([
            false,
            false,
            false,
            false,
          ]);
        });

        describe('when the tiles are not shown', () => {
          const sourceFlags = {
            aiGovernanceDashboardCharts: true,
            aiGovernanceSkillguardWidget: true,
          };
          const tileHandlers = () => [
            sessionDistributionHandler,
            skillguardHandler,
            toolCallsByRiskHandler,
          ];

          it('does not ask for the tile data in the legacy layout', async () => {
            createGaComponent({
              glFeatures: { ...sourceFlags, aiGovernanceDashboardGaLayout: false },
            });
            await waitForPromises();

            tileHandlers().forEach((handler) => expect(handler).not.toHaveBeenCalled());
          });

          it('does not ask for the destructive tool calls with the tool calls flag off', async () => {
            createGaComponent({ glFeatures: { aiGovernanceToolCalls: false } });
            await waitForPromises();

            expect(toolCallsByRiskHandler).not.toHaveBeenCalled();
          });
        });

        describe('with the cards mounted for real', () => {
          const donutCenter = (card) =>
            wrapper.findComponent(card).findComponent(DonutChart).props('centerValue');

          it.each`
            card                       | glFeatures                                | handler                             | shownByCard
            ${SessionDistributionCard} | ${{ aiGovernanceDashboardCharts: true }}  | ${() => sessionDistributionHandler} | ${() => donutCenter(SessionDistributionCard) === '1,250'}
            ${SkillguardCard}          | ${{ aiGovernanceSkillguardWidget: true }} | ${() => skillguardHandler}          | ${() => wrapper.findComponent(DashboardListCard).props('isEmpty')}
            ${ToolCallsByRiskCard}     | ${{}}                                     | ${() => toolCallsByRiskHandler}     | ${() => donutCenter(ToolCallsByRiskCard) === '352'}
          `(
            'sends one request for the tile and the $card.name card',
            async ({ card, glFeatures, handler, shownByCard }) => {
              createGaComponent({
                glFeatures,
                stubs: {
                  [card.name]: card,
                  GlDashboardPanel: stubComponent(GlDashboardPanel, {
                    template: RENDER_ALL_SLOTS_TEMPLATE,
                  }),
                },
              });
              await waitForPromises();

              expect(shownByCard()).toBe(true);
              expect(handler()).toHaveBeenCalledTimes(1);
            },
          );
        });
      });

      it('does not render the legacy summary metrics or the AI agent inventory card', async () => {
        createGaComponent();
        await waitForPromises();

        expect(wrapper.findAll('[data-testid^="summary-metric-"]')).toHaveLength(0);
        expect(wrapper.findComponent(AgentInventoryCard).exists()).toBe(false);
      });
    });

    describe('sections', () => {
      it('renders the sections in order', () => {
        createGaComponent({ glFeatures: allSources });

        expect(
          findSections().wrappers.map((section) => [section.props('title'), section.props('id')]),
        ).toEqual([
          ['Agent activity', 'ai-governance-agent-activity'],
          ['User activity', 'ai-governance-user-activity'],
          ['AI security', 'ai-governance-ai-security'],
          ['MCP & tools', 'ai-governance-mcp-tools'],
        ]);
      });

      it.each`
        section             | cards
        ${'Agent activity'} | ${['dashboard-card-session-distribution', 'dashboard-card-project-exposure', 'dashboard-card-audit-trail']}
        ${'User activity'}  | ${['dashboard-card-developer-activity']}
        ${'AI security'}    | ${['dashboard-card-skillguard']}
        ${'MCP & tools'}    | ${['dashboard-card-mcp-server-activity', 'dashboard-card-tool-calls-by-risk', 'dashboard-card-tool-calls']}
      `('fills the $section section with its cards', ({ section, cards }) => {
        createGaComponent({ glFeatures: allSources });

        expect(cardIds(findSection(section))).toEqual(cards);
      });

      it.each([
        {
          sources: {},
          columns: [
            ['Agent activity', 1],
            ['User activity', 1],
            ['MCP & tools', 3],
          ],
          auditTrail: [],
        },
        {
          sources: allSources,
          columns: [
            ['Agent activity', 2],
            ['User activity', 1],
            ['AI security', 1],
            ['MCP & tools', 3],
          ],
          auditTrail: ['@md/panel:gl-col-span-2'],
        },
        {
          sources: { aiGovernanceMcpServerActivity: false },
          columns: [
            ['Agent activity', 1],
            ['User activity', 1],
            ['MCP & tools', 2],
          ],
          auditTrail: [],
        },
        {
          sources: { aiGovernanceToolCalls: false },
          columns: [
            ['Agent activity', 1],
            ['User activity', 1],
            ['MCP & tools', 1],
          ],
          auditTrail: [],
        },
        {
          sources: { aiGovernanceMcpServerActivity: false, aiGovernanceToolCalls: false },
          columns: [
            ['Agent activity', 1],
            ['User activity', 1],
          ],
          auditTrail: [],
        },
      ])(
        'gives each section a column per card and hides empty ones, with source flags $sources',
        ({ sources, columns, auditTrail }) => {
          createGaComponent({ glFeatures: sources });

          expect(sectionColumns()).toEqual(columns);
          expect(findCard('audit-trail').classes()).toEqual(auditTrail);
        },
      );

      it('passes the selected filters down to the cards', async () => {
        createGaComponent();
        await waitForPromises();

        findAgentClassFilter().vm.$emit('input', 'EXTERNAL');
        findTimeframeFilter().vm.$emit('input', 'LAST_30_DAYS');
        await waitForPromises();

        expect(
          wrapper.findComponentByTestId('dashboard-card-project-exposure').props(),
        ).toMatchObject({ agentClass: 'EXTERNAL', timeframe: 'LAST_30_DAYS' });
        expect(
          wrapper.findComponentByTestId('dashboard-card-audit-trail').props('agentClass'),
        ).toBe('EXTERNAL');
      });
    });

    describe('GA card titles', () => {
      // Stands in for a card: it shows whether the dashboard asked for the GA titles.
      const ProjectExposureCard = {
        name: 'ProjectExposureCard',
        inject: { aiGovernanceGaLayout: { default: null } },
        template: `<div
          :data-ga-layout="String(aiGovernanceGaLayout)"
          data-testid="dashboard-card-project-exposure"
        />`,
      };
      const findCardStub = () => wrapper.findByTestId('dashboard-card-project-exposure');

      it('tells the cards to show their GA titles when the feature flag is on', () => {
        createGaComponent({ stubs: { ProjectExposureCard } });

        expect(findCardStub().attributes('data-ga-layout')).toBe('true');
      });

      it('keeps the legacy card titles when the feature flag is off', () => {
        createComponent({ stubs: { ProjectExposureCard } });

        expect(findCardStub().attributes('data-ga-layout')).toBe('false');
      });
    });
  });
});
