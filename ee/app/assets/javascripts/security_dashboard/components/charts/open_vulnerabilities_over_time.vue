<script>
import { camelCase } from 'lodash-es';
import { GlLink } from '@gitlab/ui';
import { GlLineChart, GlChartSeriesLabel } from '@gitlab/ui/src/charts';
import { formatNumber } from '~/locale';
import {
  listenSystemColorSchemeChange,
  removeListenerSystemColorSchemeChange,
} from '~/lib/utils/css_utils';
import {
  constructVulnerabilitiesReportWithFiltersPath,
  getSeverityColors,
} from 'ee/security_dashboard/utils/chart_utils';
import { useChartExportStore } from 'ee/security_dashboard/stores/chart_export_store';
import { exportChartSvgAtSize } from 'ee/security_dashboard/utils/svg_export_utils';
import { REPORT_TYPE_COLORS } from '../shared/vulnerability_report/constants';

const CHART_EXPORT_ID = 'open_vulnerabilities_over_time';
const SVG_EXPORT_WIDTH = 600;
const SVG_EXPORT_HEIGHT = 500;
// `containLabel` does not reserve horizontal space for x-axis labels, so the first and last dates
// can overflow the chart edges. Reserve about half the width of a date label (YYYY-MM-DD) on each side.
const GRID_HORIZONTAL_PADDING = '36px';

export default {
  name: 'OpenVulnerabilitiesOverTime',
  components: {
    GlLineChart,
    GlChartSeriesLabel,
    GlLink,
  },
  inject: {
    securityVulnerabilitiesPath: {},
    attributeTokens: { default: null },
  },
  props: {
    chartSeries: {
      type: Array,
      required: true,
      validator(value) {
        return value.every(({ name, data }) => {
          // Each series must have a name (string) and data (array)
          return typeof name === 'string' && Array.isArray(data);
        });
      },
    },
    groupedBy: {
      type: String,
      required: false,
      default: '',
    },
    // The active filters from the group or project security dashboard. May be empty or contain
    // `projectId`, `reportType`, and/or `securityAttributesFilters` keys with an array value.
    filters: {
      type: Object,
      required: false,
      default: () => ({}),
    },
  },
  data() {
    return {
      severityColors: {},
    };
  },
  computed: {
    chartStartDate() {
      // Chart data structure: chartSeries = [{ name: 'Series Name', data: [[date, value], [date, value], ...] }, ...]
      // This extracts the date (first element) from the first data point of the first series
      return this.chartSeries?.[0]?.data?.[0]?.[0] ?? null;
    },
    shouldShowTooltipLink() {
      return Boolean(this.securityVulnerabilitiesPath && this.groupedBy);
    },
    chartSeriesWithColors() {
      return this.chartSeries.map((series) => {
        const normalizedSeriesId = camelCase(series.id);
        const color =
          this.severityColors[normalizedSeriesId] || REPORT_TYPE_COLORS[normalizedSeriesId];

        if (color) {
          return {
            ...series,
            itemStyle: {
              color,
            },
            lineStyle: {
              color,
            },
          };
        }

        return series;
      });
    },
    chartOptions() {
      return {
        animation: false,
        // Note: This is a workaround to remove the extra whitespace when the chart has no title
        // Once https://gitlab.com/gitlab-org/gitlab-services/design.gitlab.com/-/issues/2199 has been fixed, this can be removed
        grid: {
          left: GRID_HORIZONTAL_PADDING,
          right: GRID_HORIZONTAL_PADDING,
          bottom: '10px',
          top: '10px',
          // Setting `containLabel` to `true` ensures the grid area is large enough to contain the labels
          containLabel: true,
        },
        xAxis: {
          // Setting the `name` to `null` hides the axis name
          name: null,
          key: 'date',
          type: 'category',
        },
        yAxis: {
          name: null,
          key: 'vulnerabilities',
          type: 'value',
          minInterval: 1,
        },
        ...(this.chartStartDate !== null && {
          dataZoom: [
            {
              type: 'slider',
              startValue: this.chartStartDate,
            },
          ],
        }),
      };
    },
  },
  mounted() {
    this.setSeverityColors();
    listenSystemColorSchemeChange(this.setSeverityColors);
    this.chartExportStore = useChartExportStore();
    this.chartExportStore.register(CHART_EXPORT_ID, this.getChartSvg);
  },
  unmounted() {
    removeListenerSystemColorSchemeChange(this.setSeverityColors);
    this.chartExportStore?.unregister(CHART_EXPORT_ID);
  },
  methods: {
    formatNumber,
    setSeverityColors() {
      this.severityColors = getSeverityColors();
    },
    vulnerabilitiesReportWithFiltersPath(seriesId) {
      return constructVulnerabilitiesReportWithFiltersPath({
        securityVulnerabilitiesPath: this.securityVulnerabilitiesPath,
        seriesId,
        filterKey: this.groupedBy,
        additionalFilters: this.filters,
        attributeTokens: this.attributeTokens,
      });
    },
    getChartSvg() {
      return {
        svg: exportChartSvgAtSize(this.$refs.wrapper?.chart, SVG_EXPORT_WIDTH, SVG_EXPORT_HEIGHT),
      };
    },
  },
};
</script>

<template>
  <gl-line-chart
    ref="wrapper"
    :data="chartSeriesWithColors"
    :option="chartOptions"
    :include-legend-avg-max="false"
    :click-to-pin-tooltip="shouldShowTooltipLink"
    responsive
    height="auto"
  >
    <template #tooltip-content="{ params }">
      <div
        v-for="{ seriesName, seriesId, color, value } in params && params.seriesData"
        :key="seriesName"
        class="gl-flex gl-justify-between"
      >
        <gl-chart-series-label class="gl-mr-7 gl-text-sm" :color="color">
          {{ seriesName }}
        </gl-chart-series-label>
        <gl-link
          v-if="shouldShowTooltipLink"
          :href="vulnerabilitiesReportWithFiltersPath(seriesId)"
          target="_blank"
          class="gl-font-bold"
          >{{ formatNumber(value[1]) }}</gl-link
        >
        <span v-else class="gl-font-bold">{{ formatNumber(value[1]) }}</span>
      </div>
    </template>
  </gl-line-chart>
</template>
