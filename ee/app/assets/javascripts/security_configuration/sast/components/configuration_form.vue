<script>
import { GlAlert, GlButton } from '@gitlab/ui';
import { cloneDeep } from 'lodash-es';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import DynamicFields from 'ee/security_configuration/components/dynamic_fields.vue';
import { visitUrl } from '~/lib/utils/url_utility';
import configureSastMutation from '~/security_configuration/graphql/configure_sast.mutation.graphql';
import { toSastCiConfigurationEntityInput } from './utils';

export default {
  name: 'ConfigurationForm',
  components: {
    DynamicFields,
    GlAlert,
    GlButton,
  },
  inject: {
    securityConfigurationPath: {
      from: 'securityConfigurationPath',
      default: '',
    },
    projectPath: {
      from: 'projectPath',
      default: '',
    },
  },
  props: {
    // A SastCiConfiguration GraphQL object
    sastCiConfiguration: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      globalConfiguration: cloneDeep(this.sastCiConfiguration.global.nodes),
      pipelineConfiguration: cloneDeep(this.sastCiConfiguration.pipeline.nodes),
      hasSubmissionError: false,
      isSubmitting: false,
    };
  },
  methods: {
    onSubmit() {
      this.isSubmitting = true;
      this.hasSubmissionError = false;

      return this.$apollo
        .mutate({
          mutation: configureSastMutation,
          variables: {
            input: {
              projectPath: this.projectPath,
              configuration: this.getMutationConfiguration(),
            },
          },
        })
        .then(({ data }) => {
          const { errors, successPath } = data.configureSast;

          if (errors.length > 0 || !successPath) {
            // eslint-disable-next-line @gitlab/require-i18n-strings
            throw new Error('SAST merge request creation mutation failed');
          }

          visitUrl(successPath);
        })
        .catch((error) => {
          this.isSubmitting = false;
          this.hasSubmissionError = true;
          Sentry.captureException(error);
        });
    },
    getMutationConfiguration() {
      return {
        global: this.globalConfiguration.map(toSastCiConfigurationEntityInput),
        pipeline: this.pipelineConfiguration.map(toSastCiConfigurationEntityInput),
      };
    },
  },
};
</script>

<template>
  <form @submit.prevent="onSubmit">
    <dynamic-fields v-model="globalConfiguration" class="gl-m-0" />
    <dynamic-fields v-model="pipelineConfiguration" class="gl-m-0" />
    <hr class="gl-mt-3" />
    <gl-alert
      v-if="hasSubmissionError"
      data-testid="analyzers-error-alert"
      class="gl-mb-5"
      variant="danger"
      :dismissible="false"
      >{{
        s__('SecurityConfiguration|An error occurred while creating the merge request.')
      }}</gl-alert
    >

    <div class="gl-flex">
      <gl-button
        ref="submitButton"
        class="js-no-auto-disable gl-mr-3"
        :loading="isSubmitting"
        type="submit"
        variant="confirm"
        category="primary"
        data-testid="submit-button"
        >{{ s__('SecurityConfiguration|Create merge request') }}</gl-button
      >

      <gl-button ref="cancelButton" :href="securityConfigurationPath">{{ __('Cancel') }}</gl-button>
    </div>
  </form>
</template>
