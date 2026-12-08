<script>
import { s__ } from '~/locale';
import axios from '~/lib/utils/axios_utils';
import { joinPaths } from '~/lib/utils/url_utility';
import {
  BROWSER_PERFORMANCE_ROUTE,
  CLICK_VIEW_REPORT_ON_MERGE_REQUEST_WIDGET,
  TRACKING_LABEL_BY_ROUTE,
} from '~/merge_requests/reports/constants';
import { InternalEvents } from '~/tracking';
import MrWidget from '~/vue_merge_request_widget/components/widget/widget.vue';
import { EXTENSION_ICONS } from '~/vue_merge_request_widget/constants';
import {
  browserPerformanceStatusIcon,
  browserPerformanceSummary,
  compareBrowserPerformanceMetrics,
} from './utils';

export default {
  name: 'WidgetBrowserPerformance',
  components: {
    MrWidget,
  },
  mixins: [InternalEvents.mixin()],
  props: {
    mr: {
      type: Object,
      required: true,
    },
    level: {
      type: Number,
      required: false,
      default: 1,
    },
  },
  emits: ['loaded'],
  data() {
    return {
      headMetrics: [],
      baseMetrics: [],
    };
  },
  computed: {
    comparedMetrics() {
      return compareBrowserPerformanceMetrics(this.headMetrics, this.baseMetrics);
    },
    statusIcon() {
      return browserPerformanceStatusIcon(this.comparedMetrics);
    },
    summary() {
      return browserPerformanceSummary(this.comparedMetrics);
    },
    shouldCollapse() {
      return this.content.length > 0;
    },
    content() {
      const { improved, degraded, same } = this.comparedMetrics;

      return [...improved, ...degraded, ...same];
    },
    hasReportsTab() {
      return Boolean(this.mr.reportsTabPath);
    },
    actionButtons() {
      if (!this.hasReportsTab) {
        return [];
      }

      return [
        {
          text: s__('MrReports|View report'),
          href: joinPaths(this.mr.reportsTabPath, BROWSER_PERFORMANCE_ROUTE),
          onClick: (action, e) => {
            e.preventDefault();
            this.trackEvent(CLICK_VIEW_REPORT_ON_MERGE_REQUEST_WIDGET, {
              label: TRACKING_LABEL_BY_ROUTE[BROWSER_PERFORMANCE_ROUTE],
            });
            window.history.pushState(null, null, action.href);
            window.dispatchEvent(new PopStateEvent('popstate'));
          },
        },
      ];
    },
  },
  methods: {
    onFetchFailed(error) {
      this.$emit('loaded', 0, EXTENSION_ICONS.failed);
      throw error;
    },
    fetchHeadAndBaseReports() {
      const { head_path: headPath, base_path: basePath } = this.mr.browserPerformance;

      const endpoints = [headPath, basePath];
      let pendingRequests = endpoints.length;

      return endpoints.map((endpoint) => () => {
        return axios
          .get(endpoint)
          .then((response) => {
            if (endpoint === headPath) {
              this.headMetrics = response.data;
            } else if (endpoint === basePath) {
              this.baseMetrics = response.data;
            }

            pendingRequests -= 1;
            if (pendingRequests === 0) {
              this.$emit('loaded', this.comparedMetrics.degraded.length, this.statusIcon);
            }

            return response;
          })
          .catch(this.onFetchFailed);
      });
    },
  },
};
</script>
<template>
  <mr-widget
    :level="level"
    :action-buttons="actionButtons"
    :status-icon-name="statusIcon"
    :loading-text="s__('ciReport|Browser performance test metrics results are being parsed')"
    :widget-name="$options.name"
    :is-collapsible="hasReportsTab ? false : shouldCollapse"
    :expand-button-label="s__('ciReport|Expand browser performance details')"
    :collapse-button-label="s__('ciReport|Collapse browser performance details')"
    :fetch-collapsed-data="fetchHeadAndBaseReports"
    :summary="summary"
    :content="content"
    multi-polling
  />
</template>
