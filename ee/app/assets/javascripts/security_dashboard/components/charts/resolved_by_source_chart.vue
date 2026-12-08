<script>
import { uniqueId } from 'lodash-es';
import { GlChart } from '@gitlab/ui/src/charts';
import { GL_COLOR_NEUTRAL_300, DATA_VIZ_BLUE_500 } from '@gitlab/ui/src/tokens/build/js/tokens';
import { hexToRgba } from '@gitlab/ui/src/utils/utils';
import { __, formatNumber, n__, s__, sprintf } from '~/locale';

// Mirrors the `VulnerabilityResolutionSource` GraphQL enum.
const RESOLUTION_SOURCE = {
  AI: 'AI',
  HUMAN: 'HUMAN',
};

const SOURCES = {
  [RESOLUTION_SOURCE.AI]: { label: s__('SecurityReports|AI') },
  [RESOLUTION_SOURCE.HUMAN]: { label: s__('SecurityReports|Human') },
};

const SOURCE_COLORS = {
  [RESOLUTION_SOURCE.AI]: DATA_VIZ_BLUE_500,
  [RESOLUTION_SOURCE.HUMAN]: GL_COLOR_NEUTRAL_300,
};

// ECharts sizes radii against half the donut's smaller side, so 100% touches the edge.
const DONUT_HOLE_RADIUS = '72%';
const DONUT_OUTER_RADIUS = '94%';

export default {
  name: 'ResolvedBySourceChart',
  components: {
    GlChart,
  },
  props: {
    // Resolved counts per source, e.g. `[{ source: 'AI', count: 3 }, { source: 'HUMAN', count: 5 }]`.
    // A source that is missing counts as 0.
    counts: {
      type: Array,
      required: true,
    },
  },
  data() {
    return {
      descriptionId: uniqueId('resolved-by-source-description-'),
    };
  },
  computed: {
    aiCount() {
      return this.countFor(RESOLUTION_SOURCE.AI);
    },
    humanCount() {
      return this.countFor(RESOLUTION_SOURCE.HUMAN);
    },
    total() {
      return this.aiCount + this.humanCount;
    },
    slices() {
      const aiPercentage = this.total ? Math.round((this.aiCount / this.total) * 100) : 0;
      // Derive Human from AI so the slices sum to 100%. Rounding each separately turns 50.5/49.5 into 51/50.
      const humanPercentage = this.total ? 100 - aiPercentage : 0;
      const slice = (source, value, percentage) => ({
        source,
        ...SOURCES[source],
        color: SOURCE_COLORS[source],
        value,
        percentage,
      });

      return [
        slice(RESOLUTION_SOURCE.AI, this.aiCount, aiPercentage),
        slice(RESOLUTION_SOURCE.HUMAN, this.humanCount, humanPercentage),
      ];
    },
    formattedTotal() {
      return formatNumber(this.total);
    },
    totalDescription() {
      return sprintf(
        n__(
          'SecurityReports|%{count} vulnerability resolved',
          'SecurityReports|%{count} vulnerabilities resolved',
          this.total,
        ),
        { count: this.formattedTotal },
      );
    },
    chartOptions() {
      const visibleSlices = this.slices.filter(({ value }) => value > 0);

      return {
        tooltip: {
          trigger: 'item',
          confine: true,
          formatter: ({ dataIndex }) => this.sliceText(visibleSlices[dataIndex]),
        },
        series: [
          {
            type: 'pie',
            radius: [DONUT_HOLE_RADIUS, DONUT_OUTER_RADIUS],
            // A single slice would show the gap as a notch in a closed ring.
            padAngle: visibleSlices.length > 1 ? 2 : 0,
            // ECharts collapses a slice narrower than padAngle, so a tiny share would vanish.
            minAngle: 3,
            emphasis: { scale: false },
            label: { show: false },
            labelLine: { show: false },
            // Matches the translucent fill and solid border of GlChart bar series.
            data: visibleSlices.map(({ label, value, color }) => ({
              name: label,
              value,
              itemStyle: { color: hexToRgba(color, 0.2), borderColor: color, borderWidth: 1 },
              emphasis: { itemStyle: { color: hexToRgba(color, 0.4) } },
            })),
          },
        ],
      };
    },
  },
  methods: {
    countFor(source) {
      return this.counts.find((item) => item.source === source)?.count ?? 0;
    },
    // Rounding can show a nonzero slice as 0% or a partial slice as 100%, so clamp to less than 1% and greater than 99%.
    // The PO linter rejects raw angle brackets in msgids, hence the placeholders.
    formatPercentage({ value, percentage }) {
      if (value > 0 && percentage === 0) {
        return sprintf(__('%{lessThan}1%%'), { lessThan: '<' }, false);
      }
      if (value < this.total && percentage === 100) {
        return sprintf(__('%{greaterThan}99%%'), { greaterThan: '>' }, false);
      }
      return sprintf(__('%{percentage}%%'), { percentage });
    },
    // ECharts renders the tooltip as HTML, so it needs escaping; Vue already escapes the list text.
    sliceText(slice, { escape = true } = {}) {
      return sprintf(
        s__('SecurityReports|%{source}: %{count} (%{percentage})'),
        {
          source: slice.label,
          count: formatNumber(slice.value),
          percentage: this.formatPercentage(slice),
        },
        escape,
      );
    },
  },
};
</script>

