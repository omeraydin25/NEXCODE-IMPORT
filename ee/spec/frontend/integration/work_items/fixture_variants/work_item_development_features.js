import workItemDevelopmentFeaturesBase from 'test_fixtures/graphql/work_items/integration/work_item_development_features.query.graphql.json';
import workItemDevelopmentWithMergeRequestAnonymousFeatures from 'test_fixtures/graphql/work_items/integration/work_item_development_with_merge_request_anonymous_features.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'workItemDevelopmentFeatures',
  variants: {
    BASE: workItemDevelopmentFeaturesBase,
    ANONYMOUS_WITH_MERGE_REQUEST: workItemDevelopmentWithMergeRequestAnonymousFeatures,
  },
});
