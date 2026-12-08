import base from 'test_fixtures/graphql/ci/pipelines_list/integration/get_all_pipelines_count.query.graphql.json';
import empty from 'test_fixtures/graphql/ci/pipelines_list/integration/get_all_pipelines_count_empty.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'getAllPipelinesCount',
  variants: {
    BASE: base,
    EMPTY: empty,
  },
});
