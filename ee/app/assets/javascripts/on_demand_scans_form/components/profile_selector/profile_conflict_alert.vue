<script>
import { GlAlert, GlSprintf, GlLink } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';

export default {
  name: 'ProfileConflictAlert',
  components: {
    GlAlert,
    GlSprintf,
    GlLink,
  },
  dastSiteValidationDocsPath: helpPagePath('user/application_security/dast/profiles', {
    anchor: 'site-profile-validation',
  }),
};
</script>

<template>
  <gl-alert
    :title="s__('DastProfiles|You cannot run an active scan against an unvalidated site.')"
    :dismissible="false"
    variant="danger"
  >
    <gl-sprintf
      :message="
        s__(
          'DastProfiles|You can either choose a passive scan or validate the target site from the site profile management page. %{docsLinkStart}Learn more about site validation.%{docsLinkEnd}',
        )
      "
    >
      <template #docsLink="{ content }">
        <gl-link :href="$options.dastSiteValidationDocsPath" target="_blank">{{ content }}</gl-link>
      </template>
    </gl-sprintf>
  </gl-alert>
</template>
