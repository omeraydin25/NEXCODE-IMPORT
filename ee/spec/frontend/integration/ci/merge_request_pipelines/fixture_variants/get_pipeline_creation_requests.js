import base from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipeline_creation_requests.query.graphql.json';
import running from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_pipeline_creation_requests_running.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'getPipelineCreationRequests',
  variants: {
    BASE: base,
    RUNNING: running,
  },
});
