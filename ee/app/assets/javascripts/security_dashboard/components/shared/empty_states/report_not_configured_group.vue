<script>
import { GlEmptyState } from '@gitlab/ui';
import { DOC_PATH_SECURITY_CONFIGURATION } from 'ee/security_dashboard/constants';

export default {
  name: 'ReportNotConfiguredGroup',
  components: {
    GlEmptyState,
  },
  inject: ['emptyStateSvgPath'],
  DOC_PATH_SECURITY_CONFIGURATION,
};
</script>

<template>
  <gl-empty-state
    :title="s__('SecurityReports|Monitor vulnerabilities in your group')"
    :svg-path="emptyStateSvgPath"
    :svg-height="150"
    :description="
      s__(
        'SecurityReports|Manage and track vulnerabilities identified in projects within your group. Vulnerabilities in projects are shown here when security testing is configured and a pipeline has been run on the default branch.',
      )
    "
    :secondary-button-text="__('Learn more')"
    :secondary-button-link="$options.DOC_PATH_SECURITY_CONFIGURATION"
    data-testid="report-not-configured-group"
  />
</template>
