import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { n__, sprintf } from '~/locale';
import { objectToQuery } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import { DETAIL_VIEW_QUERY_PARAM_NAME, STATE_CLOSED } from '~/work_items/constants';
import { DUO_WORKFLOW_DEVELOPER_DEFINITION } from 'ee/ai/constants';
import { WORKFLOW_INACTIVE_STATUSES } from 'ee/ai/duo_agents_platform/constants';
import { WORKPLAN_FLOW_REFERENCE } from 'ee/work_items/utils';
import {
  AGENT_STEP_PILL_VARIANTS,
  BUILD_STATE,
  BUILD_STATE_BY_GRAPHQL_VALUE,
  BUILD_STATES_ENDED_EARLY,
  READINESS_SCORE_MIN,
  READINESS_SCORE_MAX,
  WORKPLAN_PANEL_URL_VALUE,
  WORKPLAN_STATE_PARAM,
  WORKPLAN_STATE_EDIT,
} from './constants';

export const getVariantColor = (variant) =>
  AGENT_STEP_PILL_VARIANTS[variant] ?? AGENT_STEP_PILL_VARIANTS.placeholder;

export const getAwaitingInputLabel = (count) =>
  sprintf(
    n__(
      'AgentPlan|Awaiting input (%{count} question)',
      'AgentPlan|Awaiting input (%{count} questions)',
      count,
    ),
    { count },
  );

export const canResolveOpenQuestions = (questions = []) =>
  questions.some(({ answered, userPermissions }) => !answered && userPermissions?.resolveNote);

export const isValidReadinessScore = (score) =>
  score === null ||
  (Number.isInteger(score) && score >= READINESS_SCORE_MIN && score <= READINESS_SCORE_MAX);

export const trackWorkplanImplement = (surface, readinessScore) => {
  InternalEvents.trackEvent('click_work_item_workplan_implement', {
    property: surface,
    ...(Number.isFinite(readinessScore) && { value: readinessScore }),
  });
};

export const trackWorkplanUpdateImplementation = (surface, readinessScore) => {
  InternalEvents.trackEvent('click_work_item_workplan_update_implementation', {
    property: surface,
    ...(Number.isFinite(readinessScore) && { value: readinessScore }),
  });
};

export const buildWorkplanQuery = ({ editing = false } = {}) => ({
  [DETAIL_VIEW_QUERY_PARAM_NAME]: WORKPLAN_PANEL_URL_VALUE,
  ...(editing && { [WORKPLAN_STATE_PARAM]: WORKPLAN_STATE_EDIT }),
});

// workItemWebUrl is relative, so build the query string directly rather than
// through setUrlParams, which cannot parse a relative URL.
export const buildWorkplanPageUrl = (base, { editing = false } = {}) =>
  `${base}?${objectToQuery(buildWorkplanQuery({ editing }))}`;

export const trackWorkplanCreateManually = (surface) => {
  InternalEvents.trackEvent('click_work_item_workplan_create_manually', { property: surface });
};

export const isDeveloperSession = (session) =>
  session?.workflowDefinition === DUO_WORKFLOW_DEVELOPER_DEFINITION;

// A continuable Developer session rests in IDLE between turns, so it is done working.
export const isActiveSession = (session) => !WORKFLOW_INACTIVE_STATUSES.includes(session.status);

export const getDeveloperSessions = (sessions = []) =>
  sessions.filter((session) => isDeveloperSession(session));

export const getSessionsKey = (sessions = []) =>
  sessions.map(({ id, status }) => `${id}:${status}`).join(',');

const getActiveWorkplanSession = (sessions) =>
  sessions.find(
    (session) => session.workflowDefinition === WORKPLAN_FLOW_REFERENCE && isActiveSession(session),
  );

/**
 * Derives what the Build segment shows from the `aiSession` build fields.
 *
 * @param {Object} params
 * @param {Object|null} params.aiSession `features.aiSession` with the build fields, `null` until loaded
 * @param {Array} params.sessions All agent sessions of the work item
 * @param {Boolean} params.hasError Whether loading the build fields failed
 * @returns {{ build: Object, isLoading: Boolean }}
 */
export const getBuildStatus = ({ aiSession, sessions = [], hasError }) => {
  const isLoading = !aiSession;
  const buildSession = aiSession?.buildSession;
  const workplanSession = getActiveWorkplanSession(sessions ?? []);

  return {
    isLoading,
    build: {
      state: isLoading
        ? BUILD_STATE.PENDING
        : (BUILD_STATE_BY_GRAPHQL_VALUE[aiSession.buildState] ?? BUILD_STATE.NONE),
      mergeRequests: aiSession?.buildMergeRequests ?? [],
      sessionId: buildSession ? getIdFromGraphQLId(buildSession.id) : null,
      sessionCreatedAt: buildSession?.createdAt ?? null,
      // Only the user who started a session can restart it, and only once.
      canRestart:
        Boolean(buildSession?.userPermissions?.restartDuoWorkflow) && !buildSession?.restartedAs,
      workplanSessionId: workplanSession ? getIdFromGraphQLId(workplanSession.id) : null,
      hasError,
    },
  };
};

/**
 * Readiness only matters before Build starts, or after the implementation failed or was canceled.
 *
 * @param {Object} build Build status from `getBuildStatus`
 * @returns {Boolean}
 */
export const isReadinessRelevant = (build) =>
  build.state === BUILD_STATE.NONE || BUILD_STATES_ENDED_EARLY.includes(build.state);

/**
 * Whether the workplan changed after the latest Developer flow session started.
 * Content edits clear the readiness score, so `updatedAt` only moves when there is something to update.
 *
 * @param {Object} params
 * @param {String|null} params.workplanUpdatedAt `updatedAt` of the workplan
 * @param {Object} params.build Build status from `getBuildStatus`
 * @returns {Boolean}
 */
export const isWorkplanChangedSinceBuild = ({ workplanUpdatedAt, build }) =>
  Boolean(workplanUpdatedAt && build.sessionCreatedAt) &&
  Date.parse(workplanUpdatedAt) > Date.parse(build.sessionCreatedAt);

/**
 * Whether `Implement` can start a Developer flow for the work item.
 *
 * @param {Object} params
 * @param {String} params.workItemState State of the work item
 * @param {Object} params.build Build status from `getBuildStatus`
 * @param {Boolean} params.isLoading Whether the Build state is still loading
 * @returns {Boolean}
 */
export const canImplementBuild = ({ workItemState, build, isLoading }) =>
  workItemState !== STATE_CLOSED &&
  !isLoading &&
  ([BUILD_STATE.NONE, BUILD_STATE.CANCELED].includes(build.state) ||
    // A failed implementation that the user cannot restart can only start again from `Implement`.
    (build.state === BUILD_STATE.FAILED && !build.canRestart));
