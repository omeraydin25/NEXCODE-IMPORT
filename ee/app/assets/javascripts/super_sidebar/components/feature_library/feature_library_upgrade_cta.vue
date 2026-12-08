<script>
import HandRaiseLeadButton from 'ee/hand_raise_leads/hand_raise_lead/components/hand_raise_lead_button.vue';
import FeatureLibraryUpgradeCta from '~/super_sidebar/components/feature_library/feature_library_upgrade_cta.vue';

// On GitLab.com, talking to sales opens the hand raise lead modal. Every other CTA is CE's button.
export default {
  name: 'FeatureLibraryUpgradeCtaEE',
  components: { HandRaiseLeadButton, FeatureLibraryUpgradeCta },
  buttonAttributes: { variant: 'confirm' },
  props: {
    cta: {
      type: Object,
      required: true,
    },
  },
  emits: ['click'],
};
</script>

<template>
  <hand-raise-lead-button
    v-if="cta.hand_raise_lead"
    :button-text="cta.text"
    :button-attributes="$options.buttonAttributes"
    :glm-content="cta.hand_raise_lead.glm_content"
    :cta-tracking="cta.hand_raise_lead.cta_tracking"
    data-testid="feature-library-cta-hand-raise"
    @click="$emit('click', cta.type)"
  />
  <feature-library-upgrade-cta v-else :cta="cta" @click="$emit('click', $event)" />
</template>
