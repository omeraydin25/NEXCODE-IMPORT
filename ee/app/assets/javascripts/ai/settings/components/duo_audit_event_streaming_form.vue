<script>
import { GlFormCheckbox } from '@gitlab/ui';

export default {
  name: 'DuoAuditEventStreamingForm',
  components: {
    GlFormCheckbox,
  },
  inject: ['aiAuditEventsStreamingEnabled'],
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
      streamingEnabled: this.aiAuditEventsStreamingEnabled,
    };
  },
  methods: {
    checkboxChanged() {
      this.$emit('change', this.streamingEnabled);
    },
  },
};
</script>

<template>
  <div>
    <h5>{{ s__('AiPowered|Enable AI audit event streaming') }}</h5>
    <gl-form-checkbox
      v-model="streamingEnabled"
      data-testid="ai-audit-event-streaming-checkbox"
      :disabled="disabledCheckbox"
      @change="checkboxChanged"
    >
      <span>{{
        s__(
          'AiPowered|Stream AI audit events to configured external audit event streaming destinations. A separate group or project setting controls whether GitLab stores AI audit events.',
        )
      }}</span>
    </gl-form-checkbox>
  </div>
</template>
