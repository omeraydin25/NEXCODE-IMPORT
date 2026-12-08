import base from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_merge_request_pipelines.query.graphql.json';
import empty from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_merge_request_pipelines_empty.query.graphql.json';
import mergedResult from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_merge_request_pipelines_merged_result.query.graphql.json';
import running from 'test_fixtures/graphql/ci/merge_request_pipelines/integration/get_merge_request_pipelines_running.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'getMergeRequestPipelines',
  variants: {
    BASE: base,
    EMPTY: empty,
    MERGED_RESULT: mergedResult,
    RUNNING: running,
  },
});
