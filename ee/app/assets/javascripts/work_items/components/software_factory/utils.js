import { uniqBy } from 'lodash-es';
import { WORKFLOW_INACTIVE_STATUSES } from 'ee/ai/duo_agents_platform/constants';
import {
  STAGE_BUILD,
  STAGE_PLAN,
  STAGE_REVIEW,
  STAGE_SHIP,
  STAGE_TRIAGE,
  STAGE_VERIFY,
  STAGES,
} from 'ee/ai/duo_agents_platform/pages/software_factory/constants';
import {
  BUILD_MERGE_REQUEST_STATES,
  DEFAULT_STAGE_STATUS_NAMES,
  FLOW_DEVELOPER,
  FLOW_FIX_PIPELINE,
  FLOW_WORKPLAN,
  MERGE_REQUEST_STATE_MERGED,
  PIPELINE_STATUS_SUCCESS,
  SESSION_SOURCE_MERGE_REQUEST,
  STAGE_STATUS_ACTIVE,
  STAGE_STATUS_DONE,
  STAGE_STATUS_PENDING,
  STEP_ASSIGN_REVIEWERS,
  STEP_CLOSE_WORK_ITEM,
  STEP_CONFIRM_LABELS,
  STEP_CREATE_MERGE_REQUEST,
  STEP_GET_APPROVAL,
  STEP_MARK_READY,
  STEP_MERGE,
  STEP_PIPELINE_PASSES,
  STEP_WRITE_WORKPLAN,
} from './constants';

const normalizeStatusName = (name) => name?.trim().toLowerCase() ?? '';

export const buildStages = (
  definitions,
  workItemStatusName,
  stageStatusNames = DEFAULT_STAGE_STATUS_NAMES,
) => {
  const statusName = normalizeStatusName(workItemStatusName);
  const currentIndex = statusName
    ? definitions.findIndex(({ key }) => normalizeStatusName(stageStatusNames[key]) === statusName)
    : -1;

  return definitions.map((definition, index) => {
    if (currentIndex === -1 || index > currentIndex) {
      return { ...definition, status: STAGE_STATUS_PENDING };
    }
    if (index < currentIndex) {
      return { ...definition, status: STAGE_STATUS_DONE };
    }
    return { ...definition, status: STAGE_STATUS_ACTIVE, statusText: workItemStatusName };
  });
};

export const withWorkplanWritten = (stages) => {
  if (stages.find(({ key }) => key === STAGE_TRIAGE)?.status !== STAGE_STATUS_ACTIVE) return stages;

  return stages.map((stage) => {
    if (stage.key === STAGE_TRIAGE) {
      return { ...stage, status: STAGE_STATUS_DONE, statusText: null };
    }
    if (stage.key === STAGE_PLAN) return { ...stage, status: STAGE_STATUS_ACTIVE };
    return stage;
  });
};

export const withStepProgress = (
  stages,
  { mergeRequests = [], hasLabels = false, hasWorkplan = false, isWorkItemClosed = false } = {},
) => {
  const createdMergeRequests = mergeRequests.filter(({ state }) =>
    BUILD_MERGE_REQUEST_STATES.includes(state),
  );
  const hasMergeRequests = createdMergeRequests.length > 0;
  const allReady = hasMergeRequests && createdMergeRequests.every(({ draft }) => !draft);
  const pipelinesPass =
    hasMergeRequests &&
    createdMergeRequests.every(
      ({ headPipeline }) => headPipeline?.status === PIPELINE_STATUS_SUCCESS,
    );

  const hasReviewers =
    hasMergeRequests && createdMergeRequests.every(({ reviewers }) => reviewers?.nodes?.length > 0);
  const hasApproval =
    hasMergeRequests &&
    createdMergeRequests.every(({ approvedBy }) => approvedBy?.nodes?.length > 0);
  const allMerged =
    hasMergeRequests &&
    createdMergeRequests.every(({ state }) => state === MERGE_REQUEST_STATE_MERGED);

  const completedSteps = {
    [STAGE_TRIAGE]: { ...(hasLabels && { [STEP_CONFIRM_LABELS]: {} }) },
    [STAGE_PLAN]: { ...(hasWorkplan && { [STEP_WRITE_WORKPLAN]: {} }) },
    [STAGE_BUILD]: {
      ...(hasMergeRequests && {
        [STEP_CREATE_MERGE_REQUEST]: { mergeRequests: createdMergeRequests },
      }),
      ...(allReady && { [STEP_MARK_READY]: {} }),
    },
    [STAGE_VERIFY]: { ...(pipelinesPass && { [STEP_PIPELINE_PASSES]: {} }) },
    [STAGE_REVIEW]: {
      ...(hasReviewers && { [STEP_ASSIGN_REVIEWERS]: {} }),
      ...(hasApproval && { [STEP_GET_APPROVAL]: {} }),
    },
    [STAGE_SHIP]: {
      ...(allMerged && { [STEP_MERGE]: {} }),
      ...(isWorkItemClosed && { [STEP_CLOSE_WORK_ITEM]: {} }),
    },
  };

  return stages.map((stage) => {
    const completed = completedSteps[stage.key];
    if (!completed || !Object.keys(completed).length) return stage;

    return {
      ...stage,
      steps: stage.steps.map((step) =>
        completed[step.key] ? { ...step, done: true, ...completed[step.key] } : step,
      ),
    };
  });
};

export const hasRunningSession = (sessions) =>
  sessions.some(({ status }) => !WORKFLOW_INACTIVE_STATUSES.includes(status));

const flowName = (workflowDefinition = '') => workflowDefinition?.split('/')[0] ?? '';

export const isWorkplanSession = ({ workflowDefinition }) =>
  flowName(workflowDefinition) === FLOW_WORKPLAN;

export const stageForSession = (session, source, currentStageKey) => {
  const flow = flowName(session.workflowDefinition);

  if (isWorkplanSession(session)) {
    return hasRunningSession([session]) || currentStageKey === STAGE_TRIAGE
      ? STAGE_TRIAGE
      : STAGE_PLAN;
  }

  if (source === SESSION_SOURCE_MERGE_REQUEST) {
    return flow === FLOW_FIX_PIPELINE ? STAGE_VERIFY : STAGE_REVIEW;
  }

  return flow === FLOW_DEVELOPER ? STAGE_BUILD : STAGE_TRIAGE;
};

export const groupSessionsByStage = (sources, currentStageKey) => {
  const entries = sources.flatMap(({ source, sessions }) =>
    sessions.map((session) => ({ session, source })),
  );

  return uniqBy(entries, ({ session }) => session.id).reduce(
    (groups, { session, source }) => {
      const stage = stageForSession(session, source, currentStageKey);
      return { ...groups, [stage]: [...groups[stage], session] };
    },
    Object.fromEntries(STAGES.map((stage) => [stage, []])),
  );
};
