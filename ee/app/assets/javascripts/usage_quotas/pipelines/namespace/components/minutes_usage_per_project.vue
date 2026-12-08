<script>
import { GlTab, GlTabs } from '@gitlab/ui';
import { CI_CD_MINUTES_USAGE, SHARED_RUNNER_USAGE } from '../constants';
import MinutesUsagePerProjectChart from './minutes_usage_per_project_chart.vue';
import NoMinutesAlert from './no_minutes_alert.vue';

export default {
  name: 'MinutesUsagePerProject',
  components: {
    MinutesUsagePerProjectChart,
    NoMinutesAlert,
    GlTab,
    GlTabs,
  },
  props: {
    projects: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  computed: {
    hasCiMinutes() {
      return this.projects.some((usage) => usage.minutes > 0);
    },
    hasSharedRunnersMinutes() {
      return this.projects.some((usage) => usage.sharedRunnersDuration > 0);
    },
  },
  CI_CD_MINUTES_USAGE,
  SHARED_RUNNER_USAGE,
};
</script>

<template>
  <gl-tabs>
    <gl-tab :title="$options.CI_CD_MINUTES_USAGE">
      <no-minutes-alert v-if="!hasCiMinutes" />
      <minutes-usage-per-project-chart
        v-else
        :projects="projects"
        data-testid="minutes-by-project"
      />
    </gl-tab>
    <gl-tab :title="$options.SHARED_RUNNER_USAGE">
      <no-minutes-alert v-if="!hasSharedRunnersMinutes" />
      <minutes-usage-per-project-chart
        v-else
        :projects="projects"
        display-shared-runner-data
        data-testid="shared-runner-by-project"
      />
    </gl-tab>
  </gl-tabs>
</template>
