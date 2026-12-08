import withoutData from 'test_fixtures/analytics/project_analytics_dashboards/integration/usage_overview_without_data.json';
import withData from 'test_fixtures/analytics/project_analytics_dashboards/integration/usage_overview_with_data.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

// REST variants, because `defineFixtureVariants` accepts only a single GraphQL response per variant.
export default defineRestFixtureVariants({
  query: 'projectUsageOverviewResponses',
  variants: {
    BASE: withoutData,
    WITH_DATA: withData,
  },
});
