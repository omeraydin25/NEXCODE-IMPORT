import base from 'test_fixtures/graphql/boards/drawer/integration/items/weighted/work_item_time_tracking.query.graphql.json';
import timeSpent from 'test_fixtures/graphql/boards/drawer/integration/variants/work_item_time_tracking_spent.query.graphql.json';
import timeEstimate from 'test_fixtures/graphql/boards/drawer/integration/variants/work_item_time_tracking_estimate.query.graphql.json';
import timeEstimateAndSpent from 'test_fixtures/graphql/boards/drawer/integration/variants/work_item_time_tracking_estimate_and_spent.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

// The weighted card's time tracking.
export default defineFixtureVariants({
  query: 'boardDrawerTimeTracking',
  variants: {
    BASE: base,
    TIME_SPENT: timeSpent,
    TIME_ESTIMATE: timeEstimate,
    TIME_ESTIMATE_AND_SPENT: timeEstimateAndSpent,
  },
});
