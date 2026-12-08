<script>
import { GlFormGroup, GlToggle, GlSprintf } from '@gitlab/ui';
import {
  ENABLED_TOGGLE_DESCRIPTION,
  DISABLED_TOGGLE_DESCRIPTION,
} from '~/packages_and_registries/settings/project/constants';

export default {
  name: 'ExpirationToggle',
  components: {
    GlFormGroup,
    GlToggle,
    GlSprintf,
  },
  props: {
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    value: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['input'],
  computed: {
    enabled: {
      get() {
        return this.value;
      },
      set(value) {
        this.$emit('input', value);
      },
    },
    toggleText() {
      return this.enabled ? ENABLED_TOGGLE_DESCRIPTION : DISABLED_TOGGLE_DESCRIPTION;
    },
  },
};
</script>

<template>
  <gl-form-group id="expiration-policy-toggle-group" label-for="expiration-policy-toggle">
    <gl-toggle
      id="expiration-policy-toggle"
      v-model="enabled"
      :label="s__('ContainerRegistry|Enable cleanup policy')"
      label-position="left"
      :disabled="disabled"
    />
    <div class="gl-mt-2 gl-text-subtle" data-testid="description">
      <gl-sprintf :message="toggleText">
        <template #strong="{ content }">
          {{ content }}
        </template>
      </gl-sprintf>
    </div>
  </gl-form-group>
</template>
