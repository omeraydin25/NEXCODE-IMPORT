import base from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines.query.graphql.json';
import empty from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_empty.query.graphql.json';
import forkMergeRequests from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_fork_merge_requests.query.graphql.json';
import invalidConfig from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_invalid_config.query.graphql.json';
import mergeRequests from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_merge_requests.query.graphql.json';
import scheduled from 'test_fixtures/graphql/ci/pipelines_list/integration/get_pipelines_scheduled.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';
import { setFixtureItemsCount } from 'ee_jest/integration/core/fixture_utils';
import { PIPELINES_PER_PAGE } from '~/ci/pipelines_page/constants';

export const MANY_PAGES_PIPELINES_COUNT = PIPELINES_PER_PAGE + 1;

export default defineFixtureVariants({
  query: 'getPipelines',
  variants: {
    BASE: base,
    EMPTY: empty,
    FORK_MERGE_REQUESTS: forkMergeRequests,
    INVALID_CONFIG: invalidConfig,
    MANY_PAGES: setFixtureItemsCount({
      fixture: base,
      lookupKey: 'pipelines',
      itemCount: MANY_PAGES_PIPELINES_COUNT,
    }),
    MERGE_REQUESTS: mergeRequests,
    SCHEDULED: scheduled,
  },
});
