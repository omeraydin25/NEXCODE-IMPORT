import { HttpResponse } from 'msw';
import { getActiveVariant } from 'ee_jest/integration/core/fixture_variant_schema';
import { recordedDataset } from 'ee_jest/integration/helpers/test_helpers';
import {
  GRAPHQL_VARIANTS,
  RECORDINGS,
  REST_VARIANTS,
} from './fixture_variants/merge_request_widget';

export const CHERRY_PICK_MODAL_DATASET = recordedDataset(
  RECORDINGS.MERGED.cherryPickModal,
  '.js-cherry-pick-commit-modal',
);

export function handleMergeRequestWidgetOperation({ operationName }) {
  const variants = GRAPHQL_VARIANTS[operationName];

  return variants ? HttpResponse.json(getActiveVariant(operationName) ?? variants.BASE) : null;
}

export const mergeRequestWidgetRestEndpoints = [
  {
    name: REST_VARIANTS.widget.query,
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/widget\.json/,
    variants: REST_VARIANTS.widget,
  },
  {
    name: REST_VARIANTS.cachedWidget.query,
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/cached_widget\.json/,
    variants: REST_VARIANTS.cachedWidget,
  },
  {
    name: REST_VARIANTS.environments.query,
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/ci_environments_status/,
    variants: REST_VARIANTS.environments,
  },
  {
    name: REST_VARIANTS.testReports.query,
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/test_reports\.json/,
    variants: REST_VARIANTS.testReports,
  },
  {
    name: REST_VARIANTS.exposedArtifacts.query,
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/exposed_artifacts\.json/,
    variants: REST_VARIANTS.exposedArtifacts,
  },
  {
    name: REST_VARIANTS.basic.query,
    method: 'get',
    path: /\/-\/merge_requests\/\d+\.json/,
    variants: REST_VARIANTS.basic,
  },
  {
    name: 'restCherryPickRefs',
    method: 'get',
    path: CHERRY_PICK_MODAL_DATASET.branchesEndpoint,
    response: RECORDINGS.MERGED.refs,
  },
  // Fire-and-forget usage tracking; the Cherry-pick button posts one.
  {
    name: 'incrementUniqueUsers',
    method: 'post',
    path: '/api/v4/usage_data/increment_unique_users',
    response: {},
  },
];
