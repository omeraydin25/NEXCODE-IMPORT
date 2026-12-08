<script>
import { GlCard } from '@gitlab/ui';
import UsageStatistics from 'ee/usage_quotas/components/usage_statistics.vue';
import { DUO_IDENTIFIERS, DUO_TITLES } from 'ee/constants/duo';
import { codeSuggestionsLearnMoreLink } from 'ee/usage_quotas/code_suggestions/constants';

export default {
  name: 'CodeSuggestionsUsageStatisticsCard',
  helpLinks: {
    codeSuggestionsLearnMoreLink,
  },
  components: {
    GlCard,
    UsageStatistics,
  },
  props: {
    usageValue: {
      type: Number,
      required: true,
    },
    totalValue: {
      type: Number,
      required: true,
    },
    activeDuoTier: {
      type: String,
      required: true,
      validator: (val) => DUO_IDENTIFIERS.includes(val),
    },
  },
  computed: {
    percentage() {
      return Math.round((this.usageValue / this.totalValue) * 100);
    },
    progressBarVariant() {
      if (this.usageValue >= this.totalValue) return 'danger';
      if (this.percentage >= 75) return 'warning';
      return 'primary';
    },
    shouldShowUsageStatistics() {
      return Boolean(this.totalValue) && this.percentage >= 0;
    },
    duoTitle() {
      return DUO_TITLES[this.activeDuoTier];
    },
  },
};
</script>
<template>
  <gl-card v-if="shouldShowUsageStatistics">
    <usage-statistics
      :percentage="percentage"
      :total-value="`${totalValue}`"
      :usage-value="`${usageValue}`"
      :progress-bar-variant="progressBarVariant"
    >
      <template #description>
        <h2 class="gl-m-0 gl-text-lg" data-testid="code-suggestions-info">
          {{ sprintf(s__('CodeSuggestions|Seats used'), { title: duoTitle }) }}
        </h2>
      </template>
      <template #additional-info>
        <p class="gl-mb-0 gl-text-subtle" data-testid="code-suggestions-description">
          {{
            sprintf(
              s__(
                `CodeSuggestions|A user can be assigned a %{title} seat only once each billable month.`,
              ),
              { title: duoTitle },
            )
          }}
        </p>
      </template>
    </usage-statistics>
  </gl-card>
</template>
