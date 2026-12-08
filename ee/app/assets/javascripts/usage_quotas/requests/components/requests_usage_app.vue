<script>
import getRequestsUsage from '../graphql/queries/get_requests_usage.query.graphql';
import { getBusiest } from '../utils';
import PeriodBanner from './period_banner.vue';
import StatusCard from './status_card.vue';

export default {
  name: 'RequestsUsageApp',
  components: { PeriodBanner, StatusCard },
  inject: ['fullPath'],
  data() {
    return {
      usage: null,
      hasError: false,
    };
  },
  apollo: {
    usage: {
      query: getRequestsUsage,
      variables() {
        return { fullPath: this.fullPath };
      },
      update: (data) => data.requestsUsage,
      error() {
        this.hasError = true;
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.usage.loading;
    },
    busiestMinute() {
      return getBusiest(this.usage?.busiestMinutes ?? []);
    },
    busiestHour() {
      return getBusiest(this.usage?.busiestHours ?? []);
    },
  },
};
</script>

<template>
  <section class="gl-py-5">
    <period-banner :loading="isLoading" :updated-at="usage?.updatedAt ?? ''" />

    <status-card
      :loading="isLoading"
      :error="hasError"
      :plan-name="usage?.planName ?? ''"
      :request-count="usage?.requestCount ?? 0"
      :would-block-count="usage?.wouldBlockCount ?? 0"
      :busiest-minute="busiestMinute"
      :busiest-hour="busiestHour"
    />
  </section>
</template>
