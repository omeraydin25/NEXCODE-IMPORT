<script>
import { GlAlert, GlCard, GlDashboardPanel, GlLink } from '@gitlab/ui';
import { colorFromDarkPalette, colorFromDefaultPalette } from '@gitlab/ui/src/utils/charts/theme';
import { darkModeEnabled } from '~/lib/utils/color_utils';
import { formatNumber, n__, s__ } from '~/locale';
import { humanize } from '~/lib/utils/text_utility';
import { joinPaths } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import getSessionDistributionQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_session_distribution.query.graphql';
import {
  AGENT_CLASS_ALL,
  AGENT_CLASS_EXTERNAL,
  AGENT_CLASS_INTERNAL_DAP,
  AGENT_TYPE_LABELS,
  SESSION_SOURCE_LABELS,
  TIMEFRAME_LAST_SEVEN_DAYS,
} from 'ee/ai/governance/constants';
import { auditEventsFilters, auditEventsHref, timeframeLabel } from 'ee/ai/governance/utils';
import { PANEL_VIEW_AUDIT_EVENTS } from '../../side_panel/constants';
import DonutChart from '../charts/donut_chart.vue';

// The slice field the chart plots; the query also fetches `sessions`.
const SLICE_METRIC = 'developers';
// The slice of GitLab Duo Agent Platform sessions when all agents are shown.
// Matches Ai::Governance::ClickHouseSessionDistributionService::DUO_NAME.
const DUO_SLICE_NAME = 'gitlab_duo';
// Matches Ai::Governance::Session::DISTRIBUTION_FALLBACK_NAME. Under DAP it holds sessions with no
// flow type, otherwise MCP sessions whose caller matches no known agent.
const FALLBACK_SLICE_NAME = 'unknown';
// Known agents keep one palette colour whichever filter is active; other names follow them.
const STABLE_COLOR_ORDER = ['claude-code', DUO_SLICE_NAME, 'opencode'];
// Matches the API's slice limit, so nothing folds into an "Other" that would double count developers.
const MAX_SLICES = 10;

