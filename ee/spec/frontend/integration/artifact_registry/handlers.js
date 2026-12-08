import { join } from 'node:path';
import { HttpResponse } from 'msw';
import { loadFixturesMap, matchFixture } from 'ee_jest/integration/core/fixture_utils';

const FIXTURES_PATH = join(
  'tmp/tests/frontend/fixtures-ee/graphql/packages_and_registries/artifact_registry/integration/',
);
const fixtures = loadFixturesMap(FIXTURES_PATH);

const repositoryOf = (fixture) => fixture.data.organization.artifactRegistryRepository;

export const mavenRepository = repositoryOf(fixtures.artifactMaven);
export const imageRepository = repositoryOf(fixtures.artifactImage);
export const missingArtifactRepository = repositoryOf(fixtures.artifactNotFound);

const byRepositoryName = (entries) =>
  entries.map((fixture) => ({
    matches: ({ name }) => name === repositoryOf(fixture).name,
    fixture,
  }));

const ARTIFACT_TABLE = byRepositoryName([
  fixtures.artifactMaven,
  fixtures.artifactImage,
  fixtures.artifactNotFound,
]);
const VERSIONS_TABLE = byRepositoryName([fixtures.artifactVersionsMaven]);
const MANIFESTS_TABLE = byRepositoryName([fixtures.artifactManifestsImage]);

// Creating a key flips this so the refetch after it lists the new key, like the backend.
let rpmSigningKeyCreated = false;

export const resetArtifactRegistryState = () => {
  rpmSigningKeyCreated = false;
};

const OPERATION_HANDLERS = {
  getArtifactRegistryRepositories: () => fixtures.getArtifactRegistryRepositories,
  getArtifactRegistryNamespaceStatistics: () => fixtures.getArtifactRegistryNamespaceStatistics,
  getArtifactRegistryPermissions: () => fixtures.getArtifactRegistryPermissions,
  getArtifactRegistryRpmSigningKeys: () =>
    rpmSigningKeyCreated
      ? fixtures.rpmSigningKeysAfterCreate
      : fixtures.getArtifactRegistryRpmSigningKeys,
  createArtifactRegistryRpmSigningKey: () => {
    rpmSigningKeyCreated = true;
    return fixtures.createArtifactRegistryRpmSigningKey;
  },
  getArtifactRegistryRepositoryArtifact: (variables) =>
    matchFixture(variables, ARTIFACT_TABLE, 'getArtifactRegistryRepositoryArtifact').fixture,
  getArtifactRegistryArtifactVersions: (variables) =>
    matchFixture(variables, VERSIONS_TABLE, 'getArtifactRegistryArtifactVersions').fixture,
  getArtifactRegistryArtifactManifests: (variables) =>
    matchFixture(variables, MANIFESTS_TABLE, 'getArtifactRegistryArtifactManifests').fixture,
};

export function handleArtifactRegistryOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  return handler ? HttpResponse.json(handler(variables)) : null;
}
