<script>
import { GlSprintf } from '@gitlab/ui';
import { localeDateFormat, newDate } from '~/lib/utils/datetime_utility';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import { getPeriod } from '../utils';

export default {
  name: 'RequestsUsagePeriodBanner',
  components: { GlSprintf, TimeAgoTooltip },
  props: {
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    updatedAt: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    dateRange() {
      const { start, end } = getPeriod();

      return localeDateFormat.asDate.formatRange(newDate(start), newDate(end));
    },
  },
};
</script>

<template>
  <div
    class="gl-border gl-flex gl-flex-wrap gl-items-center gl-justify-between gl-gap-3 gl-rounded-xl gl-border-transparent gl-bg-strong gl-px-4 gl-py-3 gl-text-sm contrast-more:gl-border-strong"
    :aria-busy="loading"
    data-testid="requests-period-banner"
  >
    <template v-if="loading">
      <div
        class="gl-animate-skeleton-loader gl-h-4 gl-w-30 gl-rounded-base"
        data-testid="requests-period-loading"
        aria-hidden="true"
      ></div>
      <div
        class="gl-animate-skeleton-loader gl-h-4 gl-w-20 gl-rounded-base"
        aria-hidden="true"
      ></div>
    </template>
    <template v-else>
      <span>
        <span class="gl-font-bold" data-testid="requests-period">{{
          s__('UsageQuota|Last 14 days')
        }}</span>
        <span class="gl-text-subtle" data-testid="requests-period-dates">{{ dateRange }}</span>
      </span>
      <span v-if="updatedAt" class="gl-text-subtle" data-testid="requests-updated">
        <gl-sprintf :message="s__('UsageQuota|Updated %{timeAgo}')">
          <template #timeAgo>
            <time-ago-tooltip :time="updatedAt" />
          </template>
        </gl-sprintf>
      </span>
    </template>
  </div>
</template>
