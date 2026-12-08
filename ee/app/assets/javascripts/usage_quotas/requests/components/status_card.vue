<script>
import { GlCard, GlIcon, GlLink, GlSprintf } from '@gitlab/ui';
import { GlSingleStat } from '@gitlab/ui/src/charts';
import { helpPagePath } from '~/helpers/help_page_helper';
import { getPreferredHourCycle, newDate, nSecondsAfter } from '~/lib/utils/datetime_utility';
import { createDateTimeFormat, formatNumber } from '~/locale';
import HelpPopover from '~/vue_shared/components/help_popover.vue';

const HOUR_IN_SECONDS = 60 * 60;

export default {
  name: 'RequestsUsageStatusCard',
  components: { GlCard, GlIcon, GlLink, GlSingleStat, GlSprintf, HelpPopover },
  props: {
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    error: {
      type: Boolean,
      required: false,
      default: false,
    },
    planName: {
      type: String,
      required: false,
      default: '',
    },
    requestCount: {
      type: Number,
      required: false,
      default: 0,
    },
    wouldBlockCount: {
      type: Number,
      required: false,
      default: 0,
    },
    // { used, startedAt, limit }, or null without data. The limit is null while it is not confirmed yet.
    busiestMinute: {
      type: Object,
      required: false,
      default: null,
    },
    busiestHour: {
      type: Object,
      required: false,
      default: null,
    },
  },
  computed: {
    // UTC, like the days the busiest values are grouped by: "Nov 28, 2:32 PM UTC".
    windowFormat() {
      return createDateTimeFormat({
        month: 'short',
        day: 'numeric',
        hour: 'numeric',
        minute: 'numeric',
        timeZone: 'UTC',
        timeZoneName: 'short',
        hourCycle: getPreferredHourCycle(),
      });
    },
    wouldBlock() {
      return this.wouldBlockCount > 0;
    },
    minuteLimit() {
      return this.busiestMinute?.limit;
    },
  },
  methods: {
    formatCount(value) {
      return formatNumber(value, { notation: 'compact', maximumFractionDigits: 1 });
    },
    formatNumber,
    formatMinute(startedAt) {
      return this.windowFormat.format(newDate(startedAt));
    },
    formatHour(startedAt) {
      const start = newDate(startedAt);
      return this.windowFormat.formatRange(start, nSecondsAfter(start, HOUR_IN_SECONDS));
    },
    warningProps(isWarning) {
      return isWarning ? { variant: 'warning', metaIcon: 'warning' } : { variant: 'neutral' };
    },
    isOverLimit(busiest) {
      return Boolean(busiest?.limit) && busiest.used > busiest.limit;
    },
  },
  rateLimitsHelpPath: helpPagePath('user/gitlab_com/rate_limits'),
  SKELETON_TILES: 5,
};
</script>

