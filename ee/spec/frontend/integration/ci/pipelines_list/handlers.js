import { join } from 'node:path';
import { HttpResponse } from 'msw';
import {
  createFixturePaginator,
  loadFixturesMap,
  mapStaticOperationHandlers,
} from 'ee_jest/integration/core/fixture_utils';
import { getActiveVariant } from 'ee_jest/integration/core/fixture_variant_schema';
import './fixture_variants/get_pipelines';
import './fixture_variants/get_all_pipelines_count';
import './fixture_variants/get_pipelines_by_ids';

const FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/graphql/ci/pipelines_list/integration/');
const fixtures = loadFixturesMap(FIXTURES_PATH);

const paginatePipelines = createFixturePaginator({ lookupKey: 'pipelines' });

const OPERATION_HANDLERS = {
  ...mapStaticOperationHandlers(fixtures),
  getPipelines: ({ variables }) =>
    (variables.ids && getActiveVariant('getPipelinesByIds')) ??
    paginatePipelines(getActiveVariant('getPipelines') ?? fixtures.getPipelines, variables),
};

export function handlePipelinesListOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  if (!handler) {
    return null;
  }

  return HttpResponse.json(handler({ variables }));
}
