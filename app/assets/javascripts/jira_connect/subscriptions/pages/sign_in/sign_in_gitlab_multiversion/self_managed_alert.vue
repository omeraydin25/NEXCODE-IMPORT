<script>
import { GlAlert } from '@gitlab/ui';

export default {
  name: 'SelfManagedAlert',
  components: {
    GlAlert,
  },
};
</script>

<template>
  <gl-alert
    variant="warning"
    :title="s__('JiraConnect|Are you a GitLab administrator?')"
    :dismissible="false"
  >
    {{
      s__(
        "JiraConnect|Setting up this integration is only possible if you're a GitLab administrator.",
      )
    }}
  </gl-alert>
</template>
