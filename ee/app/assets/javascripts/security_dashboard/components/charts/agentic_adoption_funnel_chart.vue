<script>
import { graphic } from 'echarts';
import { GlChart } from '@gitlab/ui/src/charts';
import { GL_COLOR_PURPLE_100, GL_COLOR_PURPLE_900 } from '@gitlab/ui/src/tokens/build/js/tokens';
import { s__ } from '~/locale';
import { DASHBOARD_TYPE_GROUP } from 'ee/security_dashboard/constants';
import { FUNNEL_FEATURES, FUNNEL_STEPS } from './agentic_adoption_funnel_config';
import AgenticAdoptionFunnelEmptyState from './agentic_adoption_funnel_empty_state.vue';
import AgenticAdoptionFunnelStage from './agentic_adoption_funnel_stage.vue';

const GRADIENT = new graphic.LinearGradient(0, 0, 1, 0, [
  { offset: 0, color: GL_COLOR_PURPLE_100 },
  { offset: 1, color: GL_COLOR_PURPLE_900 },
]);

// "Illustrative" drop ratio for curve in empty state
const EMPTY_SEGMENT_DROP_RATIO = 0.4;

// Minimum plotted height (as a fraction of the largest stage) so that stages with a small but
// non-zero count stay visible curve.
const MIN_VISIBLE_RATIO = 0.07;

// Backend status: funnel stage is available (count populated, or null while still pending)
const AVAILABLE = 'AVAILABLE';
// Backend status: stage is unavailable because GitLab Duo is disabled
const UNAVAILABLE_DUO_DISABLED = 'UNAVAILABLE_DUO_DISABLED';
// Backend status: stage is unavailable only because an upstream stage is off (e.g. Vulnerability
// Resolution needs False Positive Detection).
const UNAVAILABLE_UPSTREAM_DISABLED = 'UNAVAILABLE_UPSTREAM_DISABLED';

// Derived display state for a funnel stage
const STEP_SHOWN = 'shown'; // available and has data -> rendered in the chart
const STEP_EMPTY = 'empty'; // pending or upstream-disabled -> nothing rendered, only affects layout
const STEP_DISABLED = 'disabled'; // feature off / unlicensed -> empty state card shown

// Width classes for the chart and the empty states, keyed by chart columns / total columns.
const LAYOUT_CLASSES = {
  '1/2': { chart: 'gl-w-1/2', empty: 'gl-w-1/2' },
  '1/3': { chart: 'gl-w-1/3', empty: 'gl-w-2/3' },
  '2/3': { chart: 'gl-w-2/3', empty: 'gl-w-1/3' },
  '3/4': { chart: 'gl-w-3/4', empty: 'gl-w-1/4' },
};

