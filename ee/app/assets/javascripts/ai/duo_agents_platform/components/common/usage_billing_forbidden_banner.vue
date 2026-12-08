<script>
import { GlAlert } from '@gitlab/ui';

export default {
  name: 'UsageBillingForbiddenBanner',
  components: {
    GlAlert,
  },
};
</script>
<template>
  <gl-alert variant="danger" :dismissible="false" class="gl-rounded-none">
    {{
      s__(
        'DuoAgentPlatform|Usage billing is not available for this account. To continue using GitLab Duo Agent Platform, contact your administrator.',
      )
    }}
  </gl-alert>
</template>
