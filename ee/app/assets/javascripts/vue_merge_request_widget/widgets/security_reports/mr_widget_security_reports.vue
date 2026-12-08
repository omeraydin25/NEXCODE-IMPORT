<script>
import { joinPaths } from '~/lib/utils/url_utility';
import {
  SECURITY_SCAN_ROUTE,
  CLICK_VIEW_REPORT_ON_MERGE_REQUEST_WIDGET,
  TRACKING_LABEL_BY_ROUTE,
} from '~/merge_requests/reports/constants';
import { InternalEvents } from '~/tracking';
import MrWidget from '~/vue_merge_request_widget/components/widget/widget.vue';
import { s__ } from '~/locale';
import enabledScansQuery from 'ee/vue_merge_request_widget/queries/enabled_scans.query.graphql';
import SummaryHighlights from 'ee/vue_shared/security_reports/components/summary_highlights.vue';
import {
  EXTENSION_ICONS,
  SECURITY_SCAN_TO_REPORT_TYPE,
} from '~/vue_merge_request_widget/constants';
import { helpPagePath } from '~/helpers/help_page_helper';
import SmartInterval from '~/smart_interval';
import { CRITICAL, HIGH } from 'ee/vulnerabilities/constants';
import { MANUAL_STATUS } from '~/ci/constants';
import findingReportsComparerQuery from 'ee/vue_merge_request_widget/queries/finding_reports_comparer.query.graphql';
import {
  HTTP_STATUS_INTERNAL_SERVER_ERROR,
  HTTP_STATUS_OK,
  HTTP_STATUS_ACCEPTED,
} from '~/lib/utils/http_status';
import SummaryText, { MAX_NEW_VULNERABILITIES } from './summary_text.vue';
import { i18n } from './i18n';
import {
  highlightsFromReport,
  isReportNotCompared,
  reportsFromScanTypes,
  sumReports,
  transformToEnabledScans,
} from './utils';

const POLL_INTERVAL = 3000;
const MAX_POLL_INTERVAL = 30000;

