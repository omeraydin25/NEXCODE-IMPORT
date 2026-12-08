import Visibility from 'visibilityjs';
import MRWidgetService from 'ee_else_ce/vue_merge_request_widget/services/mr_widget_service';
import MRWidgetStore from 'ee_else_ce/vue_merge_request_widget/stores/mr_widget_store';
import { TYPENAME_MERGE_REQUEST } from '~/graphql_shared/constants';
import { defaultClient } from '~/graphql_shared/issuable_client';
import { convertToGraphQLId, getIdFromGraphQLId } from '~/graphql_shared/utils';
import { observable } from '~/lib/utils/observable';
import {
  hasAccessibilityReport,
  hasBrowserPerformanceReport,
  hasCodeQualityReport,
  hasLicenseComplianceReport,
  hasLoadPerformanceReport,
  hasMetricsReport,
  hasStatusChecksReport,
  hasTestSummaryReport,
  hasTerraformReport,
} from 'ee_else_ce/merge_requests/reports/configured_reports';
import headPipelineSubscription from './queries/head_pipeline.subscription.graphql';

export const PIPELINE_STATE = {
  loading: 'LOADING',
  noPipeline: 'NO_PIPELINE',
  running: 'RUNNING',
  complete: 'COMPLETE',
};

// The reports tab and the tab count mount on the same page and want the same
// payload, so one store and one subscription serve both.
const state = observable('mr_reports_data', { mr: null });

// How long to wait for ActionCable to confirm the subscription, and before retrying a failed load.
const LOAD_TIMEOUT_MS = 5000;

let subscription = null;
let loadTimeout = null;
let consumers = 0;
let started = false;
let lastHeadPipeline;
let inFlight = null;
let refetchQueued = false;
let loadedEarly = false;
let visibilityListener = null;
let loadWhenShown = false;

const pipelineStateOf = (mr) => {
  if (!mr) return PIPELINE_STATE.loading;
  if (!mr.pipelineIid) return PIPELINE_STATE.noPipeline;
  if (mr.isPipelineActive) return PIPELINE_STATE.running;

  return PIPELINE_STATE.complete;
};

const isComplete = () => pipelineStateOf(state.mr) === PIPELINE_STATE.complete;

const pipelineKey = (id, active) => `${id ?? ''}:${Boolean(active)}`;

// A change pushed during a request can postdate the data that request returns, so one more
// fetch follows it.
const fetch = () => {
  if (inFlight) {
    refetchQueued = true;
    return inFlight;
  }

  inFlight = MRWidgetService.fetchInitialData()
    .then(({ data }) => {
      const widgetData = { ...window.gl.mrWidgetData, ...data };

      if (state.mr) state.mr.setData(widgetData);
      else state.mr = new MRWidgetStore(widgetData);

      // With a refetch queued this response is out of date, so keep the key a push set meanwhile.
      if (!refetchQueued) {
        lastHeadPipeline = pipelineKey(state.mr.pipeline?.id, state.mr.isPipelineActive);
      }
    })
    .catch(() => {
      lastHeadPipeline = undefined;
    })
    .finally(() => {
      inFlight = null;

      if (!refetchQueued) return;

      refetchQueued = false;
      fetch();
    });

  return inFlight;
};

const stop = () => {
  clearTimeout(loadTimeout);
  loadTimeout = null;
  subscription?.unsubscribe();
  subscription = null;
  Visibility.unbind(visibilityListener);
  visibilityListener = null;
  started = false;
  lastHeadPipeline = undefined;
  refetchQueued = false;
  loadedEarly = false;
  loadWhenShown = false;
};

// The merge status subscription also pushes approvals, threads and title changes, which leave
// the reports alone.
const onUpdate = ({ data }) => {
  const headPipeline = data?.mergeRequestMergeStatusUpdated?.headPipeline;
  const key = pipelineKey(
    headPipeline && getIdFromGraphQLId(headPipeline.id),
    headPipeline?.active,
  );

  if (key === lastHeadPipeline) return;

  lastHeadPipeline = key;

  // A queued refetch starts after this push, so it already reads it.
  if (Visibility.hidden() && !refetchQueued) loadWhenShown = true;
  else fetch();
};

