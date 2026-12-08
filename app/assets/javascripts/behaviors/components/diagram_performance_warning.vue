<script>
import { GlAlert } from '@gitlab/ui';

export default {
  name: 'DiagramPerformanceWarning',
  components: {
    GlAlert,
  },
  emits: ['close-alert', 'show-image'],
};
</script>

<template>
  <gl-alert
    data-testid="diagram-performance-warning"
    :primary-button-text="__('Display')"
    variant="warning"
    @dismiss="$emit('close-alert')"
    @primary-action="$emit('show-image')"
  >
    {{ __('Warning: Displaying this diagram might cause performance issues on this page.') }}
  </gl-alert>
</template>
