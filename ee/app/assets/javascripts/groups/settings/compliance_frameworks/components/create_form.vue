<script>
import * as Sentry from '~/sentry/sentry_browser_wrapper';

import { s__ } from '~/locale';

import getComplianceFrameworkQuery from 'ee/graphql_shared/queries/get_compliance_framework.query.graphql';
import { SAVE_ERROR } from '../constants';
import createComplianceFrameworkMutation from '../graphql/queries/create_compliance_framework.mutation.graphql';
import { getSubmissionParams, initialiseFormData } from '../utils';
import FormStatus from './form_status.vue';
import SharedForm from './shared_form.vue';

export default {
  name: 'CreateForm',
  components: {
    FormStatus,
    SharedForm,
  },
  inject: ['groupPath', 'pipelineConfigurationFullPathEnabled'],
  emits: ['cancel', 'success'],
  data() {
    return {
      errorMessage: '',
      formData: initialiseFormData(),
      saving: false,
    };
  },
  computed: {
    isLoading() {
      return this.$apollo.loading || this.saving;
    },
  },
  methods: {
    setError(error, userFriendlyText) {
      this.saving = false;
      this.errorMessage = userFriendlyText;
      Sentry.captureException(error);
    },
    onCancel() {
      this.$emit('cancel');
    },
    async onSubmit() {
      this.saving = true;
      this.errorMessage = '';
      try {
        const params = getSubmissionParams(
          this.formData,
          this.pipelineConfigurationFullPathEnabled,
        );

        const { data } = await this.$apollo.mutate({
          mutation: createComplianceFrameworkMutation,
          variables: {
            input: {
              namespacePath: this.groupPath,
              params,
            },
          },
          awaitRefetchQueries: true,
          refetchQueries: [
            {
              query: getComplianceFrameworkQuery,
              variables: {
                fullPath: this.groupPath,
              },
            },
          ],
        });

        const [error] = data?.createComplianceFramework?.errors || [];

        if (error) {
          this.setError(new Error(error), error);
        } else {
          this.$emit('success', {
            message: s__('ComplianceFrameworks|Compliance framework created'),
            framework: data.createComplianceFramework.framework,
          });
        }
      } catch (e) {
        this.setError(e, SAVE_ERROR);
      }
    },
  },
};
</script>
<template>
  <form-status :loading="isLoading" :error="errorMessage">
    <shared-form
      :name="formData.name"
      :description="formData.description"
      :color="formData.color"
      :submit-button-text="s__('ComplianceFrameworks|Add framework')"
      @update:name="formData.name = $event"
      @update:description="formData.description = $event"
      @update:color="formData.color = $event"
      @cancel="onCancel"
      @submit="onSubmit"
    />
  </form-status>
</template>
