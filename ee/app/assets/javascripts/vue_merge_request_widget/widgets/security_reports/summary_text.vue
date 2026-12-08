<script>
import { GlSprintf } from '@gitlab/ui';
import { i18n } from './i18n';

export const MAX_NEW_VULNERABILITIES = 25;

export default {
  name: 'SummaryText',
  components: {
    GlSprintf,
  },
  i18n,
  props: {
    scanner: {
      type: String,
      required: false,
      default: undefined,
    },
    totalNewVulnerabilities: {
      type: Number,
      required: true,
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    error: {
      type: Boolean,
      required: false,
      default: false,
    },
    showAtLeastHint: {
      type: Boolean,
      required: false,
      default: false,
    },
    // There was no base pipeline to compare with, so the findings are not necessarily new.
    sourceBranchOnly: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    newVulnerabilitiesMessage() {
      const messages = this.sourceBranchOnly
        ? {
            count: i18n.vulnerabilitiesForSourceBranchOnly,
            atLeast: i18n.vulnerabilitiesForSourceBranchOnlyAtLeast,
          }
        : { count: i18n.newVulnerabilities, atLeast: i18n.newVulnerabilitiesAtLeast };

      if (this.showAtLeastHint && this.totalNewVulnerabilities >= MAX_NEW_VULNERABILITIES) {
        return messages.atLeast;
      }

      return messages.count;
    },
  },
};
</script>

<template>
  <div>
    <span v-if="isLoading">{{ $options.i18n.loading }}</span>
    <gl-sprintf v-else-if="error" :message="$options.i18n.loadingError">
      <template #scanner>{{ scanner }}</template>
    </gl-sprintf>
    <gl-sprintf v-else-if="!totalNewVulnerabilities" :message="$options.i18n.noNewVulnerabilities">
      <template #scanner>{{ scanner || $options.i18n.securityScanning }}</template>
    </gl-sprintf>
    <gl-sprintf v-else :message="newVulnerabilitiesMessage">
      <template #scanner>{{ scanner || $options.i18n.securityScanning }}</template>
      <template #atleast="{ content }"
        ><strong>{{ content }}</strong></template
      >
      <template #number
        ><strong>{{ totalNewVulnerabilities }}</strong></template
      >
      <template #vulnStr>{{
        n__('vulnerability', 'vulnerabilities', totalNewVulnerabilities)
      }}</template>
    </gl-sprintf>
  </div>
</template>
