<script>
import ExtendedDashboardPanel from '~/vue_shared/components/customizable_dashboard/extended_dashboard_panel.vue';
import { formatDate, getDateInPast } from '~/lib/utils/datetime_utility';
import { n__, s__, sprintf } from '~/locale';
import glFeatureFlagMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import groupVulnerabilityResolutionFunnel from 'ee/security_dashboard/graphql/queries/group_vulnerability_resolution_funnel.query.graphql';
import projectVulnerabilityResolutionFunnel from 'ee/security_dashboard/graphql/queries/project_vulnerability_resolution_funnel.query.graphql';
import organizationVulnerabilityResolutionFunnel from 'ee/security_dashboard/graphql/queries/organization_vulnerability_resolution_funnel.query.graphql';
import { readFromUrl, writeToUrl } from 'ee/security_dashboard/utils/panel_state_url_sync';
import AgenticAdoptionFunnelChart from '../charts/agentic_adoption_funnel_chart.vue';
import { FUNNEL_STEPS } from '../charts/agentic_adoption_funnel_config';
import OverTimePeriodSelector from './over_time_period_selector.vue';
import FunnelReportTypeSelector from './funnel_report_type_selector.vue';

const PANEL_ID = 'vulnerabilityResolutionFunnel';
const TIME_PERIOD_DEFAULT = 30;
const REPORT_TYPE_DEFAULT = 'SAST';
const FUNNEL_REPORT_TYPES = Object.keys(FUNNEL_STEPS);

const NAMESPACE_CONFIG = {
  project: {
    query: projectVulnerabilityResolutionFunnel,
    pageLevelFilters: ['trackedRefIds'],
  },
  group: {
    query: groupVulnerabilityResolutionFunnel,
    pageLevelFilters: ['projectId', 'securityAttributesFilters'],
  },
  organization: {
    query: organizationVulnerabilityResolutionFunnel,
    pageLevelFilters: ['projectId'],
  },
};

