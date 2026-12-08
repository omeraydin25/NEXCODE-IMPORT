<script>
import { GlLink } from '@gitlab/ui';

export default {
  name: 'MilestoneLink',
  components: {
    GlLink,
  },
  props: {
    title: {
      type: String,
      required: false,
      default: '',
    },
    webPath: {
      type: String,
      required: false,
      default: '',
    },
  },
};
</script>
<template>
  <gl-link v-if="webPath" :href="webPath" target="_blank" variant="meta">{{ title }}</gl-link>
</template>
