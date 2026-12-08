<script>
import { GlIcon, GlPopover } from '@gitlab/ui';
import { n__, sprintf } from '~/locale';
import {
  ATR_STATUS_CONFIG,
  ATR_STATUS_ENABLED,
  ATR_STATUS_NEEDS_ATTENTION,
  ATR_STATUS_NOT_ENABLED,
} from '../constants';
import SegmentedBar from './segmented_bar.vue';

export default {
  name: 'GroupCapabilitiesIndicator',
  components: { GlIcon, GlPopover, SegmentedBar },
  props: {
    item: {
      type: Object,
      required: true,
    },
  },
  computed: {
    barId() {
      return `capabilities-${this.item.path}-bar`;
    },
    labelId() {
      return `capabilities-${this.item.path}-label`;
    },
    // Roll-up of the group's projects, the three counts add up to the project total.
    counts() {
      const { enabledCount = 0, flowMissingCount = 0 } =
        this.item.triageAndRemediationCoverageCounters ?? {};
      // Groups without scan data have no analyzer statuses, so fall back to their direct projects.
      const totalProjectsCount =
        this.item.analyzerStatuses?.[0]?.totalProjectsCount ?? this.item.projectsCount ?? 0;

      return {
        [ATR_STATUS_ENABLED]: enabledCount - flowMissingCount,
        [ATR_STATUS_NEEDS_ATTENTION]: flowMissingCount,
        [ATR_STATUS_NOT_ENABLED]: Math.max(totalProjectsCount - enabledCount, 0),
      };
    },
    rows() {
      return Object.entries(this.counts).map(([key, count]) => ({
        key,
        count,
        ...ATR_STATUS_CONFIG[key],
      }));
    },
    segments() {
      return this.rows.map(({ color, count }) => ({ color, count }));
    },
  },
  methods: {
    projectsText(count) {
      return sprintf(n__('%{count} project', '%{count} projects', count), { count });
    },
  },
};
</script>

<template>
  <div class="gl-w-full">
    <button
      :id="barId"
      :aria-labelledby="labelId"
      type="button"
      class="gl-block gl-w-full gl-border-none gl-bg-transparent gl-p-0 focus-visible:gl-focus"
      data-testid="capabilities-button"
    >
      <segmented-bar :segments="segments" class="gl-mb-1" data-testid="capabilities-bar" />
    </button>
    <span :id="labelId" class="gl-text-sm gl-text-status-neutral" data-testid="capabilities-label">
      {{ s__('SecurityInventory|Automated Triage') }}
    </span>
    <gl-popover
      :target="barId"
      :title="s__('SecurityInventory|Automated Triage and Remediation')"
      triggers="hover focus"
      show-close-button
      data-testid="capabilities-popover"
    >
      <ul class="gl-m-0 gl-flex gl-list-none gl-flex-col gl-gap-2 gl-p-0">
        <li
          v-for="row in rows"
          :key="row.key"
          class="gl-flex gl-items-center"
          :data-testid="`capabilities-row-${row.key}`"
        >
          <span class="gl-w-20">{{ row.text }}</span>
          <gl-icon :name="row.name" :variant="row.variant" :size="12" class="gl-mr-2" />
          <span>{{ projectsText(row.count) }}</span>
        </li>
      </ul>
    </gl-popover>
  </div>
</template>
