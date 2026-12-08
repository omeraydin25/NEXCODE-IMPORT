<script>
import { GlAccordion, GlAccordionItem } from '@gitlab/ui';
import { DEFAULT_VARIABLES_OVERRIDE_STATE } from 'ee/security_orchestration/components/policy_editor/pipeline_execution/constants';
import ToggleList from 'ee/security_orchestration/components/scope/toggle_list.vue';
import { s__ } from '~/locale';

export default {
  name: 'VariablesOverrideList',
  components: {
    GlAccordion,
    GlAccordionItem,
    ToggleList,
  },
  props: {
    variablesOverride: {
      type: Object,
      required: false,
      default: () => DEFAULT_VARIABLES_OVERRIDE_STATE,
    },
  },
  computed: {
    isVariablesOverrideAllowed() {
      return this.variablesOverride.allowed;
    },
    exceptions() {
      return this.variablesOverride?.exceptions || [];
    },
    hasExceptions() {
      return this.exceptions.length > 0;
    },
    accordionTitle() {
      return this.isVariablesOverrideAllowed
        ? s__('SecurityOrchestration|Denylist details')
        : s__('SecurityOrchestration|Allowlist details');
    },
    header() {
      const allowMessage = this.hasExceptions
        ? s__(
            'SecurityOrchestration|Settings from outside of the policy can override variables when the policy runs, except the variables defined in the denylist.',
          )
        : s__(
            'SecurityOrchestration|Settings from outside of the policy can override variables when the policy runs.',
          );
      const deniedMessage = this.hasExceptions
        ? s__(
            'SecurityOrchestration|Settings from outside of the policy cannot override variables when the policy runs, except for the variables defined in the allowlist.',
          )
        : s__(
            'SecurityOrchestration|Settings from outside of the policy cannot override variables when the policy runs.',
          );

      return this.isVariablesOverrideAllowed ? allowMessage : deniedMessage;
    },
  },
};
</script>

<template>
  <div>
    <p class="gl-mb-2" data-testid="status-header">{{ header }}</p>

    <gl-accordion v-if="hasExceptions" :header-level="3">
      <gl-accordion-item :title="accordionTitle" visible>
        <toggle-list bullet-style :items="exceptions" />
      </gl-accordion-item>
    </gl-accordion>
  </div>
</template>
