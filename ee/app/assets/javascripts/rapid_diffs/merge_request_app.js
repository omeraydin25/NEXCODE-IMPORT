import { ref } from 'vue';
import createDefaultClient, { fetchPolicies } from '~/lib/graphql';
import { backOff, BACKOFF_TIMEOUT } from '~/lib/utils/common_utils';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import { createAlert } from '~/alert';
import { __ } from '~/locale';
import { pinia } from '~/pinia/instance';
import { adapters } from '~/rapid_diffs/app/adapter_configs/merge_request';
import { MergeRequestRapidDiffsApp } from '~/rapid_diffs/merge_request_app';
import { useCodeQuality } from '~/rapid_diffs/stores/code_quality';
import { useFindingsDrawer } from '~/mr_notes/store/findings_drawer';
import { createLineInlineFindingsAdapter } from 'ee/rapid_diffs/adapters/line_inline_findings';
import getMrSastReport from 'ee/rapid_diffs/graphql/get_mr_sast_report.query.graphql';
import FindingsDrawer from 'ee/diffs/components/shared/findings_drawer.vue';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';

const SAST_REPORT_STATUS_PARSING = 'PARSING';
const SAST_REPORT_STATUS_ERROR = 'ERROR';
// Outlasts the report cache's 1-minute refresh, which can keep serving a stale PARSING
const SAST_REPORT_TIMEOUT = 3 * 60 * 1000;

class MergeRequestRapidDiffsAppEE extends MergeRequestRapidDiffsApp {
  #sastFindings = ref(null);

  #diffHeadSha = ref('');

  adapterConfig = {
    ...adapters,
    text_inline: [
      ...adapters.text_inline,
      createLineInlineFindingsAdapter({ sastFindings: this.#sastFindings }),
    ],
    text_parallel: [
      ...adapters.text_parallel,
      createLineInlineFindingsAdapter({ sastFindings: this.#sastFindings }),
    ],
  };

  async init() {
    const appInitialized = super.init();
    this.#initCodeQuality();
    this.#initSast();
    this.#initFindingsDrawer();
    await appInitialized;
  }

  #initCodeQuality() {
    const { codequalityEndpoint } = this.appData;
    if (!codequalityEndpoint) return;

    const store = useCodeQuality(pinia);
    store.endpoint = codequalityEndpoint;
    store.fetchCodeQuality();
  }

  async #initSast() {
    const { sastReportAvailable, projectPath, iid } = this.appData;
    if (!sastReportAvailable) return;

    const client = createDefaultClient();

    try {
      // The first request enqueues the report, so findings arrive only once it is parsed
      const mergeRequest = await backOff((next, stop) => {
        client
          .query({
            query: getMrSastReport,
            variables: { fullPath: projectPath, iid: `${iid}` },
            fetchPolicy: fetchPolicies.NETWORK_ONLY,
            // Attributes the request and the report job it enqueues to the report owner, not the MR page
            context: { featureCategory: 'vulnerability_management' },
          })
          .then(({ data }) => {
            const result = data?.project?.mergeRequest;
            const status = result?.sastReport?.status;
            if (status === SAST_REPORT_STATUS_PARSING) next();
            else if (status === SAST_REPORT_STATUS_ERROR)
              stop(new Error(`SAST report comparison failed: ${result.sastReport.statusReason}`));
            else stop(result);
          })
          .catch(stop);
      }, SAST_REPORT_TIMEOUT);
      this.#diffHeadSha.value = mergeRequest?.diffHeadSha ?? '';
      this.#sastFindings.value = mergeRequest?.sastReport?.report ?? null;
    } catch (error) {
      // A report can stay parsing for minutes while the base pipeline runs or scans are ingested
      if (error.message === BACKOFF_TIMEOUT) return;

      createAlert({
        message: __('Failed to load SAST findings. Try reloading the page.'),
        captureError: true,
        error,
      });
    }
  }

  #initFindingsDrawer() {
    const { codequalityEndpoint, sastReportAvailable, projectPath, projectName } = this.appData;
    if (!codequalityEndpoint && !sastReportAvailable) return;

    const store = useCodeQuality(pinia);
    const drawerStore = useFindingsDrawer(pinia);
    const sastFindings = this.#sastFindings;
    const diffHeadSha = this.#diffHeadSha;
    initVueApp({
      el: this.root.appendChild(document.createElement('div')),
      pinia,
      apolloProvider,
      name: 'FindingsDrawerRoot',
      component: {
        name: 'FindingsDrawerApp',
        render: (h) =>
          store.hasFindings || sastFindings.value?.added?.length
            ? h(FindingsDrawer, {
                props: {
                  drawer: drawerStore.activeDrawer,
                  project: { fullPath: projectPath, nameWithNamespace: projectName },
                  branchRef: diffHeadSha.value,
                },
                on: { close: () => drawerStore.setDrawer({}) },
              })
            : null,
      },
    });
  }
}

export const createMergeRequestRapidDiffsApp = (options) => {
  return new MergeRequestRapidDiffsAppEE(options);
};
