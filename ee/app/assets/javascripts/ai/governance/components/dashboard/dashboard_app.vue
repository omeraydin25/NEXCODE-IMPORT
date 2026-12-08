<script>
import { defineAsyncComponent } from 'vue';
import { GlSegmentedControl } from '@gitlab/ui';
import { __, n__, s__, formatNumber, sprintf } from '~/locale';
import { formatDate } from '~/lib/utils/datetime_utility';
import { updateHistory } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import getAiGovernanceMetricsQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_metrics.query.graphql';
import getSessionDistributionQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_session_distribution.query.graphql';
import getSkillguardSummaryQuery from 'ee/ai/governance/graphql/queries/get_skillguard_summary.query.graphql';
import getToolCallsByRiskQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls_by_risk.query.graphql';
import getViolationsCountQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_violations_count.query.graphql';
import {
  AGENT_CLASS_ALL,
  AGENT_CLASS_INTERNAL_DAP,
  AGENT_CLASS_EXTERNAL,
  SKILLGUARD_CARD_ROW_LIMIT,
  SKILLGUARD_SCANNER_ID,
  SKILLGUARD_SEVERITIES,
  TIMEFRAME_LAST_SEVEN_DAYS,
  TIMEFRAME_LAST_THIRTY_DAYS,
} from 'ee/ai/governance/constants';
import AuditTrailCard from './cards/audit_trail_card.vue';
import AgentInventoryCard from './cards/agent_inventory_card.vue';
import DeveloperActivityCard from './cards/developer_activity_card.vue';
import McpServerActivityCard from './cards/mcp_server_activity_card.vue';
import ProjectExposureCard from './cards/project_exposure_card.vue';
import SessionDistributionCard from './cards/session_distribution_card.vue';
import SkillguardCard from './cards/skillguard_card.vue';
import ToolCallsCard from './cards/tool_calls_card.vue';
import ToolCallsByRiskCard from './cards/tool_calls_by_risk_card.vue';
import SummaryMetricTile from './summary_metric_tile.vue';
import DashboardSection from './dashboard_section.vue';
import OverviewTile from './overview_tile.vue';

// Ids of the GA dashboard sections. The summary tiles scroll to them.
const SECTION_IDS = {
  agentActivity: 'ai-governance-agent-activity',
  userActivity: 'ai-governance-user-activity',
  aiSecurity: 'ai-governance-ai-security',
  mcpTools: 'ai-governance-mcp-tools',
};

// The open panel is kept on this page's history entry, not in the URL.
const PANEL_HISTORY_KEY = 'aiGovernanceSidePanel';

// Full class strings, so Tailwind finds them. Keyed by the number of tiles shown, so the row
// never ends in a gap.
const OVERVIEW_GRID_CLASSES = {
  1: '',
  2: '@sm/panel:gl-grid-cols-2',
  3: '@sm/panel:gl-grid-cols-2 @lg/panel:gl-grid-cols-3',
  4: '@sm/panel:gl-grid-cols-2 @lg/panel:gl-grid-cols-4',
};

const DEFAULT_TIMEFRAME = TIMEFRAME_LAST_SEVEN_DAYS;
// Tiles whose change badge is a share of the previous period, as in the GA design;
// the agents tile keeps the count.
const PERCENT_DELTA_KEYS = ['sessions', 'tool-calls'];

// Fallback trend used only when there is no series yet (feature flag off or no
// data). Keeps the sparklines from collapsing before real data arrives.
const FALLBACK_TREND = [
  [1, 0],
  [2, 0],
];

// What each summary tile counts, in the words of the API field descriptions.
const HELP_TEXT = {
  agents: s__(
    'AiGovernance|Distinct AI agents with at least one session in the time range. Agentic Chat conversations are not counted.',
  ),
  sessions: s__(
    'AiGovernance|AI sessions started in the time range, including Agentic Chat conversations.',
  ),
  'tool-calls': s__('AiGovernance|Every tool call made by AI agents in the time range.'),
};

