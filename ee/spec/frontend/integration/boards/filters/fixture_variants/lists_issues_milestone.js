import withMovedIssue from 'test_fixtures/graphql/boards/filters_integration/lists_issues_project_milestone_with_moved_issue.query.graphql.json';
import afterMove from 'test_fixtures/graphql/boards/filters_integration/lists_issues_project_milestone_after_move.query.graphql.json';
import milestone from 'test_fixtures/graphql/boards/filters_integration/lists_issues_project_milestone.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

// The project backlog filtered by "Milestone 1", before and after an issue in it moves to
// another milestone, so a spec can resubmit the same filter and see the board refetch.
defineFixtureVariants({
  query: 'boardFiltersMilestoneBacklog',
  variants: {
    BASE: milestone,
    WITH_MOVED_ISSUE: withMovedIssue,
    AFTER_MOVE: afterMove,
  },
});
