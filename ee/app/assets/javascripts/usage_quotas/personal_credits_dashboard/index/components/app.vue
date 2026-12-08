<script>
import {
  GlAlert,
  GlCollapsibleListbox,
  GlFormGroup,
  GlLink,
  GlSkeletonLoader,
  GlSprintf,
} from '@gitlab/ui';
import maxBy from 'lodash-es/maxBy';
import { logError } from '~/lib/logger';
import { newDate } from '~/lib/utils/datetime/date_calculation_utility';
import { toISODateFormat } from '~/lib/utils/datetime/date_format_utility';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import ProductsDropdownFilter from '../../../wallet_agnostic_credits_dashboard/index/components/products_dropdown_filter.vue';
import {
  CUSTOM,
  LAST_30_DAYS,
  LAST_7_DAYS,
  LAST_MONTH,
  THIS_MONTH,
  TODAY,
} from '../../../wallet_agnostic_credits_dashboard/shared/components/constants';
import DateRangeFilter from '../../../wallet_agnostic_credits_dashboard/shared/components/date_range_filter.vue';
import { elapsedDaysInRange } from '../../../wallet_agnostic_credits_dashboard/shared/components/utils';
import billingPeriodUsageQuery from '../graphql/get_billing_period_usage.query.graphql';
import userCreditsUsageQuery from '../graphql/get_user_credits_usage.query.graphql';
import userNonBillableUsageQuery from '../graphql/get_user_non_billable_usage.query.graphql';
import CreditsConsumptionChart from '../../../wallet_agnostic_credits_dashboard/index/components/credits_consumption_chart.vue';
import TotalUsageCard from './total_usage_card.vue';
import UsageStatisticsCards from './usage_statistics_cards.vue';

const DATE_RANGE_OPTIONS = [THIS_MONTH, LAST_MONTH, LAST_7_DAYS, LAST_30_DAYS, CUSTOM];

// Usage is bucketed by UTC day, so the latest selectable date is the current
// UTC calendar date.
const MAX_SELECTABLE_DATE_ISO = toISODateFormat(TODAY, true);

// The picker compares local calendar parts, hence the local-midnight date built
// from the UTC date: handing it the UTC-midnight `TODAY` would read as the
// previous day at negative offsets.
const MAX_SELECTABLE_DATE = newDate(MAX_SELECTABLE_DATE_ISO);

// reflects MAX_DATE_RANGE in
// ee/app/graphql/resolvers/gitlab_subscriptions/user/credits_usage_resolver.rb
const MAX_DATE_RANGE_IN_DAYS = 366;

const sumNonBillableCredits = (nonBillableUsage) =>
  nonBillableUsage.reduce((total, { totalCreditsUsed }) => total + (totalCreditsUsed ?? 0), 0);

// Both non-billable queries read the same un-normalized `creditsUsage` field as the
// billable ones, so caching them would overwrite the billable results. `no-cache`
// queries skip setting `loading` on variable changes unless
// `notifyOnNetworkStatusChange` is on.
const nonBillableQueryOptions = {
  query: userNonBillableUsageQuery,
  fetchPolicy: 'no-cache',
  notifyOnNetworkStatusChange: true,
  update({ currentUser }) {
    return currentUser?.creditsUsage?.nonBillableUsage ?? [];
  },
};

