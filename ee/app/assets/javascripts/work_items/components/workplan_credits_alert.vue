<script>
import { GlAlert, GlButton } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { s__ } from '~/locale';
import { getWorkplanBillingConfig, WORKPLAN_CREDITS_PROBLEM } from 'ee/work_items/utils';

export default {
  name: 'WorkplanCreditsAlert',
  components: { GlAlert, GlButton },
  props: {
    problem: {
      type: String,
      required: true,
      validator: (value) => Object.values(WORKPLAN_CREDITS_PROBLEM).includes(value),
    },
  },
  data() {
    return { billing: getWorkplanBillingConfig() };
  },
  computed: {
    isBillingForbidden() {
      return this.problem === WORKPLAN_CREDITS_PROBLEM.BILLING_FORBIDDEN;
    },
    title() {
      if (this.isBillingForbidden) return s__('AgentPlan|Usage billing not available');
      return this.billing.isTrial || this.billing.isFreeAddonCreditsUser
        ? s__('AgentPlan|No credits remaining')
        : s__('AgentPlan|No credits remain for this billing period');
    },
    description() {
      if (this.isBillingForbidden) {
        return s__(
          'AgentPlan|Usage billing is not available for this account. To continue using GitLab Duo Agent Platform, contact your administrator.',
        );
      }
      return this.billing.isTrial
        ? s__(
            'AgentPlan|To continue collaborating with GitLab Duo Agent Platform, purchase credits.',
          )
        : s__(
            'AgentPlan|To continue collaborating with GitLab Duo Agent Platform, purchase more credits.',
          );
    },
    showPurchaseCredits() {
      return (
        !this.isBillingForbidden &&
        this.billing.canBuyAddon &&
        Boolean(this.billing.purchaseCreditsPath)
      );
    },
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- called via $refs by work_item_detail.vue
    focus() {
      this.$refs.alert.focus();
    },
  },
  learnMorePath: helpPagePath('user/duo_agent_platform/_index'),
};
</script>

<template>
  <gl-alert
    ref="alert"
    variant="warning"
    :dismissible="false"
    :title="title"
    data-testid="workplan-credits-alert"
  >
    <p class="gl-mb-0">{{ description }}</p>
    <template #actions>
      <div class="gl-flex gl-gap-2">
        <gl-button
          :href="$options.learnMorePath"
          target="_blank"
          size="small"
          data-testid="workplan-credits-learn-more"
        >
          {{ s__('AgentPlan|Learn more') }}
        </gl-button>
        <gl-button
          v-if="showPurchaseCredits"
          :href="billing.purchaseCreditsPath"
          variant="confirm"
          size="small"
          data-testid="workplan-purchase-credits"
        >
          {{
            billing.isTrial
              ? s__('AgentPlan|Purchase credits')
              : s__('AgentPlan|Purchase more credits')
          }}
        </gl-button>
      </div>
    </template>
  </gl-alert>
</template>
