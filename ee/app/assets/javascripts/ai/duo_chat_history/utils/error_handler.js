import { s__ } from '~/locale';
import { NO_RESOURCE_PERMISSIONS } from '../constants';

const errorHandlers = [
  {
    match: (err) =>
      err?.graphQLErrors?.some((e) => e?.extensions?.code === NO_RESOURCE_PERMISSIONS),
    format: () =>
      s__(
        "DuoAgenticChat|I don't have access to that resource at the moment. Is there something else I can help you with?",
      ),
  },
];

export const formatErrorMessage = (err) => {
  const matchingHandlers = errorHandlers.filter((h) => h.match(err));

  if (matchingHandlers.length === 0) {
    return err.toString();
  }

  return matchingHandlers.map((h) => h.format(err)).join('\n');
};
