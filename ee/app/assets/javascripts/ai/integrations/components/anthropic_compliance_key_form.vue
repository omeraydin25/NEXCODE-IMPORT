<script>
import { GlAlert, GlButton, GlCard, GlForm, GlFormGroup, GlFormInput } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';

export default {
  name: 'AnthropicComplianceKeyForm',
  components: {
    GlAlert,
    GlCard,
    GlButton,
    GlForm,
    GlFormGroup,
    GlFormInput,
  },
  props: {
    submitText: {
      type: String,
      required: true,
    },
    cancelPath: {
      type: String,
      required: true,
    },
    isReplacing: {
      type: Boolean,
      required: false,
      default: false,
    },
    isSubmitting: {
      type: Boolean,
      required: false,
      default: false,
    },
    errorMessage: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['submit'],
  data() {
    return {
      apiKey: '',
      showBlankError: false,
      inputId: uniqueId('anthropic-compliance-key-'),
    };
  },
  methods: {
    onSubmit() {
      const apiKey = this.apiKey.trim();

      // A blank key would still count toward the rate limit of 10 attempts an hour.
      if (!apiKey) {
        this.showBlankError = true;
        return;
      }

      this.$emit('submit', apiKey);
    },
    onInput() {
      this.showBlankError = false;
    },
  },
};
</script>

<template>
  <gl-form novalidate data-testid="anthropic-compliance-key-form" @submit.prevent="onSubmit">
    <gl-card>
      <template #header>
        <h2 class="gl-heading-5 gl-mb-0">{{ s__('AiGovernance|Compliance API key') }}</h2>
      </template>

      <gl-alert
        v-if="errorMessage"
        variant="danger"
        :dismissible="false"
        class="gl-mb-5"
        data-testid="anthropic-compliance-key-error"
      >
        {{ errorMessage }}
      </gl-alert>

      <p class="gl-mb-4 gl-text-subtle" data-testid="anthropic-compliance-key-description">
        {{
          s__(
            'AiGovernance|One Anthropic key covers your whole organization. Create a Compliance Access Key in Claude with the read:compliance_user_data scope. Your key is shown only once, so copy it right away. GitLab checks the key with Anthropic before saving it, which can take a few seconds.',
          )
        }}
      </p>

      <p v-if="isReplacing" class="gl-mb-4" data-testid="anthropic-compliance-key-saved">
        {{ s__('AiGovernance|GitLab keeps the saved key until you save a new one.') }}
      </p>

      <gl-form-group
        :label="__('API key')"
        :label-for="inputId"
        :invalid-feedback="s__('AiGovernance|Enter a Compliance Access Key.')"
        :state="showBlankError ? false : null"
        class="gl-mb-0"
      >
        <gl-form-input
          :id="inputId"
          v-model="apiKey"
          type="password"
          autocomplete="new-password"
          autofocus
          :placeholder="s__('AiGovernance|Paste your Compliance Access Key (sk-ant-...)')"
          :state="showBlankError ? false : null"
          :readonly="isSubmitting"
          width="xl"
          data-testid="anthropic-compliance-key-input"
          @input="onInput"
        />
      </gl-form-group>
    </gl-card>

    <div class="gl-mt-5 gl-flex gl-gap-3">
      <gl-button
        type="submit"
        variant="confirm"
        :loading="isSubmitting"
        data-testid="anthropic-compliance-key-submit"
      >
        {{ submitText }}
      </gl-button>
      <gl-button
        :href="cancelPath"
        :disabled="isSubmitting"
        data-testid="anthropic-compliance-key-cancel"
      >
        {{ __('Cancel') }}
      </gl-button>
    </div>
  </gl-form>
</template>
