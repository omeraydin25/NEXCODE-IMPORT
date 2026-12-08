<script>
import { GlButton } from '@gitlab/ui';

export default {
  name: 'NewGroupButton',
  components: {
    GlButton,
  },
  inject: ['canCreateGroup', 'newGroupPath'],
  props: {
    category: {
      type: String,
      required: false,
      default: 'primary',
    },
  },
  computed: {
    showButton() {
      return this.canCreateGroup && this.newGroupPath;
    },
  },
};
</script>

<template>
  <gl-button v-if="showButton" :href="newGroupPath" :category="category" variant="confirm">{{
    __('New group')
  }}</gl-button>
</template>
