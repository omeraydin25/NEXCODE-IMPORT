import { join } from 'node:path';
import { HttpResponse } from 'msw';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';
import { getActiveVariant } from 'ee_jest/integration/core/fixture_variant_schema';
import './fixture_variants/get_resource_members';

const FIXTURES_PATH = join(
  'tmp/tests/frontend/fixtures-ee/graphql/organizations/access/integration/',
);
const fixtures = loadFixturesMap(FIXTURES_PATH);

const OPERATION_HANDLERS = {
  getOrganizationAccessArtifactRegistry: () => fixtures.getOrganizationArtifactRegistry,
  getOrganizationAccessResourceMembers: () =>
    getActiveVariant('getOrganizationAccessResourceMembers') ?? fixtures.getResourceMembers,
};

export function handleOrganizationAccessOperation({ operationName }) {
  const handler = OPERATION_HANDLERS[operationName];

  return handler ? HttpResponse.json(handler()) : null;
}
