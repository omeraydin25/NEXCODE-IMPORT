<script>
import { sortBy } from 'lodash-es';
import { GlSprintf } from '@gitlab/ui';
import { s__, formatNumber } from '~/locale';
import ColumnChart from './column_chart.vue';

export default {
  name: 'IssuesChart',
  components: {
    ColumnChart,
    GlSprintf,
  },
  props: {
    issues: {
      type: Array,
      required: true,
    },
  },
  computed: {
    createdCount() {
      return this.issues.reduce((total, { created }) => total + created, 0);
    },
    closedCount() {
      return this.issues.reduce((total, { closed }) => total + closed, 0);
    },
    sortedIssues() {
      return sortBy(this.issues, ({ closed }) => closed).reverse();
    },
    chartData() {
      return this.sortedIssues.map(({ user, closed }) => [user, closed]);
    },
    description() {
      if (this.closedCount === 0 && this.createdCount === 0) {
        return s__('ContributionAnalytics|No issues for the selected time period.');
      }
      return s__('ContributionAnalytics|%{createdCount} created, %{closedCount} closed.');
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
  <div data-testid="issue-content">
    <div data-testid="description">
      <gl-sprintf :message="description">
        <template #createdCount>
          <strong>{{ formatNumber(createdCount) }}</strong>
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
      :y-axis-title="__('Issues closed')"
    />
  </div>
</template>
