import workItemNotesAgentSession from 'test_fixtures/graphql/work_items/integration/work_item_notes_by_iid_features_agent_session.query.graphql.json';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { setFeatureFlags, setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { workItemNotesByIidFeatures as workItemNotesByIidFeaturesVariants } from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

const sessionNotes =
  workItemNotesAgentSession.data.namespace.workItem.features.notes.discussions.nodes
    .flatMap(({ notes }) => notes.nodes)
    .filter(({ agentPresence }) => agentPresence);

const findSessionNote = (action) =>
  sessionNotes.find(({ agentSessionAction }) => agentSessionAction === action);

const startedNote = findSessionNote('STARTED');
const failedNote = findSessionNote('FAILED');
const { agentName, user } = startedNote.agentPresence;

const findNote = (note) => document.getElementById(`note_${getIdFromGraphQLId(note.id)}`);
const noteText = (note) =>
  findNote(note)?.querySelector('.note-header-info')?.textContent.replace(/\s+/g, ' ') ?? '';

describe('Agent session system notes on a work item', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const openWorkItem = async () => {
    setQueryVariant(workItemNotesByIidFeaturesVariants).agentSessionSystemNotes();
    mountWorkItemsListApp({ router });
    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
    await testHelpers.waitForElement(() => findNote(failedNote));
  };

  const findAgentLink = (note) => findNote(note)?.querySelector('[data-testid="agent-link"]');

  describe('when agent presence consolidation is enabled', () => {
    setupBeforeEach(async () => {
      setFeatureFlags({ agentPresenceConsolidation: true });
      await openWorkItem();
      await testHelpers.waitForElement(() => findAgentLink(startedNote));
      await testHelpers.waitForElement(() => findAgentLink(failedNote));
    });

    it('shows who the session that started was on behalf of', () => {
      expect(noteText(startedNote)).toContain(
        `by ${agentName} started on behalf of @${user.username}`,
      );
    });

    it('shows why the session failed', () => {
      expect(noteText(failedNote)).toContain(
        `by ${agentName} failed (${failedNote.agentSessionFailureReason}) on behalf of @${user.username}`,
      );
    });

    it('replaces the stored note text', () => {
      expect(noteText(startedNote)).not.toContain('started session');
    });
  });

  describe('when agent presence consolidation is disabled', () => {
    setupBeforeEach(async () => {
      setFeatureFlags({ agentPresenceConsolidation: false });
      await openWorkItem();
    });

    it('shows the stored note text', () => {
      expect(noteText(startedNote)).toContain('started session');
      expect(noteText(startedNote)).not.toContain(`by ${agentName} started`);
    });
  });
});
