<script>
import { GlSprintf, GlLink } from '@gitlab/ui';
import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { s__ } from '~/locale';
import { createAlert } from '~/alert';
import { helpPagePath } from '~/helpers/help_page_helper';
import FormErrorsAlert from '~/organizations/shared/components/errors_alert.vue';
import { VISIBILITY_LEVELS_INTEGER_TO_STRING } from '~/visibility_level/constants';
import organizationCreateMutation from '../graphql/mutations/organization_create.mutation.graphql';
import NewEditForm from '../../shared/components/new_edit_form.vue';
import {
  FORM_FIELD_NAME,
  FORM_FIELD_PATH,
  FORM_FIELD_DESCRIPTION,
  FORM_FIELD_AVATAR,
  FORM_FIELD_VISIBILITY_LEVEL,
} from '../../shared/constants';

export default {
  name: 'OrganizationNewApp',
  components: { NewEditForm, GlSprintf, GlLink, FormErrorsAlert },
  data() {
    return {
      loading: false,
      errors: [],
    };
  },
  computed: {
    organizationsHelpPagePath() {
      return helpPagePath('user/organization/_index');
    },
  },
  methods: {
    async onSubmit(formValues) {
      this.loading = true;
      try {
        const {
          data: {
            organizationCreate: { organization, errors },
          },
        } = await this.$apollo.mutate({
          mutation: organizationCreateMutation,
          variables: {
            input: {
              name: formValues[FORM_FIELD_NAME],
              path: formValues[FORM_FIELD_PATH],
              description: formValues[FORM_FIELD_DESCRIPTION],
              avatar: formValues[FORM_FIELD_AVATAR],
              visibility:
                VISIBILITY_LEVELS_INTEGER_TO_STRING[formValues[FORM_FIELD_VISIBILITY_LEVEL]],
            },
          },
          context: {
            hasUpload: formValues[FORM_FIELD_AVATAR] instanceof File,
          },
        });

        if (errors.length) {
          this.errors = errors;

          return;
        }

        visitUrlWithAlerts(organization.webPath, [
          {
            id: 'organization-successfully-created',
            title: s__('Organization|Organization successfully created.'),
            message: s__('Organization|You can now start using your new organization.'),
            variant: 'success',
          },
        ]);
      } catch (error) {
        createAlert({
          message: s__(
            'Organization|An error occurred creating an organization. Please try again.',
          ),
          error,
          captureError: true,
        });
      } finally {
        this.loading = false;
      }
    },
  },
};
</script>

<template>
  <div class="gl-py-6">
    <h1 class="gl-mt-0 gl-text-size-h-display">{{ s__('Organization|New organization') }}</h1>
    <p>
      <gl-sprintf
        :message="
          s__(
            'Organization|%{linkStart}Organizations%{linkEnd} are a top-level container to hold your groups and projects.',
          )
        "
      >
        <template #link="{ content }"
          ><gl-link :href="organizationsHelpPagePath">{{ content }}</gl-link></template
        >
      </gl-sprintf>
    </p>
    <form-errors-alert v-model="errors" :scroll-on-error="true" />
    <new-edit-form :loading="loading" @submit="onSubmit" />
  </div>
</template>
