<script>
import { GlTooltipDirective } from '@gitlab/ui';

export default {
  name: 'CriteriaItem',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    item: {
      type: Object,
      required: true,
    },
  },
};
</script>

<template>
  <span
    v-gl-tooltip.right="{
      disabled: !item.disabled,
      title: s__('SecurityOrchestration|You can select this option only once.'),
    }"
    class="gl-flex"
    data-testid="list-item-content"
    :class="{ '!gl-pointer-events-auto': item.disabled }"
  >
    <span data-testid="list-item-text" class="gl-pr-3" :class="{ 'gl-text-subtle': item.disabled }">
      {{ item.text }}
    </span>
  </span>
</template>
