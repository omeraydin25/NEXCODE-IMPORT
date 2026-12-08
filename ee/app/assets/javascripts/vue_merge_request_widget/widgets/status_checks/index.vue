<script>
import * as Sentry from '~/sentry/sentry_browser_wrapper';

import { __, s__ } from '~/locale';
import axios from '~/lib/utils/axios_utils';
import { joinPaths } from '~/lib/utils/url_utility';
import { HTTP_STATUS_UNPROCESSABLE_ENTITY } from '~/lib/utils/http_status';
import {
  STATUS_CHECKS_ROUTE,
  CLICK_VIEW_REPORT_ON_MERGE_REQUEST_WIDGET,
  TRACKING_LABEL_BY_ROUTE,
} from '~/merge_requests/reports/constants';
import { InternalEvents } from '~/tracking';
import { EXTENSION_ICONS } from '~/vue_merge_request_widget/constants';
import * as StatusCheckRetryApi from 'ee/api/status_check_api';
import Poll from '~/lib/utils/poll';
import {
  responseHasPendingChecks,
  statusChecksSummary,
} from 'ee/vue_merge_request_widget/widgets/status_checks/utils';
import MrWidget from '~/vue_merge_request_widget/components/widget/widget.vue';
import { helpPagePath } from '~/helpers/help_page_helper';

import { getFailedChecksWithLoadingState, mapStatusCheckResponse } from './mappers';

export default {
  name: 'WidgetStatusChecks',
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
      collapsedData: {},
      loadingState: undefined,
      hasError: false,
      poll: null,
    };
  },
  computed: {
    summary() {
      return statusChecksSummary(this.collapsedData);
    },
    apiStatusChecksPath() {
      return this.mr.apiStatusChecksPath;
    },
    statusIcon() {
      const { pending = [], failed = [] } = this.collapsedData;

      if (failed.length > 0) {
        return EXTENSION_ICONS.warning;
      }

      if (pending.length > 0) {
        return EXTENSION_ICONS.neutral;
      }

      return EXTENSION_ICONS.success;
    },
    reportPath() {
      return this.mr.reportsTabPath ? joinPaths(this.mr.reportsTabPath, STATUS_CHECKS_ROUTE) : '';
    },
    tertiaryButtons() {
      const actionButtons = [];

      if (this.reportPath) {
        actionButtons.push({
          text: s__('MrReports|View report'),
          href: this.reportPath,
          onClick: (action, event) => {
            // The reports tab is a route in the same app, so navigate without a page reload.
            event?.preventDefault();
            this.trackEvent(CLICK_VIEW_REPORT_ON_MERGE_REQUEST_WIDGET, {
              label: TRACKING_LABEL_BY_ROUTE[STATUS_CHECKS_ROUTE],
            });
            window.history.pushState(null, null, action.href);
            window.dispatchEvent(new PopStateEvent('popstate'));
          },
        });
      }

      if (this.hasError) {
        const isLoading = Boolean(this.loadingState);

        actionButtons.push({
          text: __('Retry'),
          onClick: () => this.startPolling(),
          loading: isLoading,
          disabled: isLoading,
        });
      }

      return actionButtons;
    },
    expandedData() {
      const { approved = [], pending = [], failed = [] } = this.collapsedData;
      return [...approved, ...pending, ...failed];
    },
  },
  mounted() {
    this.startPolling();
  },
  beforeUnmount() {
    this.stopPolling();
  },
  methods: {
    fetchStatusChecks() {
      if (Object.keys(this.collapsedData).length > 0) {
        this.loadingState = MrWidget.LOADING_STATE_STATUS_ICON;
      } else {
        this.loadingState = MrWidget.LOADING_STATE_COLLAPSED;
      }

      return axios.get(this.apiStatusChecksPath);
    },
    async retryStatusCheck(statusCheck) {
      const { failed } = this.collapsedData;
      const failedChecksWithLoading = getFailedChecksWithLoadingState(failed, statusCheck.id);
      this.collapsedData.failed = failedChecksWithLoading;
      this.loadingState = MrWidget.LOADING_STATE_STATUS_ICON;

      try {
        await StatusCheckRetryApi.mrStatusCheckRetry({
          projectId: this.mr.targetProjectId,
          mergeRequestId: this.mr.iid,
          externalStatusCheckId: statusCheck.id,
        });
        this.startPolling();
      } catch (err) {
        if (err?.response?.status === HTTP_STATUS_UNPROCESSABLE_ENTITY) {
          this.collapsedData = await this.fetchStatusChecks();
          return;
        }

        Sentry.captureException(err);
      }
    },
    startPolling() {
      this.stopPolling();

      this.poll = new Poll({
        resource: {
          fetchData: () => this.fetchStatusChecks(),
        },
        method: 'fetchData',
        successCallback: (response) => {
          this.loadingState = undefined;

          if (!responseHasPendingChecks(response)) {
            this.stopPolling();
          }

          this.collapsedData = mapStatusCheckResponse(
            response,
            {
              canRetry: this.mr.canRetryExternalStatusChecks,
            },
            (statusCheck) => this.retryStatusCheck(statusCheck),
          );
          this.$emit('loaded', this.collapsedData.failed.length, this.statusIcon);
        },
        errorCallback: (e) => {
          this.loadingState = undefined;
          this.setCollapsedError(e);
        },
      });

      this.poll.makeDelayedRequest(1);
    },
    stopPolling() {
      this.poll?.stop();
      this.poll = null;
    },
    setCollapsedError(err) {
      this.hasError = true;
      this.$emit('loaded', 0, EXTENSION_ICONS.failed);
      Sentry.captureException(err);
    },
  },
  helpPopover: {
    options: {
      title: s__('StatusCheck|What is status check?'),
    },
    content: {
      text: s__(
        'StatusCheck|Status checks are API calls to external systems that request the status of an external requirement.',
      ),
      learnMorePath: helpPagePath('user/project/merge_requests/status_checks'),
    },
  },
};
</script>

<template>
  <mr-widget
    :level="level"
    :error-text="s__('StatusCheck|Failed to load status checks')"
    :has-error="hasError"
    :status-icon-name="statusIcon"
    :loading-text="s__('StatusCheck|Status checks are being fetched')"
    :loading-state="loadingState"
    :action-buttons="tertiaryButtons"
    :help-popover="$options.helpPopover"
    :widget-name="$options.name"
    :summary="summary"
    :content="expandedData"
    data-testid="info-status-checks"
    is-collapsible
    :expand-button-label="s__('StatusCheck|Expand status checks')"
    :collapse-button-label="s__('StatusCheck|Collapse status checks')"
  />
</template>
