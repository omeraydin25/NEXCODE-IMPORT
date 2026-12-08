<script>
import ReportSection from '~/merge_requests/reports/components/report_section.vue';

export default {
  name: 'TerraformContent',
  components: {
    ReportSection,
  },
  inject: ['isTerraformLoading', 'statusMessage', 'reportSummary', 'statusIconName', 'sections'],
  computed: {
    summary() {
      return this.statusMessage ? { title: this.statusMessage } : this.reportSummary;
    },
  },
};
</script>

<template>
  <report-section
    :is-loading="isTerraformLoading"
    :loading-text="s__('Terraform|Loading Terraform reports…')"
    :summary="summary"
    :status-icon-name="statusIconName"
    :sections="sections"
  />
</template>
