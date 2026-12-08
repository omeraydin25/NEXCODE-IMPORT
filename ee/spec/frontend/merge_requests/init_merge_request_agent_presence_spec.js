import { createMockClient } from 'helpers/mock_apollo_helper';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import waitForPromises from 'helpers/wait_for_promises';
import createDefaultClient from '~/lib/graphql';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import { initMergeRequestAgentPresence } from 'ee/merge_requests/init_merge_request_agent_presence';
import mergeRequestAgentPresenceQuery from 'ee/merge_requests/queries/merge_request_agent_presence.query.graphql';
import { mergeRequestAgentPresenceResponse, mockAgentPresence } from './mock_data';

jest.mock('~/lib/graphql');
jest.mock('~/sentry/sentry_browser_wrapper');

describe('initMergeRequestAgentPresence', () => {
  let agentPresenceHandler;

  const setFixture = () =>
    setHTMLFixture(`
      <div>
        <div class="merge-request-author-container">
          <span class="js-mr-agent-author" data-project-path="group/project" data-iid="5">
            <a data-testid="author-link">Nkem Okafor</a>
          </span>
          requested to merge
        </div>
        <time>18 minutes ago</time>
        <span class="merge-request-agent-session"><span class="js-mr-agent-session"></span></span>
      </div>
    `);

  const init = async (response = mergeRequestAgentPresenceResponse()) => {
    agentPresenceHandler = jest.fn().mockResolvedValue(response);
    createDefaultClient.mockReturnValue(
      createMockClient([[mergeRequestAgentPresenceQuery, agentPresenceHandler]]),
    );

    await initMergeRequestAgentPresence();
    await waitForPromises();
  };

  const findAuthorLink = () => document.querySelector('[data-testid="author-link"]');
  const findAgentLink = () => document.querySelector('[data-testid="agent-link"]');
  const findSessionLink = () => document.querySelector('[data-testid="session-link"]');
  const findAuthorContainer = () => document.querySelector('.merge-request-author-container');

  afterEach(() => {
    resetHTMLFixture();
  });

  describe('when the page has no agent author mount point', () => {
    beforeEach(async () => {
      setHTMLFixture('<div></div>');
      await init();
    });

    it('does not request agent presence', () => {
      expect(agentPresenceHandler).not.toHaveBeenCalled();
    });
  });

  describe('when a session created the merge request', () => {
    beforeEach(async () => {
      setFixture();
      await init();
    });

    it('requests agent presence for the merge request', () => {
      expect(agentPresenceHandler).toHaveBeenCalledWith({ fullPath: 'group/project', iid: '5' });
    });

    it('replaces the author with the agent on behalf of the user', () => {
      expect(findAuthorLink()).toBeNull();
      expect(findAgentLink().textContent).toBe('Developer Agent');
      expect(
        document.querySelector('[data-testid="author-full"]').textContent.replace(/\s+/g, ' '),
      ).toBe('Developer Agent on behalf of @nokafor');
    });

    it('marks the author container for the agent layout', () => {
      expect(findAuthorContainer().classList).toContain('is-agent-author');
    });

    it('adds the session link inside the wrapper the sticky header hides', () => {
      expect(
        document.querySelector('.merge-request-agent-session [data-testid="session-link"]'),
      ).not.toBeNull();
      expect(findSessionLink().getAttribute('href')).toBe(
        '/other-group/sessions-project/-/automate/agent-sessions/42',
      );
    });
  });

  describe('when GitLab Duo Chat is available', () => {
    beforeEach(async () => {
      setFixture();
      await init();
      jest.spyOn(eventHub, '$emit');
    });

    it('opens the session in the panel on click', () => {
      findSessionLink().click();

      expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
    });
  });

  describe('when the current user cannot read the session', () => {
    beforeEach(async () => {
      setFixture();
      await init(
        mergeRequestAgentPresenceResponse({
          ...mockAgentPresence,
          userPermissions: { readDuoWorkflow: false },
        }),
      );
    });

    it('still names the agent', () => {
      expect(findAgentLink().textContent).toBe('Developer Agent');
    });

    it('does not render the session link', () => {
      expect(findSessionLink()).toBeNull();
    });
  });

  describe('when the merge request has no agent presence', () => {
    beforeEach(async () => {
      setFixture();
      await init(mergeRequestAgentPresenceResponse(null));
    });

    it('keeps the author', () => {
      expect(findAuthorLink().textContent).toBe('Nkem Okafor');
      expect(findSessionLink()).toBeNull();
    });

    it('keeps the author container layout', () => {
      expect(findAuthorContainer().classList).not.toContain('is-agent-author');
    });
  });

  describe('when the request fails', () => {
    beforeEach(async () => {
      setFixture();
      agentPresenceHandler = jest.fn().mockRejectedValue(new Error('Network error'));
      createDefaultClient.mockReturnValue(
        createMockClient([[mergeRequestAgentPresenceQuery, agentPresenceHandler]]),
      );

      await initMergeRequestAgentPresence();
    });

    it('keeps the author', () => {
      expect(findAuthorLink().textContent).toBe('Nkem Okafor');
      expect(findAgentLink()).toBeNull();
    });

    it('reports the error', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error));
    });
  });
});