export default {
  name: 'SessionDistributionCard',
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
    sessionDistribution: {
      query: getSessionDistributionQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          agentClass: this.agentClass,
          timeframe: this.timeframe,
        };
      },
      // The field is null when the backend flag is off.
      update(data) {
        this.hasError = false;
        return (data.project ?? data.group)?.aiGovernanceMetrics?.sessionDistribution ?? null;
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      sessionDistribution: null,
      hasError: false,
    };
  },
  computed: {
    timeframeSubtitle() {
      return timeframeLabel(this.timeframe);
    },
    cardTitle() {
      return this.aiGovernanceGaLayout
        ? s__('AiGovernance|Agents by type')
        : s__('AiGovernance|Agents by provider');
    },
    isProjectMode() {
      return Boolean(this.projectFullPath);
    },
    loading() {
      return this.$apollo.queries.sessionDistribution.loading;
    },
    // Audit events filters by agent only on the sessions API and behind its flag.
    agentFilterEnabled() {
      return Boolean(
        this.glFeatures.aiGovernanceSessionsApi && this.glFeatures.aiGovernanceAuditEventsFilters,
      );
    },
    // Audit events drops a filter it has no token for, and the panel would then list more than
    // the slice it is titled with. So a slice opens one only when its filter exists.
    clickableSlices() {
      if (!this.openGovernancePanel) return [];

      return this.slices
        .map(({ name }) => name)
        .filter((name) => {
          if (this.agentFilterEnabled) return true;

          const { agentType, flowType } = this.sliceFilters(name);

          return !agentType && (!flowType || this.glFeatures.aiGovernanceSessionsApi);
        });
    },
    // `name` is a flow or agent type identifier, so it stays the colour key and
    // only the label changes.
    slices() {
      return (this.sessionDistribution?.slices || []).map((slice) => ({
        name: slice.name,
        label: this.sliceLabel(slice.name),
        value: slice[SLICE_METRIC],
      }));
    },
    sliceColors() {
      const color = darkModeEnabled() ? colorFromDarkPalette : colorFromDefaultPalette;
      const others = this.slices
        .map(({ name }) => name)
        .filter((name) => !STABLE_COLOR_ORDER.includes(name))
        .sort((a, b) => a.localeCompare(b));

      return Object.fromEntries(
        [...STABLE_COLOR_ORDER, ...others].map((name, index) => [name, color(index)]),
      );
    },
    // A developer can use several agents, so slices can sum to more than this.
    totalDevelopers() {
      return this.sessionDistribution?.totalDevelopers || 0;
    },
    centerValue() {
      return formatNumber(this.totalDevelopers);
    },
    centerCaption() {
      return n__('AiGovernance|developer', 'AiGovernance|developers', this.totalDevelopers);
    },
    viewAllHref() {
      const namespacePath = this.isProjectMode
        ? this.projectFullPath
        : joinPaths('groups', this.groupFullPath);

      return joinPaths('/', namespacePath, '-', 'automate', 'agents');
    },
    auditLogHref() {
      return auditEventsHref(this.timeframe, { agentClass: this.agentClass });
    },
  },
  methods: {
    sliceLabel(name) {
      if (name === FALLBACK_SLICE_NAME) {
        return this.agentClass === AGENT_CLASS_INTERNAL_DAP
          ? s__('AiGovernance|Other flows')
          : SESSION_SOURCE_LABELS.MCP;
      }

      return AGENT_TYPE_LABELS[name] || humanize(name);
    },
    // A slice is an agent type, a DAP flow type, or the Duo slice, depending on the Show control.
    sliceFilters(name) {
      if (this.agentClass === AGENT_CLASS_EXTERNAL) {
        return { agentClass: AGENT_CLASS_EXTERNAL, agentType: name };
      }

      if (this.agentClass === AGENT_CLASS_INTERNAL_DAP) {
        return { agentClass: AGENT_CLASS_INTERNAL_DAP, flowType: name };
      }

      if (name === DUO_SLICE_NAME) {
        return { agentClass: AGENT_CLASS_INTERNAL_DAP };
      }

      return { agentClass: AGENT_CLASS_EXTERNAL, agentType: name };
    },
    openSlice(slice) {
      this.trackEvent('click_card_link_on_ai_governance_dashboard', {
        label: 'session_distribution',
        property: 'slice',
      });
      this.openGovernancePanel(PANEL_VIEW_AUDIT_EVENTS, {
        filters: auditEventsFilters(this.timeframe, this.sliceFilters(slice.name)),
        title: slice.label,
      });
    },
  },
  // The GA design shows bigger donuts than the beta cards.
  gaChartSize: 200,
  i18n: {
    description: s__('AiGovernance|Developers by AI agent'),
    empty: s__('AiGovernance|No sessions in this period.'),
    error: s__('AiGovernance|Failed to load session distribution.'),
  },
  maxSlices: MAX_SLICES,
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
    data-testid="session-distribution-panel"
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
        :max-slices="$options.maxSlices"
        :slice-colors="sliceColors"
        :loading="loading"
        :empty-text="$options.i18n.empty"
        :percentage-total="totalDevelopers"
        :clickable-slices="clickableSlices"
        @slice-click="openSlice"
      />
    </template>
    <template #footer>
      <div class="gl-border-t gl-flex gl-justify-end gl-pt-3">
        <gl-link
          :href="auditLogHref"
          class="gl-shrink-0 gl-text-sm"
          data-testid="view-all-link"
          data-event-tracking="click_card_link_on_ai_governance_dashboard"
          data-event-label="session_distribution"
          data-event-property="view_all"
        >
          {{ s__('AiGovernance|View in audit log') }}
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
          :href="viewAllHref"
          :aria-label="s__('AiGovernance|View all agents')"
          class="gl-shrink-0"
          data-testid="view-all-link"
          data-event-tracking="click_card_link_on_ai_governance_dashboard"
          data-event-label="session_distribution"
          data-event-property="view_all"
        >
          {{ __('View all') }}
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
      :max-slices="$options.maxSlices"
      :slice-colors="sliceColors"
      :loading="loading"
      :empty-text="$options.i18n.empty"
      :percentage-total="totalDevelopers"
      :clickable-slices="clickableSlices"
      @slice-click="openSlice"
    />
  </gl-card>
</template>
