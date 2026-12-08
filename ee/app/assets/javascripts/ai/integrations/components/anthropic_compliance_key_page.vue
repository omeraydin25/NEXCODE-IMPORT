<script>
import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { GlAlert, GlLoadingIcon } from '@gitlab/ui';
import claudeLogo from 'ee_images/agent_logos/claude.svg?url';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { __, s__ } from '~/locale';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import getIntegrationQuery from '../graphql/anthropic_compliance_integration.query.graphql';
import createIntegrationMutation from '../graphql/create_anthropic_compliance_integration.mutation.graphql';
import updateIntegrationMutation from '../graphql/update_anthropic_compliance_integration.mutation.graphql';
import AnthropicComplianceKeyForm from './anthropic_compliance_key_form.vue';

export default {
  name: 'AnthropicComplianceKeyPage',
  components: {
    AnthropicComplianceKeyForm,
    GlAlert,
    GlLoadingIcon,
    PageHeading,
  },
  props: {
    groupFullPath: {
      type: String,
      required: true,
    },
    integrationsPath: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      integration: null,
      hasLoaded: false,
      loadError: false,
      errorMessage: '',
      isSubmitting: false,
    };
  },
  apollo: {
    integration: {
      query: getIntegrationQuery,
      variables() {
        return { fullPath: this.groupFullPath };
      },
      update(data) {
        return data.group?.anthropicComplianceIntegration ?? null;
      },
      result() {
        this.hasLoaded = true;
      },
      error(error) {
        // Without the current state, saving could try to create a second integration.
        this.loadError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isInitialLoading() {
      return !this.hasLoaded && !this.loadError;
    },
    isReplacing() {
      return Boolean(this.integration);
    },
    heading() {
      return this.isReplacing
        ? s__('AiGovernance|Edit Compliance API key')
        : s__('AiGovernance|Set up the Claude Compliance API');
    },
    submitText() {
      return this.isReplacing ? __('Save changes') : s__('AiGovernance|Enable Compliance API');
    },
  },
  methods: {
    async submit(apiKey) {
      const [mutation, payloadKey] = this.isReplacing
        ? [updateIntegrationMutation, 'anthropicComplianceIntegrationUpdate']
        : [createIntegrationMutation, 'anthropicComplianceIntegrationCreate'];

      this.isSubmitting = true;
      this.errorMessage = '';

      try {
        const { data } = await this.$apollo.mutate({
          mutation,
          variables: { groupPath: this.groupFullPath, apiKey },
        });
        const error = data[payloadKey]?.errors?.[0];

        if (error) {
          this.errorMessage = error;
          this.isSubmitting = false;
          // Another owner may have changed the key. Refetch so a retry can switch modes.
          this.$apollo.queries.integration.refetch().catch(() => {});
          return;
        }

        visitUrlWithAlerts(this.integrationsPath, [
          {
            id: 'anthropic-compliance-key-saved',
            message: s__('AiGovernance|Compliance Access Key saved.'),
            variant: 'success',
          },
        ]);
      } catch (error) {
        Sentry.captureException(error);
        this.errorMessage = this.$options.i18n.genericError;
        this.isSubmitting = false;
      }
    },
  },
  claudeLogo,
  i18n: {
    genericError: __('Something went wrong. Please try again.'),
  },
};
</script>

<template>
  <div>
    <page-heading>
      <template #heading-wrapper>
        <div class="gl-flex gl-items-start gl-gap-4">
          <span
            class="gl-border gl-flex gl-h-10 gl-w-10 gl-shrink-0 gl-items-center gl-justify-center gl-rounded-lg gl-border-default gl-bg-subtle"
          >
            <img :src="$options.claudeLogo" :alt="''" class="gl-h-8 gl-w-8" />
          </span>
          <div class="gl-flex gl-min-w-0 gl-flex-col gl-gap-1">
            <h1 class="gl-heading-1 !gl-m-0" data-testid="page-heading">{{ heading }}</h1>
            <p class="gl-mb-0 gl-text-subtle">{{ s__('AiGovernance|Anthropic') }}</p>
            <p class="gl-mb-0 gl-text-subtle">
              {{
                s__(
                  'AiGovernance|See everything Claude does for your organization, even work that never touches GitLab, matched to GitLab activity in one complete trail of who did what and when.',
                )
              }}
            </p>
          </div>
        </div>
      </template>
    </page-heading>

    <gl-loading-icon v-if="isInitialLoading" size="md" />

    <gl-alert
      v-else-if="loadError"
      variant="danger"
      :dismissible="false"
      data-testid="anthropic-compliance-key-load-error"
    >
      {{ $options.i18n.genericError }}
    </gl-alert>

    <anthropic-compliance-key-form
      v-else
      :submit-text="submitText"
      :cancel-path="integrationsPath"
      :is-replacing="isReplacing"
      :is-submitting="isSubmitting"
      :error-message="errorMessage"
      @submit="submit"
    />
  </div>
</template>
