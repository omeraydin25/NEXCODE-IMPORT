<script>
import { GlEmptyState, GlBadge } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { PROMO_URL } from '~/constants';

export default {
  name: 'StandardsAdherenceUpsell',
  components: {
    GlEmptyState,
    GlBadge,
  },
  props: {
    upgradePath: {
      type: String,
      required: true,
    },
  },
  documentationPath: helpPagePath('user/compliance/compliance_center/compliance_status_report.md'),
  pricingUrl: `${PROMO_URL}/pricing/`,
};
</script>

<template>
  <gl-empty-state
    :description="
      s__(
        'ComplianceReport|Track requirement status across your projects with the compliance status report, available with GitLab Ultimate.',
      )
    "
    :primary-button-link="upgradePath"
    :primary-button-text="s__('ComplianceReport|Upgrade your plan')"
    :secondary-button-link="$options.documentationPath"
    :secondary-button-text="__('Learn more')"
  >
    <template #title>
      <h1 class="gl-mb-0 gl-mt-0 gl-text-size-h-display">
        {{ s__('ComplianceReport|The compliance status report requires GitLab Ultimate') }}
        <gl-badge
          variant="tier"
          icon="license"
          :href="$options.pricingUrl"
          target="_blank"
          rel="noopener noreferrer"
        >
          {{ __('Ultimate') }}
        </gl-badge>
      </h1>
    </template>
  </gl-empty-state>
</template>
