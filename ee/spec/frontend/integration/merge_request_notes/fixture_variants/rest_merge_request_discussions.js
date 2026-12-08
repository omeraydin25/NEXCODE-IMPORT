import discussions from 'test_fixtures/merge_request_notes/integration/discussions.json';
import discussionsGuest from 'test_fixtures/merge_request_notes/integration/discussions_guest.json';
import discussionsResolved from 'test_fixtures/merge_request_notes/integration/discussions_resolved.json';
import discussionsSignedOut from 'test_fixtures/merge_request_notes/integration/discussions_signed_out.json';
import discussionsTwoThreads from 'test_fixtures/merge_request_notes/integration/discussions_two_threads.json';
import discussionsWithSuggestion from 'test_fixtures/merge_request_notes/integration/discussions_with_suggestion.json';
import discussionsWithAgentSession from 'test_fixtures/merge_request_notes/integration/discussions_with_agent_session.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'restMergeRequestDiscussions',
  variants: {
    BASE: discussions,
    RESOLVED: discussionsResolved,
    WITH_SUGGESTION: discussionsWithSuggestion,
    WITH_AGENT_SESSION: discussionsWithAgentSession,
    TWO_THREADS: discussionsTwoThreads,
    GUEST: discussionsGuest,
    SIGNED_OUT: discussionsSignedOut,
    EMPTY: [],
  },
});
