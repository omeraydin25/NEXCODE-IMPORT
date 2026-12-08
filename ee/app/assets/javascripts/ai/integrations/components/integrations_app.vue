<script>
import PageHeading from '~/vue_shared/components/page_heading.vue';
import AnthropicComplianceCard from './anthropic_compliance_card.vue';

export default {
  name: 'AiIntegrationsApp',
  components: {
    AnthropicComplianceCard,
    PageHeading,
  },
  props: {
    groupFullPath: {
      type: String,
      required: true,
    },
    auditEventsPath: {
      type: String,
      required: false,
      default: '',
    },
    keyPagePath: {
      type: String,
      required: true,
    },
    canManage: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
};
</script>

<template>
  <div>
    <page-heading :heading="s__('AiGovernance|Integrations')" />

    <div class="gl-grid gl-grid-cols-1 gl-gap-4 @lg/panel:gl-grid-cols-2">
      <anthropic-compliance-card
        :group-full-path="groupFullPath"
        :audit-events-path="auditEventsPath"
        :key-page-path="keyPagePath"
        :can-manage="canManage"
      />
    </div>
  </div>
</template>
