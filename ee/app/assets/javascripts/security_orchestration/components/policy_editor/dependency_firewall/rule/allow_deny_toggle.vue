<script>
import { GlFormRadioGroup, GlFormRadio } from '@gitlab/ui';

export default {
  name: 'AllowDenyToggle',
  components: { GlFormRadioGroup, GlFormRadio },
  props: {
    listKey: {
      type: String,
      required: true,
    },
  },
  emits: ['change'],
};
</script>

<template>
  <gl-form-radio-group :checked="listKey" @change="$emit('change', $event)">
    <gl-form-radio value="denied">{{ s__('SecurityOrchestration|Deny list') }}</gl-form-radio>
    <gl-form-radio value="allowed">{{ s__('SecurityOrchestration|Allow list') }}</gl-form-radio>
  </gl-form-radio-group>
</template>
