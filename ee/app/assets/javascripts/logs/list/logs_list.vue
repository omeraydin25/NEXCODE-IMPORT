<script>
import { GlLoadingIcon, GlButton, GlSprintf, GlLink } from '@gitlab/ui';
import { throttle } from 'lodash-es';
import { s__ } from '~/locale';
import { createAlert } from '~/alert';
import { contentTop } from '~/lib/utils/common_utils';
import UrlSync from '~/vue_shared/components/url_sync.vue';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import axios from '~/lib/utils/axios_utils';
import { queryToObject } from '~/lib/utils/url_utility';
import { DOCS_URL } from '~/constants';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import ObservabilityNoDataEmptyState from '~/observability/components/observability_no_data_empty_state.vue';
import { InternalEvents } from '~/tracking';
import { VIEW_LOGS_PAGE } from '../events';
import LogsTable from './logs_table.vue';
import LogsDrawer from './logs_drawer.vue';
import LogsFilteredSearch from './filter_bar/logs_filtered_search.vue';
import { queryToFilterObj, filterObjToQuery, selectedLogQueryObject } from './filter_bar/filters';
import LogsVolume from './logs_volume.vue';

const PAGE_SIZE = 100;

const OPEN_DRAWER_QUERY_PARAM = 'drawerOpen';

