<script>
import {
  GlBadge,
  GlButton,
  GlForm,
  GlFormGroup,
  GlFormInput,
  GlFormTextarea,
  GlTooltipDirective,
} from '@gitlab/ui';

export default {
  name: 'TriageProfileForm',
  components: {
    GlBadge,
    GlButton,
    GlForm,
    GlFormGroup,
    GlFormInput,
    GlFormTextarea,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    initialName: {
      type: String,
      required: false,
      default: '',
    },
    initialDescription: {
      type: String,
      required: false,
      default: '',
    },
    profileType: {
      type: String,
      required: true,
    },
    managedBy: {
      type: String,
      required: true,
    },
    submitText: {
      type: String,
      required: true,
    },
    isSaving: {
      type: Boolean,
      required: false,
      default: false,
    },
    isSubmitDisabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    submitDisabledReason: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['save', 'cancel'],
  data() {
    return {
      name: this.initialName,
      description: this.initialDescription,
    };
  },
  computed: {
    isFormValid() {
      return Boolean(this.name.trim()) && !this.isSubmitDisabled;
    },
  },
  methods: {
    handleSubmit() {
      if (!this.isFormValid) return;

      this.$emit('save', { name: this.name, description: this.description });
    },
  },
};
</script>

<template>
  <gl-form data-testid="triage-profile-form" @submit.prevent="handleSubmit">
    <div class="gl-mb-4 gl-flex gl-items-center gl-justify-end gl-gap-3">
      <gl-button
        :disabled="isSaving"
        data-testid="triage-profile-form-cancel"
        @click="$emit('cancel')"
      >
        {{ __('Cancel') }}
      </gl-button>
      <span
        v-gl-tooltip.d0
        :title="isSubmitDisabled ? submitDisabledReason : ''"
        :tabindex="isSubmitDisabled && submitDisabledReason ? 0 : null"
        data-testid="triage-profile-form-save-wrapper"
      >
        <gl-button
          type="submit"
          variant="confirm"
          :loading="isSaving"
          :disabled="!isFormValid"
          data-testid="triage-profile-form-save"
        >
          {{ submitText }}
        </gl-button>
      </span>
    </div>

    <gl-form-group :label="__('Name')" label-for="triage-profile-name">
      <gl-form-input
        id="triage-profile-name"
        v-model="name"
        autocomplete="off"
        maxlength="255"
        data-testid="triage-profile-name-input"
      />
    </gl-form-group>
    <gl-form-group :label="__('Description')" label-for="triage-profile-description">
      <gl-form-textarea
        id="triage-profile-description"
        v-model="description"
        rows="3"
        maxlength="2047"
        data-testid="triage-profile-description-input"
      />
    </gl-form-group>
    <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-3">
      <div class="gl-flex gl-gap-3">
        <dt class="gl-w-1/3 gl-font-normal gl-text-subtle">
          {{ s__('ScanProfiles|Profile type') }}
        </dt>
        <dd class="gl-m-0 gl-flex-1" data-testid="triage-profile-form-type">
          {{ profileType }}
        </dd>
      </div>
      <div class="gl-flex gl-gap-3">
        <dt class="gl-w-1/3 gl-font-normal gl-text-subtle">
          {{ s__('ScanProfiles|Managed by') }}
        </dt>
        <dd class="gl-m-0 gl-flex-1">
          <gl-badge data-testid="triage-profile-form-managed-by">{{ managedBy }}</gl-badge>
        </dd>
      </div>
    </dl>
  </gl-form>
</template>