export default {
  name: 'WidgetSecurityReports',
  components: {
    MrWidget,
    SummaryText,
    SummaryHighlights,
  },
  i18n,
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
  emits: ['loaded', 'empty'],
  data() {
    return {
      isLoading: true,
      hasAtLeastOneReportWithMaxNewVulnerabilities: false,
      topLevelErrorMessage: '',
      /**
       * Example data structure with all available fields:
       *
       * {
       *   full: {
       *     SAST: {
       *       reportType: 'SAST',
       *       numberOfNewFindings: 2,
       *       added: [Array], // typeof Finding
       *     }
       *   }
       * }
       */
      reportsByScanType: {
        full: {},
        partial: {},
      },
      enabledScans: {
        partial: {},
        full: this.mr.enabledReports || {},
      },
      enabledScansTransformed: [],
      scansReady: false,
    };
  },
  computed: {
    /**
     * Returns an array of reports in the following format:
     *
     * [
     *   { reportType: 'SAST', full: Report, partial: Report },
     *   { reportType: 'DAST', full: Report, partial: Report },
     *   // ...
     * ]
     */
    reports() {
      return reportsFromScanTypes(this.reportsByScanType);
    },

    highlights() {
      const initialHighlights = {
        [HIGH]: 0,
        [CRITICAL]: 0,
        other: 0,
      };

      return this.reports.reduce(
        (acc, report) => highlightsFromReport(report, acc),
        initialHighlights,
      );
    },

    totalNewFindings() {
      return sumReports(this.reports, 'numberOfNewFindings');
    },

    allReportsNotCompared() {
      return this.reports.length > 0 && this.reports.every(isReportNotCompared);
    },

    statusIconName() {
      if (this.totalNewFindings > 0) {
        return EXTENSION_ICONS.warning;
      }

      if (this.topLevelErrorMessage) {
        return EXTENSION_ICONS.error;
      }

      return EXTENSION_ICONS.success;
    },

    actionButtons() {
      return [
        {
          text: s__('MrReports|View report'),
          href: joinPaths(this.mr.reportsTabPath, SECURITY_SCAN_ROUTE),
          onClick: (action, e) => {
            e.preventDefault();
            this.trackEvent(CLICK_VIEW_REPORT_ON_MERGE_REQUEST_WIDGET, {
              label: TRACKING_LABEL_BY_ROUTE[SECURITY_SCAN_ROUTE],
            });
            window.history.pushState(null, null, action.href);
            window.dispatchEvent(new PopStateEvent('popstate'));
          },
        },
      ];
    },

    hasEnabledScans() {
      // clusterImageScanning is excluded as it scans existing clusters rather than MR-specific changes
      const scanTypesWithoutClusterImageScanning = Object.keys(SECURITY_SCAN_TO_REPORT_TYPE).filter(
        (scanType) => scanType !== 'clusterImageScanning',
      );

      return scanTypesWithoutClusterImageScanning.some(
        (scanType) => this.enabledScans.full[scanType] || this.enabledScans.partial[scanType],
      );
    },

    // A blocked pipeline holds back jobs that need its manual job until someone plays it.
    isPipelineBlocked() {
      return this.mr.pipelineDetailedStatus?.group === MANUAL_STATUS;
    },

    isWaitingForBlockedPipeline() {
      return this.isPipelineBlocked && !this.scansReady && this.hasEnabledScans;
    },

    shouldRenderMrWidget() {
      if (this.isLoadingEnabledScans || this.isWaitingForBlockedPipeline) {
        return false;
      }

      return !this.mr.isPipelineActive && this.hasEnabledScans;
    },

    isLoadingEnabledScans() {
      return this.$apollo.queries.enabledScans?.loading || this.$options.pollingInterval;
    },
    rendersRow() {
      return Boolean(
        this.shouldRenderMrWidget || this.isLoadingEnabledScans || this.isWaitingForBlockedPipeline,
      );
    },
  },

  apollo: {
    enabledScans: {
      query: enabledScansQuery,
      variables() {
        return {
          fullPath: this.mr.targetProjectFullPath,
          pipelineIid: this.mr.pipeline?.iid,
        };
      },
      context: {
        featureCategory: 'vulnerability_management',
      },
      update({ project }) {
        // Return early if pipeline is not defined
        if (!project?.pipeline) {
          return { full: {}, partial: {} };
        }

        const scans = project.pipeline;

        // We need to check only one of these because they make the same query in the backend
        this.scansReady = scans.enabledSecurityScans?.ready === true;

        if (this.scansReady || this.isPipelineBlocked) {
          this.stopPolling();
        } else if (!this.$options.pollingInterval) {
          this.initPolling();
        }

        this.enabledScansTransformed = transformToEnabledScans(scans);

        return {
          full: scans.enabledSecurityScans || {},
          partial: scans.enabledPartialSecurityScans || {},
        };
      },
      error() {
        this.topLevelErrorMessage = s__(
          'ciReport|Error while fetching enabled scans. Please try again later.',
        );
      },
      skip() {
        return (
          !this.mr.pipeline?.iid ||
          !this.mr.targetProjectFullPath ||
          Boolean(this.mr.pipeline.active)
        );
      },
    },
  },
  watch: {
    isPipelineBlocked(isBlocked) {
      const query = this.$apollo.queries.enabledScans;

      if (!isBlocked && !this.scansReady && !query.skip && !this.$options.pollingInterval) {
        this.initPolling();
      }
    },
  },
  created() {
    this.$watch(
      () => this.rendersRow,
      (rendersRow) => this.$emit('empty', !rendersRow),
      { immediate: true },
    );
    this.$watch(
      () => this.isWaitingForBlockedPipeline,
      (isWaiting) => {
        if (isWaiting) {
          this.$emit('loaded', 0, EXTENSION_ICONS.neutral);
        }
      },
      { immediate: true },
    );
  },
  beforeUnmount() {
    if (this.$options.pollingInterval) {
      this.$options.pollingInterval.destroy();
    }
  },
  methods: {
    initPolling() {
      this.$options.pollingInterval = new SmartInterval({
        callback: () => this.$apollo.queries.enabledScans.refetch(),
        startingInterval: POLL_INTERVAL,
        maxInterval: MAX_POLL_INTERVAL,
        incrementByFactorOf: 1.5,
        immediateExecution: true,
      });
    },

    stopPolling() {
      if (!this.$options.pollingInterval) return;

      this.$options.pollingInterval.destroy();
      this.$options.pollingInterval = undefined;
    },

    handleIsLoading(value) {
      this.isLoading = value;

      if (!value) {
        const hasFailedReport = this.reports.some(
          ({ full, partial }) => full?.error || partial?.error,
        );

        this.$emit(
          'loaded',
          this.totalNewFindings,
          hasFailedReport ? EXTENSION_ICONS.failed : this.statusIconName,
        );
      }
    },

    fetchCollapsedData() {
      return this.enabledScansTransformed.map(({ reportType, scanMode }) => () => {
        return this.fetchFindingReports(reportType, scanMode);
      });
    },

    fetchFindingReports(reportType, scanMode = 'FULL') {
      const scanModeKey = scanMode === 'PARTIAL' ? 'partial' : 'full';

      return this.$apollo
        .query({
          query: findingReportsComparerQuery,
          context: {
            featureCategory: 'vulnerability_management',
          },
          variables: {
            fullPath: this.mr.targetProjectFullPath,
            iid: String(this.mr.iid),
            reportType,
            scanMode,
          },
          fetchPolicy: 'network-only',
        })
        .then((result) => {
          const data = result.data?.project?.mergeRequest?.findingReportsComparer;

          if (data?.status !== 'PARSED') {
            // Need to pass "poll-interval" header to trigger MrWidget's polling mechanism
            return {
              headers: { 'poll-interval': POLL_INTERVAL },
              status: HTTP_STATUS_ACCEPTED,
              data: {},
            };
          }

          const added = data.report?.added || [];

          if (added.length === MAX_NEW_VULNERABILITIES) {
            this.hasAtLeastOneReportWithMaxNewVulnerabilities = true;
          }

          const report = {
            reportType,
            added,
            numberOfNewFindings: added.length,
            notCompared: data.report?.baseReportCreatedAt === null,
          };

          this.reportsByScanType[scanModeKey] = {
            ...this.reportsByScanType[scanModeKey],
            [reportType]: report,
          };
          // Pass empty header (no "poll-interval") to stop MrWidget's polling mechanism
          return { headers: {}, status: HTTP_STATUS_OK, data: report };
        })
        .catch((error) => {
          const report = { reportType, error: true };

          this.reportsByScanType[scanModeKey] = {
            ...this.reportsByScanType[scanModeKey],
            [reportType]: report,
          };

          if (error.graphQLErrors?.some((err) => err.extensions?.code === 'PARSING_ERROR')) {
            this.topLevelErrorMessage = s__(
              'ciReport|Parsing schema failed. Check the validity of your .gitlab-ci.yml content.',
            );
          }

          return { headers: {}, status: HTTP_STATUS_INTERNAL_SERVER_ERROR, data: report };
        });
    },
  },
  widgetHelpPopover: {
    options: { title: i18n.helpPopoverTitle },
    content: {
      text: i18n.helpPopoverContent,
      learnMorePath: helpPagePath('user/application_security/detect/security_scanning_results', {
        anchor: 'merge-request-reports',
      }),
    },
  },
  pollingInterval: undefined,
};
</script>