export default {
  name: 'LogsList',
  components: {
    PageHeading,
    GlLoadingIcon,
    LogsTable,
    LogsDrawer,
    GlButton,
    GlSprintf,
    LogsFilteredSearch,
    UrlSync,
    LogsVolume,
    GlLink,
    ObservabilityNoDataEmptyState,
  },
  mixins: [InternalEvents.mixin()],
  docsLink: `${DOCS_URL}/development/logs`,
  props: {
    observabilityClient: {
      required: true,
      type: Object,
    },
    tracingIndexUrl: {
      type: String,
      required: true,
    },
    createIssueUrl: {
      required: true,
      type: String,
    },
    projectFullPath: {
      type: String,
      required: true,
    },
  },
  data() {
    const { [OPEN_DRAWER_QUERY_PARAM]: shouldOpenDrawer } = queryToObject(window.location.search);
    return {
      loadingLogs: false,
      loadingMetadata: false,
      fetchLogsAbortController: null,
      fetchMetatadataAbortController: null,
      logs: [],
      metadata: {},
      filters: queryToFilterObj(window.location.search),
      shouldOpenDrawer: shouldOpenDrawer === 'true',
      selectedLog: null,
      nextPageToken: null,
      logsVolumeChartHeight: 0,
    };
  },
  computed: {
    query() {
      if (this.selectedLog) {
        return {
          ...selectedLogQueryObject(this.selectedLog),
          [OPEN_DRAWER_QUERY_PARAM]: true,
        };
      }
      return { ...filterObjToQuery(this.filters), [OPEN_DRAWER_QUERY_PARAM]: undefined };
    },
    logsSearchMetadata() {
      return this.metadata.summary;
    },
    logsVolumeCount() {
      return this.metadata.severity_numbers_counts ?? [];
    },
  },
  created() {
    this.fetchLogs();
    this.fetchMetadata();
  },
  mounted() {
    this.trackEvent(VIEW_LOGS_PAGE);

    this.$nextTick(() => this.resize());
    this.resizeThrottled = throttle(() => {
      this.resize();
    }, DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
    window.addEventListener('resize', this.resizeThrottled);
  },
  beforeUnmount() {
    window.removeEventListener('resize', this.resizeThrottled);
  },
  methods: {
    async fetchLogs() {
      if (this.fetchLogsAbortController) {
        this.fetchLogsAbortController.abort();
        this.fetchLogsAbortController = null;
      }
      try {
        this.loadingLogs = true;
        this.fetchLogsAbortController = new AbortController();
        const { logs, nextPageToken } = await this.observabilityClient.fetchLogs({
          pageToken: this.nextPageToken,
          pageSize: PAGE_SIZE,
          filters: this.filters,
          abortController: this.fetchLogsAbortController,
        });
        this.logs = [...this.logs, ...logs];
        this.nextPageToken = nextPageToken ?? null;
        this.fetchLogsAbortController = null;
        this.loadingLogs = false;
        if (this.shouldOpenDrawer) {
          this.shouldOpenDrawer = false;
          const [selectedFingerprint] = this.filters.attributes?.fingerprint || [];
          if (selectedFingerprint?.value) {
            this.selectLog(selectedFingerprint?.value);
          }
        }
      } catch (e) {
        if (!axios.isCancel(e)) {
          this.loadingLogs = false;
          createAlert({
            message: s__('ObservabilityLogs|Failed to load logs.'),
          });
        }
      }
    },
    async fetchMetadata() {
      if (this.fetchMetatadataAbortController) {
        this.fetchMetatadataAbortController.abort();
        this.fetchMetatadataAbortController = null;
      }
      try {
        this.loadingMetadata = true;
        this.fetchMetatadataAbortController = new AbortController();
        this.metadata = await this.observabilityClient.fetchLogsSearchMetadata({
          filters: this.filters,
          abortController: this.fetchMetatadataAbortController,
        });
        this.fetchMetatadataAbortController = null;
        this.loadingMetadata = false;
      } catch (e) {
        if (!axios.isCancel(e)) {
          this.loadingMetadata = false;
          createAlert({
            message: s__('ObservabilityLogs|Failed to load metadata.'),
          });
        }
      }
    },
    onToggleDrawer({ fingerprint }) {
      if (this.selectedLog?.fingerprint === fingerprint) {
        this.closeDrawer();
      } else {
        this.selectLog(fingerprint);
      }
    },
    selectLog(fingerprint) {
      const log = this.logs.find((s) => s.fingerprint === fingerprint);
      this.selectedLog = log;
    },
    closeDrawer() {
      this.selectedLog = null;
    },
    loadMore() {
      this.fetchLogs();
    },
    onFilter({ dateRange, attributes }) {
      this.nextPageToken = null;
      this.logs = [];
      this.metadata = {};
      this.filters = {
        dateRange,
        attributes,
      };
      this.closeDrawer();
      this.fetchLogs();
      this.fetchMetadata();
    },
    resize() {
      const searchBarHeight = this.$refs.filteredSearch.$el.clientHeight;
      const containerHeight = window.innerHeight - contentTop() - searchBarHeight;
      // volume chart should be 20% of the container
      this.logsVolumeChartHeight = Math.max(100, (containerHeight * 20) / 100);
    },
  },
};
</script>

<template>
  <div class="gl-mx-6">
    <url-sync :query="query" />

    <header>
      <page-heading :heading="s__('ObservabilityLogs|Logs')">
        <template #description>
          <gl-sprintf
            :message="
              s__(
                'ObservabilityLogs|Monitor log events captured from your systems. Send log data to this project using OpenTelemetry. %{docsLink}',
              )
            "
          >
            <template #docsLink>
              <gl-link target="_blank" :href="$options.docsLink">
                <span>{{ s__('ObservabilityLogs|Learn more.') }}</span>
              </gl-link>
            </template>
          </gl-sprintf>
        </template>
      </page-heading>
    </header>

    <logs-filtered-search
      ref="filteredSearch"
      :date-range-filter="filters.dateRange"
      :attributes-filters="filters.attributes"
      :search-metadata="logsSearchMetadata"
      @filter="onFilter"
    />

    <logs-volume
      :logs-count="logsVolumeCount"
      :loading="loadingMetadata"
      :height="logsVolumeChartHeight"
    />

    <div v-if="loadingLogs && logs.length === 0" class="gl-py-5">
      <gl-loading-icon size="lg" />
    </div>

    <template v-else>
      <observability-no-data-empty-state v-if="!logs.length && !nextPageToken" />
      <logs-table v-else-if="logs.length" :logs="logs" @log-selected="onToggleDrawer" />

      <div class="gl-mt-5 gl-flex gl-items-center gl-justify-center gl-gap-3">
        <span v-if="logs.length" data-testid="logs-count-legend">
          <gl-sprintf :message="s__('ObservabilityLogs|Showing %{count} logs')">
            <template #count>{{ logs.length }}</template>
          </gl-sprintf>
        </span>
        <gl-button
          v-if="nextPageToken"
          data-testid="load-more-button"
          size="small"
          category="tertiary"
          variant="confirm"
          :loading="loadingLogs"
          @click="loadMore"
        >
          {{ __('Load more') }}
        </gl-button>
      </div>
    </template>

    <logs-drawer
      :log="selectedLog"
      :open="Boolean(selectedLog)"
      :tracing-index-url="tracingIndexUrl"
      :create-issue-url="createIssueUrl"
      :project-full-path="projectFullPath"
      @close="closeDrawer"
    />
  </div>
</template>
