<script>
import { GlBadge } from '@gitlab/ui';
import { formatNumber, n__, sprintf } from '~/locale';

export default {
  name: 'ViolationsBadge',
  components: {
    GlBadge,
  },
  props: {
    count: {
      type: Number,
      required: false,
      default: null,
    },
  },
  computed: {
    text() {
      return sprintf(
        n__('AgentArtifacts|%{count} violation', 'AgentArtifacts|%{count} violations', this.count),
        { count: formatNumber(this.count) },
      );
    },
  },
};
</script>

<template>
  <gl-badge v-if="count > 0" variant="danger" icon="warning" data-testid="violations-badge">
    {{ text }}
  </gl-badge>
</template>
