<script>
import NO_DATA_SVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-chart-md.svg?url';
import { GlEmptyState } from '@gitlab/ui';

export default {
  name: 'ObservabilityUsageNoData',
  NO_DATA_SVG,
  components: {
    GlEmptyState,
  },
};
</script>

<template>
  <gl-empty-state
    :title="s__('Observability|Sorry, there is no usage data for the selected period')"
    :svg-path="$options.NO_DATA_SVG"
  >
    <template #description>
      {{ s__('Observability|Try selecting a different period.') }}
    </template>
  </gl-empty-state>
</template>
