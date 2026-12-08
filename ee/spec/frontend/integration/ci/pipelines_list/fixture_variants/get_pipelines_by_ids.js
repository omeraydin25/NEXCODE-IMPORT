import base from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines.query.graphql.json';
import afterCancel from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_after_cancel.query.graphql.json';
import afterGracefulCancel from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_after_graceful_cancel.query.graphql.json';
import afterRetry from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_after_retry.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'getPipelinesByIds',
  variants: {
    BASE: base,
    AFTER_CANCEL: afterCancel,
    AFTER_GRACEFUL_CANCEL: afterGracefulCancel,
    AFTER_RETRY: afterRetry,
  },
});
