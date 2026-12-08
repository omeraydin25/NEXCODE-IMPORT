<script>
import { GlAlert, GlCard, GlDashboardPanel, GlLink } from '@gitlab/ui';
import {
  GL_COLOR_BLUE_400,
  GL_COLOR_BLUE_500,
  GL_COLOR_NEUTRAL_400,
  GL_COLOR_ORANGE_400,
  GL_COLOR_ORANGE_500,
  GL_COLOR_PURPLE_400,
  GL_COLOR_PURPLE_500,
  GL_COLOR_RED_400,
  GL_COLOR_RED_500,
} from '@gitlab/ui/src/tokens/build/js/tokens';
import { darkModeEnabled } from '~/lib/utils/color_utils';
import { formatNumber, n__, s__, __ } from '~/locale';
import { InternalEvents } from '~/tracking';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import getToolCallsByRiskQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls_by_risk.query.graphql';
import {
  AGENT_CLASS_ALL,
  TIMEFRAME_LAST_SEVEN_DAYS,
  TOOL_RISK_LABELS,
} from 'ee/ai/governance/constants';
import { auditEventsFilters, timeframeLabel } from 'ee/ai/governance/utils';
import { PANEL_VIEW_AUDIT_EVENTS } from '../../side_panel/constants';
import DonutChart from '../charts/donut_chart.vue';

const RISK_COLORS = {
  READ: GL_COLOR_BLUE_500,
  WRITE: GL_COLOR_PURPLE_500,
  DESTROY: GL_COLOR_RED_500,
  UNCLASSIFIED: GL_COLOR_NEUTRAL_400,
};

// Lighter shades on a dark surface, as the chart theme does for its palettes.
const RISK_COLORS_DARK = {
  READ: GL_COLOR_BLUE_400,
  WRITE: GL_COLOR_PURPLE_400,
  DESTROY: GL_COLOR_RED_400,
  UNCLASSIFIED: GL_COLOR_NEUTRAL_400,
};

export default {
  name: 'ToolCallsByRiskCard',
  components: {
    DonutChart,
    GlAlert,
    GlCard,
    GlDashboardPanel,
    GlLink,
  },
  mixins: [glFeatureFlagsMixin(), InternalEvents.mixin()],
  inject: {
    // Set by the dashboard when the GA layout is on, to show the GA card titles.
    aiGovernanceGaLayout: { default: false },
    projectId: { default: null },
    groupFullPath: { default: null },
    projectFullPath: { default: null },
    openGovernancePanel: { default: null },
  },
  props: {
    agentClass: {
      type: String,
      required: false,
      default: AGENT_CLASS_ALL,
    },
    timeframe: {
      type: String,
      required: false,
      default: TIMEFRAME_LAST_SEVEN_DAYS,
    },
  },
  apollo: {
    byRisk: {
      query: getToolCallsByRiskQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          timeframe: this.timeframe,
          agentClass: this.agentClass,
        };
      },
      // The field is null when ClickHouse or the backend flag is off.
      update(data) {
        this.hasError = false;
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.aiGovernanceToolCalls?.byRisk ?? null;
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      byRisk: null,
      hasError: false,
    };
  },
  computed: {
    timeframeSubtitle() {
      return timeframeLabel(this.timeframe);
    },
    cardTitle() {
      return this.aiGovernanceGaLayout
        ? s__('AiGovernance|Tool calls by risk')
        : s__('AiGovernance|Tool calls by action');
    },
    isProjectMode() {
      return Boolean(this.projectId);
    },
    loading() {
      return this.$apollo.queries.byRisk.loading;
    },
    // The donut drops zero slices, so Unclassified only shows when it has calls.
    slices() {
      return (this.byRisk?.slices || []).map(({ risk, count }) => ({
        name: risk,
        label: TOOL_RISK_LABELS[risk] || risk,
        value: count,
      }));
    },
    sliceColors() {
      const dark = darkModeEnabled();
      const colors = dark ? RISK_COLORS_DARK : RISK_COLORS;
      // The GA design shows write tools in orange, between read (blue) and destroy (red).
      if (!this.aiGovernanceGaLayout) return colors;
      return { ...colors, WRITE: dark ? GL_COLOR_ORANGE_400 : GL_COLOR_ORANGE_500 };
    },
    total() {
      return this.byRisk?.total || 0;
    },
    centerValue() {
      return formatNumber(this.total, { notation: 'compact', maximumFractionDigits: 1 });
    },
    centerCaption() {
      return n__('AiGovernance|tool call', 'AiGovernance|tool calls', this.total);
    },
    // Audit events filters by tool risk only on the sessions API, behind its own flag until
    // the backend lands. Every risk is a filter value, so either all slices open the panel or none.
    clickableSlices() {
      const clickable = Boolean(
        this.openGovernancePanel &&
        this.glFeatures.aiGovernanceSessionsApi &&
        this.glFeatures.aiGovernanceAuditEventsFilters &&
        this.glFeatures.aiGovernanceToolRiskFilter,
      );

      return clickable ? this.slices.map(({ name }) => name) : [];
    },
  },
  methods: {
    openSlice(slice) {
      this.trackEvent('click_card_link_on_ai_governance_dashboard', {
        label: 'tool_calls_by_risk',
        property: 'slice',
      });
      this.openGovernancePanel(PANEL_VIEW_AUDIT_EVENTS, {
        filters: auditEventsFilters(this.timeframe, {
          toolRisk: slice.name,
          agentClass: this.agentClass,
        }),
        title: slice.label,
      });
    },
  },
  // The GA design shows bigger donuts than the beta cards.
  gaChartSize: 200,
  i18n: {
    viewAll: s__('AiGovernance|View all tools in the tool registry'),
    viewAllShort: __('View all'),
    description: s__('AiGovernance|Tool calls by action'),
    empty: s__('AiGovernance|No tool calls in this period.'),
    error: s__('AiGovernance|Failed to load tool calls by action.'),
  },
  viewAllHref: '?tab=tool-management',
};
</script>

