<script>
import { GlFormFields, GlButton, GlForm, GlCard } from '@gitlab/ui';
import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { s__ } from '~/locale';
import { createAlert } from '~/alert';
import OrganizationUrlField from '~/organizations/shared/components/organization_url_field.vue';
import { FORM_FIELD_PATH, FORM_FIELD_PATH_VALIDATORS } from '~/organizations/shared/constants';
import FormErrorsAlert from '~/organizations/shared/components/errors_alert.vue';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { TYPE_ORGANIZATION } from '~/graphql_shared/constants';
import { generalOrganizationAdminSettingsPath } from '~/lib/utils/path_helpers/organization_admin';
import organizationUpdateMutation from '../graphql/mutations/organization_update.mutation.graphql';

export default {
  name: 'OrganizationSettings',
  components: { OrganizationUrlField, GlFormFields, GlButton, GlForm, GlCard, FormErrorsAlert },
  inject: ['organization'],
  formId: 'change-organization-url-form',
  fields: {
    [FORM_FIELD_PATH]: {
      label: s__('Organization|Organization URL'),
      validators: FORM_FIELD_PATH_VALIDATORS,
      groupAttrs: {
        class: 'gl-w-full',
        labelSrOnly: true,
      },
    },
  },
  data() {
    return {
      formValues: {
        path: this.organization.path,
      },
      loading: false,
      errors: [],
    };
  },
  methods: {
    async onSubmit() {
      this.errors = [];
      this.loading = true;
      try {
        const {
          data: {
            organizationUpdate: { errors, organization },
          },
        } = await this.$apollo.mutate({
          mutation: organizationUpdateMutation,
          variables: {
            input: {
              id: convertToGraphQLId(TYPE_ORGANIZATION, this.organization.id),
              path: this.formValues.path,
            },
          },
        });

        if (errors.length) {
          this.errors = errors;

          return;
        }

        visitUrlWithAlerts(generalOrganizationAdminSettingsPath(organization.path), [
          {
            id: 'organization-url-successfully-changed',
            message: s__('Organization|Organization URL successfully changed.'),
            variant: 'info',
          },
        ]);
      } catch (error) {
        createAlert({
          message: s__(
            'Organization|An error occurred changing your organization URL. Please try again.',
          ),
          error,
          captureError: true,
        });
        this.loading = false;
      }
    },
  },
};
</script>

<template>
  <div>
    <form-errors-alert v-model="errors" />
    <gl-card class="gl-mt-0">
      <template #header>
        <div class="gl-flex gl-grow">
          <h4 class="gl-m-0 gl-text-base gl-leading-24">
            {{ s__('Organization|Change organization URL') }}
          </h4>
        </div>
      </template>
      <gl-form :id="$options.formId">
        <gl-form-fields
          v-model="formValues"
          :form-id="$options.formId"
          :fields="$options.fields"
          @submit="onSubmit"
        >
          <template #input(path)="{ id, value, validation, input, blur }">
            <organization-url-field
              :id="id"
              :value="value"
              :validation="validation"
              @input="input"
              @blur="blur"
            />
          </template>
        </gl-form-fields>
        <div class="gl-flex gl-gap-3">
          <gl-button type="submit" variant="danger" class="js-no-auto-disable" :loading="loading">{{
            s__('Organization|Change organization URL')
          }}</gl-button>
        </div>
      </gl-form>
    </gl-card>
  </div>
</template>
