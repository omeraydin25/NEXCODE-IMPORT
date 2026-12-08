<script>
import { GlSingleStat } from '@gitlab/ui/src/charts';
import { GlCard, GlIcon, GlButton, GlTableLite, GlTooltipDirective, GlLink } from '@gitlab/ui';
import { sum } from 'lodash-es';
import { __, n__, s__, formatNumber, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import NameCell from 'ee/security_inventory/components/name_cell.vue';
import { isSubGroup } from 'ee/security_inventory/utils';
import groupTriageAndRemediationCreditEstimateQuery from 'ee/security_configuration/graphql/scan_profiles/group_triage_and_remediation_credit_estimate.query.graphql';
import { buildTriageTriggers } from 'ee/security_configuration/components/scan_profiles/utils';
import { APPROACH_ADVANCED, ATTACH_MODE_FILL_PROFILE_GAPS, ATTACH_MODE_REPLACE } from './constants';
import ScannersCard from './scanners_card.vue';

export default {
  name: 'EnableScannersReview',
  components: {
    GlSingleStat,
    GlCard,
    GlIcon,
    GlButton,
    GlTableLite,
    GlLink,
    NameCell,
    ScannersCard,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  inject: ['groupFullPath', 'wizard'],
  props: {
    profilesCard: {
      type: Object,
      required: false,
      default: () => ScannersCard,
    },
    showCreditEstimate: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      creditEstimate: null,
    };
  },
  apollo: {
    creditEstimate: {
      query: groupTriageAndRemediationCreditEstimateQuery,
      variables() {
        const profile = this.wizard.selectedProfiles[0];
        return {
          fullPath: this.groupFullPath,
          projectIds: this.wizard.areAllItemsSelected
            ? null
            : this.wizard.selectedItems.map(({ id }) => id),
          triggers: buildTriageTriggers(profile?.triggers, profile?.triggerSettings),
        };
      },
      skip() {
        return !this.showCreditEstimate || !this.isSelectionEstimable;
      },
      update(data) {
        return data?.group?.triageAndRemediationCreditEstimate ?? null;
      },
      error(error) {
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isSelectionEstimable() {
      if (
        this.wizard.hasModeStep &&
        [ATTACH_MODE_FILL_PROFILE_GAPS, ATTACH_MODE_REPLACE].includes(this.wizard.attachMode)
      ) {
        return false;
      }
      return (
        this.wizard.areAllItemsSelected ||
        !this.wizard.selectedItems.some((item) => isSubGroup(item))
      );
    },
    creditEstimateTotal() {
      const ratedCredits = (this.creditEstimate?.triggers ?? [])
        .map(({ credits }) => credits)
        .filter((credits) => credits !== null);
      return ratedCredits.length ? sum(ratedCredits) : null;
    },
    creditEstimateValue() {
      return sprintf(
        n__(
          'SecurityConfiguration|~%{credits} credit per month',
          'SecurityConfiguration|~%{credits} credits per month',
          this.creditEstimateTotal,
        ),
        { credits: formatNumber(this.creditEstimateTotal) },
      );
    },
    attachModeOption() {
      if (!this.wizard.hasModeStep) return null;
      return this.wizard.attachModeOptions.find(({ value }) => value === this.wizard.attachMode);
    },
    attachModeProjectCount() {
      const counts = this.wizard.attachModeProjectCounts?.[this.attachModeOption.value];
      if (!Array.isArray(counts)) return counts == null ? counts : formatNumber(counts);

      const known = counts.filter(({ count }) => count != null);
      if (!known.length) return null;

      const largest = formatNumber(Math.max(...known.map(({ count }) => count)));
      return known.some(({ isEstimate }) => isEstimate)
        ? sprintf(s__('SecurityConfiguration|Up to %{count}'), { count: largest })
        : largest;
    },
    itemsImpacted() {
      if (this.attachModeOption) {
        return this.attachModeProjectCount ?? this.attachModeOption.label;
      }
      return this.wizard.areAllItemsSelected ? __('All') : `${this.wizard.selectedItems.length}`;
    },
  },
  APPROACH_ADVANCED,
  projectFields: [
    { key: 'name', label: __('Item'), thClass: 'gl-w-1/2' },
    { key: 'group', label: __('Group'), thClass: 'gl-w-1/2' },
  ],
};
</script>
<template>
  <div>
    <div
      class="gl-my-5 gl-grid gl-gap-5"
      :class="creditEstimateTotal === null ? 'gl-grid-cols-2' : 'gl-grid-cols-3'"
      data-testid="summary-stats"
    >
      <gl-card>
        <template #header>
          <strong>{{ s__('SecurityConfiguration|Items impacted') }}</strong>
        </template>
        <gl-single-stat title="" data-testid="items-impacted-stat" :value="itemsImpacted" />
      </gl-card>
      <gl-card>
        <template #header>
          <strong>{{ s__('SecurityConfiguration|Scanners configured') }}</strong>
        </template>
        <gl-single-stat
          title=""
          data-testid="scanners-configured-stat"
          :value="wizard.selectedProfiles.length"
        />
      </gl-card>
      <gl-card v-if="creditEstimateTotal !== null" data-testid="credit-estimate">
        <template #header>
          <strong>{{ s__('SecurityConfiguration|Estimated credit usage') }}</strong>
        </template>
        <div class="gl-flex gl-flex-col gl-gap-3">
          <gl-single-stat title="" :value="creditEstimateValue" />
          <span class="gl-text-subtle">
            {{
              s__(
                'SecurityConfiguration|Estimate based on current pricing and recent activity. Actual usage might differ.',
              )
            }}
          </span>
        </div>
      </gl-card>
    </div>

    <gl-card class="gl-my-5">
      <template #header>
        <div class="gl-flex gl-items-center gl-justify-between">
          <span class="gl-flex gl-items-center gl-gap-2">
            <gl-icon name="project" />
            <strong>{{ __('Items') }}</strong>
          </span>
          <gl-button
            v-if="wizard.approach === $options.APPROACH_ADVANCED"
            v-gl-tooltip
            :aria-label="s__('SecurityConfiguration|Edit project scope')"
            :title="s__('SecurityConfiguration|Edit project scope')"
            icon="pencil"
            category="tertiary"
            size="small"
            :to="{ name: wizard.routes.items }"
          />
        </div>
      </template>
      <p v-if="wizard.areAllItemsSelected" class="gl-m-3">
        {{
          attachModeOption
            ? attachModeOption.selectedMessage
            : s__('SecurityConfiguration|All uncovered projects are selected.')
        }}
      </p>
      <gl-table-lite
        v-else
        :fields="$options.projectFields"
        :items="wizard.selectedItems"
        table-class="!gl-bg-transparent"
        data-testid="items-table"
        borderless
      >
        <template #cell(name)="{ item }">
          <name-cell :item="item" :link-subgroups="false" />
        </template>
        <template #cell(group)="{ item }">
          <gl-link v-if="item.group" :href="item.group.webPath" target="_blank">
            {{ item.group.name }}
          </gl-link>
          <span v-else>
            {{ __('—') }}
          </span>
        </template>
      </gl-table-lite>
    </gl-card>

    <component :is="profilesCard" :editable="wizard.approach === $options.APPROACH_ADVANCED" />
  </div>
</template>