export default {
  name: 'AgenticAdoptionFunnelChart',
  components: {
    GlChart,
    AgenticAdoptionFunnelEmptyState,
    AgenticAdoptionFunnelStage,
  },
  inject: {
    manageDuoSettingsPath: {
      default: '',
    },
    scanProfilesPath: {
      default: '',
    },
  },
  props: {
    namespace: {
      type: String,
      required: true,
    },
    reportType: {
      type: String,
      required: true,
    },
    steps: {
      type: Array,
      required: true,
    },
    features: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  computed: {
    funnelSteps() {
      const configForReportType = FUNNEL_STEPS[this.reportType] || {};

      return this.steps
        .filter(({ key }) => configForReportType[key])
        .map((step) => ({
          ...step,
          ...configForReportType[step.key],
          ...this.featureDescription(step.key),
          state: this.stepState(step),
        }));
    },
    // A segment is a feature's first step plus the steps after it without `emptyState`.
    // The first step's state decides how the whole segment shows.
    segments() {
      const segments = [];

      for (const step of this.funnelSteps) {
        const currentSegment = segments.at(-1);
        const startsNewSegment = !currentSegment || Boolean(step.emptyState);

        if (startsNewSegment) {
          segments.push({ lead: step, state: step.state, steps: [step] });
        } else {
          currentSegment.steps.push(step);
        }
      }

      return segments;
    },
    // A feature that can be turned on gets a card. Its status says when an earlier step's card
    // already covers it.
    disabledFeatures() {
      return this.features
        .filter(
          ({ name, status }) =>
            FUNNEL_FEATURES[name] && ![AVAILABLE, UNAVAILABLE_UPSTREAM_DISABLED].includes(status),
        )
        .map(({ name, status, canEnable }) => ({
          key: name,
          status,
          canEnable,
          emptyState: FUNNEL_FEATURES[name].emptyState,
        }));
    },
    shownSteps() {
      return this.segments
        .filter(({ state }) => state === STEP_SHOWN)
        .flatMap(({ steps }) => steps);
    },
    detectedCount() {
      return this.funnelSteps[0].count;
    },
    // Each hidden segment continues the decorative curve where the previous one ended. Only
    // disabled segments get a card: pending and upstream-disabled ones leave a gap.
    emptyStates() {
      const lastIndex = this.segments.length - 1;
      const cards = [];
      let ratio = this.chartEndRatio;

      for (const [index, { lead, state }] of this.segments.entries()) {
        if (state !== STEP_SHOWN) {
          const endRatio = index === lastIndex ? null : ratio * EMPTY_SEGMENT_DROP_RATIO;
          if (state === STEP_DISABLED) {
            cards.push({ step: lead, startRatio: ratio, endRatio, showCurve: true });
          }
          ratio = endRatio ?? ratio;
        }
      }

      return [...cards, ...this.disabledFeatures.map((step) => ({ step, showCurve: false }))];
    },
    // Each shown step takes one column. Each hidden segment takes one more, except a pending or
    // upstream-disabled segment that follows another hidden segment, which folds into it.
    layoutClasses() {
      const hiddenColumns = this.segments.filter(({ state }, index) => {
        if (state === STEP_SHOWN) return false;
        if (state === STEP_DISABLED) return true;

        return index === 0 || this.segments[index - 1].state === STEP_SHOWN;
      }).length;
      const chartColumns = this.shownSteps.length;
      const share = `${chartColumns}/${chartColumns + hiddenColumns + this.disabledFeatures.length}`;

      return LAYOUT_CLASSES[share] || { chart: 'gl-w-full' };
    },
    chartEndRatio() {
      if (!this.detectedCount) return 0;

      return this.chartData.at(-1)[1] / this.detectedCount;
    },
    chartData() {
      // Give stages with a small but non-zero count a minimum plotted height so the curve stays
      // visible next to much larger stages.
      const minVisibleValue = this.detectedCount * MIN_VISIBLE_RATIO;
      const points = this.shownSteps.map(({ key, count }) => [
        key,
        count > 0 ? Math.max(count, minVisibleValue) : count,
      ]);

      // n stages only draw n-1 line segments, so we duplicate a point to get one
      // wave drop per stage column. Duplicating the last (not the first) keeps the
      // final stage flat, signalling resolution (the curve rolls to a stop).
      const [lastKey, lastValue] = points.at(-1);
      return [...points, [`${lastKey}_2`, lastValue]];
    },
    // A divider at the start of each chart column after the first.
    dividers() {
      return this.shownSteps.slice(1).map((_, index) => ({ xAxis: index + 1 }));
    },
    chartOptions() {
      return {
        animation: false,
        grid: {
          left: '0px',
          right: '0px',
          bottom: '0px',
          top: '0px',
        },
        xAxis: {
          type: 'category',
          show: false,
          boundaryGap: false,
          axisPointer: {
            type: 'line',
          },
        },
        yAxis: {
          type: 'value',
          show: false,
          max: 'dataMax',
        },
        series: [
          {
            type: 'line',
            smooth: 0.3,
            symbol: 'none',
            data: this.chartData,
            silent: true,
            cursor: 'default',
            emphasis: {
              disabled: true,
            },
            lineStyle: {
              opacity: 0,
            },
            areaStyle: {
              color: GRADIENT,
            },
            // White vertical dividers between the stages.
            markLine: {
              silent: true,
              symbol: 'none',
              label: { show: false },
              lineStyle: {
                color: 'var(--gl-background-color-default)',
                width: 4,
                type: 'solid',
                opacity: 1,
              },
              data: this.dividers,
            },
          },
        ],
      };
    },
  },
  methods: {
    featureDescription(stepKey) {
      const feature = this.features.find(
        ({ name, status }) => status === AVAILABLE && FUNNEL_FEATURES[name]?.step === stepKey,
      );

      return feature ? { description: FUNNEL_FEATURES[feature.name].availableDescription } : {};
    },
    stepState({ status, count }) {
      // Blocked only by an upstream stage being off: hide it entirely so the upstream stage's
      // empty state tells the whole story.
      if (status === UNAVAILABLE_UPSTREAM_DISABLED) return STEP_EMPTY;
      if (status !== AVAILABLE) return STEP_DISABLED;
      return count === null ? STEP_EMPTY : STEP_SHOWN;
    },
    // On a project the empty state points at the one setting to flip, so a viewer who lacks the
    // permission is told who to ask. A group has no such setting: Duo is controlled by a group Owner
    // and the AI features are enabled per project, so each reason gets its own guidance.
    disabledDescription({ status, emptyState }) {
      const { emptyStateDisabledDescription, groupDuoDisabledDescription } = this.$options.i18n;

      if (this.namespace !== DASHBOARD_TYPE_GROUP) {
        return emptyState.disabledDescription ?? emptyStateDisabledDescription;
      }

      return status === UNAVAILABLE_DUO_DISABLED
        ? groupDuoDisabledDescription
        : emptyState.groupDisabledDescription;
    },
  },
  i18n: {
    emptyStateDisabledDescription: s__(
      'SecurityReports|Ask someone with the Maintainer or Owner role to turn it on.',
    ),
    groupDuoDisabledDescription: s__('SecurityReports|Ask a group Owner to turn it on.'),
  },
};
</script>

<template>
  <div v-if="funnelSteps.length" class="gl-flex gl-h-full gl-gap-2">
    <div
      class="gl-flex gl-h-full gl-flex-col"
      :class="layoutClasses.chart"
      data-testid="funnel-chart-area"
    >
      <div
        v-if="detectedCount"
        class="gl-grid gl-basis-13 gl-auto-cols-fr gl-grid-flow-col gl-gap-2"
        data-testid="funnel-stage-header-row"
      >
        <agentic-adoption-funnel-stage
          v-for="step in shownSteps"
          :key="step.key"
          :count="step.count"
          :title="step.title"
          :description="step.description"
          :tooltip="step.tooltip"
        />
      </div>

      <div class="gl-min-h-0 gl-grow">
        <gl-chart
          v-if="detectedCount"
          :options="chartOptions"
          responsive
          height="auto"
          class="gl-h-full gl-w-full"
        />
        <slot v-else name="no-data" />
      </div>
    </div>

    <div
      v-if="emptyStates.length"
      class="gl-grid gl-auto-cols-fr gl-grid-flow-col gl-gap-2"
      :class="layoutClasses.empty"
      data-testid="funnel-empty-states"
    >
      <agentic-adoption-funnel-empty-state
        v-for="{ step, startRatio, endRatio, showCurve } in emptyStates"
        :key="step.key"
        :icon="step.emptyState.icon"
        :title="step.emptyState.title"
        :description="step.emptyState.description"
        :can-enable="Boolean(step.canEnable)"
        :disabled-description="disabledDescription(step)"
        :enable-path="
          step.emptyState.linksToScanProfiles ? scanProfilesPath : manageDuoSettingsPath
        "
        :start-ratio="startRatio"
        :end-ratio="endRatio"
        :show-curve="showCurve"
      />
    </div>
  </div>
</template>