// Retries once if the data has never loaded. A hidden tab waits until it is shown, then loads once
// however many updates and reconnects it got, unless an already queued refetch will read them.
const load = ({ whileHidden = false } = {}) => {
  clearTimeout(loadTimeout);
  loadTimeout = null;

  if (Visibility.hidden() && !whileHidden && !refetchQueued) {
    loadWhenShown = true;
    return Promise.resolve();
  }

  return fetch().then(() => {
    if (!started || state.mr) return;

    // A refetch queued during the failed load may still bring the data.
    loadTimeout = setTimeout(() => !state.mr && fetch(), LOAD_TIMEOUT_MS);
  });
};

// A load before the first confirmation can predate the subscription.
const loadEarly = (options) => {
  loadedEarly = true;
  load(options);
};

const onVisibilityChange = () => {
  if (Visibility.hidden() || !loadWhenShown) return;

  loadWhenShown = false;
  load();
};

const subscribe = (id) => {
  let confirmed = false;

  subscription = defaultClient
    .subscribe({
      query: headPipelineSubscription,
      variables: { issuableId: convertToGraphQLId(TYPENAME_MERGE_REQUEST, id) },
      context: {
        // ActionCable confirms once the topic streams, and again after a reconnect, so data loaded
        // from then on can miss no update. Data loaded earlier is only kept for a complete pipeline.
        onSubscriptionConfirmed: async () => {
          const firstAfterEarlyLoad = loadedEarly && !confirmed;
          confirmed = true;

          if (firstAfterEarlyLoad) {
            await inFlight;
            if (!started || isComplete()) return;
          }

          load();
        },
      },
    })
    .subscribe({ next: onUpdate, error: () => {} });
};

const start = () => {
  const {
    id,
    merge_request_cached_widget_path: cachedPath,
    merge_request_widget_path: path,
  } = window.gl?.mrWidgetData || {};

  if (started || !cachedPath || !path) return;

  started = true;
  visibilityListener = Visibility.change(onVisibilityChange);

  if (!id) {
    load();
    return;
  }

  subscribe(id);

  // The Overview tab prefetches this data at page startup, and the MR widget, which mounts after
  // this, shares the request, so loading it at once costs nothing there, even in a hidden tab.
  if (window.gl.startup_calls?.[cachedPath]) loadEarly({ whileHidden: true });
  else loadTimeout = setTimeout(loadEarly, LOAD_TIMEOUT_MS);
};

// Only for specs: the store and subscription outlive any single component.
export const resetMergeRequestData = () => {
  stop();
  consumers = 0;
  inFlight = null;
  state.mr = null;
};

export default {
  computed: {
    mr() {
      return state.mr;
    },
    hasCodeQualityReports() {
      return hasCodeQualityReport(state.mr);
    },
    hasLicenseComplianceReports() {
      return hasLicenseComplianceReport(state.mr);
    },
    hasBrowserPerformanceReports() {
      return hasBrowserPerformanceReport(state.mr);
    },
    hasLoadPerformanceReports() {
      return hasLoadPerformanceReport(state.mr);
    },
    hasAccessibilityReports() {
      return hasAccessibilityReport(state.mr);
    },
    hasMetricsReports() {
      return hasMetricsReport(state.mr);
    },
    hasStatusChecksReports() {
      return hasStatusChecksReport(state.mr);
    },
    hasTestSummaryReports() {
      return hasTestSummaryReport(state.mr);
    },
    hasTerraformReports() {
      return hasTerraformReport(state.mr);
    },
    pipelineState() {
      return pipelineStateOf(state.mr);
    },
  },
  created() {
    consumers += 1;

    start();
  },
  beforeUnmount() {
    // Clamped: test teardown can destroy a wrapper after the store was reset.
    consumers = Math.max(consumers - 1, 0);

    if (consumers === 0) stop();
  },
};