export default {
  name: 'AgenticAdoptionFunnelPanel',
  components: {
    ExtendedDashboardPanel,
    AgenticAdoptionFunnelChart,
    OverTimePeriodSelector,
    FunnelReportTypeSelector,
  },
  mixins: [glFeatureFlagMixin()],
  inject: { fullPath: { default: null } },
  props: {
    namespace: {
      type: String,
      required: true,
      validator: (value) => Object.keys(NAMESPACE_CONFIG).includes(value),
    },
    filters: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      hasFetchError: false,
      selectedTimePeriod: readFromUrl({
        panelId: PANEL_ID,
        paramName: 'timePeriod',
        defaultValue: TIME_PERIOD_DEFAULT,
      }),
      selectedReportType: readFromUrl({
        panelId: PANEL_ID,
        paramName: 'reportType',
        defaultValue: REPORT_TYPE_DEFAULT,
      }),
      funnel: null,
    };
  },
  apollo: {
    funnel: {
      query() {
        return this.config.query;
      },
      variables() {
        const baseVariables = {
          fullPath: this.fullPath,
          // The API counts `startDate` and `endDate` as part of the range,
          // so go back one day less to cover exactly selectedTimePeriod days.
          startDate: formatDate(getDateInPast(new Date(), this.selectedTimePeriod - 1), 'isoDate'),
          endDate: formatDate(new Date(), 'isoDate'),
          reportType: [this.activeReportType],
        };

        this.config.pageLevelFilters
          .filter((filterKey) => this.filters[filterKey] !== undefined)
          .forEach((filterKey) => {
            baseVariables[filterKey] = this.filters[filterKey];
          });

        return baseVariables;
      },
      update(data) {
        const byReportType =
          data?.namespace?.securityMetrics?.vulnerabilityResolutionFunnel?.byReportType || [];

        return byReportType.find(({ reportType }) => reportType === this.activeReportType) || null;
      },
      skip() {
        return !this.activeReportType;
      },
      error() {
        this.hasFetchError = true;
      },
      watchLoading(isLoading) {
        if (isLoading) {
          this.hasFetchError = false;
        }
      },
    },
  },
  computed: {
    config() {
      return NAMESPACE_CONFIG[this.namespace];
    },
    hasReportTypeSegments() {
      return Boolean(this.glFeatures.securityDashboardFunnelReportTypes);
    },
    title() {
      return this.hasReportTypeSegments
        ? s__('SecurityReports|Triage and remediation funnel')
        : s__('SecurityReports|SAST triage and remediation funnel');
    },
    // The page-level report type filter limits the segments. Without the flag, the funnel shows SAST.
    availableReportTypes() {
      if (!this.hasReportTypeSegments) return [REPORT_TYPE_DEFAULT];

      const pageReportTypes = this.filters.reportType;
      if (!pageReportTypes?.length) return FUNNEL_REPORT_TYPES;

      return FUNNEL_REPORT_TYPES.filter((reportType) => pageReportTypes.includes(reportType));
    },
    // Falls back to the first segment when the page filter removes the selected one.
    activeReportType() {
      return this.availableReportTypes.includes(this.selectedReportType)
        ? this.selectedReportType
        : this.availableReportTypes[0];
    },
    funnelFeatures() {
      return this.funnel?.features || [];
    },
    showChart() {
      return Boolean(this.activeReportType && this.funnel && !this.hasFetchError);
    },
    noDataMessage() {
      return sprintf(
        n__(
          'SecurityReports|No critical or high vulnerabilities detected in the last %{days} day.',
          'SecurityReports|No critical or high vulnerabilities detected in the last %{days} days.',
          this.selectedTimePeriod,
        ),
        { days: this.selectedTimePeriod },
      );
    },
  },
  watch: {
    selectedTimePeriod(value) {
      writeToUrl({
        panelId: PANEL_ID,
        paramName: 'timePeriod',
        value,
        defaultValue: TIME_PERIOD_DEFAULT,
      });
    },
    selectedReportType(value) {
      writeToUrl({
        panelId: PANEL_ID,
        paramName: 'reportType',
        value,
        defaultValue: REPORT_TYPE_DEFAULT,
      });
    },
  },
  tooltip: {
    description: s__(
      'SecurityReports|Critical and High vulnerabilities detected in the selected period, and how many of them were triaged and remediated. Each step is a subset of the previous one.',
    ),
  },
};
</script>

<template>
  <extended-dashboard-panel
    :title="title"
    :loading="$apollo.queries.funnel.loading"
    :show-alert-state="hasFetchError"
    :tooltip="$options.tooltip"
  >
    <template #filters>
      <funnel-report-type-selector
        v-if="availableReportTypes.length > 1"
        :value="activeReportType"
        :report-types="availableReportTypes"
        class="gl-mr-2"
        @input="selectedReportType = $event"
      />
      <over-time-period-selector v-model="selectedTimePeriod" />
    </template>
    <template #body>
      <agentic-adoption-funnel-chart
        v-if="showChart"
        :namespace="namespace"
        :report-type="funnel.reportType"
        :steps="funnel.steps"
        :features="funnelFeatures"
      >
        <template #no-data>
          <p
            class="gl-m-0 gl-flex gl-h-full gl-items-center gl-justify-center gl-text-center gl-text-subtle"
            data-testid="funnel-no-data"
          >
            {{ noDataMessage }}
          </p>
        </template>
      </agentic-adoption-funnel-chart>
      <p
        v-else
        class="gl-m-0 gl-flex gl-h-full gl-w-full gl-items-center gl-justify-center gl-p-0 gl-text-center"
        data-testid="agentic-adoption-funnel-empty-state"
      >
        <template v-if="hasFetchError">{{
          __('Something went wrong. Please try again.')
        }}</template>
        <template v-else-if="!activeReportType">{{
          s__('SecurityReports|The funnel is not available for the selected report types.')
        }}</template>
        <template v-else>{{ __('No results found') }}</template>
      </p>
    </template>
  </extended-dashboard-panel>
</template>
