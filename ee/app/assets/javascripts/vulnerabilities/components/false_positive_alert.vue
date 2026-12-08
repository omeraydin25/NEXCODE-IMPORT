<script>
import { GlAlert, GlSprintf, GlLink } from '@gitlab/ui';
import { DOC_PATH_VULNERABILITY_DETAILS } from 'ee/security_dashboard/constants';

export default {
  name: 'FalsePositiveAlert',
  components: {
    GlAlert,
    GlSprintf,
    GlLink,
  },
  inject: {
    canViewFalsePositive: {
      default: false,
    },
  },
  DOC_PATH_VULNERABILITY_DETAILS,
};
</script>

<template>
  <gl-alert
    v-if="canViewFalsePositive"
    :title="s__('Vulnerability|False positive detected')"
    :dismissible="false"
    variant="warning"
    data-testid="false-positive-alert"
  >
    <gl-sprintf
      :message="
        s__(
          'Vulnerability|The scanner determined this vulnerability to be a false positive. Verify the evaluation before changing its status. %{linkStart}Learn more about false positive detection.%{linkEnd}',
        )
      "
    >
      <template #link="{ content }">
        <gl-link :href="$options.DOC_PATH_VULNERABILITY_DETAILS" target="_blank">
          {{ content }}
        </gl-link>
      </template>
    </gl-sprintf>
  </gl-alert>
</template>
