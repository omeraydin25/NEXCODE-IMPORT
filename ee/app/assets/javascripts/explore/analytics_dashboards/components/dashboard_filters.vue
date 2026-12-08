<script>
import { omit } from 'lodash-es';
import CeDashboardFilters from '~/explore/analytics_dashboards/components/dashboard_filters.vue';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import getOrganizationPermissionsQuery from '../graphql/get_organization_permissions.query.graphql';

// Group-level permissions the Organization option does not require. The backend checks only
// the organization analytics abilities before aggregating an organization, so these have no
// organization counterpart.
const ORGANIZATION_SCOPE_IGNORED_PERMISSIONS = ['readEnterpriseAiAnalytics'];

export default {
  name: 'DashboardFiltersEE',
  components: {
    CeDashboardFilters,
  },
  mixins: [glFeatureFlagsMixin(), glListenersMixin],
  // The rest of the CE props, as is. EE decides `showOrganization` itself.
  props: omit(CeDashboardFilters.props, 'showOrganization'),
  data() {
    return {
      // Which organization-wide analytics the user can read, keyed by permission name.
      organizationPermissions: {},
    };
  },
  apollo: {
    organizationPermissions: {
      query: getOrganizationPermissionsQuery,
      update: ({ organization }) => organization?.userPermissions ?? {},
      skip() {
        return !this.canOfferOrganization;
      },
      error(error) {
        captureException(error);
      },
    },
  },
  computed: {
    scopeConfig() {
      return this.dashboardFilters?.scope ?? {};
    },
    canOfferOrganization() {
      return (
        this.scopeConfig.showOrganization === true &&
        Boolean(this.glFeatures.exploreDashboardsOrganizationScope)
      );
    },
    // The scope picker reads `showOrganization` once, when it is created, so it waits for the answer.
    isLoadingOrganizationPermissions() {
      return this.$apollo.queries.organizationPermissions.loading;
    },
    // The backend aggregates a whole organization only for users who hold the engine's
    // ability on it, so offer it when the user holds every required permission that isn't
    // ignored, and there is at least one such permission to check.
    showOrganization() {
      if (!this.canOfferOrganization) return false;

      const checkedPermissions = (this.scopeConfig.requirePermissions ?? []).filter(
        (permission) => !ORGANIZATION_SCOPE_IGNORED_PERMISSIONS.includes(permission),
      );

      return (
        checkedPermissions.length > 0 &&
        checkedPermissions.every((permission) => this.organizationPermissions[permission] === true)
      );
    },
  },
};
</script>
<template>
  <ce-dashboard-filters
    v-if="!isLoadingOrganizationPermissions"
    v-bind="$props"
    :show-organization="showOrganization"
    v-on="glListeners()"
  />
</template>
