import base from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipelines_downstream.query.graphql.json';
import running from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipelines_downstream_running.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'getPipelinesDownstream',
  variants: {
    BASE: base,
    RUNNING: running,
  },
});
