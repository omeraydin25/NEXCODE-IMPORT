<script>
import ReportSection from '~/merge_requests/reports/components/report_section.vue';

export default {
  name: 'LoadPerformanceContent',
  components: {
    ReportSection,
  },
  inject: ['isLoadPerformanceLoading', 'statusIconName', 'summary', 'sections'],
};
</script>

<template>
  <report-section
    :is-loading="isLoadPerformanceLoading"
    :loading-text="s__('ciReport|Load performance test metrics results are being parsed')"
    :summary="summary"
    :status-icon-name="statusIconName"
    :sections="sections"
  />
</template>
