<script>
import { sortBy } from 'lodash-es';
import { GlSprintf } from '@gitlab/ui';
import { s__, formatNumber } from '~/locale';
import ColumnChart from './column_chart.vue';

export default {
  name: 'PushesChart',
  components: {
    ColumnChart,
    GlSprintf,
  },
  props: {
    pushes: {
      type: Array,
      required: true,
    },
  },
  computed: {
    pushCount() {
      return this.pushes.reduce((total, { count }) => total + count, 0);
    },
    authorCount() {
      return this.pushes.length;
    },
    sortedPushes() {
      return sortBy(this.pushes, ({ count }) => count).reverse();
    },
    chartData() {
      return this.sortedPushes.map(({ user, count }) => [user, count]);
    },
    description() {
      if (!this.pushCount && !this.authorCount) {
        return s__('ContributionAnalytics|No pushes for the selected time period.');
      }
      return s__('ContributionAnalytics|%{pushCount} by %{authorCount}.');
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
  <div data-testid="push-content">
    <div data-testid="description">
      <gl-sprintf :message="description">
        <template #pushCount>
          <strong>{{ n__('%d push', '%d pushes', formatNumber(pushCount)) }}</strong>
        </template>
        <template #authorCount>
          <strong>{{ n__('%d contributor', '%d contributors', formatNumber(authorCount)) }}</strong>
        </template>
      </gl-sprintf>
    </div>

    <column-chart
      class="gl-w-full"
      :chart-data="chartData"
      :x-axis-title="__('User')"
      :y-axis-title="__('Pushes')"
    />
  </div>
</template>
