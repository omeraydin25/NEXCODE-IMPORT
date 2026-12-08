<script>
import { GlSprintf } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import getAgentPlatformCreditsSyncedAtQuery from '../../graphql/get_agent_platform_credits_synced_at.query.graphql';

export default {
  name: 'DapCreditsTooltip',
  components: {
    GlSprintf,
    TimeAgoTooltip,
  },
  props: {
    description: {
      type: String,
      required: true,
    },
    filters: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      syncedAt: undefined,
      hasError: false,
    };
  },
  apollo: {
    // Every credits panel sends the same variables, so Apollo answers them from one request.
    syncedAt: {
      query: getAgentPlatformCreditsSyncedAtQuery,
      variables() {
        return {
          groupFullPaths: this.filters.groups ?? [],
          projectFullPaths: this.filters.projects ?? [],
        };
      },
      skip() {
        return !this.hasScope;
      },
      update(data) {
        return data?.organization?.analytics?.agentPlatformCreditsSyncedAt ?? null;
      },
      // Also runs after a failure, with that failure on the result.
      result({ error, errors }) {
        this.hasError = Boolean(error || errors?.length);
      },
      error(error) {
        this.hasError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    hasScope() {
      return Boolean(this.filters.groups?.length || this.filters.projects?.length);
    },
    isVisible() {
      return this.hasScope && !this.$apollo.queries.syncedAt.loading && !this.hasError;
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-3">
    <p class="gl-mb-0" data-testid="credits-tooltip-description">{{ description }}</p>
    <p v-if="isVisible" class="gl-mb-0" data-testid="credits-sync-status">
      <gl-sprintf
        v-if="syncedAt"
        :message="s__('AnalyticsDashboards|Credits last synced %{timeAgo}.')"
      >
        <template #timeAgo>
          <time-ago-tooltip :time="syncedAt" />
        </template>
      </gl-sprintf>
      <template v-else>
        {{ s__("AnalyticsDashboards|Credits haven't synced yet for this scope.") }}
      </template>
    </p>
  </div>
</template>
