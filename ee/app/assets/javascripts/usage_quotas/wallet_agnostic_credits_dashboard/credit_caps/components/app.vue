<script>
import { GlAlert } from '@gitlab/ui';
import { logError } from '~/lib/logger';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import { s__ } from '~/locale';
import toast from '~/vue_shared/plugins/global_toast';
import DetailLayout from '~/vue_shared/components/detail_layout.vue';
import getCreditCapsQuery from '../graphql/get_credit_caps.query.graphql';
import upsertFlatUserCapMutation from '../graphql/upsert_flat_user_cap.mutation.graphql';
import FlatUserCapControl from './flat_user_cap_control.vue';
import UserOverridesList from './user_overrides_list.vue';

export default {
  name: 'CreditCapsDashboardApp',
  components: {
    GlAlert,
    DetailLayout,
    FlatUserCapControl,
    UserOverridesList,
  },
  inject: {
    namespacePath: {
      default: null,
    },
    organizationId: {
      default: null,
    },
  },
  data() {
    return {
      creditCaps: null,
      hasError: false,
      isSavingFlatCap: false,
      hasFlatCapSaveError: false,
    };
  },
  apollo: {
    creditCaps: {
      query: getCreditCapsQuery,
      variables() {
        return { namespacePath: this.namespacePath, organizationId: this.organizationId };
      },
      update({ subscriptionUsage }) {
        return subscriptionUsage?.budgetCaps ?? null;
      },
      result({ data, error }) {
        // In GraphQL the `budgetCaps` field can be null. If it is null, we show an error.
        // There's an issue to further investigate this behaviour.
        // Issue: https://gitlab.com/gitlab-org/gitlab/-/work_items/618074
        if (!data?.subscriptionUsage?.budgetCaps && !error) {
          // eslint-disable-next-line @gitlab/require-i18n-strings
          const nullDataError = new Error('Credit caps data unavailable');
          this.hasError = true;
          logError(nullDataError);
          captureException(nullDataError);
        }
      },
      error(error) {
        this.hasError = true;
        logError(error);
        captureException(error);
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.creditCaps.loading;
    },
    flatUserCap() {
      return this.creditCaps?.flatUserCap;
    },
    flatUserCapEnabled() {
      return this.creditCaps?.flatUserCapEnabled;
    },
    showDailyCap() {
      return Boolean(window.gon?.features?.creditCapsDailyCap);
    },
    dailyCap() {
      return this.creditCaps?.dailyCap ?? null;
    },
    dailyCapEnabled() {
      return this.creditCaps?.dailyCapEnabled ?? null;
    },
    // CustomersDot accepts an override for a period only once the default cap for that period has a value.
    monthlyOverridesAvailable() {
      if (!this.showDailyCap) return true;

      return this.flatUserCap !== null && this.flatUserCap !== undefined;
    },
    dailyOverridesAvailable() {
      return this.showDailyCap && this.dailyCap !== null;
    },
    showUserOverridesList() {
      if (!this.showDailyCap) return this.creditCaps?.flatUserCapEnabled !== null;

      return this.monthlyOverridesAvailable || this.dailyOverridesAvailable;
    },
  },
  methods: {
    async onSaveFlatCap(capInput) {
      this.isSavingFlatCap = true;
      this.hasFlatCapSaveError = false;

      try {
        await this.upsertFlatCap(capInput);

        toast(s__('UsageBilling|Default caps saved.'));
      } catch (error) {
        this.hasFlatCapSaveError = true;
        logError(error);
        captureException(error);
      } finally {
        this.isSavingFlatCap = false;
      }
    },
    async upsertFlatCap(capInput) {
      const { data } = await this.$apollo.mutate({
        mutation: upsertFlatUserCapMutation,
        variables: {
          input: {
            namespacePath: this.namespacePath,
            organizationId: this.organizationId,
            ...capInput,
          },
        },
        update: (store, { data: { upsertFlatUserCap } }) => {
          if (upsertFlatUserCap.errors.length) return;

          store.writeQuery({
            query: getCreditCapsQuery,
            variables: { namespacePath: this.namespacePath, organizationId: this.organizationId },
            data: {
              subscriptionUsage: {
                budgetCaps: {
                  flatUserCap: upsertFlatUserCap.flatUserCap,
                  flatUserCapEnabled: upsertFlatUserCap.flatUserCapEnabled,
                  dailyCap: upsertFlatUserCap.dailyCap ?? null,
                  dailyCapEnabled: upsertFlatUserCap.dailyCapEnabled ?? null,
                },
              },
            },
          });
        },
      });

      if (data.upsertFlatUserCap.errors.length) {
        const errorObjects = data.upsertFlatUserCap.errors.map((msg) => new Error(msg));

        if (errorObjects.length === 1) throw errorObjects[0];

        // eslint-disable-next-line @gitlab/require-i18n-strings
        throw new AggregateError(errorObjects, 'Flat user cap save failed');
      }
    },
  },
};
</script>

<template>
  <detail-layout :heading="s__('UsageBilling|Credit caps')" :loading="isLoading">
    <template v-if="hasError || hasFlatCapSaveError" #alerts>
      <gl-alert v-if="hasError" variant="danger" :dismissible="false" data-testid="error-alert">
        {{ s__('UsageBilling|An error occurred while fetching data.') }}
      </gl-alert>

      <gl-alert
        v-else
        variant="danger"
        :dismissible="false"
        data-testid="flat-cap-save-error-alert"
      >
        {{ s__('UsageBilling|An error occurred while saving default caps.') }}
      </gl-alert>
    </template>

    <div v-if="!hasError" class="gl-flex gl-flex-col gl-gap-5">
      <flat-user-cap-control
        :flat-user-cap="flatUserCap"
        :flat-user-cap-enabled="flatUserCapEnabled"
        :daily-cap="dailyCap"
        :daily-cap-enabled="dailyCapEnabled"
        :show-daily-cap="showDailyCap"
        :is-saving="isSavingFlatCap"
        @save="onSaveFlatCap"
      />

      <gl-alert
        v-if="!showUserOverridesList"
        variant="info"
        :dismissible="false"
        :title="s__('UsageBilling|Per-user cap overrides require a default cap')"
        data-testid="overrides-unavailable-alert"
      >
        <template v-if="showDailyCap">
          {{
            s__(
              "UsageBilling|To add per-user overrides, save a default monthly or daily cap first. You can leave enforcement turned off until you're ready.",
            )
          }}
        </template>
        <template v-else>
          {{
            s__(
              "UsageBilling|To add per-user overrides, save a default monthly cap first. You can leave enforcement turned off until you're ready.",
            )
          }}
        </template>
      </gl-alert>
      <user-overrides-list
        v-else
        :monthly-overrides-available="monthlyOverridesAvailable"
        :daily-overrides-available="dailyOverridesAvailable"
      />
    </div>
  </detail-layout>
</template>
