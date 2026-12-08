<script>
import { GlAlert, GlButton, GlLoadingIcon, GlSprintf } from '@gitlab/ui';
import Visibility from 'visibilityjs';
import { setupQueryPollingByVisibility } from '~/graphql_shared/utils';
import { n__, s__ } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import { POLL_DURATION, POLL_INTERVAL, STATUS_FAILED, STATUS_SUCCESS } from '../constants';
import workforceSyncCreateMutation from '../graphql/workforce_sync_create.mutation.graphql';
import workforceSyncStatusQuery from '../graphql/workforce_sync_status.query.graphql';

export default {
  name: 'WorkforceSyncStatus',
  components: {
    GlAlert,
    GlButton,
    GlLoadingIcon,
    GlSprintf,
    TimeAgoTooltip,
  },
  inject: ['groupFullPath', 'canSync'],
  data() {
    return {
      syncStatus: null,
      hasLoadError: false,
      isStarting: false,
      notice: null,
    };
  },
  apollo: {
    syncStatus: {
      query: workforceSyncStatusQuery,
      variables() {
        return { fullPath: this.groupFullPath };
      },
      update(data) {
        return data.group?.workforceSyncStatus ?? null;
      },
      result({ data, error }) {
        if (data && !error) this.hasLoadError = false;
      },
      error(error) {
        this.hasLoadError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.syncStatus.loading && !this.syncStatus;
    },
    // A failed poll or refetch keeps the status that is already on screen.
    showLoadError() {
      return this.hasLoadError && !this.syncStatus;
    },
    isVisible() {
      return this.showLoadError || this.isLoading || Boolean(this.syncStatus);
    },
    hasSucceeded() {
      return this.syncStatus.status === STATUS_SUCCESS;
    },
    hasFailed() {
      return this.syncStatus.status === STATUS_FAILED;
    },
    matchedText() {
      const { matchedCount } = this.syncStatus;

      return n__(
        'WorkforceSyncStatus|%d person matched.',
        'WorkforceSyncStatus|%d people matched.',
        matchedCount,
      );
    },
    unmatchedText() {
      const { unmatchedCount } = this.syncStatus;

      return n__(
        'WorkforceSyncStatus|%d person unmatched.',
        'WorkforceSyncStatus|%d people unmatched.',
        unmatchedCount,
      );
    },
  },
  watch: {
    syncStatus(syncStatus) {
      if (!this.resultAtStart || !syncStatus) return;

      const { status, lastSuccessfulSyncAt } = this.resultAtStart;

      if (
        syncStatus.status !== status ||
        syncStatus.lastSuccessfulSyncAt !== lastSuccessfulSyncAt
      ) {
        this.stopAwaitingResult();
        this.notice = null;
      }
    },
  },
  beforeUnmount() {
    this.stopAwaitingResult();
  },
  methods: {
    // The API does not report or identify a running sync. The page polls for a limited time, and the first
    // change it sees ends the wait, even when another run caused it.
    awaitResult() {
      this.stopAwaitingResult();

      const { status, lastSuccessfulSyncAt } = this.syncStatus;
      this.resultAtStart = { status, lastSuccessfulSyncAt };
      this.unbindPolling = setupQueryPollingByVisibility(
        this.$apollo.queries.syncStatus,
        POLL_INTERVAL,
      );
      this.pollTimeout = setTimeout(this.stopAtLimit, POLL_DURATION);
    },
    // Polling pauses while the tab is hidden, so the status may be stale at the limit. The last fetch waits
    // for a visible tab, so that it also finds a sync that finished after the limit.
    stopAtLimit() {
      this.lastFetchListenerId = Visibility.onVisible(this.fetchLastResult);
    },
    // A wait that ended or restarted during the fetch is left alone.
    async fetchLastResult() {
      const { resultAtStart } = this;
      const isFetched = await this.$apollo.queries.syncStatus
        .refetch()
        .then(() => true)
        .catch(() => false);

      if (this.resultAtStart !== resultAtStart) return;

      this.stopAwaitingResult();

      // Only the "Sync started" message promises an update. A dismissed message stays dismissed.
      if (this.notice?.variant !== 'info') return;

      this.notice = isFetched
        ? {
            variant: 'info',
            message: s__(
              'WorkforceSyncStatus|The sync status has not changed yet. Reload the page later to check again.',
            ),
          }
        : {
            variant: 'danger',
            message: s__(
              'WorkforceSyncStatus|Could not check the sync status. Reload the page to check again.',
            ),
          };
    },
    stopAwaitingResult() {
      clearTimeout(this.pollTimeout);
      Visibility.unbind(this.lastFetchListenerId);
      this.$apollo.queries.syncStatus.stopPolling();
      this.unbindPolling?.();
      this.unbindPolling = null;
      this.resultAtStart = null;
    },
    retry() {
      this.hasLoadError = false;
      // A failed refetch also rejects here; the query's error hook already handles it.
      this.$apollo.queries.syncStatus.refetch().catch(() => {});
    },
    async startSync() {
      this.isStarting = true;
      this.notice = null;

      try {
        // A sync may have finished since the status was loaded, and its result must not end the wait.
        // The query's error hook handles a failed refetch, and the sync starts anyway.
        await this.$apollo.queries.syncStatus.refetch().catch(() => {});
        if (!this.syncStatus) return;

        const { data } = await this.$apollo.mutate({
          mutation: workforceSyncCreateMutation,
          variables: { groupPath: this.groupFullPath },
        });
        const { errors } = data.workforceSyncCreate;

        if (errors.length) {
          this.notice = { variant: 'danger', message: errors.join(' ') };
        } else {
          this.notice = {
            variant: 'info',
            message: s__(
              'WorkforceSyncStatus|Sync started. The status updates when the sync finishes.',
            ),
          };
          this.awaitResult();
        }
      } catch (error) {
        this.notice = {
          variant: 'danger',
          message: s__('WorkforceSyncStatus|Could not start the sync. Try again.'),
        };
        Sentry.captureException(error);
      } finally {
        this.isStarting = false;
      }
    },
  },
};
</script>

<template>
  <div v-if="isVisible">
    <h2 class="gl-heading-3 !gl-mb-2">{{ s__('WorkforceSyncStatus|Sync status') }}</h2>

    <gl-alert
      v-if="showLoadError"
      variant="danger"
      :dismissible="false"
      :primary-button-text="s__('WorkforceSyncStatus|Try again')"
      data-testid="sync-load-error"
      @primary-action="retry"
    >
      {{ s__('WorkforceSyncStatus|Could not load the sync status.') }}
    </gl-alert>

    <gl-loading-icon v-else-if="isLoading" size="md" class="gl-inline-block" />

    <template v-else-if="syncStatus">
      <p class="gl-mb-4 gl-text-subtle" aria-live="polite" data-testid="sync-status-text">
        <template v-if="hasSucceeded">
          <gl-sprintf :message="s__('WorkforceSyncStatus|Last synced %{timeAgo}.')">
            <template #timeAgo>
              <time-ago-tooltip :time="syncStatus.lastSuccessfulSyncAt" />
            </template>
          </gl-sprintf>
          {{ matchedText }} {{ unmatchedText }}
        </template>
        <template v-else-if="hasFailed">
          {{ s__('WorkforceSyncStatus|Last sync failed.') }}
          <gl-sprintf
            v-if="syncStatus.lastSuccessfulSyncAt"
            :message="s__('WorkforceSyncStatus|Last successful sync %{timeAgo}.')"
          >
            <template #timeAgo>
              <time-ago-tooltip :time="syncStatus.lastSuccessfulSyncAt" />
            </template>
          </gl-sprintf>
        </template>
        <template v-else>{{ s__('WorkforceSyncStatus|Not synced yet.') }}</template>
      </p>

      <gl-alert
        v-if="notice"
        :variant="notice.variant"
        class="gl-mb-4"
        data-testid="sync-notice"
        @dismiss="notice = null"
      >
        {{ notice.message }}
      </gl-alert>

      <div v-if="canSync" class="gl-flex gl-flex-wrap gl-items-center gl-gap-3">
        <gl-button :loading="isStarting" data-testid="sync-now-button" @click="startSync">
          {{ s__('WorkforceSyncStatus|Sync now') }}
        </gl-button>
        <span class="gl-text-subtle" data-testid="sync-now-note">{{
          s__('WorkforceSyncStatus|Uses the saved settings.')
        }}</span>
      </div>
    </template>
  </div>
</template>
