<script>
import { GlButton, GlTooltip, hideGlTooltip } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';

export default {
  name: 'ActionButton',
  components: {
    GlButton,
    GlTooltip,
  },
  props: {
    actionType: {
      type: String,
      required: true,
    },
    label: {
      type: String,
      required: true,
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['click'],
  data() {
    return {
      buttonId: uniqueId(this.actionType),
    };
  },
  methods: {
    onClick() {
      hideGlTooltip(this.buttonId);
      this.$emit('click');
    },
  },
};
</script>

<template>
  <span>
    <gl-button
      v-bind="$attrs"
      :id="buttonId"
      :aria-label="label"
      :loading="isLoading"
      :icon="actionType"
      size="small"
      @click="onClick"
    />
    <gl-tooltip ref="tooltip" :target="buttonId" placement="top" triggers="hover">
      {{ label }}
    </gl-tooltip>
  </span>
</template>
