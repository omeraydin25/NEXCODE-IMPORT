<script>
import { GlButton } from '@gitlab/ui';

export default {
  name: 'AppLink',
  components: {
    GlButton,
  },
  props: {
    app: {
      type: Object,
      required: true,
    },
  },
};
</script>

<template>
  <gl-button :href="app.link" :icon="app.icon" class="gl-bg-status-brand gl-text-status-brand">
    {{ app.title }}
  </gl-button>
</template>
