<script>
import { GlBadge } from '@gitlab/ui';
import { s__ } from '~/locale';

export default {
  name: 'PolicyBadge',
  components: {
    GlBadge,
  },
  props: {
    isProtectedByPolicy: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    text() {
      return this.isProtectedByPolicy
        ? s__('BranchRules|Enforced by policy')
        : s__('BranchRules|Policy warn mode');
    },
    variant() {
      return this.isProtectedByPolicy ? 'info' : 'neutral';
    },
  },
};
</script>

<template>
  <gl-badge :variant="variant" icon="shield">
    {{ text }}
  </gl-badge>
</template>
