<script>
import { GlCard, GlButton, GlIcon } from '@gitlab/ui';
import { s__ } from '~/locale';
import UsageStatistics from 'ee/usage_quotas/components/usage_statistics.vue';
import { DUO_PRO, SELF_HOSTED_DAP, DUO_IDENTIFIERS, DUO_TITLES } from 'ee/constants/duo';
import { InternalEvents } from '~/tracking';
import { formatDate } from '~/lib/utils/datetime_utility';

export default {
  name: 'DuoSeatUtilizationInfoCard',
  components: {
    GlCard,
    GlButton,
    GlIcon,
    UsageStatistics,
  },
  mixins: [InternalEvents.mixin()],
  inject: ['addDuoProHref', 'duoSeatUtilizationPath', 'duoAddOnStartDate', 'duoAddOnEndDate'],
  props: {
    usageValue: {
      type: Number,
      required: true,
    },
    totalValue: {
      type: Number,
      required: true,
    },
    activeDuoTier: {
      type: String,
      required: true,
      validator: (val) => DUO_IDENTIFIERS.includes(val),
    },
    addOnPurchases: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  computed: {
    percentage() {
      return Math.floor((this.usageValue / this.totalValue) * 100);
    },
    duoTitle() {
      return DUO_TITLES[this.activeDuoTier];
    },
    showPurchaseSeatsButton() {
      // Hide the button for instances with the Self-Hosted Duo Agent Platform add-on,
      // since self-service purchase of it is currently not supported. See:
      // https://gitlab.com/gitlab-org/gitlab/-/issues/548390
      return this.activeDuoTier === DUO_PRO && !this.hasSelfHostedDapAddOn;
    },
    duoSeatUtilizationDescription() {
      return this.sprintf(
        s__(
          `CodeSuggestions|A user can be assigned a %{title} seat only once each billable month.`,
        ),
        {
          title: this.duoTitle,
        },
      );
    },
    duoSubscriptionStartDate() {
      return s__(`AiPowered|Start date: %{startDate}`).replace(
        '%{startDate}',
        this.formatSubscriptionDate(this.duoAddOnStartDate),
      );
    },
    duoSubscriptionEndDate() {
      return s__(`AiPowered|End date: %{endDate}`).replace(
        '%{endDate}',
        this.formatSubscriptionDate(this.duoAddOnEndDate),
      );
    },
    hasSelfHostedDapAddOn() {
      return this.addOnPurchases.some(({ name }) => name === SELF_HOSTED_DAP);
    },
  },
  methods: {
    handlePurchaseSeats() {
      this.trackEvent(
        'click_purchase_seats_button_group_duo_pro_home_page',
        {
          label: `duo_pro_purchase_seats`,
        },
        'groups:gitlab_duo:show',
      );
    },
    formatSubscriptionDate(dateStr) {
      return formatDate(dateStr, 'mmm dd, yyyy');
    },
  },
};
</script>
<template>
  <gl-card footer-class="gl-bg-transparent gl-border-none gl-flex-end" class="gl-justify-between">
    <template #default>
      <usage-statistics
        :percentage="percentage"
        :total-value="`${totalValue}`"
        :usage-value="`${usageValue}`"
      >
        <template #description>
          <h2 class="gl-m-0 gl-text-lg" data-testid="duo-seat-utilization-info">
            {{ s__('UsageQuota|Seat utilization') }}
          </h2>
        </template>
        <template #additional-info>
          <p class="gl-mb-0 gl-text-subtle" data-testid="duo-seat-utilization-description">
            {{ duoSeatUtilizationDescription }}
          </p>
        </template>
      </usage-statistics>
      <div class="gl-text-subtle" data-testid="duo-seat-utilization-subscription-dates">
        <p class="gl-my-3">
          {{ duoSubscriptionStartDate }}
        </p>
        <p>
          {{ duoSubscriptionEndDate }}
        </p>
      </div>
    </template>
    <template #footer>
      <div data-testid="duo-seat-utilization-action-buttons">
        <gl-button category="primary" variant="confirm" :href="duoSeatUtilizationPath">{{
          s__('AiPowered|Assign seats')
        }}</gl-button>
        <gl-button
          v-if="showPurchaseSeatsButton"
          category="primary"
          variant="default"
          :href="addDuoProHref"
          referrerpolicy="no-referrer-when-downgrade"
          @click="handlePurchaseSeats"
          >{{ __('Purchase seats') }} <gl-icon name="external-link"
        /></gl-button>
      </div>
    </template>
  </gl-card>
</template>
