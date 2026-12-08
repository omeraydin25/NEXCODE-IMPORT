<script>
import { GlLoadingIcon, GlAlert } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import {
  filterIssues,
  filterMergeRequests,
  filterPushes,
  mergeContributions,
  restrictRequestEndDate,
} from '../utils';
import contributionsQuery from '../graphql/contributions.query.graphql';
import PushesChart from './pushes_chart.vue';
import MergeRequestsChart from './merge_requests_chart.vue';
import IssuesChart from './issues_chart.vue';
import GroupMembersTable from './group_members_table.vue';

export default {
  name: 'ContributionAnalyticsApp',
  components: {
    PushesChart,
    MergeRequestsChart,
    IssuesChart,
    GroupMembersTable,
    GlLoadingIcon,
    GlAlert,
  },
  props: {
    fullPath: {
      type: String,
      required: true,
    },
    startDate: {
      type: String,
      required: true,
    },
    endDate: {
      type: String,
      required: true,
    },
    dataSourceClickhouse: {
      type: Boolean,
      required: true,
    },
  },
  data() {
    return {
      contributions: [],
      loadError: false,
      isLoading: false,
    };
  },
  computed: {
    pushes() {
      return filterPushes(this.contributions);
    },
    mergeRequests() {
      return filterMergeRequests(this.contributions);
    },
    issues() {
      return filterIssues(this.contributions);
    },
  },
  async created() {
    await this.fetchContributions(this.startDate);
  },
  methods: {
    limitPostgresqlRequests(startDate, endDate) {
      if (this.dataSourceClickhouse) {
        // Don't modify request dates when using Clickhouse.
        return { endDate, nextStartDate: null };
      }

      // Limit the request dates when using PostgresQL to prevent
      // excessively large queries.
      return restrictRequestEndDate(startDate, endDate);
    },
    async fetchContributions(startDate, nextPageCursor = '') {
      this.isLoading = true;

      try {
        const { endDate, nextStartDate } = this.limitPostgresqlRequests(startDate, this.endDate);
        const { data } = await this.$apollo.query({
          query: contributionsQuery,
          variables: {
            fullPath: this.fullPath,
            startDate,
            endDate,
            nextPageCursor,
          },
        });

        const { nodes = [], pageInfo } = data.group?.contributions || {};
        this.contributions = mergeContributions(this.contributions, nodes);

        if (pageInfo?.hasNextPage) {
          await this.fetchContributions(startDate, pageInfo.endCursor);
        } else if (nextStartDate !== null) {
          await this.fetchContributions(nextStartDate);
        }
      } catch (error) {
        Sentry.captureException(error);
        this.loadError = true;
      } finally {
        this.isLoading = false;
      }
    },
  },
};
</script>
<template>
  <div>
    <gl-loading-icon
      v-if="isLoading"
      :label="s__('ContributionAnalytics|Loading contribution stats for group members')"
      size="lg"
    />

    <gl-alert v-else-if="loadError" variant="danger" :dismissible="false">
      {{ s__('ContributionAnalytics|Failed to load the contribution stats') }}
    </gl-alert>

    <template v-else>
      <div>
        <h3>{{ __('Pushes') }}</h3>
        <pushes-chart :pushes="pushes" />
      </div>
      <div>
        <h3>{{ s__('ContributionAnalytics|Merge requests') }}</h3>
        <merge-requests-chart :merge-requests="mergeRequests" />
      </div>
      <div>
        <h3>{{ s__('ContributionAnalytics|Issues') }}</h3>
        <issues-chart :issues="issues" />
      </div>
      <div>
        <h3>{{ s__('ContributionAnalytics|Contributions per group member') }}</h3>
        <group-members-table :contributions="contributions" />
      </div>
    </template>
  </div>
</template>
