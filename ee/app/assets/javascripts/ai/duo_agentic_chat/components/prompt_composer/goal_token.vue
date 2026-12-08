<script>
import { GlIcon, GlToken, GlTooltipDirective } from '@gitlab/ui';

/**
 * Stands in for the `/goal` command once goal mode is on, in place of the token the
 * user typed. The prompt underneath is then free for the goal itself, which is what
 * the composer's placeholder asks for.
 */
export default {
  name: 'GoalToken',
  components: {
    GlIcon,
    GlToken,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    viewOnly: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['remove'],
};
</script>
<template>
  <gl-token
    class="gl-max-w-full gl-bg-alpha-light-16 dark:gl-bg-alpha-dark-40"
    :view-only="viewOnly"
    :remove-label="s__('DuoAgenticChat|Remove goal')"
    data-testid="goal-token"
    @close="$emit('remove')"
  >
    <span
      v-gl-tooltip
      :title="s__('DuoAgenticChat|GitLab Duo works autonomously until your goal is met.')"
      class="gl-flex gl-items-center gl-gap-2"
      data-testid="goal-token-label"
    >
      <gl-icon name="work-item-objective" :size="12" variant="current" />
      {{ s__('DuoAgenticChat|Goal') }}
    </span>
  </gl-token>
</template>
