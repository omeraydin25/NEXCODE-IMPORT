import awardEmojis from 'test_fixtures/graphql/boards/filters_integration/award_emojis.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

// The emoji autocomplete path is not scoped to a namespace, so this endpoint also answers the
// work items suites. BASE keeps the empty list they expect; the board reaction specs opt in.
export default defineRestFixtureVariants({
  query: 'boardFiltersAwardEmojis',
  variants: {
    BASE: [],
    RECORDED: awardEmojis,
  },
});
