import { setFeatureFlags, setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import restMergeRequestDiscussionsVariants from './fixture_variants/rest_merge_request_discussions';
import { findNote, mountMergeRequestNotesApp } from './test_setup';

const sessionNotes = restMergeRequestDiscussionsVariants.WITH_AGENT_SESSION.flatMap(
  ({ notes }) => notes,
).filter(({ agent_presence: agentPresence }) => agentPresence);

const findSessionNote = (action) =>
  sessionNotes.find(({ agent_session_action: sessionAction }) => sessionAction === action);

const startedNote = findSessionNote('started');
const failedNote = findSessionNote('failed');
const { agent_name: agentName, user } = startedNote.agent_presence;
const failureReason = failedNote.agent_session_failure_reason;

const findAgentLink = (note) => findNote(note)?.querySelector('[data-testid="agent-link"]');

const noteText = (note) =>
  findNote(note)?.querySelector('.note-header-info')?.textContent.replace(/\s+/g, ' ') ?? '';

describe('Agent session system notes on the merge request overview', () => {
  describe('when agent presence consolidation is enabled', () => {
    setupBeforeEach(async () => {
      setFeatureFlags({ agentPresenceConsolidation: true });
      setQueryVariant(restMergeRequestDiscussionsVariants).withAgentSession();
      await mountMergeRequestNotesApp();
      await waitForElement(() => findAgentLink(startedNote));
      await waitForElement(() => findAgentLink(failedNote));
    });

    it('shows who the session that started was on behalf of', () => {
      expect(noteText(startedNote)).toContain(
        `by ${agentName} started on behalf of @${user.username}`,
      );
    });

    it('shows why the session failed', () => {
      expect(noteText(failedNote)).toContain(
        `by ${agentName} failed (${failureReason}) on behalf of @${user.username}`,
      );
    });

    it('replaces the stored note text', () => {
      expect(noteText(startedNote)).not.toContain('started session');
    });
  });

  describe('when agent presence consolidation is disabled', () => {
    setupBeforeEach(async () => {
      setFeatureFlags({ agentPresenceConsolidation: false });
      setQueryVariant(restMergeRequestDiscussionsVariants).withAgentSession();
      await mountMergeRequestNotesApp();
      await waitForElement(() => findNote(startedNote));
    });

    it('shows the stored note text', () => {
      expect(noteText(startedNote)).toContain('started session');
      expect(noteText(startedNote)).not.toContain(`by ${agentName} started`);
    });
  });
});
