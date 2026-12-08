import { join } from 'node:path';
import { HttpResponse } from 'msw';
import {
  loadFixturesMap,
  mapStaticOperationHandlers,
} from 'ee_jest/integration/core/fixture_utils';
import './fixture_variants/get_merge_request_pipelines';
import './fixture_variants/get_pipelines_downstream';
import './fixture_variants/get_pipeline_creation_requests';

const FIXTURES_PATH = join(
  'tmp/tests/frontend/fixtures-ee/graphql/ci/merge_request_pipelines/integration/',
);

const OPERATION_HANDLERS = mapStaticOperationHandlers(loadFixturesMap(FIXTURES_PATH));

export function handleMergeRequestPipelinesOperation({ operationName }) {
  const handler = OPERATION_HANDLERS[operationName];

  return handler ? HttpResponse.json(handler()) : null;
}
