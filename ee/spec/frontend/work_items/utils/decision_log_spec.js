import * as Sentry from '~/sentry/sentry_browser_wrapper';
import waitForPromises from 'helpers/wait_for_promises';
import decisionLogQuery from 'ee/work_items/components/decision_log/graphql/decision_log.query.graphql';
import { refetchDecisionLogIfQuickActionApplied } from 'ee/work_items/utils/decision_log';

jest.mock('~/sentry/sentry_browser_wrapper');

describe('refetchDecisionLogIfQuickActionApplied', () => {
  let apolloClient;

  beforeEach(() => {
    apolloClient = { refetchQueries: jest.fn().mockResolvedValue() };
  });

  describe.each(['/decision We will use REST', 'Some context\n/decision REST'])(
    'when the comment holds the /decision quick action: %j',
    (commentText) => {
      beforeEach(() => {
        refetchDecisionLogIfQuickActionApplied({ apolloClient, commentText });
      });

      it('refetches the decision log', () => {
        expect(apolloClient.refetchQueries).toHaveBeenCalledWith({ include: [decisionLogQuery] });
      });
    },
  );

  describe.each(['/decisions_made', 'see https://example.com/decision foo'])(
    'when the comment has no /decision quick action: %j',
    (commentText) => {
      beforeEach(() => {
        refetchDecisionLogIfQuickActionApplied({ apolloClient, commentText });
      });

      it('does not refetch the decision log', () => {
        expect(apolloClient.refetchQueries).not.toHaveBeenCalled();
      });
    },
  );

  describe('when the refetch fails', () => {
    const error = new Error('Network error');

    beforeEach(async () => {
      apolloClient.refetchQueries.mockRejectedValue(error);
      refetchDecisionLogIfQuickActionApplied({ apolloClient, commentText: '/decision REST' });
      await waitForPromises();
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });
});
