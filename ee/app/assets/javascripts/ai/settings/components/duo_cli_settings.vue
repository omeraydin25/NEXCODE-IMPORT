<script>
import { GlFormCheckbox, GlFormGroup } from '@gitlab/ui';

export default {
  name: 'DuoCliSettings',
  components: {
    GlFormCheckbox,
    GlFormGroup,
  },
  props: {
    duoCliEnabled: {
      type: Boolean,
      required: true,
    },
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    showCoreDisabledMessage: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  data() {
    return {
      checked: this.duoCliEnabled,
    };
  },
  methods: {
    onChange(value) {
      this.checked = value;
      this.$emit('change', value);
    },
  },
};
</script>
<template>
  <div>
    <div
      v-if="showCoreDisabledMessage"
      class="gl-mb-4 gl-rounded-base gl-bg-feedback-info gl-px-4 gl-py-3 gl-text-sm"
    >
      {{ s__('AiPowered|These settings are disabled because GitLab Duo Core is turned off.') }}
    </div>
    <gl-form-group
      :label="s__('AiPowered|GitLab Duo CLI')"
      :label-description="
        s__(
          'AiPowered|Allow developers in this instance to use GitLab Duo CLI. Duo CLI is billed as consumption against this instance.',
        )
      "
    >
      <gl-form-checkbox v-model="checked" :disabled="disabled" @change="onChange">
        {{ s__('AiPowered|Turn on GitLab Duo CLI access') }}
        <template #help>
          {{
            s__(
              'AiPowered|This setting applies to the entire instance. Turning this off blocks Duo CLI usage across all groups and projects.',
            )
          }}
        </template>
      </gl-form-checkbox>
    </gl-form-group>
  </div>
</template>
