<script>
import { GlAlert, GlExperimentBadge } from '@gitlab/ui';
import EdgeCasesSection from 'ee/security_orchestration/components/policy_editor/scan_result/advanced_settings/edge_cases_section.vue';
import FallbackSection from 'ee/security_orchestration/components/policy_editor/scan_result/advanced_settings/fallback_section.vue';
import { CLOSED } from './constants';

export default {
  name: 'FallbackAndEdgeCasesSection',
  components: {
    EdgeCasesSection,
    FallbackSection,
    GlAlert,
    GlExperimentBadge,
  },
  props: {
    hasError: {
      type: Boolean,
      required: false,
      default: false,
    },
    policy: {
      type: Object,
      required: false,
      default: () => {},
    },
  },
  emits: ['changed'],
  computed: {
    fallbackBehaviorSetting() {
      return this.policy.fallback_behavior?.fail || CLOSED;
    },
  },
  methods: {
    updateProperty(key, value) {
      this.$emit('changed', key, value);
    },
  },
  POPOVER_TARGET_SELECTOR: 'fallback-popover',
};
</script>

<template>
  <div class="gl-mt-7">
    <h4>{{ s__('ScanResultPolicy|Fallback behavior and edge case settings') }}</h4>

    <h5>{{ s__('ScanResultPolicy|Fallback behavior') }}</h5>

    <gl-alert v-if="hasError" variant="danger" :dismissible="false" class="gl-mb-5">
      {{ s__('ScanResultPolicy|Invalid fallback value detected. Please update your selection.') }}
    </gl-alert>

    <fallback-section :property="fallbackBehaviorSetting" @changed="updateProperty" />

    <h5>
      {{ s__('ScanResultPolicy|Edge case settings') }}
      <gl-experiment-badge class="gl-ml-2" />
    </h5>
    <edge-cases-section :policy-tuning="policy.policy_tuning" @changed="updateProperty" />
  </div>
</template>