export default {
  name: 'AiGovernanceDashboardApp',
  sectionIds: SECTION_IDS,
  components: {
    GlSegmentedControl,
    AuditTrailCard,
    AgentInventoryCard,
    DeveloperActivityCard,
    McpServerActivityCard,
    ProjectExposureCard,
    SessionDistributionCard,
    SkillguardCard,
    ToolCallsCard,
    ToolCallsByRiskCard,
    SummaryMetricTile,
    DashboardSection,
    OverviewTile,
    // Loaded only when a panel opens, so the dashboard does not carry it with the flag off.
    GovernanceSidePanel: defineAsyncComponent(
      () =>
        import(
          /* webpackChunkName: 'ai_governance_side_panel' */ '../side_panel/governance_side_panel.vue'
        ),
    ),
  },
  mixins: [glFeatureFlagsMixin(), InternalEvents.mixin()],
  inject: {
    projectId: { default: null },
    groupFullPath: { default: null },
    projectFullPath: { default: null },
  },
  provide() {
    return {
      // Null with the flag off, so the cards keep linking to the Audit events tab.
      openGovernancePanel: this.sidePanelsEnabled ? this.openPanel : null,
      aiGovernanceGaLayout: this.gaLayoutEnabled,
    };
  },
  apollo: {
    metrics: {
      query: getAiGovernanceMetricsQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          timeframe: this.timeframe,
          agentClass: this.agentClass,
          includeToolCalls: this.toolCallsEnabled,
        };
      },
      update(data) {
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.aiGovernanceMetrics || null;
      },
    },
    // The summary tile queries below send the same documents and variables as the cards that
    // show the same data, so Apollo serves each tile and its card from one request.
    activeUsers: {
      query: getSessionDistributionQuery,
      variables() {
        return this.filteredCardVariables;
      },
      // The field is null when the charts flag is off on the backend too.
      skip() {
        return !this.gaLayoutEnabled || !this.glFeatures.aiGovernanceDashboardCharts;
      },
      update(data) {
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.aiGovernanceMetrics?.sessionDistribution?.totalDevelopers ?? null;
      },
    },
    skillguardSeverities: {
      query: getSkillguardSummaryQuery,
      variables() {
        return {
          ...this.namespaceVariables,
          scanner: [SKILLGUARD_SCANNER_ID],
          limit: SKILLGUARD_CARD_ROW_LIMIT,
        };
      },
      skip() {
        return !this.gaLayoutEnabled || !this.glFeatures.aiGovernanceSkillguardWidget;
      },
      update(data) {
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.vulnerabilitySeveritiesCount ?? null;
      },
    },
    violationsCount: {
      query: getViolationsCountQuery,
      variables() {
        return this.filteredCardVariables;
      },
      skip() {
        return !this.gaLayoutEnabled || !this.glFeatures.aiGovernanceViolations;
      },
      update(data) {
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.aiGovernanceMetrics?.violationsCount ?? null;
      },
    },
    toolCallsByRisk: {
      query: getToolCallsByRiskQuery,
      variables() {
        return this.filteredCardVariables;
      },
      skip() {
        return !this.gaLayoutEnabled || !this.toolCallsEnabled;
      },
      // Null when ClickHouse is off.
      update(data) {
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.aiGovernanceToolCalls?.byRisk ?? null;
      },
    },
  },
  data() {
    return {
      metrics: null,
      // Summary tile data, null until loaded or when its source is off.
      activeUsers: null,
      skillguardSeverities: null,
      toolCallsByRisk: null,
      violationsCount: null,
      // Bound to the date-range control. Read by the metrics query, the delta
      // label and the cards that accept a timeframe.
      timeframe: DEFAULT_TIMEFRAME,
      // Null until the user picks one, so the default can follow the feature
      // flag. `data()` runs before computed properties, so glFeatures is not
      // readable here.
      selectedAgentClass: null,
      // Open side panel views, oldest first. Empty when the panel is closed.
      panelStack: [],
    };
  },
  computed: {
    isProjectMode() {
      return Boolean(this.projectId);
    },
    gaLayoutEnabled() {
      return Boolean(this.glFeatures.aiGovernanceDashboardGaLayout);
    },
    namespaceVariables() {
      return {
        groupFullPath: this.groupFullPath || '',
        projectFullPath: this.projectFullPath || '',
        isProject: this.isProjectMode,
      };
    },
    filteredCardVariables() {
      return {
        ...this.namespaceVariables,
        timeframe: this.timeframe,
        agentClass: this.agentClass,
      };
    },
    // Each tile lists the alerts the GA design gives it. A null count marks an alert whose data
    // does not exist yet: policy blocks, users to review and blocked MCP servers need AI policy
    // data, and violations need their flag.
    overviewTiles() {
      return [
        {
          id: 'agent-activity',
          title: s__('AiGovernance|Agent activity'),
          sectionId: SECTION_IDS.agentActivity,
          loading: this.loading || this.$apollo.queries.violationsCount.loading,
          alerts: [this.violationsAlert, { key: 'blocked', count: null }],
          ...this.gaTileValue(this.metrics?.agents),
        },
        {
          id: 'user-activity',
          title: s__('AiGovernance|User activity'),
          sectionId: SECTION_IDS.userActivity,
          loading: this.$apollo.queries.activeUsers.loading,
          alerts: [{ key: 'users-to-review', count: null }],
          // No previous-period total in the API yet, so no change badge.
          value: this.activeUsers === null ? '' : formatNumber(this.activeUsers),
        },
        {
          id: 'ai-security',
          title: s__('AiGovernance|AI security'),
          sectionId: SECTION_IDS.aiSecurity,
          loading: this.$apollo.queries.skillguardSeverities.loading,
          deltaVariant: 'danger',
          ...this.aiSecurityTile,
        },
        {
          id: 'mcp-tools',
          title: s__('AiGovernance|MCP & tools'),
          sectionId: SECTION_IDS.mcpTools,
          loading:
            this.toolCallsEnabled && (this.loading || this.$apollo.queries.toolCallsByRisk.loading),
          alerts: [{ key: 'blocked-mcp', count: null }, this.destroyToolCallsAlert],
          ...(this.toolCallsEnabled ? this.gaTileValue(this.metrics?.toolCalls, true) : {}),
        },
      ];
    },
    // Every SkillGuard finding is a flagged skill: safe skills publish none. The counts are by
    // severity, so Critical stands for malicious, the fallback agreed on #629070.
    aiSecurityTile() {
      const counts = this.skillguardSeverities;
      if (!counts) return { alerts: [{ key: 'malicious-skills', count: null }] };

      const flagged = SKILLGUARD_SEVERITIES.reduce((sum, key) => sum + (counts[key] || 0), 0);
      const malicious = counts.critical || 0;

      return {
        value: formatNumber(flagged),
        alerts: [
          {
            key: 'malicious-skills',
            icon: 'bug',
            count: malicious,
            text: n__(
              'AiGovernance|%{count} malicious skill',
              'AiGovernance|%{count} malicious skills',
              malicious,
            ),
          },
        ],
      };
    },
    violationsAlert() {
      if (this.violationsCount === null) return { key: 'violations', count: null };

      return {
        key: 'violations',
        icon: 'warning',
        count: this.violationsCount,
        text: n__(
          'AiGovernance|%{count} violation',
          'AiGovernance|%{count} violations',
          this.violationsCount || 0,
        ),
      };
    },
    destroyToolCallsAlert() {
      if (!this.toolCallsByRisk) return { key: 'destroy-tool-calls', count: null };

      const count = this.toolCallsByRisk.slices.find(({ risk }) => risk === 'DESTROY')?.count || 0;

      return {
        key: 'destroy-tool-calls',
        icon: 'remove',
        count,
        text: n__(
          'AiGovernance|%{count} destructive tool call',
          'AiGovernance|%{count} destructive tool calls',
          count,
        ),
      };
    },
    // A tile with no value is left out, but kept while its data loads so the row does not jump.
    visibleOverviewTiles() {
      return this.overviewTiles.filter(({ value, loading }) => value || loading);
    },
    overviewGridClass() {
      return OVERVIEW_GRID_CLASSES[this.visibleOverviewTiles.length];
    },
    // A column per card, so a section never ends in a gap. The audit trail spans its row.
    agentActivityColumns() {
      return this.glFeatures.aiGovernanceDashboardCharts ? 2 : 1;
    },
    mcpToolsColumns() {
      return (
        (this.glFeatures.aiGovernanceMcpServerActivity ? 1 : 0) + (this.toolCallsEnabled ? 2 : 0)
      );
    },
    sidePanelsEnabled() {
      return Boolean(this.glFeatures.aiGovernanceDashboardSidePanels);
    },
    loading() {
      return this.$apollo.queries.metrics.loading;
    },
    // Gates the extra aggregate on the backend too: the resolver only queries
    // tool calls when the field is in the selection set.
    toolCallsEnabled() {
      return Boolean(this.glFeatures.aiGovernanceToolCalls);
    },
    connectedAgentsFilterEnabled() {
      return Boolean(this.glFeatures.aiGovernanceConnectedAgentsFilter);
    },
    // DAP-only until connected agent ingestion ships (19.5). Showing the
    // control with a single option keeps the segmentation visible and makes
    // the scope of the beta explicit.
    agentClassOptions() {
      // The GA design spells the agent classes out.
      const ga = this.gaLayoutEnabled;
      const dap = {
        value: AGENT_CLASS_INTERNAL_DAP,
        text: ga ? s__('AiGovernance|DAP agents') : s__('AiGovernance|DAP'),
      };

      if (!this.connectedAgentsFilterEnabled) {
        return [dap];
      }

      return [
        { value: AGENT_CLASS_ALL, text: ga ? __('All') : s__('AiGovernance|All agents') },
        dap,
        {
          value: AGENT_CLASS_EXTERNAL,
          text: ga ? s__('AiGovernance|Connected agents') : s__('AiGovernance|Connected'),
        },
      ];
    },
    timeframeOptions() {
      return [
        { value: TIMEFRAME_LAST_SEVEN_DAYS, text: s__('AiGovernance|Last 7 days') },
        { value: TIMEFRAME_LAST_THIRTY_DAYS, text: s__('AiGovernance|Last 30 days') },
      ];
    },
    defaultAgentClass() {
      return this.connectedAgentsFilterEnabled ? AGENT_CLASS_ALL : AGENT_CLASS_INTERNAL_DAP;
    },
    // Getter/setter so the unselected default tracks the feature flag.
    agentClass: {
      get() {
        return this.selectedAgentClass ?? this.defaultAgentClass;
      },
      set(value) {
        this.selectedAgentClass = value;
      },
    },
    summaryMetrics() {
      const tiles = [
        this.buildKpiTile(
          'agents',
          s__('AiGovernance|Total number of agents'),
          this.metrics?.agents,
        ),
        this.buildKpiTile(
          'sessions',
          s__('AiGovernance|Total number of agent sessions'),
          this.metrics?.sessions,
        ),
      ];

      if (this.toolCallsEnabled) {
        tiles.push(
          this.buildKpiTile(
            'tool-calls',
            s__('AiGovernance|Total number of tool calls'),
            this.metrics?.toolCalls,
          ),
        );
      }

      return tiles;
    },
    summaryGridClass() {
      return this.toolCallsEnabled
        ? '@sm/panel:gl-grid-cols-2 @lg/panel:gl-grid-cols-3'
        : '@sm/panel:gl-grid-cols-2';
    },
  },
  created() {
    if (this.sidePanelsEnabled) this.restorePanel();
  },
  mounted() {
    this.trackEvent('view_ai_governance_dashboard');
  },
  methods: {
    openPanel(view, props) {
      this.setPanelStack([{ view, props }]);
    },
    pushPanel(entry) {
      this.setPanelStack([...this.panelStack, entry]);
    },
    backPanel() {
      this.setPanelStack(this.panelStack.slice(0, -1));
    },
    closePanel() {
      this.setPanelStack([]);
    },
    // A refresh, or Back from "Open in full page", lands on the same history entry, so the
    // panel reopens as it was. Switching tabs starts a new entry, so other tabs never see it.
    restorePanel() {
      const stack = window.history.state?.[PANEL_HISTORY_KEY];
      if (Array.isArray(stack) && stack.length) this.panelStack = stack;
    },
    // `replace`, so moving through the panel adds no Back steps. A JSON copy, since history
    // cannot store Vue 3's reactive proxies.
    setPanelStack(stack) {
      this.panelStack = stack;
      updateHistory({
        state: {
          ...window.history.state,
          [PANEL_HISTORY_KEY]: stack.length ? JSON.parse(JSON.stringify(stack)) : undefined,
        },
        replace: true,
      });
    },
    // Called only from the controls, so the default on load is never counted.
    selectAgentClass(value) {
      if (value === this.agentClass) return;

      this.agentClass = value;
      this.trackFilterChange('agent_class', value);
    },
    selectTimeframe(value) {
      if (value === this.timeframe) return;

      this.timeframe = value;
      this.trackFilterChange('timeframe', value);
    },
    // Value and change badge for a GA summary tile: the change is a percentage of the
    // previous period, without the period phrase, as in the GA design.
    gaTileValue(kpi, abbreviate = false) {
      if (!kpi) return {};

      const value = abbreviate
        ? formatNumber(kpi.count, { notation: 'compact', maximumFractionDigits: 1 })
        : formatNumber(kpi.count);
      const diff = kpi.count - kpi.previousCount;
      if (!kpi.previousCount || diff === 0) return { value };

      const percent = Math.abs(Math.round((diff / kpi.previousCount) * 100));
      // A change that rounds to 0% would show an arrow with no visible change.
      if (percent === 0) return { value };

      return {
        value,
        delta: `${formatNumber(percent)}%`,
        deltaDirection: diff > 0 ? 'up' : 'down',
      };
    },
    trackFilterChange(filter, value) {
      this.trackEvent('apply_filter_on_ai_governance_dashboard', {
        label: filter,
        property: value.toLowerCase(),
      });
    },
    // Signed change, as a percentage of the previous period for the tiles in
    // PERCENT_DELTA_KEYS. With no previous count, or when the share rounds to
    // zero, the count is shown instead, since the percentage would mislead.
    changeText(key, diff, previousCount) {
      if (PERCENT_DELTA_KEYS.includes(key) && previousCount > 0) {
        const percent = Math.round((diff / previousCount) * 100);
        if (percent !== 0) return `${percent > 0 ? '+' : ''}${formatNumber(percent)}%`;
      }
      return `${diff > 0 ? '+' : ''}${formatNumber(diff)}`;
    },
    // Change plus a period phrase for the selected timeframe, e.g. "+9 this week".
    deltaLabel(change) {
      const templates = {
        LAST_7_DAYS: s__('AiGovernance|%{change} this week'),
        LAST_30_DAYS: s__('AiGovernance|%{change} this month'),
      };
      return sprintf(templates[this.timeframe] || templates.LAST_7_DAYS, { change });
    },
    buildKpiTile(key, label, kpi) {
      const helpText = HELP_TEXT[key];
      if (!kpi) {
        return { key, label, helpText, value: '—', chartData: FALLBACK_TREND };
      }

      const diff = kpi.count - kpi.previousCount;
      let deltaDirection = 'neutral';
      if (diff > 0) deltaDirection = 'up';
      else if (diff < 0) deltaDirection = 'down';

      // Prefer the running total: a monotonic curve reads as growth, where the
      // per-bucket `trend` dips to zero on quiet days and looks like an outage.
      // Falls back to `trend` so the tile still renders if the field is absent.
      const series = kpi.cumulativeTrend?.length ? kpi.cumulativeTrend : kpi.trend || [];
      const chartData = series.map((point) => [
        formatDate(point.bucketStart, 'mmm d', false),
        point.count,
      ]);

      return {
        key,
        label,
        helpText,
        value: formatNumber(kpi.count),
        delta: diff === 0 ? '' : this.deltaLabel(this.changeText(key, diff, kpi.previousCount)),
        deltaDirection,
        chartData: chartData.length ? chartData : FALLBACK_TREND,
      };
    },
  },
};
</script>

