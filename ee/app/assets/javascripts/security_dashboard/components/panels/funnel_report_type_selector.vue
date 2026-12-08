<script>
import { GlButton, GlButtonGroup } from '@gitlab/ui';
import { REPORT_TYPES_DEFAULT } from 'ee/security_dashboard/constants';

export default {
  name: 'FunnelReportTypeSelector',
  components: {
    GlButton,
    GlButtonGroup,
  },
  props: {
    value: {
      type: String,
      required: true,
    },
    reportTypes: {
      type: Array,
      required: true,
    },
  },
  emits: ['input'],
  computed: {
    buttons() {
      return this.reportTypes.map((reportType) => ({
        value: reportType,
        label: REPORT_TYPES_DEFAULT[reportType.toLowerCase()],
      }));
    },
  },
};
</script>

<template>
  <gl-button-group>
    <gl-button
      v-for="button in buttons"
      :key="button.value"
      :data-testid="`${button.value}-button`"
      size="small"
      category="secondary"
      :selected="value === button.value"
      @click="$emit('input', button.value)"
    >
      {{ button.label }}
    </gl-button>
  </gl-button-group>
</template>
