import duoWorkflowMutation from 'ee/ai/graphql/duo_workflow.mutation.graphql';
import updateWebSearchMutation from 'ee/ai/graphql/update_duo_workflow_web_search.mutation.graphql';
import getWorkflowLatestCheckpointQuery from 'ee/ai/graphql/get_workflow_latest_checkpoint.query.graphql';
import getWorkflowBranchesQuery from 'ee/ai/graphql/get_workflow_branches.query.graphql';
import getWorkflowMessageLineageQuery from 'ee/ai/graphql/get_workflow_message_lineage.query.graphql';
import getFlowStatusQuery from 'ee/ai/graphql/get_flow_status.query.graphql';
import getAgentFlowConfig from 'ee/ai/graphql/get_agent_flow_config.query.graphql';
import {
  DUO_WORKFLOW_CHAT_DEFINITION,
  DUO_WORKFLOW_AGENT_PRIVILEGES,
  DUO_WORKFLOW_PRE_APPROVED_AGENT_PRIVILEGES,
} from 'ee/ai/constants';
import { fetchPolicies } from '~/lib/graphql';
import { MULTI_THREADED_CONVERSATION_TYPE } from '../../tanuki_bot/constants';

// Each lineage page holds the 100 newest messages before the cursor. The message a retry
// or a follow-up looks up was sent recently, so it is nearly always on the first page.
export const MESSAGE_LINEAGE_MAX_PAGES = 5;

export const ApolloUtils = {
  async createWorkflow(
    apollo,
    { projectId, workflowDefinition, namespaceId, goal, aiCatalogItemVersionId, webSearchEnabled },
  ) {
    const variables = {
      goal,
      workflowDefinition: workflowDefinition || DUO_WORKFLOW_CHAT_DEFINITION,
      agentPrivileges: DUO_WORKFLOW_AGENT_PRIVILEGES,
      preApprovedAgentPrivileges: DUO_WORKFLOW_PRE_APPROVED_AGENT_PRIVILEGES,
      conversationType: MULTI_THREADED_CONVERSATION_TYPE,
      webSearchEnabled,
    };
    if (projectId) variables.projectId = projectId;
    if (namespaceId) variables.namespaceId = namespaceId;
    if (aiCatalogItemVersionId) variables.aiCatalogItemVersionId = aiCatalogItemVersionId;

    const result = await apollo.mutate({
      mutation: duoWorkflowMutation,
      variables,
      context: {
        featureCategory: 'web_chat',
        headers: {
          'X-GitLab-Interface': 'duo_chat',
          'X-GitLab-Client-Type': 'web_browser',
        },
      },
    });

    const errors = result?.data?.aiDuoWorkflowCreate?.errors;
    if (errors && errors.length > 0) {
      throw new Error(errors.join(', '));
    }

    const workflow = result?.data?.aiDuoWorkflowCreate?.workflow || {};

    return {
      workflowId: workflow.id ?? null,
    };
  },

  async updateWebSearch(apollo, { workflowId, webSearchEnabled }) {
    const { data } = await apollo.mutate({
      mutation: updateWebSearchMutation,
      variables: { workflowId, webSearchEnabled },
      context: {
        featureCategory: 'web_chat',
      },
    });

    const errors = data?.updateDuoWorkflowWebSearch?.errors;
    if (errors && errors.length > 0) {
      throw new Error(errors.join(', '));
    }
  },

  /**
   * With `paged`, reads one page of `messages` (the newest, or the page before the
   * `before` cursor) instead of the whole `duoMessages` list.
   */
  async fetchWorkflowEvents(apollo, { workflowId, paged = false, before = null }) {
    const { data } = await apollo.query({
      query: getWorkflowLatestCheckpointQuery,
      variables: paged ? { workflowId, paged, before } : { workflowId },
      context: {
        featureCategory: 'web_chat',
      },
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
    });

    return data;
  },

  /**
   * Rejects (e.g. WORKFLOW_NOT_FOUND) when the workflow is gone or unreadable.
   * Asks for its status only, so it never reads the message history.
   */
  async checkWorkflowExists(apollo, workflowId) {
    await apollo.query({
      query: getFlowStatusQuery,
      variables: { id: workflowId },
      context: {
        featureCategory: 'web_chat',
      },
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
    });
  },

  /**
   * Reads the lineage (messageId, threadTs and parentTs) of the checkpoint's messages,
   * newest page first, until the page holding `messageId` has been read. Uncached so the
   * partial messages never overwrite the full ones. Returns the messages read, oldest
   * first. `messageId` is missing from them only when it is older than
   * MESSAGE_LINEAGE_MAX_PAGES pages.
   */
  async fetchWorkflowMessageLineage(apollo, workflowId, messageId) {
    let messages = [];
    let before = null;

    for (let page = 0; page < MESSAGE_LINEAGE_MAX_PAGES; page += 1) {
      // eslint-disable-next-line no-await-in-loop
      const { data } = await apollo.query({
        query: getWorkflowMessageLineageQuery,
        variables: { workflowId, before },
        context: {
          featureCategory: 'web_chat',
        },
        fetchPolicy: fetchPolicies.NO_CACHE,
      });
      const [workflow] = data?.duoWorkflowWorkflows?.nodes ?? [];
      const connection = workflow?.latestCheckpoint?.messages;
      const nodes = connection?.nodes ?? [];
      messages = [...nodes, ...messages];

      const found = nodes.some((message) => message.messageId === messageId);
      if (found || !connection?.pageInfo?.hasPreviousPage) break;
      before = connection.pageInfo.startCursor;
    }

    return messages;
  },

  /**
   * Fetches the alternative branches for a retried user message: the other
   * attempts sharing that message's chat-log parent, excluding the branch
   * `threadTs` itself belongs to. Returns [] when the session has none (flag
   * off, no incremental checkpoints, or no retries for that message).
   */
  async fetchWorkflowBranches(apollo, workflowId, threadTs) {
    const { data } = await apollo.query({
      query: getWorkflowBranchesQuery,
      variables: { workflowId, threadTs },
      context: {
        featureCategory: 'web_chat',
      },
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
    });

    return data?.duoWorkflowBranches ?? [];
  },

  async getAgentFlowConfig(apollo, agentVersionId) {
    const { data } = await apollo.query({
      query: getAgentFlowConfig,
      variables: { agentVersionId },
      context: {
        featureCategory: 'web_chat',
      },
    });

    return data?.aiCatalogAgentFlowConfig;
  },
};
