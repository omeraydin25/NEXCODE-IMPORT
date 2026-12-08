<script>
import { GlAreaChart } from '@gitlab/ui/src/charts';
import { localeDateFormat } from '~/lib/utils/datetime_utility';
import { formatNumber, s__ } from '~/locale';
import { formatActiveSessions } from '../utils';

const MINUTE_MS = 60 * 1000;

export default {
  name: 'ActiveSessionHistoryChart',
  components: { GlAreaChart },
  props: {
    // One series per wait event type, in stacking order, as [bucket start, load] pairs.
    series: {
      type: Array,
      required: true,
    },
    // True when pg_ash read hourly summaries, so each point is an hour.
    hourly: {
      type: Boolean,
      required: false,
      default: false,
    },
    // The minutes whose queries are shown, as { from, to } in milliseconds.
    selection: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['select'],
  data() {
    return { chart: null };
  },
  computed: {
    chartData() {
      return this.series.map(({ name, data }) => ({
        name,
        data,
        stack: 'active-sessions',
        // An hour with samples between two without draws no area, so hours show their points.
        showSymbol: this.hourly,
        // echarts draws every line over every fill, and the line of the last series runs along
        // the total. With more minutes than pixels, that line would zigzag across the bands in
        // the colour of the wait event type with the least load.
        lineStyle: { opacity: 0 },
        areaStyle: { opacity: 1 },
        // The tooltip highlights every series at the minute under the pointer, so opaque bands
        // would change shade each time the pointer moves.
        emphasis: { disabled: true },
        // Filled bands would cover the grid lines (z 0) and the marked minutes (z 1), which
        // echarts draws under line series.
        z: -1,
      }));
    },
    chartOption() {
      return {
        xAxis: { name: '', type: 'time' },
        yAxis: {
          name: s__('DatabaseDiagnostics|Average active sessions'),
          type: 'value',
          // At least one session high, so a nearly idle database does not fill the chart.
          max: ({ max }) => (max < 1 ? 1 : null),
          // The default engineering notation shows 0.01 as 10m, which reads as minutes.
          axisLabel: { formatter: (value) => formatNumber(value) },
        },
        aria: {
          label: {
            description: [
              this.hourly
                ? s__(
                    'DatabaseDiagnostics|Average active sessions per hour, stacked by wait event type.',
                  )
                : s__(
                    'DatabaseDiagnostics|Average active sessions per minute, stacked by wait event type.',
                  ),
              s__(
                'DatabaseDiagnostics|The wait event types table lists the load of each type over the whole time range.',
              ),
            ].join(' '),
          },
        },
        // Kept outside the legend, so hiding a wait event type keeps the selection.
        // Always present, because GlChart merges options and keeps series that a new
        // option leaves out.
        series: [
          {
            type: 'scatter',
            data: [],
            silent: true,
            markArea: {
              itemStyle: {
                color: 'var(--gl-chart-zoom-filler-color)',
                borderColor: 'var(--gl-chart-axis-pointer-color)',
                borderWidth: 1,
                borderType: 'dashed',
              },
              data: this.selection
                ? [[{ xAxis: this.selection.from }, { xAxis: this.selection.to }]]
                : [],
            },
          },
        ],
      };
    },
  },
  beforeUnmount() {
    this.chart?.getZr().off('click', this.onClick);
    this.chart?.getZr().off('mousemove', this.onMouseMove);
    this.chart?.getZr().off('globalout', this.onPointerLeave);
  },
  methods: {
    formatActiveSessions,
    formatTooltipTitle(params) {
      const time = params?.seriesData?.at(0)?.value?.at(0);

      return time ? localeDateFormat.asDateTime.format(new Date(time)) : '';
    },
    onCreated(chart) {
      this.chart = chart;
      chart.getZr().on('click', this.onClick);
      chart.getZr().on('mousemove', this.onMouseMove);
      chart.getZr().on('globalout', this.onPointerLeave);
    },
    // When the drawer slides over the chart, the pointer leaves it at a point inside the plot,
    // so the GitLab UI tooltip stays open. An event without coordinates tells it the pointer
    // is gone. See https://gitlab.com/gitlab-org/gitlab-services/design.gitlab.com/-/work_items/3788
    onPointerLeave() {
      this.chart.getZr().trigger('mouseout', { event: {} });
    },
    pointInPlot({ offsetX, offsetY }) {
      const point = [offsetX, offsetY];

      return this.chart.containPixel('grid', point) ? point : null;
    },
    onMouseMove(event) {
      this.chart
        .getZr()
        .setCursorStyle(!this.hourly && this.pointInPlot(event) ? 'pointer' : 'default');
    },
    visibleWaitEventTypes() {
      const model = this.chart.getModel();
      const names = model
        .getCurrentSeriesIndices()
        .map((index) => model.getSeriesByIndex(index).name);

      return this.series.map(({ name }) => name).filter((name) => names.includes(name));
    },
    // A click anywhere in the plot selects its minute, and the wait event type
    // whose band is under the pointer, or none above the stack. An hour cannot be
    // narrowed to 5 minutes, so hours take no clicks.
    onClick(event) {
      const point = !this.hourly && this.pointInPlot(event);
      if (!point) return;

      const [time, load] = this.chart.convertFromPixel('grid', point);
      const minute = Math.round(time / MINUTE_MS) * MINUTE_MS;
      const visibleWaitEventTypes = this.visibleWaitEventTypes();

      this.$emit('select', {
        time: minute,
        waitEventType: this.bandAt(time, load, visibleWaitEventTypes),
        visibleWaitEventTypes,
      });
    },
    // Series stack bottom up in order, so the band under a load is the first whose
    // running total reaches it.
    bandAt(time, load, visibleWaitEventTypes) {
      const before = Math.floor(time / MINUTE_MS) * MINUTE_MS;
      const weight = (time - before) / MINUTE_MS;
      let stacked = 0;

      for (const { name, data } of this.series) {
        if (visibleWaitEventTypes.includes(name)) {
          stacked += this.loadAt(data, before, weight);

          if (load <= stacked) return name;
        }
      }

      return null;
    },
    // Areas run straight from one minute to the next, so between two minutes the load
    // lies on that line.
    loadAt(data, before, weight) {
      const [from, to] = [before, before + MINUTE_MS].map(
        (minute) => data.find(([start]) => new Date(start).getTime() === minute)?.[1] ?? 0,
      );

      return from + (to - from) * weight;
    },
  },
};
</script>

<template>
  <gl-area-chart
    :data="chartData"
    :option="chartOption"
    :include-legend-avg-max="false"
    @created="onCreated"
  >
    <template #tooltip-title="{ params }">{{ formatTooltipTitle(params) }}</template>
    <template #tooltip-value="{ value }">{{ formatActiveSessions(value) }}</template>
  </gl-area-chart>
</template>
