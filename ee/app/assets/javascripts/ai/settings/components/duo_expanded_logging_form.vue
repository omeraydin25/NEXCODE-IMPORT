<script>
import { GlFormCheckbox } from '@gitlab/ui';

export default {
  name: 'DuoExpandedLoggingForm',
  components: {
    GlFormCheckbox,
  },
  inject: ['enabledExpandedLogging'],
  props: {
    disabledCheckbox: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  data() {
    return {
      expandedLogging: this.enabledExpandedLogging,
    };
  },
  methods: {
    checkboxChanged() {
      this.$emit('change', this.expandedLogging);
    },
  },
};
</script>

<template>
  <div>
    <h5>{{ s__('AiPowered|Enable AI logs') }}</h5>
    <gl-form-checkbox
      v-model="expandedLogging"
      data-testid="ai-logging-checkbox"
      :disabled="disabledCheckbox"
      @change="checkboxChanged"
    >
      <span>{{
        s__('AiPowered|Capture detailed information about AI-related activities and requests.')
      }}</span>
    </gl-form-checkbox>
  </div>
</template>
