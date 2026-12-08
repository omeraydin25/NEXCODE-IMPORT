<script>
import { GlIcon, GlTooltipDirective } from '@gitlab/ui';

export default {
  name: 'GroupAvatar',
  components: { GlIcon },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
};
</script>

<template>
  <gl-icon
    v-gl-tooltip="s__('Members|Private group information is only accessible to its members.')"
    name="eye-slash"
  />
</template>
