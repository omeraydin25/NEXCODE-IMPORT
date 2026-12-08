import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import waitForPromises from 'helpers/wait_for_promises';
import { initMergeRequestAgentPresence } from 'ee_else_ce/merge_requests/init_merge_request_agent_presence';
import { initAgentPresence } from '~/merge_requests/init_agent_presence';
import * as Sentry from '~/sentry/sentry_browser_wrapper';

jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('ee_else_ce/merge_requests/init_merge_request_agent_presence', () => ({
  initMergeRequestAgentPresence: jest.fn(),
}));

describe('initAgentPresence', () => {
  afterEach(() => {
    resetHTMLFixture();
  });

  describe('when the header has the agent author mount point', () => {
    beforeEach(async () => {
      setHTMLFixture('<span class="js-mr-agent-author"></span>');
      initAgentPresence();
      await waitForPromises();
    });

    it('starts the agent presence line', () => {
      expect(initMergeRequestAgentPresence).toHaveBeenCalled();
    });
  });

  describe('when the agent presence line fails to load', () => {
    const error = new Error('Chunk load failed');

    beforeEach(async () => {
      initMergeRequestAgentPresence.mockRejectedValueOnce(error);
      setHTMLFixture('<span class="js-mr-agent-author"></span>');
      initAgentPresence();
      await waitForPromises();
    });

    it('reports the error', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });

  describe('when the header has no agent author mount point', () => {
    beforeEach(async () => {
      setHTMLFixture('<span></span>');
      initAgentPresence();
      await waitForPromises();
    });

    it('does not load the agent presence line', () => {
      expect(initMergeRequestAgentPresence).not.toHaveBeenCalled();
    });
  });
});
