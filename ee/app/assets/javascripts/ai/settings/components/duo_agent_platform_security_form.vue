<script>
import { GlFormCheckbox, GlFormGroup } from '@gitlab/ui';

export default {
  name: 'DuoAgentPlatformSecurityForm',
  components: {
    GlFormCheckbox,
    GlFormGroup,
  },
  props: {
    value: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['secure-change'],
  methods: {
    onSecureValueChange(newValue) {
      this.$emit('secure-change', newValue);
    },
  },
};
</script>
<template>
  <gl-form-group
    :label="s__('AiPowered|Security')"
    label-for="duo-agent-platform-security-form"
    class="gl-mb-2 gl-mt-5"
  >
    <gl-form-checkbox :checked="value" @input="onSecureValueChange">
      <span data-testid="secure-checkbox-label">{{
        s__('AiPowered|Use TLS for the GitLab Duo Agent Platform service')
      }}</span>
      <template #help>
        <span data-testid="secure-checkbox-help-text">
          {{ s__('AiPowered|Turn off only if your local service endpoint does not support TLS.') }}
        </span>
      </template>
    </gl-form-checkbox>
  </gl-form-group>
</template>
