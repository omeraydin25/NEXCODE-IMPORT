<script>
import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';

export default {
  name: 'AutoDevOpsAlert',
  components: {
    GlSprintf,
    GlAlert,
    GlLink,
  },
  inject: ['autoDevopsHelpPagePath', 'autoDevopsPath'],
  emits: ['dismiss'],
  methods: {
    dismissMethod() {
      this.$emit('dismiss');
    },
  },
};
</script>

<template>
  <gl-alert
    variant="info"
    :primary-button-link="autoDevopsPath"
    :primary-button-text="s__('SecurityConfiguration|Enable Auto DevOps')"
    data-testid="autodevops-container"
    @dismiss="dismissMethod"
  >
    <gl-sprintf
      :message="
        s__(
          'SecurityConfiguration|Quickly enable all continuous testing and compliance tools by enabling %{linkStart}Auto DevOps%{linkEnd}',
        )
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
