<script>
import { sortBy } from 'lodash-es';
import { GlSprintf } from '@gitlab/ui';
import { s__, formatNumber } from '~/locale';
import ColumnChart from './column_chart.vue';

export default {
  name: 'MergeRequestsChart',
  components: {
    ColumnChart,
    GlSprintf,
  },
  props: {
    mergeRequests: {
      type: Array,
      required: true,
    },
  },
  computed: {
    createdCount() {
      return this.mergeRequests.reduce((total, { created }) => total + created, 0);
    },
    mergedCount() {
      return this.mergeRequests.reduce((total, { merged }) => total + merged, 0);
    },
    closedCount() {
      return this.mergeRequests.reduce((total, { closed }) => total + closed, 0);
    },
    sortedMergeRequests() {
      return sortBy(this.mergeRequests, ({ created }) => created).reverse();
    },
    chartData() {
      return this.sortedMergeRequests.map(({ user, created }) => [user, created]);
    },
    description() {
      if (!this.mergeRequests.length) {
        return s__('ContributionAnalytics|No merge requests for the selected time period.');
      }
      return s__(
        'ContributionAnalytics|%{createdCount} created, %{mergedCount} merged, %{closedCount} closed.',
      );
    },
  },
  methods: {
    formatNumber(number) {
      return formatNumber(number);
    },
  },
};
</script>
<template>
  <div data-testid="merge-request-content">
    <div data-testid="description">
      <gl-sprintf :message="description">
        <template #createdCount>
          <strong>{{ formatNumber(createdCount) }}</strong>
        </template>
        <template #mergedCount>
          <strong>{{ formatNumber(mergedCount) }}</strong>
        </template>
        <template #closedCount>
          <strong>{{ formatNumber(closedCount) }}</strong>
        </template>
      </gl-sprintf>
    </div>

    <column-chart
      class="gl-w-full"
      :chart-data="chartData"
      :x-axis-title="__('User')"
      :y-axis-title="__('Merge Requests created')"
    />
  </div>
</template>
