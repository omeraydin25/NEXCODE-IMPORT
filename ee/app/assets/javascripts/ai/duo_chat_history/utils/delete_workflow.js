import deleteAgenticWorkflowMutation from 'ee/ai/graphql/delete_agentic_workflow.mutation.graphql';

export const deleteWorkflow = async (apollo, workflowId) => {
  const { data } = await apollo.mutate({
    mutation: deleteAgenticWorkflowMutation,
    variables: { input: { workflowId } },
    context: {
      featureCategory: 'web_chat',
    },
  });

  const errors = data?.deleteDuoWorkflowsWorkflow?.errors;
  if (errors && errors.length > 0) {
    throw new Error(errors.join(', '));
  }

  return data?.deleteDuoWorkflowsWorkflow?.success;
};
