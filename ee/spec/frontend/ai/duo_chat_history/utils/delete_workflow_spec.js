import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import deleteAgenticWorkflowMutation from 'ee/ai/graphql/delete_agentic_workflow.mutation.graphql';
import { deleteWorkflow } from 'ee/ai/duo_chat_history/utils/delete_workflow';

Vue.use(VueApollo);

const MOCK_WORKFLOW_ID = '123';

const mockResponse = ({ success = true, errors = [] } = {}) => ({
  data: {
    deleteDuoWorkflowsWorkflow: { success, clientMutationId: null, errors },
  },
});

describe('deleteWorkflow', () => {
  let apolloProvider;
  let mutationHandlerMock;

  beforeEach(() => {
    mutationHandlerMock = jest.fn().mockResolvedValue(mockResponse());
    apolloProvider = createMockApollo([[deleteAgenticWorkflowMutation, mutationHandlerMock]]);
  });

  it('deletes the workflow and returns whether it succeeded', async () => {
    await expect(deleteWorkflow(apolloProvider.defaultClient, MOCK_WORKFLOW_ID)).resolves.toBe(
      true,
    );

    expect(mutationHandlerMock).toHaveBeenCalledWith({
      input: { workflowId: MOCK_WORKFLOW_ID },
    });
  });

  it.each`
    description          | errors                      | expectedError
    ${'multiple errors'} | ${['Error 1', 'Error 2']}   | ${'Error 1, Error 2'}
    ${'single error'}    | ${['Single error message']} | ${'Single error message'}
  `('throws when the mutation returns $description', async ({ errors, expectedError }) => {
    mutationHandlerMock.mockResolvedValue(mockResponse({ success: false, errors }));

    await expect(deleteWorkflow(apolloProvider.defaultClient, MOCK_WORKFLOW_ID)).rejects.toThrow(
      expectedError,
    );
  });

  it.each`
    description             | errors
    ${'empty errors array'} | ${[]}
    ${'null errors'}        | ${null}
  `('does not throw with $description', async ({ errors }) => {
    mutationHandlerMock.mockResolvedValue(mockResponse({ errors }));

    await expect(deleteWorkflow(apolloProvider.defaultClient, MOCK_WORKFLOW_ID)).resolves.toBe(
      true,
    );
  });
});
