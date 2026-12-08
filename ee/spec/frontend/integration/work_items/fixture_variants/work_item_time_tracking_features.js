import workItemTimeTrackingFeaturesBase from 'test_fixtures/graphql/work_items/integration/work_item_time_tracking_features.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';
import { setFixtureData } from 'ee_jest/integration/core/fixture_utils';

// Seconds, at the widget's 8h days and 5-day weeks: 3w 1d 1h = 129h, 3w 1d 2h = 130h.
const SIXTEEN_DAYS_ONE_HOUR = 129 * 3600;
const SIXTEEN_DAYS_TWO_HOURS = 130 * 3600;

const withSpent = setFixtureData(
  workItemTimeTrackingFeaturesBase,
  'totalTimeSpent',
  SIXTEEN_DAYS_ONE_HOUR,
);

export default defineFixtureVariants({
  query: 'workItemTimeTrackingFeatures',
  variants: {
    BASE: workItemTimeTrackingFeaturesBase,
    WITH_SPENT: withSpent,
    WITH_ESTIMATE_AND_SPENT: setFixtureData(withSpent, 'timeEstimate', SIXTEEN_DAYS_TWO_HOURS),
  },
});
