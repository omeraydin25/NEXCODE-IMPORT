<script>
import { GlEmptyState, GlButton } from '@gitlab/ui';
import { DOC_PATH_SECURITY_CONFIGURATION } from 'ee/security_dashboard/constants';

export default {
  name: 'ReportNotConfiguredProject',
  components: {
    GlEmptyState,
    GlButton,
  },
  inject: [
    'emptyStateSvgPath',
    'securityConfigurationPath',
    'newVulnerabilityPath',
    'canAdminVulnerability',
  ],
  computed: {
    shouldShowNewVulnerabilityButton() {
      return Boolean(this.newVulnerabilityPath) && this.canAdminVulnerability;
    },
  },
  DOC_PATH_SECURITY_CONFIGURATION,
};
</script>

<template>
  <div data-testid="report-not-configured-project">
    <div v-if="shouldShowNewVulnerabilityButton" class="gl-my-4 gl-text-right">
      <gl-button :href="newVulnerabilityPath" class="gl-ml-auto" icon="plus">
        {{ s__('SecurityReports|Submit vulnerability') }}
      </gl-button>
    </div>
    <gl-empty-state
      :title="s__('SecurityReports|Monitor vulnerabilities in your project')"
      :svg-path="emptyStateSvgPath"
      :svg-height="150"
      :description="
        s__(
          'SecurityReports|Manage and track vulnerabilities identified in your project. Vulnerabilities are shown here when security testing is configured and a pipeline has been run on the default branch.',
        )
      "
      :primary-button-text="s__('SecurityReports|Configure security testing')"
      :primary-button-link="securityConfigurationPath"
      :secondary-button-text="__('Learn more')"
      :secondary-button-link="$options.DOC_PATH_SECURITY_CONFIGURATION"
    />
  </div>
</template>
