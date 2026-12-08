<script>
import { GlAlert, GlSprintf } from '@gitlab/ui';

export default {
  name: 'MergeRequestsDisabledAlert',
  components: {
    GlAlert,
    GlSprintf,
  },
};
</script>

<template>
  <gl-alert variant="warning" :dismissible="false">
    <strong>{{ s__('SecurityConfiguration|Merge requests are disabled') }}</strong>
    <p class="gl-mb-0 gl-mt-3">
      {{
        s__(
          'SecurityConfiguration|Security configuration uses merge requests to change the `.gitlab-ci.yml` file. Enable merge requests for this project if you are a maintainer, or ask a maintainer to do this for you.',
        )
      }}
    </p>
    <p class="gl-mb-0 gl-mt-3">
      <gl-sprintf
        :message="
          s__(
            'SecurityConfiguration|Enable merge requests in Project Settings %{gt} General %{gt} Visibility, project features, permissions.',
          )
        "
      >
        <template #gt>&gt;</template>
      </gl-sprintf>
    </p>
  </gl-alert>
</template>
