<script>
import { GlButton } from '@gitlab/ui';

export default {
  name: 'AnalyticsDashboardPickerFooter',
  components: {
    GlButton,
  },
  emits: ['done'],
};
</script>

<template>
  <div
    class="gl-border-t gl-flex gl-items-center gl-justify-end gl-border-t-dropdown gl-px-4 gl-py-3"
  >
    <span class="gl-mr-auto gl-text-sm gl-text-subtle">
      <slot />
    </span>
    <gl-button category="primary" variant="confirm" size="small" @click="$emit('done')">
      {{ __('Done') }}
    </gl-button>
  </div>
</template>
