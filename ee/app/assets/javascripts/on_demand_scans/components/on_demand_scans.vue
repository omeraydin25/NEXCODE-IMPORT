<script>
import { GlButton, GlLink, GlSprintf, GlScrollableTabs, GlAlert } from '@gitlab/ui';
import { VARIANT_WARNING } from '~/alert';
import ConfigurationPageLayout from 'ee/security_configuration/components/configuration_page_layout.vue';
import { getQueryHeaders } from '~/ci/pipeline_details/graph/utils';
import { setupQueryPollingByVisibility } from '~/graphql_shared/utils';
import onDemandScanCounts from '../graphql/on_demand_scan_counts.query.graphql';
import {
  HELP_PAGE_PATH,
  PIPELINE_TABS_KEYS,
  PIPELINES_COUNT_POLL_INTERVAL,
  HELP_PAGE_AUDITOR_ROLE_PATH,
} from '../constants';
import AllTab from './tabs/all.vue';
import RunningTab from './tabs/running.vue';
import FinishedTab from './tabs/finished.vue';
import ScheduledTab from './tabs/scheduled.vue';
import SavedTab from './tabs/saved.vue';
import EmptyState from './empty_state.vue';

export default {
  name: 'OnDemandScans',
  HELP_PAGE_PATH,
  helpPageAuditorRolePath: HELP_PAGE_AUDITOR_ROLE_PATH,
  VARIANT_WARNING,
  components: {
    GlAlert,
    GlButton,
    GlLink,
    GlSprintf,
    GlScrollableTabs,
    ConfigurationPageLayout,
    AllTab,
    RunningTab,
    FinishedTab,
    ScheduledTab,
    EmptyState,
  },
  inject: [
    'canEditOnDemandScans',
    'newDastScanPath',
    'projectPath',
    'projectOnDemandScanCountsEtag',
  ],
  apollo: {
    liveOnDemandScanCounts: {
      query: onDemandScanCounts,
      variables() {
        return {
          fullPath: this.projectPath,
        };
      },
      context() {
        return getQueryHeaders(this.projectOnDemandScanCountsEtag);
      },
      update(data) {
        return Object.fromEntries(
          PIPELINE_TABS_KEYS.map((key) => {
            const count = data?.project?.pipelineCounts?.[key] ?? data[key]?.pipelines?.count ?? 0;
            return [key, count];
          }),
        );
      },
      pollInterval: PIPELINES_COUNT_POLL_INTERVAL,
    },
  },
  props: {
    initialOnDemandScanCounts: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      activeTabIndex: 0,
      liveOnDemandScanCounts: undefined,
      showAuditorMessageAlert: !this.canEditOnDemandScans,
    };
  },
  computed: {
    onDemandScanCounts() {
      return this.liveOnDemandScanCounts ?? this.initialOnDemandScanCounts;
    },
    hasData() {
      // Scheduled and saved scans aren't included in the total count because they are
      // dastProfiles, not pipelines.
      // When https://gitlab.com/gitlab-org/gitlab/-/issues/342950 is addressed, we won't need to
      // include scheduled scans in the calculation. We'll still need to include saved scans as
      // those will likely neverr be considered pipelines.
      return (
        this.onDemandScanCounts.all +
          this.onDemandScanCounts.scheduled +
          this.onDemandScanCounts.saved >
        0
      );
    },
    tabs() {
      return {
        all: {
          component: AllTab,
          itemsCount: this.onDemandScanCounts.all,
        },
        running: {
          component: RunningTab,
          itemsCount: this.onDemandScanCounts.running,
        },
        finished: {
          component: FinishedTab,
          itemsCount: this.onDemandScanCounts.finished,
        },
        scheduled: {
          component: ScheduledTab,
          itemsCount: this.onDemandScanCounts.scheduled,
        },
        saved: {
          component: SavedTab,
          itemsCount: this.onDemandScanCounts.saved,
        },
      };
    },
    activeTab: {
      set(newTabIndex) {
        const newTabId = Object.keys(this.tabs)[newTabIndex];
        if (this.$route.params.tabId !== newTabId) {
          this.$router.push(`/${newTabId}`);
        }
        this.activeTabIndex = newTabIndex;
      },
      get() {
        return this.activeTabIndex;
      },
    },
  },
  created() {
    const tabIndex = Object.keys(this.tabs).findIndex((tab) => tab === this.$route.params.tabId);
    if (tabIndex !== -1) {
      this.activeTabIndex = tabIndex;
    }
  },
  mounted() {
    this.pollingVisibilityCleanup = setupQueryPollingByVisibility(
      this.$apollo.queries.liveOnDemandScanCounts,
      PIPELINES_COUNT_POLL_INTERVAL,
    );
  },
  beforeUnmount() {
    this.pollingVisibilityCleanup?.();
  },
  methods: {
    hideAuditorMessageAlert() {
      this.showAuditorMessageAlert = false;
    },
  },
};
</script>

<template>
  <configuration-page-layout v-if="hasData">
    <template #alert>
      <gl-alert
        v-if="showAuditorMessageAlert"
        class="gl-mt-5"
        data-testid="on-demand-scan-auditor-message"
        :variant="$options.VARIANT_WARNING"
        @dismiss="hideAuditorMessageAlert"
      >
        <gl-sprintf
          :message="
            s__(
              'OnDemandScans|You cannot perform any action on this page because you only have %{linkStart}auditor-level access%{linkEnd} and are not a member of the project.',
            )
          "
        >
          <template #link="{ content }">
            <gl-link :href="$options.helpPageAuditorRolePath" target="_blank">{{
              content
            }}</gl-link>
          </template>
        </gl-sprintf>
      </gl-alert>
    </template>
    <template #heading>
      {{ s__('OnDemandScans|On-demand scans') }}
    </template>
    <template #actions>
      <gl-button
        v-if="canEditOnDemandScans"
        variant="confirm"
        :href="newDastScanPath"
        data-testid="new-scan-link"
      >
        {{ s__('OnDemandScans|New scan') }}
      </gl-button>
    </template>
    <template #description>
      <gl-sprintf
        :message="
          s__(
            'OnDemandScans|On-demand scans run outside of DevOps cycle and find vulnerabilities in your projects. %{learnMoreLinkStart}Learn more%{learnMoreLinkEnd}.',
          )
        "
      >
        <template #learnMoreLink="{ content }">
          <gl-link :href="$options.HELP_PAGE_PATH" data-testid="help-page-link">{{
            content
          }}</gl-link>
        </template>
      </gl-sprintf>
    </template>
    <gl-scrollable-tabs v-model="activeTab" data-testid="on-demand-scans-tabs">
      <component
        :is="tab.component"
        v-for="(tab, key, index) in tabs"
        :key="key"
        :items-count="tab.itemsCount"
        :is-active="activeTab === index"
      />
    </gl-scrollable-tabs>
  </configuration-page-layout>
  <empty-state v-else />
</template>
