<script>
import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';
import { JIRA_USER_REQUIREMENTS_DOC_LINK } from '~/jira_connect/subscriptions/constants';

export default {
  name: 'DotComAlert',
  components: {
    GlAlert,
    GlLink,
    GlSprintf,
  },
  JIRA_USER_REQUIREMENTS_DOC_LINK,
};
</script>

<template>
  <gl-alert
    variant="warning"
    :title="s__('JiraConnect|Are you a Jira administrator?')"
    :dismissible="false"
  >
    <div>
      <gl-sprintf
        :message="
          s__(
            'JiraConnect|To complete the setup, you must meet %{linkStart}certain user requirements%{linkEnd} in Jira.',
          )
        "
      >
        <template #link="{ content }">
          <gl-link :href="$options.JIRA_USER_REQUIREMENTS_DOC_LINK" target="_blank">
            {{ content }}
          </gl-link>
        </template>
      </gl-sprintf>
    </div>
  </gl-alert>
</template>