export default {
  name: 'PersonalCreditsDashboardApp',
  components: {
    GlAlert,
    GlCollapsibleListbox,
    GlFormGroup,
    GlLink,
    GlSkeletonLoader,
    GlSprintf,
    DateRangeFilter,
    ProductsDropdownFilter,
    CreditsConsumptionChart,
    TotalUsageCard,
    UsageStatisticsCards,
  },
  inject: ['groups'],
  data() {
    return {
      creditsUsage: {},
      billingPeriodUsage: {},
      nonBillableUsage: [],
      billingPeriodNonBillableUsage: [],
      hasDashboardError: false,
      hasFilteredError: false,
      selectedDateRange: { ...THIS_MONTH },
      selectedProducts: [],
      namespacePath: this.groups[0].path,
    };
  },
  apollo: {
    creditsUsage: {
      query: userCreditsUsageQuery,
      variables() {
        return {
          namespacePath: this.namespacePath,
          startDate: this.selectedDateRange.startDate,
          endDate: this.selectedDateRange.endDate,
          flowTypes: this.selectedProducts ?? [],
        };
      },
      update({ currentUser }) {
        return currentUser?.creditsUsage ?? {};
      },
      error(error) {
        this.hasFilteredError = true;
        logError(error);
        captureException(error);
      },
      result({ error }) {
        if (!error) {
          this.hasFilteredError = false;
        }
      },
    },
    // Dashboard-level query. Unfiltered, so the total usage card always
    // reflects the current billing period and the availability alerts are
    // never affected by a filter selection or its refetch.
    billingPeriodUsage: {
      query: billingPeriodUsageQuery,
      variables() {
        return {
          namespacePath: this.namespacePath,
        };
      },
      update({ currentUser }) {
        return currentUser?.creditsUsage ?? {};
      },
      error(error) {
        this.hasDashboardError = true;
        logError(error);
        captureException(error);
      },
      result({ error }) {
        if (!error) {
          this.hasDashboardError = false;
        }
      },
    },
    // If this query fails, the range-scoped cards and the chart silently show billed usage
    // only. It is separate from the billable queries so that billed usage still loads.
    nonBillableUsage: {
      ...nonBillableQueryOptions,
      variables() {
        return {
          namespacePath: this.namespacePath,
          startDate: this.selectedDateRange.startDate,
          endDate: this.selectedDateRange.endDate,
          flowTypes: this.selectedProducts ?? [],
        };
      },
      error(error) {
        this.nonBillableUsage = [];
        logError(error);
        captureException(error);
      },
    },
    billingPeriodNonBillableUsage: {
      ...nonBillableQueryOptions,
      variables() {
        return {
          namespacePath: this.namespacePath,
        };
      },
      error(error) {
        this.billingPeriodNonBillableUsage = [];
        logError(error);
        captureException(error);
      },
    },
  },
  computed: {
    hasMultipleGroups() {
      return this.groups.length > 1;
    },
    groupItems() {
      return this.groups.map(({ name, path }) => ({ value: path, text: name }));
    },
    selectedGroupName() {
      return this.groups.find(({ path }) => path === this.namespacePath)?.name ?? '';
    },
    isDashboardLoading() {
      return this.$apollo.queries.billingPeriodUsage.loading;
    },
    // A filter change restarts this query, so this must never gate the filters
    // themselves: unmounting them mid-interaction drops their internal state.
    isFilteredLoading() {
      return this.$apollo.queries.creditsUsage.loading;
    },
    isUsageBillingDisabled() {
      return this.billingPeriodUsage?.enabled === false;
    },
    isOutdatedClient() {
      return Boolean(this.billingPeriodUsage?.isOutdatedClient);
    },
    subscriptionsUrl() {
      return gon?.subscriptions_url;
    },
    // The billing-period card counts billed and non-billable usage.
    billingPeriodCreditsUsed() {
      return (
        (this.billingPeriodUsage?.creditsUsed ?? 0) +
        sumNonBillableCredits(this.displayedBillingPeriodNonBillableUsage)
      );
    },
    billingPeriodStartDate() {
      return this.billingPeriodUsage?.startDate ?? null;
    },
    billingPeriodEndDate() {
      return this.billingPeriodUsage?.endDate ?? null;
    },
    products() {
      return this.creditsUsage?.products ?? [];
    },
    productsForDropdown() {
      return this.products
        .map((product) => ({
          text: product.title,
          options: (product.flowTypes ?? []).map((flowType) => ({
            value: flowType.id,
            text: flowType.title,
          })),
        }))
        .filter((group) => group.options.length);
    },
    isBlocked() {
      return Boolean(this.creditsUsage?.blockedStatus?.blocked);
    },
    // `products` omits products that are hidden on this instance, so drop their usage too.
    displayedProductIds() {
      return new Set(this.products.map(({ id }) => id));
    },
    displayedNonBillableUsage() {
      if (this.$apollo.queries.nonBillableUsage.loading) return [];

      return this.nonBillableUsage.filter(({ productId }) =>
        this.displayedProductIds.has(productId),
      );
    },
    // Filtered by the dashboard-level query's own catalog, so the billing-period card
    // never depends on the filter-scoped query having resolved.
    displayedBillingPeriodNonBillableUsage() {
      if (this.$apollo.queries.billingPeriodNonBillableUsage.loading) return [];

      const productIds = new Set((this.billingPeriodUsage?.products ?? []).map(({ id }) => id));

      return this.billingPeriodNonBillableUsage.filter(({ productId }) =>
        productIds.has(productId),
      );
    },
    // Range-scoped stats reflect the selected date range and product filters.
    // `creditsUsed` and `dailyUsage` are billed only; the chart header splits them
    // from the non-billable usage, the summary cards count both.
    billableCredits() {
      return this.creditsUsage?.creditsUsed ?? 0;
    },
    nonBillableCredits() {
      return sumNonBillableCredits(this.displayedNonBillableUsage);
    },
    totalCredits() {
      return this.billableCredits + this.nonBillableCredits;
    },
    dailyUsage() {
      return this.creditsUsage?.dailyUsage ?? [];
    },
    dailyUsageWithNonBillable() {
      const creditsByDate = {};
      const addUsage = ({ date, creditsUsed }) => {
        creditsByDate[date] = (creditsByDate[date] ?? 0) + (creditsUsed ?? 0);
      };

      this.dailyUsage.forEach(addUsage);
      this.displayedNonBillableUsage.forEach(({ dailyUsage }) =>
        (dailyUsage ?? []).forEach(addUsage),
      );

      return Object.entries(creditsByDate).map(([date, creditsUsed]) => ({ date, creditsUsed }));
    },
    dailyAverage() {
      const { startDate, endDate } = this.selectedDateRange;
      const elapsedDays = elapsedDaysInRange(startDate, endDate);
      if (!elapsedDays) return 0;

      return this.totalCredits / elapsedDays;
    },
    peakDay() {
      return maxBy(this.dailyUsageWithNonBillable, (usage) => usage.creditsUsed);
    },
    peakDayUsage() {
      return this.peakDay?.creditsUsed ?? 0;
    },
    peakDayDate() {
      return this.peakDay?.date ?? '';
    },
  },
  methods: {
    setProductsFilter(products) {
      this.selectedProducts = products;
    },
  },
  MAX_SELECTABLE_DATE,
  DATE_RANGE_OPTIONS,
  MAX_DATE_RANGE_IN_DAYS,
};
</script>

