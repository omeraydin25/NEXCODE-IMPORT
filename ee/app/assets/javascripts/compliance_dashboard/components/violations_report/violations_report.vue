<script>
import ComplianceViolationsReportV2 from './report_v2.vue';

export default {
  name: 'ComplianceViolationsReportContainer',
  components: {
    ComplianceViolationsReportV2,
  },
  props: {
    groupPath: {
      type: String,
      required: false,
      default: null,
    },
    projectPath: {
      type: String,
      required: false,
      default: null,
    },
  },
};
</script>

<template>
  <compliance-violations-report-v2 :group-path="groupPath" :project-path="projectPath" />
</template>
