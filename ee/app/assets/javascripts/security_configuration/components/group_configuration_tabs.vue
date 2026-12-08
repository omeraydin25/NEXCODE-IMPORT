<script>
import { GlTabs, GlTab } from '@gitlab/ui';
import glFeatureFlagMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { InternalEvents } from '~/tracking';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import BlsaWhatsNewSpotlight from 'ee/vue_shared/components/blsa_whats_new_spotlight.vue';
import {
  TRIAGE_AND_REMEDIATION_TAB_NEW_LABEL,
  TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE,
} from '~/security_configuration/constants';
import ImproveScanCoverageButton from './improve_scan_coverage_button.vue';
import NewLabel from './new_label.vue';
import GroupScannersOverview from './scan_profiles/group_scanners_overview.vue';
import GroupTriageAndRemediationOverview from './scan_profiles/group_triage_and_remediation_overview.vue';
import ConfigureAttributes from './security_attributes/configure_attributes.vue';
import ScanCoverageRecommendationAlert from './scan_coverage_recommendation_alert.vue';

export default {
  name: 'GroupConfigurationTabs',
  components: {
    GlTabs,
    GlTab,
    PageHeading,
    ImproveScanCoverageButton,
    NewLabel,
    GroupScannersOverview,
    GroupTriageAndRemediationOverview,
    ConfigureAttributes,
    ScanCoverageRecommendationAlert,
    BlsaWhatsNewSpotlight,
  },
  mixins: [glFeatureFlagMixin(), InternalEvents.mixin()],
  inject: [
    'canManageAttributes',
    'canReadScanProfiles',
    'canAdminRootGroup',
    'showBlsaSpotlight',
    'canImproveScanCoverageWithAgent',
    'groupFullPath',
  ],
  TRIAGE_AND_REMEDIATION_TAB_NEW_LABEL,
  TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE,
  computed: {
    shouldShowTriageAndRemediation() {
      return Boolean(this.glFeatures.triageAndRemediationProfilesUi && this.canReadScanProfiles);
    },
  },
  async mounted() {
    const tab = new URLSearchParams(window.location.search).get('tab');

    if (tab === this.$options.TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE) {
      // GlTabs renders the tab titles after mount, so the label ref is not there yet.
      await this.$nextTick();
      this.onTriageAndRemediationTabView();
    }
  },
  methods: {
    onTriageAndRemediationTabView() {
      if (!this.shouldShowTriageAndRemediation) return;

      this.$refs.newLabel?.dismiss();
      this.trackEvent('view_triage_and_remediation_tab', { label: 'group' });
    },
  },
};
</script>
<template>
  <div>
    <page-heading :heading="s__('SecurityConfiguration|Security configuration')">
      <template v-if="canImproveScanCoverageWithAgent" #actions>
        <improve-scan-coverage-button :full-path="groupFullPath" />
      </template>
    </page-heading>
    <blsa-whats-new-spotlight
      v-if="showBlsaSpotlight"
      :can-act="canAdminRootGroup"
      class="gl-mb-3"
    />
    <scan-coverage-recommendation-alert />
    <gl-tabs sync-active-tab-with-query-params query-param-name="tab">
      <gl-tab v-if="canReadScanProfiles" query-param-value="scanners">
        <template #title>
          {{ s__('SecurityConfiguration|Scanners') }}
        </template>

        <group-scanners-overview />
      </gl-tab>
      <gl-tab
        v-if="shouldShowTriageAndRemediation"
        data-testid="triage-and-remediation-tab"
        :query-param-value="$options.TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE"
        @click="onTriageAndRemediationTabView"
      >
        <template #title>
          {{ s__('SecurityConfiguration|Automated Triage and Remediation') }}
          <new-label
            ref="newLabel"
            class="gl-ml-2"
            :feature-name="$options.TRIAGE_AND_REMEDIATION_TAB_NEW_LABEL"
          />
        </template>
        <group-triage-and-remediation-overview />
      </gl-tab>
      <gl-tab v-if="canManageAttributes" query-param-value="attributes">
        <template #title>
          {{ s__('SecurityAttributes|Security attributes') }}
        </template>
        <p class="gl-my-5">
          {{
            s__(
              'SecurityAttributes|Use security attributes to categorize projects by business context, security needs, and more. Categories are shared across your groups, enabling consistent and scalable classification of assets. These attributes can help prioritize security efforts, filter dashboards, and apply consistent governance across projects.',
            )
          }}
        </p>
        <configure-attributes />
      </gl-tab>
    </gl-tabs>
  </div>
</template>
