import * as Sentry from '~/sentry/sentry_browser_wrapper';
import decisionLogQuery from '../components/decision_log/graphql/decision_log.query.graphql';

const DECISION_QUICK_ACTION_REGEX = /^\/decision(?!\S)/im;

export const refetchDecisionLogIfQuickActionApplied = ({ apolloClient, commentText }) => {
  if (!DECISION_QUICK_ACTION_REGEX.test(commentText)) return;

  apolloClient
    .refetchQueries({ include: [decisionLogQuery] })
    .catch((error) => Sentry.captureException(error));
};
