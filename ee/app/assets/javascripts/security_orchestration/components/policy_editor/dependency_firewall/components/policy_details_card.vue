<script>
import { GlCard, GlFormGroup, GlFormInput } from '@gitlab/ui';
import EnforcementModeControl from './enforcement_mode_control.vue';

export default {
  name: 'PolicyDetailsCard',
  components: { GlCard, GlFormGroup, GlFormInput, EnforcementModeControl },
  props: {
    policy: {
      type: Object,
      required: true,
    },
    enforcementType: {
      type: String,
      required: true,
    },
    hasParsingError: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['update-property', 'change-enforcement-type'],
  data() {
    return {
      nameTouched: false,
    };
  },
  computed: {
    hasValidName() {
      return this.policy.name !== '';
    },
  },
  methods: {
    updateName(value) {
      this.nameTouched = true;
      this.$emit('update-property', 'name', value);
    },
  },
};
</script>

<template>
  <gl-card>
    <template #header>
      <h4 class="gl-m-0 gl-text-base">{{ s__('SecurityOrchestration|Policy details') }}</h4>
    </template>

    <gl-form-group
      :label="__('Name')"
      label-for="policyName"
      :invalid-feedback="__('This field is required')"
    >
      <gl-form-input
        id="policyName"
        data-testid="policy-name-text"
        :disabled="hasParsingError"
        :state="hasValidName || !nameTouched"
        :value="policy.name"
        required
        @input="updateName"
      />
    </gl-form-group>

    <gl-form-group :label="__('Description')" label-for="policyDescription">
      <gl-form-input
        id="policyDescription"
        data-testid="policy-description-text"
        :disabled="hasParsingError"
        :value="policy.description"
        :placeholder="s__('SecurityOrchestration|What this policy is for')"
        @input="$emit('update-property', 'description', $event)"
      />
      <template #description>{{ __('Optional.') }}</template>
    </gl-form-group>

    <enforcement-mode-control
      :enforcement-type="enforcementType"
      :disabled="hasParsingError"
      @change="$emit('change-enforcement-type', $event)"
    />
  </gl-card>
</template>
