<script>
import { GlIcon, GlTooltipDirective } from '@gitlab/ui';

export default {
  name: 'ColumnsTarget',
  components: {
    GlIcon,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    target: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    hasTarget() {
      return Boolean(this.target);
    },
  },
};
</script>
<template>
  <span v-if="hasTarget" class="gl-text-default"> {{ target }} </span>
  <span
    v-else
    v-gl-tooltip.hover
    class="gl-text-default"
    :title="s__('CorpusManagement|To use this corpus, edit the corresponding YAML file')"
  >
    <gl-icon class="gl-mr-1" :size="16" name="information-o" />
    {{ s__('CorpusManagement|Not Set') }}
  </span>
</template>
