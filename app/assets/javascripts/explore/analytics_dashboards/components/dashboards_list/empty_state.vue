<script>
import { GlEmptyState } from '@gitlab/ui';
import EMPTY_DASHBOARD_SVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-dashboard-md.svg';

export default {
  name: 'DashboardsListEmptyState',
  components: {
    GlEmptyState,
  },
  emptySvgPath: EMPTY_DASHBOARD_SVG,
};
</script>
<template>
  <gl-empty-state
    :title="s__('AnalyticsDashboards|No dashboards found')"
    :svg-path="$options.emptySvgPath"
  />
</template>
