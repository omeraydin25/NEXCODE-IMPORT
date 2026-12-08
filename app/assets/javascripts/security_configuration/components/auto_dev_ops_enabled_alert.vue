<script>
import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';

export default {
  name: 'AutoDevOpsEnabledAlert',
  components: {
    GlAlert,
    GlLink,
    GlSprintf,
  },
  inject: ['autoDevopsHelpPagePath'],
  emits: ['dismiss'],
};
</script>

<template>
  <gl-alert variant="success" @dismiss="$emit('dismiss')">
    <gl-sprintf
      :message="
        s__('AutoDevopsAlert|Security testing tools enabled with %{linkStart}Auto DevOps%{linkEnd}')
      "
    >
      <template #link="{ content }">
        <gl-link :href="autoDevopsHelpPagePath">
          {{ content }}
        </gl-link>
      </template>
    </gl-sprintf>
  </gl-alert>
</template>
