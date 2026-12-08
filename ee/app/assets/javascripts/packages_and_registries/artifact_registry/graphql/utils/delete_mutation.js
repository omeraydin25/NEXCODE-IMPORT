import { createAlert, VARIANT_WARNING } from '~/alert';
import { __, s__ } from '~/locale';

const payloadKeyOf = (mutation) => {
  const operation = mutation.definitions.find(({ kind }) => kind === 'OperationDefinition');
  const [field] = operation.selectionSet.selections;

  return (field.alias ?? field.name).value;
};

export const alertRefreshAfterDeleteFailed = (error) => {
  createAlert({
    message: s__(
      'ArtifactRegistry|Deletion scheduled, but the list could not be refreshed. Please reload the page to see the latest changes.',
    ),
    variant: VARIANT_WARNING,
    error,
    captureError: true,
  });
};

export const executeDeleteMutation = async (
  apollo,
  { mutation, input, refetchOnAccept = [], ...options },
) => {
  try {
    const { data } = await apollo.mutate({
      mutation,
      variables: { input },
      ...options,
    });

    const { errors } = data[payloadKeyOf(mutation)];

    if (errors.length) {
      createAlert({ message: errors.join(' ') });
      return false;
    }
  } catch (error) {
    createAlert({
      message: __('Something went wrong. Please try again.'),
      error,
      captureError: true,
    });
    return false;
  }

  if (!refetchOnAccept.length) return true;

  try {
    await apollo.getClient().refetchQueries({ include: refetchOnAccept });
  } catch (error) {
    alertRefreshAfterDeleteFailed(error);
    return false;
  }

  return true;
};
