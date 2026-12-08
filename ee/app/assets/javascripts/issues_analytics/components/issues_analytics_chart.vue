<script>
import { GlLoadingIcon } from '@gitlab/ui';
import { GlColumnChart, GlChartLegend } from '@gitlab/ui/src/charts';
import { engineeringNotation, sum, average } from '@gitlab/ui/src/utils/number_utils';
import { mapActions, mapState } from 'pinia';
import { getMonthNames } from '~/lib/utils/datetime_utility';
import { s__, sprintf } from '~/locale';
import { NO_DATA_EMPTY_STATE_TYPE, NO_DATA_WITH_FILTERS_EMPTY_STATE_TYPE } from '../constants';
import { useIssuesAnalytics } from '../stores';
import IssuesAnalyticsEmptyState from './issues_analytics_empty_state.vue';

export default {
  name: 'IssuesAnalyticsChart',
  components: {
    GlLoadingIcon,
    GlColumnChart,
    GlChartLegend,
    IssuesAnalyticsEmptyState,
  },
  inject: {
    endpoint: {
      type: String,
      default: '',
    },
  },
  emits: ['has-no-data'],
  data() {
    return {
      chart: null,
    };
  },
  computed: {
    ...mapState(useIssuesAnalytics, ['chartData', 'loading', 'hasFilters', 'appliedFilters']),
    chartHasData() {
      if (!this.chartData) {
        return false;
      }

      return Object.values(this.chartData).some((val) => val > 0);
    },
    seriesData() {
      const { chartData, chartHasData } = this;

      const data = Object.keys(chartData).map((key) => {
        const date = new Date(key);
        const label = `${getMonthNames(true)[date.getUTCMonth()]} ${date.getUTCFullYear()}`;
        const val = chartData[key];

        return [label, val];
      });

      return chartHasData ? data : [];
    },
    barsData() {
      return [{ name: this.$options.i18n.seriesName, data: this.seriesData }];
    },
    chartLabels() {
      return this.seriesData.map((val) => val[0]);
    },
    chartDateRange() {
      return `${this.chartLabels[0]} - ${this.chartLabels[this.chartLabels.length - 1]}`;
    },
    showChart() {
      return !this.loading && this.chartHasData;
    },
    showEmptyState() {
      return !this.loading && !this.showChart;
    },
    showNoDataEmptyState() {
      return this.showEmptyState && !this.hasFilters;
    },
    showNoDataWithFiltersEmptyState() {
      return this.showEmptyState && this.hasFilters;
    },
    emptyStateType() {
      return this.showNoDataEmptyState
        ? NO_DATA_EMPTY_STATE_TYPE
        : NO_DATA_WITH_FILTERS_EMPTY_STATE_TYPE;
    },
    seriesDataValues() {
      return this.seriesData.map((val) => val[1]);
    },
    seriesAverage() {
      return engineeringNotation(average(...this.seriesDataValues), 0);
    },
    seriesTotal() {
      return engineeringNotation(sum(...this.seriesDataValues));
    },
    legendSeriesInfo() {
      return [
        {
          type: 'bar',
          name: this.$options.i18n.seriesName,
          color: '#1F78D1',
        },
      ];
    },
    xAxisTitle() {
      return sprintf(s__('IssuesAnalytics|Last 12 months (%{chartDateRange})'), {
        chartDateRange: this.chartDateRange,
      });
    },
  },
  watch: {
    appliedFilters() {
      this.fetchChartData(this.endpoint);
    },
  },
  async created() {
    await this.fetchChartData(this.endpoint);

    if (this.showNoDataEmptyState) {
      this.$emit('has-no-data');
    }
  },
  methods: {
    ...mapActions(useIssuesAnalytics, ['fetchChartData']),
    onChartCreated(chart) {
      this.chart = chart;
    },
  },
  i18n: {
    seriesName: s__('IssuesAnalytics|Issues created'),
  },
  chartOptions: {
    dataZoom: [
      {
        type: 'slider',
        startValue: 0,
      },
    ],
  },
};
</script>
<template>
  <div class="issues-analytics-chart-wrapper">
    <gl-loading-icon v-if="loading" size="lg" class="gl-mt-10" />
    <issues-analytics-empty-state
      v-else-if="showNoDataEmptyState || showNoDataWithFiltersEmptyState"
      :empty-state-type="emptyStateType"
    />
    <div v-else-if="showChart" data-testid="issues-analytics-chart-container">
      <h4 class="gl-mb-7 gl-mt-0">{{ s__('IssuesAnalytics|Issues created per month') }}</h4>

      <gl-column-chart
        :bars="barsData"
        :option="$options.chartOptions"
        :y-axis-title="$options.i18n.seriesName"
        :x-axis-title="xAxisTitle"
        x-axis-type="category"
        @created="onChartCreated"
      />
      <div v-if="chart" class="gl-flex gl-items-center">
        <gl-chart-legend :chart="chart" :series-info="legendSeriesInfo" />
        <div class="gl-text-sm gl-text-subtle">
          {{ s__('IssuesAnalytics|Total:') }} {{ seriesTotal }}
          &#8226;
          {{ s__('IssuesAnalytics|Avg/Month:') }} {{ seriesAverage }}
        </div>
      </div>
    </div>
  </div>
</template>
