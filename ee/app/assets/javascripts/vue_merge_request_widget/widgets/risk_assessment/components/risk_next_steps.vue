<script>
import { GlIcon } from '@gitlab/ui';

export default {
  name: 'RiskNextSteps',
  components: { GlIcon },
  props: {
    steps: {
      type: Array,
      required: true,
    },
  },
};
</script>

<template>
  <ul class="gl-mb-0 gl-list-none gl-pl-0 gl-text-sm">
    <li v-for="step in steps" :key="step" class="gl-flex gl-items-center gl-gap-2">
      <gl-icon name="arrow-right" :size="12" class="gl-shrink-0" />
      {{ step }}
    </li>
  </ul>
</template>
