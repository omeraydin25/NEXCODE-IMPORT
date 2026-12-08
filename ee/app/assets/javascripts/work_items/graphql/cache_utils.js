import { WIDGET_TYPE_WORKPLAN } from 'ee/work_items/constants';
import workItemAgentPlanQuery from './work_item_agent_plan.query.graphql';
import workItemAgentPlanContentQuery from './work_item_agent_plan_content.query.graphql';

export const buildAgentPlanWidget = ({
  hasContent,
  aiPlanningEnabled = true,
  readinessScore = null,
  readinessScoreStatus = null,
  generationStatus = null,
  latestWorkflowId = null,
  openQuestionsCount = null,
  questions = null,
  updatedAt = null,
}) => ({
  type: WIDGET_TYPE_WORKPLAN,
  hasContent,
  updatedAt,
  aiPlanningEnabled,
  readinessScore,
  readinessScoreStatus,
  generationStatus,
  latestWorkflowId,
  openQuestionsCount,
  questions,
  __typename: 'WorkItemWidgetAgentPlan',
});

export const buildAgentPlanContentWidget = ({ content, contentHtml }) => ({
  type: WIDGET_TYPE_WORKPLAN,
  content,
  contentHtml,
  __typename: 'WorkItemWidgetAgentPlan',
});

const buildWorkItemData = ({ workItemId, agentPlan }) => ({
  __typename: 'WorkItem',
  id: workItemId,
  features: { __typename: 'WorkItemFeatures', agentPlan },
});

export const writeAgentPlanToCache = ({
  cache,
  workItemId,
  workItemIid,
  content,
  contentHtml,
  aiPlanningEnabled,
  readinessScore,
  readinessScoreStatus,
  generationStatus,
  latestWorkflowId,
  openQuestionsCount,
  questions,
  updatedAt,
}) => {
  const agentPlan = buildAgentPlanWidget({
    hasContent: Boolean(content),
    updatedAt,
    aiPlanningEnabled,
    readinessScore,
    readinessScoreStatus,
    generationStatus,
    latestWorkflowId,
    openQuestionsCount,
    questions,
  });

  cache.writeQuery({
    query: workItemAgentPlanQuery,
    variables: { id: workItemId },
    data: {
      workItem: {
        ...buildWorkItemData({ workItemId, agentPlan }),
        iid: workItemIid,
      },
    },
  });

  cache.writeQuery({
    query: workItemAgentPlanContentQuery,
    variables: { id: workItemId },
    data: {
      workItem: buildWorkItemData({
        workItemId,
        agentPlan: buildAgentPlanContentWidget({ content, contentHtml }),
      }),
    },
  });
};
