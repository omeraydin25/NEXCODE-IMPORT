import trace from 'test_fixtures/graphql/ci/job_details/integration/trace.json';
import {
  defineRestFixtureVariants,
  respond,
} from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'restJobLog',
  variants: {
    BASE: trace,
    // Rails answers 204 for a job with no log.
    NO_TRACE: respond({ status: 204 }),
  },
});
