<script>
import { GlAlert, GlLink, GlLoadingIcon, GlSprintf } from '@gitlab/ui';
import ConfigurationPageLayout from '../../components/configuration_page_layout.vue';
import apiFuzzingCiConfigurationQuery from '../graphql/api_fuzzing_ci_configuration.query.graphql';
import ConfigurationForm from './configuration_form.vue';

export default {
  name: 'ApiFuzzingApp',
  components: {
    GlAlert,
    GlLink,
    GlLoadingIcon,
    GlSprintf,
    ConfigurationForm,
    ConfigurationPageLayout,
  },
  inject: {
    fullPath: {
      from: 'fullPath',
    },
    apiFuzzingDocumentationPath: {
      from: 'apiFuzzingDocumentationPath',
    },
  },
  apollo: {
    apiFuzzingCiConfiguration: {
      query: apiFuzzingCiConfigurationQuery,
      variables() {
        return {
          fullPath: this.fullPath,
        };
      },
      update({ project: { apiFuzzingCiConfiguration } }) {
        return apiFuzzingCiConfiguration;
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      apiFuzzingCiConfiguration: undefined,
      hasError: false,
    };
  },
};
</script>

<template>
  <configuration-page-layout>
    <template #heading> {{ s__('APIFuzzing|API Fuzzing Configuration') }} </template>
    <template #description>
      <gl-sprintf
        :message="
          s__(
            `APIFuzzing|Customize your project's API fuzzing configuration options and copy the code snippet to your .gitlab-ci.yml file to apply any changes. Note that this tool does not reflect or update your .gitlab-ci.yml file automatically. For details of more advanced configuration options, see the %{docsLinkStart}GitLab API Fuzzing documentation%{docsLinkEnd}.`,
          )
        "
      >
        <template #docsLink="{ content }">
          <gl-link :href="apiFuzzingDocumentationPath" target="_blank">{{ content }}</gl-link>
        </template>
      </gl-sprintf>
    </template>

    <gl-loading-icon v-if="$apollo.loading" size="lg" />

    <gl-alert
      v-else-if="hasError || !apiFuzzingCiConfiguration"
      variant="danger"
      :dismissible="false"
    >
      {{ s__('APIFuzzing|Something went wrong while loading the API fuzzing configuration.') }}
    </gl-alert>

    <configuration-form v-else :api-fuzzing-ci-configuration="apiFuzzingCiConfiguration" />
  </configuration-page-layout>
</template>