<template>
  <mr-widget
    v-if="shouldRenderMrWidget"
    :level="level"
    :error-text="topLevelErrorMessage || $options.i18n.error"
    :has-error="Boolean(topLevelErrorMessage)"
    :fetch-collapsed-data="fetchCollapsedData"
    :status-icon-name="statusIconName"
    :widget-name="$options.name"
    :is-collapsible="false"
    :help-popover="$options.widgetHelpPopover"
    :action-buttons="actionButtons"
    multi-polling
    data-testid="vulnerability-report-grouped"
    @is-loading="handleIsLoading"
  >
    <template #summary>
      <summary-text
        :total-new-vulnerabilities="totalNewFindings"
        :is-loading="isLoading"
        :show-at-least-hint="hasAtLeastOneReportWithMaxNewVulnerabilities"
        :source-branch-only="allReportsNotCompared"
      />
      <summary-highlights v-if="!isLoading && totalNewFindings > 0" :highlights="highlights" />
    </template>
  </mr-widget>
  <!--
    We must fetch enabled scans before mounting the MR widget because the widget
    immediately calls `fetchCollapsedData` on mount. Since `fetchCollapsedData`
    needs the enabled scans result to determine which endpoints to query, we delay
    mounting until the enabled scans have been fetched.

    In order to display the loading state in the meantime, we mount this
    <mr-widget> component instead of the one above.
    -->
  <mr-widget
    v-else-if="isLoadingEnabledScans"
    key="mr-widget-loading"
    :level="level"
    :is-collapsible="false"
    :widget-name="$options.name"
    loading-state="collapsed"
    data-testid="vulnerability-report-grouped"
  >
    <template #summary>
      <summary-text is-loading :total-new-vulnerabilities="0" />
    </template>
  </mr-widget>
  <mr-widget
    v-else-if="isWaitingForBlockedPipeline"
    key="mr-widget-blocked-pipeline"
    :level="level"
    :is-collapsible="false"
    :widget-name="$options.name"
    :help-popover="$options.widgetHelpPopover"
    data-testid="vulnerability-report-grouped"
  >
    <template #summary>{{ $options.i18n.blockedPipeline }}</template>
  </mr-widget>
</template>