<template>
  <section class="gl-grid gl-gap-4">
    <p class="gl-mb-0 gl-text-subtle" data-testid="group-description">
      <gl-sprintf
        :message="s__('UsageBilling|Track your GitLab Credits usage for %{groupName} group.')"
      >
        <template #groupName>
          <strong>{{ selectedGroupName }}</strong>
        </template>
      </gl-sprintf>
    </p>

    <gl-form-group v-if="hasMultipleGroups" :label="__('Group')" class="gl-mb-0">
      <gl-collapsible-listbox
        v-model="namespacePath"
        :items="groupItems"
        :toggle-text="selectedGroupName"
        :header-text="__('Select group')"
        fluid-width
        data-testid="group-selector"
      />
    </gl-form-group>

    <gl-skeleton-loader v-if="isDashboardLoading" data-testid="skeleton-loader" :lines="3" />

    <gl-alert
      v-else-if="hasDashboardError"
      variant="danger"
      :dismissible="false"
      data-testid="error-alert"
    >
      {{ s__('UsageBilling|An error occurred while fetching data') }}
    </gl-alert>
    <gl-alert
      v-else-if="isUsageBillingDisabled"
      variant="warning"
      class="gl-my-0"
      :dismissible="false"
      data-testid="usage-billing-disabled-alert"
    >
      {{ s__('UsageBilling|GitLab Credits dashboard is not available.') }}
    </gl-alert>

    <div v-else class="gl-flex gl-flex-col gl-gap-5" data-testid="personal-credits-dashboard">
      <gl-alert
        v-if="isBlocked"
        variant="danger"
        :dismissible="false"
        data-testid="blocked-usage-alert"
      >
        {{ s__('UsageBilling|You have reached your GitLab Credits limit for this group.') }}
      </gl-alert>
      <gl-alert
        v-if="isOutdatedClient"
        variant="warning"
        :dismissible="false"
        data-testid="outdated-client-alert"
      >
        <gl-sprintf
          :message="
            s__(
              'UsageBilling|This dashboard may not display all GitLab Credits usage data. For complete visibility, please upgrade to the latest version of GitLab or visit the %{linkStart}Customer Portal%{linkEnd} for billable usage data.',
            )
          "
        >
          <template #link="{ content }">
            <gl-link :href="subscriptionsUrl" target="_blank">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </gl-alert>

      <total-usage-card
        :credits-used="billingPeriodCreditsUsed"
        :start-date="billingPeriodStartDate"
        :end-date="billingPeriodEndDate"
      />

      <div class="gl-flex gl-gap-7">
        <gl-form-group :label="s__('UsageBilling|Date range')">
          <date-range-filter
            v-model="selectedDateRange"
            :options="$options.DATE_RANGE_OPTIONS"
            :custom-date-range-limit="$options.MAX_DATE_RANGE_IN_DAYS"
            :custom-date-range-max-date="$options.MAX_SELECTABLE_DATE"
          />
        </gl-form-group>

        <gl-form-group :label="s__('UsageBilling|Products')">
          <products-dropdown-filter
            :products="productsForDropdown"
            :loading="isFilteredLoading"
            @select="setProductsFilter"
          />
        </gl-form-group>
      </div>

      <gl-skeleton-loader
        v-if="isFilteredLoading"
        data-testid="filtered-usage-skeleton-loader"
        :lines="3"
      />

      <gl-alert
        v-else-if="hasFilteredError"
        variant="danger"
        :dismissible="false"
        data-testid="filtered-usage-error-alert"
      >
        {{ s__('UsageBilling|An error occurred while fetching data') }}
      </gl-alert>

      <div v-else class="gl-grid gl-gap-4">
        <usage-statistics-cards
          :total-credits="totalCredits"
          :daily-average="dailyAverage"
          :peak-day-usage="peakDayUsage"
          :peak-day-date="peakDayDate"
        />

        <credits-consumption-chart
          :start-date="selectedDateRange.startDate"
          :end-date="selectedDateRange.endDate"
          :daily-usage="dailyUsage"
          :billable-credits="billableCredits"
          :non-billable-usage="displayedNonBillableUsage"
        />
      </div>
    </div>
  </section>
</template>
