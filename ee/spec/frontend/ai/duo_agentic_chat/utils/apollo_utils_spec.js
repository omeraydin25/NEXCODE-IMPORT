import createMockApollo from 'helpers/mock_apollo_helper';
import duoWorkflowMutation from 'ee/ai/graphql/duo_workflow.mutation.graphql';
import updateWebSearchMutation from 'ee/ai/graphql/update_duo_workflow_web_search.mutation.graphql';
import getWorkflowLatestCheckpointQuery from 'ee/ai/graphql/get_workflow_latest_checkpoint.query.graphql';
import getWorkflowMessageLineageQuery from 'ee/ai/graphql/get_workflow_message_lineage.query.graphql';
import getFlowStatusQuery from 'ee/ai/graphql/get_flow_status.query.graphql';
import getAgentFlowConfig from 'ee/ai/graphql/get_agent_flow_config.query.graphql';
import { ApolloUtils, MESSAGE_LINEAGE_MAX_PAGES } from 'ee/ai/duo_agentic_chat/utils/apollo_utils';
import {
  DUO_WORKFLOW_CHAT_DEFINITION,
  DUO_WORKFLOW_AGENT_PRIVILEGES,
  DUO_WORKFLOW_PRE_APPROVED_AGENT_PRIVILEGES,
} from 'ee/ai/constants';
import { MULTI_THREADED_CONVERSATION_TYPE } from 'ee/ai/tanuki_bot/constants';
import {
  MOCK_PROJECT_ID,
  MOCK_NAMESPACE_ID,
  MOCK_WORKFLOW_ID,
  MOCK_GOAL,
  MOCK_ACTIVE_THREAD,
  MOCK_WORKFLOW_MUTATION_RESPONSE,
  MOCK_FETCH_WORKFLOW_LATEST_CHECKPOINT_RESPONSE,
  MOCK_AGENT_FLOW_CONFIG_RESPONSE,
} from './mock_data';

