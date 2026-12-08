<script>
import { GlAlert } from '@gitlab/ui';

export default {
  name: 'InvalidPoliciesBanner',
  components: {
    GlAlert,
  },
};
</script>

<template>
  <gl-alert
    variant="danger"
    :title="s__('SecurityOrchestration|Policies are invalid')"
    class="gl-mb-5"
    :dismissible="false"
  >
    <p>
      {{
        s__(
          'SecurityOrchestration|No policies in the security policy project will be enforced until the invalid policies are fixed.',
        )
      }}
    </p>
  </gl-alert>
</template>
