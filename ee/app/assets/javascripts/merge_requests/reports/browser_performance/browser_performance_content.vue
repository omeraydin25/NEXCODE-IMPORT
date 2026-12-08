<script>
import ReportSection from '~/merge_requests/reports/components/report_section.vue';

export default {
  name: 'BrowserPerformanceContent',
  components: {
    ReportSection,
  },
  inject: ['isBrowserPerformanceLoading', 'statusIconName', 'summary', 'sections'],
};
</script>

<template>
  <report-section
    :is-loading="isBrowserPerformanceLoading"
    :loading-text="s__('ciReport|Browser performance test metrics results are being parsed')"
    :summary="summary"
    :status-icon-name="statusIconName"
    :sections="sections"
  />
</template>