describe('ApolloUtils', () => {
  let apolloProvider;
  let duoWorkflowMutationHandlerMock;
  let updateWebSearchMutationHandlerMock;
  let getWorkflowLatestCheckpointQueryHandlerMock;

  const MOCK_UPDATE_WEB_SEARCH_RESPONSE = {
    data: {
      updateDuoWorkflowWebSearch: {
        workflow: { id: MOCK_WORKFLOW_ID },
        errors: [],
      },
    },
  };

  beforeEach(() => {
    jest.clearAllMocks();

    duoWorkflowMutationHandlerMock = jest.fn().mockResolvedValue(MOCK_WORKFLOW_MUTATION_RESPONSE);
    updateWebSearchMutationHandlerMock = jest
      .fn()
      .mockResolvedValue(MOCK_UPDATE_WEB_SEARCH_RESPONSE);
    getWorkflowLatestCheckpointQueryHandlerMock = jest
      .fn()
      .mockResolvedValue(MOCK_FETCH_WORKFLOW_LATEST_CHECKPOINT_RESPONSE);

    apolloProvider = createMockApollo([
      [duoWorkflowMutation, duoWorkflowMutationHandlerMock],
      [updateWebSearchMutation, updateWebSearchMutationHandlerMock],
      [getWorkflowLatestCheckpointQuery, getWorkflowLatestCheckpointQueryHandlerMock],
    ]);
  });

  describe('createWorkflow', () => {
    it.each`
      description                            | projectId          | namespaceId          | workflowDefinition
      ${'projectId only'}                    | ${MOCK_PROJECT_ID} | ${undefined}         | ${undefined}
      ${'namespaceId only'}                  | ${undefined}       | ${MOCK_NAMESPACE_ID} | ${undefined}
      ${'both projectId and namespaceId'}    | ${MOCK_PROJECT_ID} | ${MOCK_NAMESPACE_ID} | ${undefined}
      ${'neither projectId nor namespaceId'} | ${undefined}       | ${undefined}         | ${undefined}
      ${'with workflow definition'}          | ${undefined}       | ${undefined}         | ${'some_agent/v1'}
    `(
      'creates workflow with $description',
      async ({ projectId, namespaceId, workflowDefinition }) => {
        const params = {
          goal: MOCK_GOAL,
          aiCatalogItemVersionId: 5,
        };

        if (projectId) params.projectId = projectId;
        if (namespaceId) params.namespaceId = namespaceId;
        if (workflowDefinition) params.workflowDefinition = workflowDefinition;

        await ApolloUtils.createWorkflow(apolloProvider.defaultClient, params);

        const expectedCallVariables = {
          goal: MOCK_GOAL,
          workflowDefinition: workflowDefinition || DUO_WORKFLOW_CHAT_DEFINITION,
          agentPrivileges: DUO_WORKFLOW_AGENT_PRIVILEGES,
          preApprovedAgentPrivileges: DUO_WORKFLOW_PRE_APPROVED_AGENT_PRIVILEGES,
          conversationType: MULTI_THREADED_CONVERSATION_TYPE,
          aiCatalogItemVersionId: 5,
        };

        if (projectId) expectedCallVariables.projectId = projectId;
        if (namespaceId) expectedCallVariables.namespaceId = namespaceId;

        expect(duoWorkflowMutationHandlerMock).toHaveBeenCalledWith(expectedCallVariables);
      },
    );

    it.each([true, false])('always sends webSearchEnabled: %s', async (webSearchEnabled) => {
      await ApolloUtils.createWorkflow(apolloProvider.defaultClient, {
        goal: MOCK_GOAL,
        webSearchEnabled,
      });

      expect(duoWorkflowMutationHandlerMock).toHaveBeenCalledWith(
        expect.objectContaining({ webSearchEnabled }),
      );
    });

    describe('error handling', () => {
      it.each`
        description             | errors                               | shouldThrow | expectedError
        ${'multiple errors'}    | ${['Error 1', 'Error 2', 'Error 3']} | ${true}     | ${'Error 1, Error 2, Error 3'}
        ${'single error'}       | ${['Single error message']}          | ${true}     | ${'Single error message'}
        ${'empty errors array'} | ${[]}                                | ${false}    | ${null}
        ${'null errors'}        | ${null}                              | ${false}    | ${null}
      `('handles $description correctly', async ({ errors, shouldThrow, expectedError }) => {
        const response = {
          data: {
            aiDuoWorkflowCreate: {
              errors,
              workflow: {
                id: MOCK_WORKFLOW_ID,
                threadId: MOCK_ACTIVE_THREAD,
              },
            },
          },
        };

        duoWorkflowMutationHandlerMock.mockResolvedValue(response);

        const promise = ApolloUtils.createWorkflow(apolloProvider.defaultClient, {
          goal: MOCK_GOAL,
          activeThread: MOCK_ACTIVE_THREAD,
          projectId: MOCK_PROJECT_ID,
        });

        if (shouldThrow) {
          await expect(promise).rejects.toThrow(expectedError);
        } else {
          await expect(promise).resolves.not.toThrow();
        }
      });
    });
  });

  describe('updateWebSearch', () => {
    it.each([true, false])('persists webSearchEnabled: %s', async (webSearchEnabled) => {
      await ApolloUtils.updateWebSearch(apolloProvider.defaultClient, {
        workflowId: MOCK_WORKFLOW_ID,
        webSearchEnabled,
      });

      expect(updateWebSearchMutationHandlerMock).toHaveBeenCalledWith({
        workflowId: MOCK_WORKFLOW_ID,
        webSearchEnabled,
      });
    });

    it('throws the joined errors when the mutation returns errors', async () => {
      updateWebSearchMutationHandlerMock.mockResolvedValue({
        data: {
          updateDuoWorkflowWebSearch: {
            workflow: null,
            errors: ['Workflow not found', 'Nope'],
          },
        },
      });

      await expect(
        ApolloUtils.updateWebSearch(apolloProvider.defaultClient, {
          workflowId: MOCK_WORKFLOW_ID,
          webSearchEnabled: true,
        }),
      ).rejects.toThrow('Workflow not found, Nope');
    });
  });

  describe('fetchWorkflowEvents', () => {
    const mockWorkflowId = '456';

    it('successfully fetches workflow events', async () => {
      const mockApolloClient = {
        query: jest.fn().mockResolvedValue(MOCK_FETCH_WORKFLOW_LATEST_CHECKPOINT_RESPONSE),
      };

      const result = await ApolloUtils.fetchWorkflowEvents(mockApolloClient, {
        workflowId: mockWorkflowId,
      });

      expect(mockApolloClient.query).toHaveBeenCalledWith({
        query: getWorkflowLatestCheckpointQuery,
        variables: {
          workflowId: mockWorkflowId,
        },
        context: {
          featureCategory: 'web_chat',
        },
        fetchPolicy: 'network-only',
      });

      expect(result).toBe(MOCK_FETCH_WORKFLOW_LATEST_CHECKPOINT_RESPONSE.data);
    });
  });

  describe('checkWorkflowExists', () => {
    const mockWorkflowId = '456';

    it('reads only the workflow status, bypassing the cache', async () => {
      const mockApolloClient = { query: jest.fn().mockResolvedValue({ data: {} }) };

      await ApolloUtils.checkWorkflowExists(mockApolloClient, mockWorkflowId);

      expect(mockApolloClient.query).toHaveBeenCalledWith({
        query: getFlowStatusQuery,
        variables: { id: mockWorkflowId },
        context: { featureCategory: 'web_chat' },
        fetchPolicy: 'network-only',
      });
    });

    it('rejects when the query fails', async () => {
      const error = new Error('Workflow not found');
      const mockApolloClient = { query: jest.fn().mockRejectedValue(error) };

      await expect(ApolloUtils.checkWorkflowExists(mockApolloClient, mockWorkflowId)).rejects.toBe(
        error,
      );
    });
  });

  describe('fetchWorkflowMessageLineage', () => {
    const mockWorkflowId = '456';
    const lineagePage = (messageIds, { startCursor = null, hasPreviousPage = false } = {}) => ({
      data: {
        duoWorkflowWorkflows: {
          nodes: [
            {
              id: mockWorkflowId,
              latestCheckpoint: {
                messages: {
                  nodes: messageIds.map((messageId) => ({
                    messageId,
                    threadTs: `thread-${messageId}`,
                    parentTs: `parent-${messageId}`,
                  })),
                  pageInfo: { startCursor, hasPreviousPage },
                },
              },
            },
          ],
        },
      },
    });

    it('reads the newest page of lineage without caching it', async () => {
      const mockApolloClient = { query: jest.fn().mockResolvedValue(lineagePage(['msg-1'])) };

      const result = await ApolloUtils.fetchWorkflowMessageLineage(
        mockApolloClient,
        mockWorkflowId,
        'msg-1',
      );

      expect(mockApolloClient.query).toHaveBeenCalledTimes(1);
      expect(mockApolloClient.query).toHaveBeenCalledWith({
        query: getWorkflowMessageLineageQuery,
        variables: { workflowId: mockWorkflowId, before: null },
        context: { featureCategory: 'web_chat' },
        fetchPolicy: 'no-cache',
      });
      expect(result).toEqual([
        { messageId: 'msg-1', threadTs: 'thread-msg-1', parentTs: 'parent-msg-1' },
      ]);
    });

    describe('when the message is on an older page', () => {
      it('pages back until it finds the message and returns the pages oldest first', async () => {
        const mockApolloClient = {
          query: jest
            .fn()
            .mockResolvedValueOnce(
              lineagePage(['msg-3'], { startCursor: 'cursor-3', hasPreviousPage: true }),
            )
            .mockResolvedValueOnce(lineagePage(['msg-1', 'msg-2'], { hasPreviousPage: true })),
        };

        const result = await ApolloUtils.fetchWorkflowMessageLineage(
          mockApolloClient,
          mockWorkflowId,
          'msg-2',
        );

        expect(mockApolloClient.query).toHaveBeenCalledTimes(2);
        expect(mockApolloClient.query).toHaveBeenLastCalledWith(
          expect.objectContaining({
            variables: { workflowId: mockWorkflowId, before: 'cursor-3' },
          }),
        );
        expect(result.map(({ messageId }) => messageId)).toEqual(['msg-1', 'msg-2', 'msg-3']);
      });
    });

    describe('when there are no older pages', () => {
      it('stops after the first page', async () => {
        const mockApolloClient = { query: jest.fn().mockResolvedValue(lineagePage(['msg-2'])) };

        const result = await ApolloUtils.fetchWorkflowMessageLineage(
          mockApolloClient,
          mockWorkflowId,
          'msg-1',
        );

        expect(mockApolloClient.query).toHaveBeenCalledTimes(1);
        expect(result.map(({ messageId }) => messageId)).toEqual(['msg-2']);
      });
    });

    describe('when the message is older than the page limit', () => {
      it('stops after MESSAGE_LINEAGE_MAX_PAGES', async () => {
        const mockApolloClient = {
          query: jest
            .fn()
            .mockResolvedValue(
              lineagePage(['msg-9'], { startCursor: 'cursor', hasPreviousPage: true }),
            ),
        };

        await ApolloUtils.fetchWorkflowMessageLineage(mockApolloClient, mockWorkflowId, 'msg-1');

        expect(mockApolloClient.query).toHaveBeenCalledTimes(MESSAGE_LINEAGE_MAX_PAGES);
      });
    });

    describe('when the checkpoint has no messages connection', () => {
      it('returns no messages', async () => {
        const response = { data: { duoWorkflowWorkflows: { nodes: [] } } };
        const mockApolloClient = { query: jest.fn().mockResolvedValue(response) };

        const result = await ApolloUtils.fetchWorkflowMessageLineage(
          mockApolloClient,
          mockWorkflowId,
          'msg-1',
        );

        expect(result).toEqual([]);
      });
    });
  });

  describe('getAgentFlowConfig', () => {
    const mockAgentVersionId = '456';

    it('successfully retrieves a flow config for the agent', async () => {
      const mockApolloClient = {
        query: jest.fn().mockResolvedValue(MOCK_AGENT_FLOW_CONFIG_RESPONSE),
      };

      const result = await ApolloUtils.getAgentFlowConfig(mockApolloClient, mockAgentVersionId);

      expect(mockApolloClient.query).toHaveBeenCalledWith({
        query: getAgentFlowConfig,
        context: {
          featureCategory: 'web_chat',
        },
        variables: {
          agentVersionId: mockAgentVersionId,
        },
      });

      expect(result).toBe(MOCK_AGENT_FLOW_CONFIG_RESPONSE.data.aiCatalogAgentFlowConfig);
    });
  });
});
