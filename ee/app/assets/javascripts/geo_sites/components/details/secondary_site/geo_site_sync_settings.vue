<script>
import { timeIntervalInWords } from '~/lib/utils/datetime_utility';
import { sprintf, __, s__ } from '~/locale';

export default {
  name: 'GeoSiteSyncSettings',
  props: {
    site: {
      type: Object,
      required: true,
    },
  },

  computed: {
    syncType() {
      if (this.site.selectiveSyncType === null || this.site.selectiveSyncType === '') {
        return __('Full');
      }

      // Renaming namespaces to groups in the UI for Geo Selective Sync
      const syncLabel =
        this.site.selectiveSyncType === 'namespaces' ? __('groups') : this.site.selectiveSyncType;

      return sprintf(s__('Geo|Selective (%{syncLabel})'), { syncLabel });
    },
    eventTimestampEmpty() {
      return !this.site.lastEventTimestamp || !this.site.cursorLastEventTimestamp;
    },
    syncLagInSeconds() {
      return this.site.lastEventTimestamp - this.site.cursorLastEventTimestamp;
    },
    syncStatusEventInfo() {
      const timeAgoStr = timeIntervalInWords(this.syncLagInSeconds);
      const pendingEvents = this.site.lastEventId - this.site.cursorLastEventId;

      return sprintf(s__('Geo|%{timeAgoStr} (%{pendingEvents} events)'), {
        timeAgoStr,
        pendingEvents,
      });
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-items-center">
    <span class="gl-font-bold" data-testid="sync-type">{{ syncType }}</span>
    <span
      v-if="!eventTimestampEmpty"
      class="gl-ml-3 gl-text-sm gl-text-subtle"
      data-testid="sync-status-event-info"
    >
      {{ syncStatusEventInfo }}
    </span>
  </div>
</template>