<template>
  <p
    v-if="total === 0"
    class="gl-m-0 gl-flex gl-h-full gl-w-full gl-items-center gl-justify-center gl-text-center"
    data-testid="resolved-by-source-empty-state"
  >
    {{ s__('SecurityReports|No vulnerabilities resolved in this period') }}
  </p>
  <div v-else class="gl-h-full gl-w-full gl-@container">
    <div class="gl-flex gl-h-full gl-items-center gl-justify-center gl-gap-5 @sm:gl-gap-8">
      <div
        role="img"
        :aria-label="s__('SecurityReports|Resolved vulnerabilities by source')"
        :aria-describedby="descriptionId"
        class="gl-relative gl-aspect-square gl-h-full gl-min-w-0"
        data-testid="resolved-by-source-donut"
      >
        <gl-chart :options="chartOptions" height="auto" width="auto" class="gl-h-full gl-w-full" />
        <!-- cqi tracks the donut's width, which is always its smaller side, matching the ring's diameter. -->
        <div
          class="gl-pointer-events-none gl-absolute gl-inset-0 gl-flex gl-flex-col gl-items-center gl-justify-center gl-@container"
          aria-hidden="true"
        >
          <span
            class="gl-font-bold gl-leading-heading gl-text-heading"
            style="font-size: clamp(20px, 13cqi, 56px)"
            data-testid="resolved-by-source-total"
          >
            {{ formattedTotal }}
          </span>
          <span class="gl-text-subtle" style="font-size: clamp(12px, 4cqi, 18px)">{{
            s__('SecurityReports|resolved')
          }}</span>
        </div>
      </div>

      <ul
        class="gl-m-0 gl-flex gl-shrink-0 gl-list-none gl-flex-col gl-gap-3 gl-p-0 @sm:gl-text-lg"
        data-testid="resolved-by-source-legend"
      >
        <li
          v-for="slice in slices"
          :key="slice.source"
          class="gl-flex gl-items-center gl-gap-3"
          data-testid="resolved-by-source-legend-item"
        >
          <span
            class="gl-h-2 gl-w-5 gl-shrink-0"
            :style="{ backgroundColor: slice.color }"
            aria-hidden="true"
          ></span>
          <span>{{ slice.label }}</span>
          <span class="gl-font-bold">{{ formatPercentage(slice) }}</span>
        </li>
      </ul>
    </div>

    <ul :id="descriptionId" class="gl-sr-only" data-testid="resolved-by-source-description">
      <li>{{ totalDescription }}</li>
      <li v-for="slice in slices" :key="slice.source">{{ sliceText(slice, { escape: false }) }}</li>
    </ul>
  </div>
</template>
