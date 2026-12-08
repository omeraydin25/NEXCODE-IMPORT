<script>
import { refreshCurrentPageWithAlerts, visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { artifactRegistryRepositoriesOrganizationPath } from 'ee/lib/utils/path_helpers/organizations';
import { s__, sprintf } from '~/locale';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import SetupForm from './setup_form.vue';

const ACTIVATED_ALERT_ID = 'artifact-registry-activated';
const ALREADY_ACTIVATED_ALERT_ID = 'artifact-registry-already-activated';

export default {
  name: 'ArtifactRegistrySetupApp',
  components: {
    PageHeading,
    SetupForm,
  },
  inject: ['organizationPath'],
  methods: {
    onSuccess({ slug }) {
      visitUrlWithAlerts(
        artifactRegistryRepositoriesOrganizationPath(this.organizationPath, slug),
        [
          {
            id: ACTIVATED_ALERT_ID,
            title: s__('ArtifactRegistry|Artifact Central set up successfully'),
            message: s__(
              'ArtifactRegistry|Create your first repository to start publishing and pulling artifacts.',
            ),
            variant: 'success',
            dismissible: true,
          },
        ],
      );
    },
    // Reloads the landing route rather than picking a destination: the server answers by registry state.
    onConflict({ slug }) {
      refreshCurrentPageWithAlerts([
        {
          id: ALREADY_ACTIVATED_ALERT_ID,
          title: s__('ArtifactRegistry|Artifact Central is already enabled'),
          message: sprintf(
            s__(
              'ArtifactRegistry|Your organization is using the handle %{handle}. The handle you entered was not claimed.',
            ),
            { handle: slug },
          ),
          variant: 'info',
          dismissible: true,
        },
      ]);
    },
  },
};
</script>

<template>
  <div data-testid="artifact-registry-setup">
    <page-heading :heading="s__('ArtifactRegistry|Set up Artifact Central')">
      <template #description>{{
        s__(
          'ArtifactRegistry|A unified registry for artifacts across all projects and groups in your organization. To get started, choose a registry handle.',
        )
      }}</template>
    </page-heading>

    <setup-form @success="onSuccess" @conflict="onConflict" />
  </div>
</template>
