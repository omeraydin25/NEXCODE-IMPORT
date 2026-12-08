<script>
import NO_DATA_SVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-search-md.svg?url';
import { GlEmptyState } from '@gitlab/ui';

export default {
  name: 'ObservabilityNoDataEmptyState',
  NO_DATA_SVG,
  components: {
    GlEmptyState,
  },
};
</script>

<template>
  <gl-empty-state
    :title="s__('Observability|Sorry, your filter produced no results')"
    :svg-path="$options.NO_DATA_SVG"
    :svg-height="null"
  >
    <template #description>
      <span>{{ s__('Observability|To widen your search, change or remove filters above') }}</span>
    </template>
  </gl-empty-state>
</template>
