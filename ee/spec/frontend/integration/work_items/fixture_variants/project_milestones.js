import projectMilestonesBase from 'test_fixtures/graphql/work_items/integration/project_milestones.query.graphql.json';
import projectMilestonesWithExpired from 'test_fixtures/graphql/work_items/integration/project_milestones_with_expired.query.graphql.json';
import projectMilestonesWithMarkup from 'test_fixtures/graphql/work_items/integration/project_milestones_with_markup.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export const MARKUP_MILESTONE_TITLE = projectMilestonesWithMarkup.data.namespace.attributes.nodes
  .map(({ title }) => title)
  .find((title) => title.includes('onerror'));

export default defineFixtureVariants({
  query: 'projectMilestones',
  variants: {
    BASE: projectMilestonesBase,
    // Adds an expired and an undated milestone, in the order the server sorts them.
    WITH_EXPIRED: projectMilestonesWithExpired,
    // Adds a milestone whose title is markup to the seeded project milestones.
    WITH_MARKUP: projectMilestonesWithMarkup,
  },
});
