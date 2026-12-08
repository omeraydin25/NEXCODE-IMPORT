<script>
import { GlEmptyState } from '@gitlab/ui';
import { DOC_PATH_SECURITY_CONFIGURATION } from 'ee/security_dashboard/constants';

export default {
  name: 'ReportNotConfiguredInstance',
  components: {
    GlEmptyState,
  },
  inject: ['emptyStateSvgPath', 'instanceDashboardSettingsPath'],
  DOC_PATH_SECURITY_CONFIGURATION,
};
</script>

<template>
  <gl-empty-state
    :title="s__('SecurityReports|Monitor vulnerabilities in all of your projects')"
    :svg-path="emptyStateSvgPath"
    :svg-height="150"
    :description="
      s__(
        'SecurityReports|Manage and track vulnerabilities identified in your selected projects. Vulnerabilities for selected projects are shown here when security testing is configured and a pipeline has been run on the default branch.',
      )
    "
    :primary-button-text="__('Add projects')"
    :primary-button-link="instanceDashboardSettingsPath"
    :secondary-button-text="__('Learn more')"
    :secondary-button-link="$options.DOC_PATH_SECURITY_CONFIGURATION"
    data-testid="report-not-configured-instance"
  />
</template>