<template>
  <gl-dashboard-panel
    v-if="aiGovernanceGaLayout"
    :title="cardTitle"
    :subtitle="timeframeSubtitle"
    title-tag="h3"
    class="gl-h-full"
    body-content-class="gl-flex gl-flex-col gl-items-center gl-justify-center"
    data-testid="tool-calls-by-risk-panel"
  >
    <template #body>
      <gl-alert v-if="hasError" variant="danger" :dismissible="false">
        {{ $options.i18n.error }}
      </gl-alert>
      <donut-chart
        v-else
        :size="$options.gaChartSize"
        legend-position="bottom"
        :slices="slices"
        :center-value="centerValue"
        :center-caption="centerCaption"
        :description="$options.i18n.description"
        :slice-colors="sliceColors"
        show-legend-percentages
        preserve-order
        :loading="loading"
        :empty-text="$options.i18n.empty"
        :clickable-slices="clickableSlices"
        @slice-click="openSlice"
      />
    </template>
    <template #footer>
      <div class="gl-border-t gl-flex gl-justify-end gl-pt-3">
        <gl-link
          :href="$options.viewAllHref"
          :aria-label="$options.i18n.viewAll"
          class="gl-shrink-0 gl-text-sm"
          data-testid="view-all-link"
          data-event-tracking="click_card_link_on_ai_governance_dashboard"
          data-event-label="tool_calls_by_risk"
          data-event-property="view_all"
        >
          {{ $options.i18n.viewAllShort }}
        </gl-link>
      </div>
    </template>
  </gl-dashboard-panel>
  <gl-card
    v-else
    class="gl-h-full"
    body-class="gl-flex gl-flex-col gl-items-center gl-justify-center"
  >
    <template #header>
      <div class="gl-flex gl-items-center gl-justify-between gl-gap-3">
        <h2 class="gl-m-0 gl-text-base gl-font-bold">{{ cardTitle }}</h2>
        <gl-link
          :href="$options.viewAllHref"
          :aria-label="$options.i18n.viewAll"
          class="gl-shrink-0"
          data-testid="view-all-link"
          data-event-tracking="click_card_link_on_ai_governance_dashboard"
          data-event-label="tool_calls_by_risk"
          data-event-property="view_all"
        >
          {{ $options.i18n.viewAllShort }}
        </gl-link>
      </div>
    </template>

    <gl-alert v-if="hasError" variant="danger" :dismissible="false">
      {{ $options.i18n.error }}
    </gl-alert>
    <donut-chart
      v-else
      :slices="slices"
      :center-value="centerValue"
      :center-caption="centerCaption"
      :description="$options.i18n.description"
      :slice-colors="sliceColors"
      legend-position="bottom"
      show-legend-percentages
      preserve-order
      :loading="loading"
      :empty-text="$options.i18n.empty"
      :clickable-slices="clickableSlices"
      @slice-click="openSlice"
    />
  </gl-card>
</template>
