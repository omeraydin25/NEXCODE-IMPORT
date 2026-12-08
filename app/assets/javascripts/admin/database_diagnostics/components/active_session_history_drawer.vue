<script>
import { GlAlert, GlButton, GlDrawer, GlSkeletonLoader, GlTooltipDirective } from '@gitlab/ui';
import { debounce, uniqueId } from 'lodash-es';
import axios from '~/lib/utils/axios_utils';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS, DRAWER_Z_INDEX } from '~/lib/utils/constants';
import { localeDateFormat } from '~/lib/utils/datetime_utility';
import { getContentWrapperHeight } from '~/lib/utils/dom_utils';
import { activeSessionHistoryQueriesAdminDatabaseDiagnosticsPath } from '~/lib/utils/path_helpers/instance_admin';
import { s__, sprintf } from '~/locale';
import { activeSessionHistoryErrorMessage, assertJson } from '../utils';
import ActiveSessionHistoryQueries from './active_session_history_queries.vue';

export default {
  name: 'ActiveSessionHistoryDrawer',
  components: { ActiveSessionHistoryQueries, GlAlert, GlButton, GlDrawer, GlSkeletonLoader },
  directives: { GlTooltip: GlTooltipDirective },
  props: {
    // { waitEventType, from, to, isBusiest } with from and to in milliseconds, or null when closed.
    selection: {
      type: Object,
      required: false,
      default: null,
    },
    hasPrevious: {
      type: Boolean,
      required: false,
      default: false,
    },
    hasNext: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['close', 'move'],
  data() {
    return {
      isLoading: false,
      error: null,
      response: null,
      isReading: false,
      focusedElement: null,
      titleId: uniqueId('active-session-history-drawer-title-'),
    };
  },
  computed: {
    headerHeight() {
      return getContentWrapperHeight();
    },
    title() {
      return sprintf(s__('DatabaseDiagnostics|Queries behind %{waitEventType}'), {
        waitEventType: this.selection.waitEventType,
      });
    },
    timeRange() {
      const { from, to } = this.selection;

      return localeDateFormat.asDateTime.formatRange(new Date(from), new Date(to));
    },
    timeCaption() {
      if (!this.selection.isBusiest) return s__('DatabaseDiagnostics|The time you selected.');

      return sprintf(
        s__('DatabaseDiagnostics|When %{waitEventType} was highest in the time range you chose.'),
        { waitEventType: this.selection.waitEventType },
      );
    },
    queries() {
      return this.response?.queries_available ? this.response.queries : [];
    },
  },
  watch: {
    selection: {
      handler(selection, previous) {
        if (!selection) {
          // An immediate watcher runs before created(), so the debounce may not exist yet.
          this.debouncedRead?.cancel();
          if (previous) this.$nextTick(() => this.focusedElement?.focus());
          return;
        }

        this.isLoading = true;
        this.error = null;
        this.response = null;
        if (previous) {
          this.debouncedRead();
        } else {
          this.read();
        }

        // Moving to other minutes keeps focus on the arrow that moved it.
        if (!previous || !this.$refs.drawer?.$el?.contains(document.activeElement)) {
          this.focusDrawer();
        }
      },
      immediate: true,
    },
  },
  created() {
    // Each read scans raw samples on the primary, and aborting one only frees the browser:
    // the primary still finishes the scan. So moves through the minutes are debounced,
    // and only one read runs at a time.
    this.debouncedRead = debounce(this.read, DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
  },
  beforeUnmount() {
    this.debouncedRead.cancel();
    // A read still running when the tab closes must not start another.
    this.isDestroyed = true;
  },
  methods: {
    focusDrawer() {
      this.focusedElement = document.activeElement;
      this.$nextTick(() =>
        this.$refs.drawer?.$el?.querySelector('.gl-drawer-close-button')?.focus(),
      );
    },
    async read() {
      // The read that is running starts the next one when it ends, for the minutes chosen by then.
      if (this.isReading) return;

      const requested = this.selection;
      const { waitEventType, from, to } = requested;
      let data;
      let error = null;

      this.isReading = true;
      this.isLoading = true;
      this.error = null;
      this.response = null;

      try {
        ({ data } = await axios.get(
          activeSessionHistoryQueriesAdminDatabaseDiagnosticsPath({ format: 'json' }),
          {
            params: {
              wait_event_type: waitEventType,
              from: new Date(from).toISOString(),
              to: new Date(to).toISOString(),
            },
          },
        ));
        assertJson(data, 'queries_available');
      } catch (caught) {
        error = caught;
      }

      this.isReading = false;
      if (this.isDestroyed || !this.selection) return;

      if (this.selection !== requested) {
        this.debouncedRead.cancel();
        this.read();
        return;
      }

      if (error) {
        this.error = activeSessionHistoryErrorMessage(
          error,
          s__('DatabaseDiagnostics|Failed to load the queries. Try again.'),
        );
      } else {
        this.response = data;
      }
      this.isLoading = false;
    },
  },
  DRAWER_Z_INDEX,
};
</script>

<template>
  <gl-drawer
    ref="drawer"
    :open="Boolean(selection)"
    :header-height="headerHeight"
    header-sticky
    :z-index="$options.DRAWER_Z_INDEX"
    :aria-labelledby="titleId"
    @close="$emit('close')"
  >
    <template #title>
      <div v-if="selection">
        <h2 :id="titleId" class="gl-heading-3 gl-mb-2" data-testid="drawer-title">{{ title }}</h2>
        <div class="gl-flex gl-items-center gl-gap-2">
          <gl-button
            v-gl-tooltip
            icon="chevron-left"
            category="tertiary"
            size="small"
            :title="s__('DatabaseDiagnostics|Previous 5 minutes')"
            :aria-label="s__('DatabaseDiagnostics|Previous 5 minutes')"
            :disabled="!hasPrevious"
            data-testid="drawer-previous"
            @click="$emit('move', -1)"
          />
          <span class="gl-text-subtle" aria-live="polite" data-testid="drawer-time-range">
            {{ timeRange }}
          </span>
          <gl-button
            v-gl-tooltip
            icon="chevron-right"
            category="tertiary"
            size="small"
            :title="s__('DatabaseDiagnostics|Next 5 minutes')"
            :aria-label="s__('DatabaseDiagnostics|Next 5 minutes')"
            :disabled="!hasNext"
            data-testid="drawer-next"
            @click="$emit('move', 1)"
          />
        </div>
        <p class="gl-mb-0 gl-mt-2 gl-text-sm gl-text-subtle" data-testid="drawer-time-caption">
          {{ timeCaption }}
        </p>
      </div>
    </template>

    <template v-if="selection">
      <div>
        <gl-skeleton-loader v-if="isLoading" :lines="4" />

        <gl-alert
          v-else-if="error"
          variant="danger"
          :dismissible="false"
          :primary-button-text="__('Retry')"
          data-testid="queries-error-alert"
          @primary-action="read"
        >
          {{ error }}
        </gl-alert>

        <p
          v-else-if="response && !response.queries_available"
          class="gl-mb-0"
          data-testid="queries-unavailable"
        >
          {{
            s__(
              'DatabaseDiagnostics|The raw samples for these minutes are no longer kept, so their queries cannot be shown.',
            )
          }}
        </p>

        <p v-else-if="response && !queries.length" class="gl-mb-0" data-testid="no-queries">
          {{ s__('DatabaseDiagnostics|No queries for this wait event type in these minutes.') }}
        </p>

        <active-session-history-queries v-else-if="queries.length" :queries="queries" list />
      </div>
    </template>
  </gl-drawer>
</template>
