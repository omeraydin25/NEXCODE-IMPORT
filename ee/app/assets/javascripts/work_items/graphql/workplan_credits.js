import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { fetchPolicies } from '~/lib/graphql';
import getGitlabCreditsStatusQuery from 'ee/ai/graphql/get_gitlab_credits_status.query.graphql';
import { getWorkplanCreditsProblem } from 'ee/work_items/utils';

// A failed check returns no problem, because the flow mutation still rejects a run without credits.
export const fetchWorkplanCreditsProblem = async (apolloClient, namespaceId) => {
  try {
    const { data } = await apolloClient.query({
      query: getGitlabCreditsStatusQuery,
      variables: { namespaceId },
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
      context: { featureCategory: 'duo_agent_platform' },
    });
    return getWorkplanCreditsProblem(data);
  } catch (error) {
    Sentry.captureException(error);
    return null;
  }
};