<template>
  <gl-card class="gl-mt-5" :aria-busy="loading" data-testid="requests-status-card">
    <template #header>
      <div class="gl-flex gl-items-center gl-gap-2">
        <h3 class="gl-heading-4 !gl-mb-0">{{ s__('UsageQuota|Requests') }}</h3>
        <help-popover :aria-label="s__('UsageQuota|Requests help')" data-testid="requests-help">
          <template #title>{{ s__('UsageQuota|Requests') }}</template>
          <p class="gl-mb-3">
            {{
              s__(
                'UsageQuota|All requests to this group in the last 14 days, compared with the rate limits of its plan. Days and times are in UTC.',
              )
            }}
          </p>
          <gl-link :href="$options.rateLimitsHelpPath">{{
            s__('UsageQuota|Learn more about rate limits')
          }}</gl-link>
        </help-popover>
      </div>
      <p
        v-if="minuteLimit"
        class="gl-mb-0 gl-mt-1 gl-text-sm gl-text-subtle"
        data-testid="requests-plan"
      >
        <gl-sprintf
          :message="
            n__(
              'UsageQuota|%{planName} plan · Limit: %{limit} request a minute for this group',
              'UsageQuota|%{planName} plan · Limit: %{limit} requests a minute for this group',
              minuteLimit,
            )
          "
        >
          <template #planName>{{ planName }}</template>
          <template #limit>{{ formatNumber(minuteLimit) }}</template>
        </gl-sprintf>
      </p>
    </template>

    <template v-if="loading">
      <!-- Same grid as the figures, so the state skeleton is as wide as the first one. -->
      <div class="gl-grid gl-grid-cols-2 gl-gap-5 gl-pt-3 @md/panel:gl-grid-cols-5">
        <div class="gl-animate-skeleton-loader gl-h-6 gl-rounded-base" aria-hidden="true"></div>
      </div>
      <div class="gl-mt-5 gl-grid gl-grid-cols-2 gl-gap-5 @md/panel:gl-grid-cols-5">
        <div
          v-for="n in $options.SKELETON_TILES"
          :key="n"
          class="gl-animate-skeleton-loader gl-h-11 gl-rounded-base"
          aria-hidden="true"
        ></div>
      </div>
    </template>

    <div v-else-if="error" class="gl-flex gl-gap-2" data-testid="requests-status-error">
      <gl-icon name="error" variant="danger" class="gl-flex-none" />
      <span class="gl-text-subtle">
        {{ s__('UsageQuota|Request usage could not be loaded. Refresh the page to try again.') }}
      </span>
    </div>

    <template v-else>
      <p
        class="gl-heading-3 gl-mb-0 gl-flex gl-items-center gl-gap-2 gl-pt-3"
        data-testid="requests-state"
      >
        <template v-if="wouldBlock">
          {{ s__('UsageQuota|Would be blocked') }}
          <gl-icon name="warning" variant="warning" />
        </template>
        <template v-else>
          {{ s__('UsageQuota|Within the limit') }}
          <gl-icon name="check-circle" variant="success" />
        </template>
      </p>

      <!-- One group in the card; thin lines separate the figures instead of frames of their own. -->
      <ul
        class="gl-mb-0 gl-mt-5 gl-grid gl-list-none gl-grid-cols-2 gl-gap-y-5 gl-p-0 @md/panel:gl-grid-cols-5"
      >
        <li class="gl-pr-5">
          <gl-single-stat
            class="!gl-p-0"
            :title="s__('UsageQuota|Requests')"
            :value="formatCount(requestCount)"
            variant="neutral"
            data-testid="requests-figure-requests"
          />
        </li>
        <li class="gl-px-5 @md/panel:gl-border-l">
          <gl-single-stat
            class="!gl-p-0"
            :title="s__('UsageQuota|Within the limit')"
            :value="formatCount(requestCount - wouldBlockCount)"
            variant="neutral"
            data-testid="requests-figure-within"
          />
        </li>
        <li class="gl-px-5 @md/panel:gl-border-l">
          <gl-single-stat
            class="!gl-p-0"
            :title="s__('UsageQuota|Would be blocked')"
            :value="formatCount(wouldBlockCount)"
            v-bind="warningProps(wouldBlock)"
            data-testid="requests-figure-would-block"
          />
        </li>
        <li class="gl-px-5 @md/panel:gl-border-l">
          <gl-single-stat
            class="!gl-p-0"
            :title="s__('UsageQuota|Busiest minute')"
            :value="formatNumber(busiestMinute?.used ?? 0)"
            v-bind="warningProps(isOverLimit(busiestMinute))"
            data-testid="requests-figure-busiest-minute"
          >
            <span
              v-if="busiestMinute"
              class="gl-block gl-text-sm gl-leading-16 gl-text-subtle"
              data-testid="requests-busiest-minute-time"
              >{{ formatMinute(busiestMinute.startedAt) }}</span
            >
            <span
              v-if="busiestMinute?.limit"
              class="gl-block gl-text-sm gl-leading-16 gl-text-subtle"
              data-testid="requests-busiest-minute-limit"
            >
              <gl-sprintf :message="s__('UsageQuota|Current limit: %{limit}')">
                <template #limit>{{ formatNumber(busiestMinute.limit) }}</template>
              </gl-sprintf>
            </span>
          </gl-single-stat>
        </li>
        <li class="gl-px-5 @md/panel:gl-border-l">
          <gl-single-stat
            class="!gl-p-0"
            :title="s__('UsageQuota|Busiest hour')"
            :value="formatNumber(busiestHour?.used ?? 0)"
            v-bind="warningProps(isOverLimit(busiestHour))"
            data-testid="requests-figure-busiest-hour"
          >
            <span
              v-if="busiestHour"
              class="gl-block gl-text-sm gl-leading-16 gl-text-subtle"
              data-testid="requests-busiest-hour-time"
              >{{ formatHour(busiestHour.startedAt) }}</span
            >
            <span
              v-if="busiestHour?.limit"
              class="gl-block gl-text-sm gl-leading-16 gl-text-subtle"
              data-testid="requests-busiest-hour-limit"
            >
              <gl-sprintf :message="s__('UsageQuota|Current limit: %{limit}')">
                <template #limit>{{ formatNumber(busiestHour.limit) }}</template>
              </gl-sprintf>
            </span>
          </gl-single-stat>
        </li>
      </ul>
    </template>
  </gl-card>
</template>
