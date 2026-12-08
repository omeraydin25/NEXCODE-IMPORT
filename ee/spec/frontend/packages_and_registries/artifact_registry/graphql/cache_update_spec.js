import { InMemoryCache } from '@apollo/client/core';
import gql from 'graphql-tag';
import possibleTypes from '~/graphql_shared/possible_types.json';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import { typePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import {
  evictArtifactEntry,
  evictClearedRepositoryDetails,
  evictDeletedRepository,
  evictRepositoriesList,
  evictUpdatedRepositoryDetails,
  removeRevokedRoleAssignment,
  updateGrantedRoleAssignment,
} from 'ee/packages_and_registries/artifact_registry/graphql/utils/cache_update';
import getRepositoryRoleAssignmentsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_role_assignments.query.graphql';
import {
  ORGANIZATION_GID,
  REGISTRY_ID,
  REPOSITORY_ID,
  mockRepository,
  mockRoleAssignmentsTwoMembers,
} from '../mock_data';

// One repository normalizes under two unrelated typenames, so these assertions read the cache
// keys directly rather than through a query: which entry a write reaches is the whole point.
describe('Artifact registry cache updates', () => {
  const { name } = mockRepository;
  const OLD_DESCRIPTION = 'The description before the edit';

  let cache;

  const keyFor = (__typename) => cache.identify({ __typename, name });

  const listKey = () => keyFor('ArtifactRegistryRepository');
  const detailKey = () => keyFor('ArtifactRegistryRepositoryDetails');

  const organizationKey = () =>
    cache.identify({ __typename: 'Organization', id: ORGANIZATION_GID });

  // Both entries are referenced from ROOT_QUERY, as a real read leaves them. Seeding them
  // unreachable would let `cache.gc()` sweep both and the eviction would look broader than it
  // is.
  const seedBothEntries = () => {
    cache.restore({
      ROOT_QUERY: {
        __typename: 'Query',
        listed: { __ref: listKey() },
        detailed: { __ref: detailKey() },
      },
      [listKey()]: {
        __typename: 'ArtifactRegistryRepository',
        name,
        description: OLD_DESCRIPTION,
      },
      [detailKey()]: {
        __typename: 'ArtifactRegistryRepositoryDetails',
        name,
        description: OLD_DESCRIPTION,
      },
    });
  };

  const runUpdate = (errors = []) =>
    evictUpdatedRepositoryDetails(name)(cache, { data: { updateRepository: { errors } } });

  beforeEach(() => {
    cache = new InMemoryCache({
      possibleTypes,
      typePolicies: { ...globalTypePolicies, ...typePolicies },
    });

    seedBothEntries();
  });

  const registryKey = () => cache.identify({ __typename: 'ArtifactRegistry', id: REGISTRY_ID });

  const hasCachedRegistry = () =>
    Object.prototype.hasOwnProperty.call(
      cache.extract()[organizationKey()] ?? {},
      'artifactRegistry',
    );

  const hasCachedStatistics = () =>
    Object.prototype.hasOwnProperty.call(cache.extract()[registryKey()] ?? {}, 'statistics');

  const seedOrganization = (fields) => {
    cache.restore({
      ROOT_QUERY: { __typename: 'Query', organization: { __ref: organizationKey() } },
      [organizationKey()]: {
        __typename: 'Organization',
        id: ORGANIZATION_GID,
        artifactRegistry: { __ref: registryKey() },
        ...fields,
      },
      [registryKey()]: {
        __typename: 'ArtifactRegistry',
        id: REGISTRY_ID,
        statistics: { __typename: 'ArtifactRegistryNamespaceStatistics', repositoriesCount: '7' },
      },
    });
  };

  describe('evictArtifactEntry', () => {
    it('removes the target across sort orders without disturbing siblings or page cursors', () => {
      const query = gql`
        query versions($sort: String!) {
          versions(sort: $sort) {
            nodes {
              id
            }
            pageInfo {
              startCursor
              endCursor
            }
          }
        }
      `;
      const node = (id) => ({ __typename: 'ArtifactRegistryVersion', id });
      const pageInfo = { __typename: 'PageInfo', startCursor: 'first', endCursor: 'last' };
      const sorts = ['ASC', 'DESC'];
      sorts.forEach((sort) =>
        cache.writeQuery({
          query,
          variables: { sort },
          data: {
            versions: {
              __typename: 'ArtifactRegistryVersionConnection',
              nodes: [node('target'), node('sibling')],
              pageInfo,
            },
          },
        }),
      );

      evictArtifactEntry(cache, 'target', 'ArtifactRegistryVersion');

      sorts.forEach((sort) => {
        expect(cache.readQuery({ query, variables: { sort } }).versions).toMatchObject({
          nodes: [node('sibling')],
          pageInfo,
        });
      });
    });
  });

  describe('evictRepositoriesList', () => {
    const UNFILTERED = 'artifactRegistryRepositories({})';
    const FILTERED = 'artifactRegistryRepositories({"kind":"REMOTE"})';

    const cachedVariants = () =>
      Object.keys(cache.extract()[organizationKey()] ?? {}).filter((field) =>
        field.startsWith('artifactRegistryRepositories'),
      );

    const runCreate = (errors = []) =>
      evictRepositoriesList(ORGANIZATION_GID)(cache, {
        data: { createRepository: { errors } },
      });

    beforeEach(() => {
      seedOrganization({ [UNFILTERED]: { nodes: [] }, [FILTERED]: { nodes: [] } });
    });

    it('seeds both variants and the registry statistics, so the assertions below distinguish them', () => {
      expect(cachedVariants()).toEqual([UNFILTERED, FILTERED]);
      expect(hasCachedStatistics()).toBe(true);
    });

    it('drops every cached variant of the list field', () => {
      runCreate();

      expect(cachedVariants()).toEqual([]);
    });

    it('drops only the statistics off the registry, leaving the parent the create form still reads', () => {
      runCreate();

      expect(hasCachedStatistics()).toBe(false);
      expect(hasCachedRegistry()).toBe(true);
    });

    it('leaves them alone when the create reported errors', () => {
      runCreate(['Name has already been taken']);

      expect(cachedVariants()).toEqual([UNFILTERED, FILTERED]);
      expect(hasCachedStatistics()).toBe(true);
    });
  });

  describe('evictDeletedRepository', () => {
    const runDelete = (errors = []) =>
      evictDeletedRepository(ORGANIZATION_GID, name)(cache, {
        data: { deleteRepository: { errors } },
      });

    beforeEach(() => {
      seedOrganization({ 'artifactRegistryRepositories({})': { nodes: [] } });
    });

    it('drops only the statistics off the registry, so the header count is re-read', () => {
      runDelete();

      expect(hasCachedStatistics()).toBe(false);
      expect(hasCachedRegistry()).toBe(true);
    });

    it('leaves the statistics alone when the delete reported errors', () => {
      runDelete(['Repository not found']);

      expect(hasCachedStatistics()).toBe(true);
    });
  });

  describe('evictUpdatedRepositoryDetails', () => {
    it('seeds both entries, so the assertions below distinguish them', () => {
      expect(Object.keys(cache.extract())).toEqual(
        expect.arrayContaining([listKey(), detailKey()]),
      );
    });

    it('drops the detail entry an update cannot reach', () => {
      runUpdate();

      expect(cache.extract()[detailKey()]).toBeUndefined();
    });

    it('keeps the list entry, which the payload just rewrote', () => {
      runUpdate();

      expect(cache.extract()[listKey()]).toMatchObject({ description: OLD_DESCRIPTION });
    });

    it('leaves both entries alone when the update reported errors', () => {
      runUpdate(['Repository could not be updated']);

      expect(cache.extract()[detailKey()]).toMatchObject({ description: OLD_DESCRIPTION });
      expect(cache.extract()[listKey()]).toMatchObject({ description: OLD_DESCRIPTION });
    });
  });

  describe('evictClearedRepositoryDetails', () => {
    const runClear = (errors = []) =>
      evictClearedRepositoryDetails(name)(cache, { data: { clearRepositoryCache: { errors } } });

    it('drops the detail entry of the named repository', () => {
      runClear();

      expect(cache.extract()[detailKey()]).toBeUndefined();
    });

    it('leaves the list entry, which the clear does not touch', () => {
      runClear();

      expect(cache.extract()[listKey()]).toMatchObject({ description: OLD_DESCRIPTION });
    });

    it('leaves the detail entry alone when the clear was refused', () => {
      runClear(['Repository not found.']);

      expect(cache.extract()[detailKey()]).toMatchObject({ description: OLD_DESCRIPTION });
    });
  });

  describe('removeRevokedRoleAssignment', () => {
    const OTHER_REPOSITORY_ID = '01937b2e-0000-7000-8000-000000000499';
    const [{ assignee }] = mockRoleAssignmentsTwoMembers.nodes;

    // `roles` is a key argument of the connection, so this read is cached apart from the card's.
    const roleFilteredAssignmentsQuery = gql`
      query roleFilteredAssignments($resourceId: String!, $roles: [ArtifactRegistryRole!]) {
        artifactRegistryRoleAssignments(resourceIds: [$resourceId], roles: $roles) {
          nodes {
            role
            assignee {
              id
            }
          }
        }
      }
    `;
    const roleFilter = {
      resourceId: REPOSITORY_ID,
      roles: ['ARTIFACT_MANAGER', 'ARTIFACT_VIEWER'],
    };

    const assigneeIds = ({ artifactRegistryRoleAssignments }) =>
      artifactRegistryRoleAssignments.nodes.map((node) => node.assignee.id);

    const readAssigneeIds = (resourceId) =>
      assigneeIds(
        cache.readQuery({
          query: getRepositoryRoleAssignmentsQuery,
          variables: { resourceId, first: 100 },
        }),
      );

    const readRoleFilteredAssigneeIds = () =>
      assigneeIds(cache.readQuery({ query: roleFilteredAssignmentsQuery, variables: roleFilter }));

    const runRevoke = (errors = []) =>
      removeRevokedRoleAssignment({ assigneeId: assignee.id, resourceId: REPOSITORY_ID })(cache, {
        data: { revokeRole: { errors } },
      });

    beforeEach(() => {
      [REPOSITORY_ID, OTHER_REPOSITORY_ID].forEach((resourceId) =>
        cache.writeQuery({
          query: getRepositoryRoleAssignmentsQuery,
          variables: { resourceId, first: 100 },
          data: { artifactRegistryRoleAssignments: mockRoleAssignmentsTwoMembers },
        }),
      );
    });

    it('drops only the assignment of the member from the connection of the repository', () => {
      runRevoke();

      expect(readAssigneeIds(REPOSITORY_ID)).toEqual(['gid://gitlab/User/902']);
    });

    it('drops the assignment from every cached variant of the connection of the repository', () => {
      cache.writeQuery({
        query: roleFilteredAssignmentsQuery,
        variables: roleFilter,
        data: { artifactRegistryRoleAssignments: mockRoleAssignmentsTwoMembers },
      });

      runRevoke();

      expect(readAssigneeIds(REPOSITORY_ID)).toEqual(['gid://gitlab/User/902']);
      expect(readRoleFilteredAssigneeIds()).toEqual(['gid://gitlab/User/902']);
    });

    it('leaves the assignment the same member holds on another repository', () => {
      runRevoke();

      expect(readAssigneeIds(OTHER_REPOSITORY_ID)).toEqual([
        'gid://gitlab/User/901',
        'gid://gitlab/User/902',
      ]);
    });

    it('leaves the connection alone when the revoke was refused', () => {
      runRevoke(['Assignee not found.']);

      expect(readAssigneeIds(REPOSITORY_ID)).toEqual([
        'gid://gitlab/User/901',
        'gid://gitlab/User/902',
      ]);
    });
  });

  describe('updateGrantedRoleAssignment', () => {
    const OTHER_REPOSITORY_ID = '01937b2e-0000-7000-8000-000000000499';
    const [{ assignee }] = mockRoleAssignmentsTwoMembers.nodes;

    const roleFilteredAssignmentsQuery = gql`
      query roleFilteredAssignments($resourceId: String!, $roles: [ArtifactRegistryRole!]) {
        artifactRegistryRoleAssignments(resourceIds: [$resourceId], roles: $roles) {
          nodes {
            role
            assignee {
              id
            }
          }
        }
      }
    `;
    const roleFilter = {
      resourceId: REPOSITORY_ID,
      roles: ['ARTIFACT_MANAGER', 'ARTIFACT_VIEWER'],
    };

    const roles = ({ artifactRegistryRoleAssignments }) =>
      artifactRegistryRoleAssignments.nodes.map((node) => node.role);

    const readRoles = (resourceId) =>
      roles(
        cache.readQuery({
          query: getRepositoryRoleAssignmentsQuery,
          variables: { resourceId, first: 100 },
        }),
      );

    const readRoleFilteredRoles = () =>
      roles(cache.readQuery({ query: roleFilteredAssignmentsQuery, variables: roleFilter }));

    const runGrant = (errors = []) =>
      updateGrantedRoleAssignment({
        assigneeId: assignee.id,
        resourceId: REPOSITORY_ID,
        role: 'ARTIFACT_CONTRIBUTOR',
      })(cache, { data: { grantRole: { errors } } });

    beforeEach(() => {
      [REPOSITORY_ID, OTHER_REPOSITORY_ID].forEach((resourceId) =>
        cache.writeQuery({
          query: getRepositoryRoleAssignmentsQuery,
          variables: { resourceId, first: 100 },
          data: { artifactRegistryRoleAssignments: mockRoleAssignmentsTwoMembers },
        }),
      );
    });

    it('sets the role of only the member in the connection of the repository', () => {
      runGrant();

      expect(readRoles(REPOSITORY_ID)).toEqual(['ARTIFACT_CONTRIBUTOR', 'ARTIFACT_VIEWER']);
    });

    it('sets the role in every cached variant of the connection of the repository', () => {
      cache.writeQuery({
        query: roleFilteredAssignmentsQuery,
        variables: roleFilter,
        data: { artifactRegistryRoleAssignments: mockRoleAssignmentsTwoMembers },
      });

      runGrant();

      expect(readRoles(REPOSITORY_ID)).toEqual(['ARTIFACT_CONTRIBUTOR', 'ARTIFACT_VIEWER']);
      expect(readRoleFilteredRoles()).toEqual(['ARTIFACT_CONTRIBUTOR', 'ARTIFACT_VIEWER']);
    });

    it('leaves the role the same member holds on another repository', () => {
      runGrant();

      expect(readRoles(OTHER_REPOSITORY_ID)).toEqual(['ARTIFACT_MANAGER', 'ARTIFACT_VIEWER']);
    });

    it('leaves the connection alone when the grant was refused', () => {
      runGrant(['Not allowed.']);

      expect(readRoles(REPOSITORY_ID)).toEqual(['ARTIFACT_MANAGER', 'ARTIFACT_VIEWER']);
    });
  });
});
