<script>
import {
  GlAlert,
  GlBadge,
  GlButton,
  GlIcon,
  GlLink,
  GlSkeletonLoader,
  GlSprintf,
} from '@gitlab/ui';
import { createAlert } from '~/alert';
import axios from '~/lib/utils/axios_utils';
import { localeDateFormat, newDate } from '~/lib/utils/datetime_utility';
import { PROMO_URL } from '~/constants';
import { s__, sprintf } from '~/locale';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import { groupBillingsPath } from 'ee/lib/utils/path_helpers/group';
import { PLAN_CODE_FREE } from 'ee/usage_quotas/seats/constants';
import { PREMIUM_PLAN_PRICE, ULTIMATE_PLAN_PRICE } from 'ee/billings/constants';
import organizationBillingGroupsQuery from '../graphql/organization_billing_groups.query.graphql';

export default {
  name: 'OrganizationBillingApp',
  pricingUrl: `${PROMO_URL}/pricing/`,
  supportUrl: `${PROMO_URL}/support/#contact-support`,
  components: {
    GlAlert,
    GlBadge,
    GlButton,
    GlIcon,
    GlLink,
    GlSkeletonLoader,
    GlSprintf,
    PageHeading,
    CrudComponent,
  },
  inject: {
    organizationGid: {},
    gitlabSubscription: { default: null },
    upgradePlans: { default: null },
  },
  data() {
    return {
      organization: null,
      hasError: false,
    };
  },
  apollo: {
    organization: {
      query: organizationBillingGroupsQuery,
      variables() {
        return { id: this.organizationGid };
      },
      error(error) {
        this.hasError = true;
        // The sales block is server-rendered outside this app, so hide it here when the page can't load.
        document.querySelector('.js-organization-billing-sales-block')?.classList.add('gl-hidden');
        createAlert({
          message: s__(
            'Organization|An error occurred loading the groups. Please refresh the page to try again.',
          ),
          error,
          captureError: true,
        });
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.organization.loading;
    },
    groups() {
      return this.organization?.groups.nodes || [];
    },
    isFreePlan() {
      return this.gitlabSubscription?.plan.name === PLAN_CODE_FREE;
    },
    isExpired() {
      return Boolean(this.gitlabSubscription?.expired && this.gitlabSubscription.endDate);
    },
    expiredMessage() {
      return sprintf(
        s__('Organization|This subscription expired on %{date}. Paid features are unavailable.'),
        { date: localeDateFormat.asDate.format(newDate(this.gitlabSubscription.endDate)) },
        false,
      );
    },
    showPlanHelp() {
      return (
        !this.isLoading && Boolean(this.gitlabSubscription) && !this.isFreePlan && !this.isExpired
      );
    },
    showPlans() {
      return !this.isLoading && !this.isExpired && this.plans.length > 0;
    },
    isSinglePlan() {
      return this.plans.length === 1;
    },
    plans() {
      if (!this.upgradePlans) return [];

      const featuresLabel = (planName) =>
        sprintf(s__('BillingPlans|See all %{plan_name} features'), { plan_name: planName });

      const ultimate = {
        key: 'ultimate',
        name: s__('BillingPlans|Ultimate'),
        pitch: s__(
          'BillingPlans|Start a free trial of Ultimate with advanced enterprise security, no credit card required.',
        ),
        price: ULTIMATE_PLAN_PRICE,
        featuresIntro: s__('BillingPlans|Everything from Premium, plus:'),
        features: [
          s__('BillingPlans|Application Security Testing'),
          s__('BillingPlans|Software Supply Chain Security'),
          s__('BillingPlans|Vulnerability Management'),
        ],
        featuresUrl: `${PROMO_URL}/pricing/ultimate`,
        featuresLabel: featuresLabel(s__('BillingPlans|Ultimate')),
        upgradeText: s__('BillingPlans|Upgrade to Ultimate'),
        upgradeUrl: this.upgradePlans.upgradeToUltimateUrl,
        trackingUrl: this.upgradePlans.upgradeToUltimateTrackingUrl,
        showTrial: this.upgradePlans.eligibleForTrial && !this.upgradePlans.trialActive,
      };

      if (!this.isFreePlan) {
        return [{ ...ultimate, highlighted: true }];
      }

      return [
        {
          key: 'premium',
          name: s__('BillingPlans|Premium'),
          recommended: true,
          highlighted: true,
          pitch: s__(
            'BillingPlans|For scaling organizations seeking enhanced productivity and collaboration.',
          ),
          price: PREMIUM_PLAN_PRICE,
          featuresIntro: s__('BillingPlans|Everything from Free, plus:'),
          features: [
            s__('BillingPlans|GitLab Duo Agent Platform'),
            s__('BillingPlans|Unlimited licensed users'),
            s__('BillingPlans|10,000 compute minutes per month'),
          ],
          featuresUrl: `${PROMO_URL}/pricing/premium`,
          featuresLabel: featuresLabel(s__('BillingPlans|Premium')),
          upgradeText: s__('BillingPlans|Upgrade to Premium'),
          upgradeUrl: this.upgradePlans.upgradeToPremiumUrl,
          trackingUrl: this.upgradePlans.upgradeToPremiumTrackingUrl,
          showTrial: false,
        },
        ultimate,
      ];
    },
    subscriptionTitle() {
      if (!this.organization) return '';

      return sprintf(
        s__('Organization|%{organizationName} is on %{planTitle}'),
        {
          organizationName: this.organization.name,
          planTitle: this.gitlabSubscription.plan.title,
        },
        false,
      );
    },
    subscriptionDescription() {
      return sprintf(
        s__('Organization|Every group in this organization is on %{planTitle}.'),
        { planTitle: this.gitlabSubscription.plan.title },
        false,
      );
    },
  },
  methods: {
    billingPath(group) {
      return groupBillingsPath(group.fullPath);
    },
    manageLabel(group) {
      return sprintf(
        s__('Organization|Manage billing for %{name}'),
        { name: group.fullPath },
        false,
      );
    },
    trackCartAbandonment(url) {
      axios.post(url).catch(() => {});
    },
  },
};
</script>

<template>
  <div>
    <page-heading :heading="s__('Organization|Billing')">
      <template #description>{{
        s__('Organization|Billing is managed on each group in this organization.')
      }}</template>
    </page-heading>

    <gl-alert
      v-if="isExpired"
      variant="danger"
      :dismissible="false"
      class="gl-mb-5"
      data-testid="expired-alert"
    >
      {{ expiredMessage }}
    </gl-alert>

    <template v-if="!hasError">
      <div class="gl-grid gl-grid-cols-1 gl-gap-5 lg:gl-grid-cols-2">
        <crud-component
          v-if="gitlabSubscription"
          :is-loading="isLoading"
          data-testid="subscription-card"
        >
          <template #title>
            <gl-skeleton-loader v-if="isLoading" :width="400" :lines="1" />
            <span v-else class="gl-flex gl-flex-wrap gl-items-center gl-gap-3">
              {{ subscriptionTitle }}
              <gl-badge v-if="isExpired" variant="danger">{{ __('Expired') }}</gl-badge>
            </span>
          </template>

          <template v-if="isExpired && gitlabSubscription.renewUrl" #actions>
            <gl-button size="small" :href="gitlabSubscription.renewUrl">{{
              s__('Organization|Renew')
            }}</gl-button>
          </template>

          <p class="gl-mb-0 gl-px-3 gl-py-3 gl-text-subtle">{{ subscriptionDescription }}</p>
        </crud-component>

        <crud-component :is-loading="isLoading" data-testid="groups-card">
          <template #title>
            <gl-skeleton-loader v-if="isLoading" :width="400" :lines="1" />
            <span v-else>
              {{ __('Groups') }}
              <span class="gl-font-normal gl-text-subtle"
                ><span aria-hidden="true">·</span> {{ groups.length }}</span
              >
            </span>
          </template>

          <div v-if="!groups.length" class="gl-px-3 gl-py-3">
            <p class="gl-mb-2 gl-font-bold">{{ s__('Organization|No groups to show') }}</p>
            <p class="gl-mb-0 gl-text-subtle">
              {{ s__("Organization|You don't have access to the groups in this organization.") }}
            </p>
          </div>
          <ul v-else class="gl-m-0 gl-list-none gl-px-3 gl-py-3">
            <li
              v-for="group in groups"
              :key="group.id"
              class="gl-flex gl-flex-wrap gl-items-center gl-justify-between gl-gap-3 gl-py-3"
              :class="{ 'gl-border-b': groups.length > 1 }"
              data-testid="group-row"
            >
              <span class="gl-min-w-0 gl-break-anywhere">{{ group.fullPath }}</span>
              <gl-link :href="billingPath(group)" :aria-label="manageLabel(group)">{{
                __('Manage')
              }}</gl-link>
            </li>
          </ul>
        </crud-component>
      </div>

      <section v-if="showPlans" class="gl-mt-7" data-testid="plans">
        <h2 class="gl-heading-4 gl-mb-5 gl-mt-0">
          {{
            isSinglePlan
              ? s__('Organization|Explore upgrade options')
              : s__('Organization|Explore plans')
          }}
        </h2>

        <!-- Two plans share grid rows so their offer panels end on one line; one plan sits side by side. -->
        <div
          class="gl-flex gl-flex-col gl-gap-5"
          :class="{ 'lg:gl-grid lg:gl-grid-cols-2 lg:gl-gap-x-6 lg:gl-gap-y-0': !isSinglePlan }"
        >
          <div
            v-for="plan in plans"
            :key="plan.key"
            class="gl-flex gl-flex-col"
            :class="isSinglePlan ? 'lg:gl-flex-row' : 'lg:gl-contents'"
            :data-testid="`plan-${plan.key}`"
          >
            <div
              class="gl-border gl-rounded-t-xl gl-p-6"
              :class="[
                plan.highlighted ? 'gl-bg-feedback-brand' : 'gl-bg-subtle',
                isSinglePlan
                  ? 'lg:gl-flex-1 lg:gl-rounded-bl-xl lg:gl-rounded-tr-none'
                  : 'lg:gl-row-start-1',
              ]"
            >
              <div class="gl-flex gl-items-center gl-justify-between gl-gap-3">
                <span class="gl-heading-scale-600 gl-m-0">{{ plan.name }}</span>
                <gl-badge v-if="plan.recommended" variant="info">{{
                  s__('BillingPlans|Recommended')
                }}</gl-badge>
              </div>

              <p class="gl-mb-0 gl-mt-3 gl-text-subtle">{{ plan.pitch }}</p>

              <p class="gl-mb-0 gl-mt-4 gl-flex gl-text-subtle">
                <span class="gl-mr-1 gl-mt-1 gl-text-lg gl-font-bold gl-text-default">$</span>
                <span class="gl-heading-scale-600 gl-m-0 gl-text-default">{{ plan.price }}</span>
                <span class="gl-ml-3 gl-self-center gl-text-sm">{{
                  s__('BillingPlans|per user/month, billed annually')
                }}</span>
              </p>

              <div class="gl-mt-4 gl-flex gl-flex-wrap gl-gap-3">
                <gl-button
                  :variant="plan.highlighted ? 'confirm' : 'default'"
                  :block="!plan.showTrial"
                  :href="plan.upgradeUrl"
                  referrerpolicy="no-referrer-when-downgrade"
                  @click="trackCartAbandonment(plan.trackingUrl)"
                  >{{ plan.upgradeText }}</gl-button
                >
                <gl-button
                  v-if="plan.showTrial"
                  :href="upgradePlans.startTrialPath"
                  referrerpolicy="no-referrer-when-downgrade"
                  >{{ s__('BillingPlans|Try for free') }}</gl-button
                >
              </div>
            </div>

            <div
              class="gl-border gl-rounded-b-xl gl-border-t-0 gl-p-6"
              :class="
                isSinglePlan
                  ? 'lg:gl-border-t lg:gl-flex-1 lg:gl-rounded-bl-none lg:gl-rounded-tr-xl lg:gl-border-l-0'
                  : 'lg:gl-row-start-2'
              "
            >
              <h3 class="gl-mt-0 gl-text-lg">{{ plan.featuresIntro }}</h3>

              <ul class="gl-mt-5 gl-flex gl-list-none gl-flex-col gl-gap-5 gl-pl-0 gl-text-subtle">
                <li v-for="feature in plan.features" :key="feature">
                  <gl-icon name="check" variant="info" class="gl-mr-2" />
                  <span>{{ feature }}</span>
                </li>
              </ul>

              <div class="gl-mt-5">
                <gl-button
                  :href="plan.featuresUrl"
                  :aria-label="plan.featuresLabel"
                  target="_blank"
                  category="tertiary"
                  variant="confirm"
                  icon="external-link"
                  >{{ s__('BillingPlans|See all features') }}</gl-button
                >
              </div>
            </div>
          </div>
        </div>
      </section>

      <p v-if="showPlanHelp" class="gl-mb-0 gl-mt-7 gl-text-subtle" data-testid="plan-help">
        <gl-sprintf
          :message="
            s__(
              'Organization|Compare plans on our %{pricingLinkStart}pricing page%{pricingLinkEnd}, or %{supportLinkStart}contact support%{supportLinkEnd} to change your plan.',
            )
          "
        >
          <template #pricingLink="{ content }">
            <gl-link :href="$options.pricingUrl" target="_blank">{{ content }}</gl-link>
          </template>
          <template #supportLink="{ content }">
            <gl-link :href="$options.supportUrl" target="_blank">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </p>
    </template>
  </div>
</template>
