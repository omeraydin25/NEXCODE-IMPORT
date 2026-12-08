import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import MrWidgetOptions from 'ee/vue_merge_request_widget/mr_widget_options.vue';
import createDefaultClient from '~/lib/graphql';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import { pinia } from '~/pinia/instance';
import CommitFormModal from '~/projects/commit/components/form_modal.vue';
import {
  CHERRY_PICK_MODAL_ID,
  I18N_CHERRY_PICK_MODAL,
  I18N_MODAL,
  OPEN_CHERRY_PICK_MODAL,
} from '~/projects/commit/constants';
import { useCherryPickCommit } from '~/projects/commit/store/cherry_pick_commit';
import { activateVariant } from 'ee_jest/integration/helpers/setup_utils';
import { fullMount, screen, within } from 'ee_jest/integration/helpers/test_helpers';
import {
  GRAPHQL_VARIANTS,
  RECORDINGS,
  REST_VARIANTS,
} from './fixture_variants/merge_request_widget';
import { CHERRY_PICK_MODAL_DATASET } from './handlers';

Vue.use(VueApollo);

// Mirrors app/assets/javascripts/vue_merge_request_widget/index.js, fed the data the MR page renders.
export function mountMergeRequestWidget(state = 'BASE') {
  [...Object.values(REST_VARIANTS), ...Object.values(GRAPHQL_VARIANTS)]
    .filter((variants) => state in variants)
    .forEach(({ query }) => activateVariant(query, state));

  window.gl = {
    ...window.gl,
    mrWidgetData: {
      ...RECORDINGS[state].mrWidgetData,
      gitlabLogo: gon.gitlab_logo,
      defaultAvatarUrl: gon.default_avatar_url,
    },
  };
  const { mrWidgetData } = window.gl;

  return fullMount(MrWidgetOptions, {
    global: { plugins: [pinia] },
    apolloProvider: new VueApollo({
      defaultClient: createDefaultClient(
        {},
        { cacheConfig: { typePolicies: { MergeRequestApprovalState: { merge: true } } } },
      ),
    }),
    provide: {
      canViewFalsePositive: parseBoolean(mrWidgetData.can_view_false_positive),
      canCreatePipelineInTargetProject: parseBoolean(
        mrWidgetData.can_create_pipeline_in_target_project,
      ),
      commitPathTemplate: mrWidgetData.commit_path_template,
      dismissalDescriptions: JSON.parse(mrWidgetData.dismissal_descriptions || '{}'),
      customizeJiraIssueEnabled: parseBoolean(mrWidgetData.customize_jira_issue_enabled),
      validityChecksEnabled: parseBoolean(mrWidgetData.validity_checks_enabled),
    },
  });
}

// Mirrors app/assets/javascripts/projects/commit/init_cherry_pick_commit_modal.js, called from
// init_mr_notes.js. registerBootstrappedApp can't mount it: the modal has no Apollo client.
export function mountCherryPickModal() {
  const dataset = CHERRY_PICK_MODAL_DATASET;
  const modalStore = useCherryPickCommit(pinia);

  modalStore.$patch({
    endpoint: dataset.endpoint,
    branchesEndpoint: dataset.branchesEndpoint,
    branch: dataset.branch,
    targetProjectId: dataset.targetProjectId,
    targetProjectName: dataset.targetProjectName,
    pushCode: parseBoolean(dataset.pushCode),
    branchCollaboration: parseBoolean(dataset.branchCollaboration),
    defaultBranch: dataset.branch,
    modalTitle: dataset.title,
    existingBranch: dataset.existingBranch,
    projects: convertObjectPropsToCamelCase(JSON.parse(dataset.projects), { deep: true }),
  });

  return fullMount(CommitFormModal, {
    provide: { modalStore },
    propsData: {
      i18n: { ...I18N_CHERRY_PICK_MODAL, ...I18N_MODAL },
      openModal: OPEN_CHERRY_PICK_MODAL,
      modalId: CHERRY_PICK_MODAL_ID,
      isCherryPick: true,
      primaryActionEventName: 'i_code_review_post_merge_submit_cherry_pick_modal',
    },
  });
}

export const findMergeButton = () => screen.queryByTestId('merge-button');
export const findDeleteSourceBranchCheckbox = () =>
  screen.queryByTestId('delete-source-branch-checkbox');
export const findMergeChecks = () => screen.queryByTestId('merge-checks');
export const findMergeCheck = (text) =>
  screen.queryAllByTestId('merge-check').find((check) => check.textContent.includes(text)) ?? null;
export const findMergingState = () => screen.queryByTestId('merging-state');
export const findMergeError = () => screen.queryByTestId('merge-error');
export const findPipelineMonitoringMessage = () =>
  screen.queryByTestId('monitoring-pipeline-message');

const findWithin = (containerTestId, testId) => {
  const container = screen.queryByTestId(containerTestId);

  return container ? within(container).queryByTestId(testId) : null;
};

export const findPipelineStatusIcon = (testId) => findWithin('pipeline-container', testId);
export const findPipelineInfo = () => findWithin('pipeline-container', 'pipeline-info-container');
export const findPipelineDetails = () =>
  findWithin('pipeline-container', 'pipeline-details-container');
export const findPipelineCoverage = () => findWithin('pipeline-container', 'pipeline-coverage');
export const findCherryPickButton = () => screen.queryByTestId('cherry-pick-button');
export const findBranchesDropdownToggle = () => {
  const branchesGroup = screen.queryAllByTestId('dropdown-group')[1];

  return branchesGroup ? within(branchesGroup).queryByTestId('base-dropdown-toggle') : null;
};
export const findBranchItem = (branch) => screen.queryByTestId(`listbox-item-${branch}`);
export const findDeployment = () => screen.queryByTestId('deployment');
export const findInDeployment = (testId) => findWithin('deployment', testId);
export const findMergeImmediatelyDropdown = () =>
  screen.queryByTestId('merge-immediately-dropdown');
export const findMergeImmediatelyToggle = () =>
  findWithin('merge-immediately-dropdown', 'base-dropdown-toggle');
export const findMergeImmediatelyButton = () => screen.queryByTestId('merge-immediately-button');

export const findTestSummary = () =>
  findWithin('widget-extension', 'widget-extension-top-level-summary');
export const findExposedArtifacts = () => screen.queryByTestId('mr-collapsible-title');
