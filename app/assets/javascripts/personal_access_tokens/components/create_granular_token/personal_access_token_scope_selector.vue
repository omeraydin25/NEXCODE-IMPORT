<script>
import { GlFormGroup, GlFormRadioGroup, GlFormRadio } from '@gitlab/ui';
import { s__ } from '~/locale';
import { ACCESS_SELECTED_MEMBERSHIPS_ENUM } from '~/vue_shared/access_tokens/constants';
import {
  ACCESS_PERSONAL_PROJECTS_ENUM,
  ACCESS_ALL_MEMBERSHIPS_ENUM,
} from '~/personal_access_tokens/constants';

export default {
  name: 'PersonalAccessTokenScopeSelector',
  components: {
    GlFormGroup,
    GlFormRadioGroup,
    GlFormRadio,
  },
  props: {
    value: {
      type: String,
      required: false,
      default: null,
    },
    error: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['input'],
  computed: {
    selectedGroupAccessOption: {
      get() {
        return this.value;
      },
      set(val) {
        this.$emit('input', val);
      },
    },
    groupAccessOptions() {
      return [
        {
          text: s__('AccessTokens|Only my personal projects'),
          value: ACCESS_PERSONAL_PROJECTS_ENUM,
        },
        {
          text: s__('AccessTokens|All groups and projects I have access to'),
          value: ACCESS_ALL_MEMBERSHIPS_ENUM,
        },
        {
          text: s__('AccessTokens|Only specific groups or projects I have access to'),
          value: ACCESS_SELECTED_MEMBERSHIPS_ENUM,
          helpText: s__('AccessTokens|Adding a group includes its subgroups and projects'),
        },
      ];
    },
  },
};
</script>

<template>
  <div>
    <h2 class="gl-heading-3 gl-mb-2">{{ s__('AccessTokens|Group and project access') }}</h2>
    <div class="gl-mb-2 gl-text-subtle">
      {{ s__('AccessTokens|Required only if you add group and project resources.') }}
    </div>

    <div v-if="error" class="invalid-feedback gl-block">{{ error }}</div>

    <gl-form-group :state="!error" label-for="group-access" class="gl-mb-0 gl-mt-4">
      <gl-form-radio-group id="group-access" v-model="selectedGroupAccessOption">
        <gl-form-radio
          v-for="option in groupAccessOptions"
          :key="option.value"
          :value="option.value"
        >
          {{ option.text }}
          <template #help>
            {{ option.helpText }}
          </template>
        </gl-form-radio>
      </gl-form-radio-group>
    </gl-form-group>

    <slot name="namespace-selector"></slot>
  </div>
</template>
