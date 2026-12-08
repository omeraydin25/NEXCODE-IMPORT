import * as Sentry from '~/sentry/sentry_browser_wrapper';
import getGitlabCreditsStatusQuery from 'ee/ai/graphql/get_gitlab_credits_status.query.graphql';
import { fetchWorkplanCreditsProblem } from 'ee/work_items/graphql/workplan_credits';
import { buildGitlabCreditsStatusResponse } from 'ee_else_ce_jest/work_items/mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

describe('fetchWorkplanCreditsProblem', () => {
  const namespaceId = 'gid://gitlab/Group/1';
  const buildClient = (query) => ({ query });

  it('checks credits for the namespace without the cache, under the Duo Agent Platform category', async () => {
    const query = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse());

    await fetchWorkplanCreditsProblem(buildClient(query), namespaceId);

    expect(query).toHaveBeenCalledWith({
      query: getGitlabCreditsStatusQuery,
      variables: { namespaceId },
      fetchPolicy: 'network-only',
      context: { featureCategory: 'duo_agent_platform' },
    });
  });

  it.each`
    description                     | response                                                                                        | expected
    ${'credits are available'}      | ${{}}                                                                                           | ${null}
    ${'credits are exhausted'}      | ${{ gitlabCreditsAvailable: false }}                                                            | ${'exhausted'}
    ${'usage billing is forbidden'} | ${{ gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: 'USAGE_BILLING_FORBIDDEN' }} | ${'billing_forbidden'}
  `('returns $expected when $description', async ({ response, expected }) => {
    const query = jest.fn().mockResolvedValue(buildGitlabCreditsStatusResponse(response));

    await expect(fetchWorkplanCreditsProblem(buildClient(query), namespaceId)).resolves.toBe(
      expected,
    );
  });

  describe('when the check fails', () => {
    const error = new Error('Network error');
    let result;

    beforeEach(async () => {
      result = await fetchWorkplanCreditsProblem(
        buildClient(jest.fn().mockRejectedValue(error)),
        namespaceId,
      );
    });

    it('returns no problem, so the flow can still start', () => {
      expect(result).toBe(null);
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });
});