<template>
  <div class="gl-mt-5">
    <div class="gl-mb-5 gl-flex gl-flex-wrap gl-items-center gl-gap-x-5 gl-gap-y-3">
      <div class="gl-flex gl-items-center gl-gap-3">
        <span
          id="ai-gov-agent-class-label"
          :class="gaLayoutEnabled ? 'gl-sr-only' : 'gl-text-subtle'"
          >{{ s__('AiGovernance|Show') }}</span
        >
        <gl-segmented-control
          :value="agentClass"
          :options="agentClassOptions"
          aria-labelledby="ai-gov-agent-class-label"
          data-testid="agent-class-filter"
          @input="selectAgentClass"
        />
      </div>

      <div class="gl-flex gl-items-center">
        <span id="ai-gov-timeframe-label" class="gl-sr-only">{{
          s__('AiGovernance|Date range')
        }}</span>
        <gl-segmented-control
          :value="timeframe"
          :options="timeframeOptions"
          aria-labelledby="ai-gov-timeframe-label"
          data-testid="timeframe-filter"
          @input="selectTimeframe"
        />
      </div>
    </div>

    <template v-if="gaLayoutEnabled">
      <div
        v-if="visibleOverviewTiles.length"
        class="gl-grid gl-grid-cols-1 gl-gap-5"
        :class="overviewGridClass"
        data-testid="overview-tiles"
      >
        <overview-tile
          v-for="tile in visibleOverviewTiles"
          :key="tile.id"
          :title="tile.title"
          :value="tile.value"
          :delta="tile.delta"
          :delta-direction="tile.deltaDirection"
          :delta-variant="tile.deltaVariant"
          :alerts="tile.alerts"
          :section-id="tile.sectionId"
          :loading="tile.loading"
          :data-testid="`overview-tile-${tile.id}`"
        />
      </div>

      <dashboard-section
        :id="$options.sectionIds.agentActivity"
        :title="s__('AiGovernance|Agent activity')"
        :description="
          s__(
            'AiGovernance|Which AI agents are connected, which projects are they working in, are those projects compliant, and are any agents associated with violations or blocks?',
          )
        "
        :columns="agentActivityColumns"
      >
        <session-distribution-card
          v-if="glFeatures.aiGovernanceDashboardCharts"
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-session-distribution"
        />
        <project-exposure-card
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-project-exposure"
        />
        <audit-trail-card
          :agent-class="agentClass"
          :timeframe="timeframe"
          :class="{ '@md/panel:gl-col-span-2': agentActivityColumns > 1 }"
          data-testid="dashboard-card-audit-trail"
        />
      </dashboard-section>

      <dashboard-section
        :id="$options.sectionIds.userActivity"
        :title="s__('AiGovernance|User activity')"
        :description="
          s__(
            'AiGovernance|Who are your most active users, which agents are they using, and are any of them associated with violations?',
          )
        "
        :columns="1"
      >
        <developer-activity-card
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-developer-activity"
        />
      </dashboard-section>

      <dashboard-section
        v-if="glFeatures.aiGovernanceSkillguardWidget"
        :id="$options.sectionIds.aiSecurity"
        :title="s__('AiGovernance|AI security')"
        :description="
          s__(
            'AiGovernance|Are your agents using any malicious or suspicious skills? If so, what happened, and where?',
          )
        "
        :columns="1"
      >
        <skillguard-card data-testid="dashboard-card-skillguard" />
      </dashboard-section>

      <dashboard-section
        v-if="mcpToolsColumns"
        :id="$options.sectionIds.mcpTools"
        :title="s__('AiGovernance|MCP & tools')"
        :description="
          s__(
            'AiGovernance|Which MCP servers can your agents reach, and which tools do they rely on? Are any of them unsafe?',
          )
        "
        :columns="mcpToolsColumns"
      >
        <mcp-server-activity-card
          v-if="glFeatures.aiGovernanceMcpServerActivity"
          data-testid="dashboard-card-mcp-server-activity"
        />
        <template v-if="toolCallsEnabled">
          <tool-calls-by-risk-card
            :agent-class="agentClass"
            :timeframe="timeframe"
            data-testid="dashboard-card-tool-calls-by-risk"
          />
          <tool-calls-card
            :agent-class="agentClass"
            :timeframe="timeframe"
            data-testid="dashboard-card-tool-calls"
          />
        </template>
      </dashboard-section>
    </template>

    <template v-else>
      <div class="gl-mb-5 gl-grid gl-grid-cols-1 gl-gap-5" :class="summaryGridClass">
        <summary-metric-tile
          v-for="metric in summaryMetrics"
          :key="metric.key"
          :data-testid="`summary-metric-${metric.key}`"
          :label="metric.label"
          :value="metric.value"
          :delta="metric.delta"
          :delta-direction="metric.deltaDirection"
          :chart-data="metric.chartData"
          :help-text="metric.helpText"
          :loading="loading"
        />
      </div>

      <div
        class="gl-grid gl-grid-cols-1 gl-gap-5 @md/panel:gl-grid-cols-2 @lg/panel:gl-grid-cols-3"
      >
        <agent-inventory-card
          :agent-class="agentClass"
          data-testid="dashboard-card-agent-inventory"
        />
        <session-distribution-card
          v-if="glFeatures.aiGovernanceDashboardCharts"
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-session-distribution"
        />
        <audit-trail-card :agent-class="agentClass" data-testid="dashboard-card-audit-trail" />
        <developer-activity-card
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-developer-activity"
        />
        <project-exposure-card
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-project-exposure"
        />
        <skillguard-card
          v-if="glFeatures.aiGovernanceSkillguardWidget"
          data-testid="dashboard-card-skillguard"
        />
        <tool-calls-card
          v-if="toolCallsEnabled"
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-tool-calls"
        />
        <tool-calls-by-risk-card
          v-if="toolCallsEnabled"
          :agent-class="agentClass"
          :timeframe="timeframe"
          data-testid="dashboard-card-tool-calls-by-risk"
        />
        <mcp-server-activity-card
          v-if="glFeatures.aiGovernanceMcpServerActivity"
          data-testid="dashboard-card-mcp-server-activity"
        />
      </div>
    </template>

    <governance-side-panel
      v-if="panelStack.length"
      :stack="panelStack"
      @push="pushPanel"
      @back="backPanel"
      @close="closePanel"
    />
  </div>
</template>
