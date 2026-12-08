import { GlAlert, GlKeysetPagination, GlSkeletonLoader } from '@gitlab/ui';
import { isUndefined, omitBy, pick } from 'lodash-es';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import mavenArtifactFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_artifact.query.graphql.json';
import npmArtifactFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_artifact.npm.query.graphql.json';
import goArtifactFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_artifact.go.query.graphql.json';
import imageArtifactFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_artifact.image.query.graphql.json';
import { useFakeDate } from 'helpers/fake_date';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import { createAlert } from '~/alert';
import AccessorUtilities from '~/lib/utils/accessor';
import { useLocalStorageSpy } from 'helpers/local_storage_helper';
import FilteredSearchBarRoot from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import { FILTERED_SEARCH_TERM } from '~/vue_shared/components/filtered_search_bar/constants';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import NotFound from 'ee/packages_and_registries/artifact_registry/components/not_found.vue';
import { typePolicies as artifactRegistryTypePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import getArtifactQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_artifact.query.graphql';
import getArtifactManifestsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_artifact_manifests.query.graphql';
import getArtifactVersionsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_artifact_versions.query.graphql';
import getFilteredArtifactVersionsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_filtered_artifact_versions.query.graphql';
import FormatLogo from 'ee/packages_and_registries/artifact_registry/repositories/components/format_logo.vue';
import ArtifactActions from 'ee/packages_and_registries/artifact_registry/repositories/versions/artifact_actions.vue';
import ManifestsTable from 'ee/packages_and_registries/artifact_registry/repositories/versions/manifests_table.vue';
import VersionsTable from 'ee/packages_and_registries/artifact_registry/repositories/versions/versions_table.vue';
import VersionListEmptyState from 'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_empty_state.vue';
import VersionListToolbar from 'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_toolbar.vue';
import {
  toFilterQuery,
  toFilterVariables,
} from 'ee/packages_and_registries/artifact_registry/repositories/versions/list_filters';
import VersionList from 'ee/packages_and_registries/artifact_registry/repositories/versions/version_list.vue';
import VersionsSection from 'ee/packages_and_registries/artifact_registry/repositories/versions/versions_section.vue';
import ViewOptions from 'ee/packages_and_registries/artifact_registry/repositories/versions/view_options.vue';
import {
  ARTIFACT_SORT_DEFAULT,
  GRAPHQL_PAGE_SIZE,
  VERSION_LIST_COLUMNS_STORAGE_KEY,
} from 'ee/packages_and_registries/artifact_registry/constants';
import { createRouter } from 'ee/packages_and_registries/artifact_registry/router';
import {
  BASE_PATH,
  FIRST_PAGE_END_CURSOR,
  ORGANIZATION_GID,
  SECOND_PAGE_START_CURSOR,
  mockArtifactRepository,
  mockDeniedRepositoryPermissions,
  mockEmptyManifestPage,
  mockEmptyVersionPage,
  mockFirstManifestPage,
  mockFirstVersionPage,
  mockManifestPage,
  mockManifests,
  mockRepositoryPermissions,
  mockRepositoryResponse,
  createBreadCrumbState,
  mockSecondManifestPage,
  mockSecondVersionPage,
  mockVersionPage,
  mockVersions,
  resetBreadCrumbState,
} from '../../mock_data';

jest.mock('@gitlab/frontend-utils', () => {
  const actual = jest.requireActual('@gitlab/frontend-utils');
  return {
    ...actual,
    getStorageValue: jest.fn((key) => {
      const val = globalThis.localStorage.getItem(key);
      return val === null ? { exists: false } : { exists: true, value: JSON.parse(val) };
    }),
  };
});

Vue.use(VueApollo);

jest.mock('~/alert');

// The format decides which connection the page reads and which table region renders it, so each
// format is paired with the page it reads and the rows that page carries.
const CONNECTIONS = [
  ['GO', mockVersionPage, mockVersions],
  ['MAVEN', mockVersionPage, mockVersions],
  ['NPM', mockVersionPage, mockVersions],
  ['DOCKER', mockManifestPage, mockManifests],
  ['OCI', mockManifestPage, mockManifests],
];

const PAGE_FOR = Object.fromEntries(CONNECTIONS.map(([format, page]) => [format, page]));

const EMPTY_READ_FOR = {
  GO: { page: mockEmptyVersionPage, holds: 'versions' },
  MAVEN: { page: mockEmptyVersionPage, holds: 'versions' },
  NPM: { page: mockEmptyVersionPage, holds: 'versions' },
  DOCKER: { page: mockEmptyManifestPage, holds: 'manifests' },
  OCI: { page: mockEmptyManifestPage, holds: 'manifests' },
};

const ROWS_FAILURE_FOR = {
  GO: 'Failed to load versions.',
  MAVEN: 'Failed to load versions.',
  NPM: 'Failed to load versions.',
  DOCKER: 'Failed to load manifests.',
  OCI: 'Failed to load manifests.',
};

const REPOSITORY_NAME = mockArtifactRepository().name;

const ARTIFACT_FIXTURE = {
  GO: goArtifactFixture,
  MAVEN: mavenArtifactFixture,
  NPM: npmArtifactFixture,
  DOCKER: imageArtifactFixture,
  OCI: imageArtifactFixture,
};

const serverRepository = (format) => ({
  ...ARTIFACT_FIXTURE[format].data.organization.artifactRegistryRepository,
  format,
});

const serverArtifacts = (format) => {
  const { image, package: artifactPackage } = serverRepository(format);

  return { image, package: artifactPackage };
};

const ARTIFACT_ID_FOR = Object.fromEntries(
  Object.keys(ARTIFACT_FIXTURE).map((format) => {
    const { image, package: artifactPackage } = serverArtifacts(format);

    return [format, (image ?? artifactPackage).id];
  }),
);

const CONNECTION_VARIABLES = [
  'sort',
  'createdAfter',
  'createdBefore',
  'search',
  'first',
  'last',
  'before',
  'after',
];

const MANIFEST_CONNECTION_VARIABLES = [
  'sort',
  'includeReferrers',
  'first',
  'last',
  'before',
  'after',
];

const ARTIFACT_DISPLAY_NAMES = {
  GO: 'gitlab.example.com/group/module',
  MAVEN: 'com.example.tools:payment-core',
  NPM: '@acme/ui-components',
  DOCKER: 'payment-service',
  OCI: 'payment-service',
};

describe('ArtifactRegistryVersionList', () => {
  let wrapper;
  let state;
  let router;
  let versionsHandler;
  let filteredVersionsHandler;
  let manifestsHandler;
  const toast = { show: jest.fn() };

  afterEach(() => {
    resetBreadCrumbState();
  });

  const findSkeleton = () => wrapper.findComponent(GlSkeletonLoader);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findNotFound = () => wrapper.findComponent(NotFound);
  const findHeading = () => wrapper.findComponent(PageHeading);
  const findLogo = () => wrapper.findComponent(FormatLogo);
  const findName = () => wrapper.findByTestId('artifact-name');
  const findFormatName = () => wrapper.findByTestId('artifact-format-name');
  const findAnnouncement = () => wrapper.findByTestId('versions-announcement');
  const findVersionsSection = () => wrapper.findComponent(VersionsSection);
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);
  const findViewOptions = () => wrapper.findComponent(ViewOptions);
  const findStorageSync = () => wrapper.findComponent(LocalStorageSync);
  const findArtifactActions = () => wrapper.findComponent(ArtifactActions);

  const lastPageArguments = (resolver) => omitBy(resolver.mock.calls.at(-1)[1], isUndefined);

  const columnsKey = (family) => `${VERSION_LIST_COLUMNS_STORAGE_KEY}-${family}`;

  const storeColumns = (family, columns) =>
    localStorage.setItem(columnsKey(family), JSON.stringify(columns));

  // Echoes the name it was asked for, which makes the repository a read addresses legible.
  const repositoryHandler = (format, overrides = {}) =>
    jest.fn(({ name }) =>
      mockRepositoryResponse({ ...serverRepository(format), name, ...overrides }),
    );

  const createComponent = async ({
    format = 'MAVEN',
    handler = repositoryHandler(format),
    connectionResolver = jest.fn().mockResolvedValue(PAGE_FOR[format]),
    path = `/${REPOSITORY_NAME}/${ARTIFACT_ID_FOR[format]}`,
    query = {},
    stubs = {},
    mount = shallowMountExtended,
  } = {}) => {
    state = createBreadCrumbState();

    const readVersions = async (variables) => {
      const response = await handler(variables);
      const repository = response?.data?.organization?.artifactRegistryRepository;

      if (!repository?.package) return response;

      const versions = await connectionResolver(undefined, pick(variables, CONNECTION_VARIABLES));

      return mockRepositoryResponse({
        ...repository,
        package: { ...repository.package, versions },
      });
    };
    versionsHandler = jest.fn(readVersions);
    filteredVersionsHandler = jest.fn(readVersions);
    manifestsHandler = jest.fn(async (variables) => {
      const response = await handler(variables);
      const repository = response?.data?.organization?.artifactRegistryRepository;

      if (!repository?.image) return response;

      const manifests = await connectionResolver(
        undefined,
        pick(variables, MANIFEST_CONNECTION_VARIABLES),
      );

      return mockRepositoryResponse({
        ...repository,
        image: { ...repository.image, manifests },
      });
    });

    router = createRouter(BASE_PATH, state);
    await router.push({ path, query });

    wrapper = mount(VersionList, {
      router,
      stubs,
      mocks: { $toast: toast },
      apolloProvider: createMockApollo(
        [
          [getArtifactQuery, handler],
          [getArtifactVersionsQuery, versionsHandler],
          [getFilteredArtifactVersionsQuery, filteredVersionsHandler],
          [getArtifactManifestsQuery, manifestsHandler],
        ],
        {},
        // The mock cache is built from whatever options it is handed rather than from a merge,
        // so passing the view's own policies alone would drop every global one.
        {
          typePolicies: { ...globalTypePolicies, ...artifactRegistryTypePolicies },
        },
      ),
      provide: { breadCrumbState: state, organizationGid: ORGANIZATION_GID },
    });

    await nextTick();
  };

  const createResolvedComponent = async (options) => {
    await createComponent(options);
    await waitForPromises();
  };

  it.each([
    ['MAVEN', 'version', mockVersions],
    ['DOCKER', 'manifest', mockManifests],
  ])(
    'keeps pull commands but hides delete actions on a remote %s repository',
    async (format, row, rows) => {
      await createResolvedComponent({
        format,
        handler: repositoryHandler(format, {
          kind: 'REMOTE',
          userPermissions: mockRepositoryPermissions(),
        }),
        mount: mountExtended,
        stubs: {
          PullCommandDrawer: true,
          ViewOptions: true,
          DeleteArtifactModal: true,
          DeleteConfirmationModal: true,
        },
      });

      expect(wrapper.findAllByTestId('view-pull-command')).toHaveLength(rows.length);
      expect(
        wrapper.findAll(`[data-testid="delete-${row}"], [data-testid="artifact-actions"]`),
      ).toHaveLength(0);
    },
  );

  describe('after an accepted row delete', () => {
    const acceptDelete = async (table) => {
      wrapper.findComponent(table).vm.$emit('delete-accepted');
      await waitForPromises();
    };

    describe.each([
      {
        format: 'NPM',
        missing: 'package',
        table: VersionsTable,
        notice: /package.*removed.*no versions/i,
      },
      {
        format: 'DOCKER',
        missing: 'image',
        table: ManifestsTable,
        notice: /image.*removed.*no manifests/i,
      },
      {
        format: 'DOCKER',
        missing: 'list',
        table: ManifestsTable,
        notice: /image.*removed.*no manifests/i,
      },
    ])('when the $format read returns a null $missing', ({ format, missing, table, notice }) => {
      beforeEach(async () => {
        const handler = repositoryHandler(format);
        const connectionResolver = jest.fn().mockResolvedValue(PAGE_FOR[format]);
        await createResolvedComponent({
          format,
          handler,
          connectionResolver,
          stubs: { VersionsSection },
        });

        if (missing === 'list') {
          connectionResolver.mockResolvedValue(null);
        } else {
          handler.mockResolvedValue(
            mockRepositoryResponse({ ...serverRepository(format), [missing]: null }),
          );
        }
        await acceptDelete(table);
      });

      it('redirects to the repository with a removal notice', () => {
        expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}`);
        expect(toast.show).toHaveBeenCalledWith(expect.stringMatching(notice));
      });
    });

    describe('when a second delete is accepted during the first refetch', () => {
      let finishFirstRead;

      beforeEach(async () => {
        const connectionResolver = jest
          .fn()
          .mockResolvedValueOnce(mockFirstVersionPage)
          .mockImplementationOnce(
            () =>
              new Promise((resolve) => {
                finishFirstRead = resolve;
              }),
          )
          .mockResolvedValue(null);
        await createResolvedComponent({ connectionResolver, stubs: { VersionsSection } });
        await acceptDelete(VersionsTable);
        await acceptDelete(VersionsTable);
        finishFirstRead(mockFirstVersionPage);
        await waitForPromises();
      });

      it('redirects using the fresh read even though the earlier read still had rows', () => {
        expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}`);
        expect(toast.show).toHaveBeenCalledTimes(1);
      });
    });

    describe('when the first page becomes empty and has no cursor', () => {
      beforeEach(async () => {
        const connectionResolver = jest
          .fn()
          .mockResolvedValueOnce(mockFirstVersionPage)
          .mockResolvedValue(mockEmptyVersionPage);
        await createResolvedComponent({ connectionResolver, stubs: { VersionsSection } });
        await acceptDelete(VersionsTable);
      });

      it('stays on the empty page and finishes loading', () => {
        expect(router.currentRoute.query).toEqual({});
        expect(wrapper.findComponent(VersionListEmptyState).exists()).toBe(true);
        expect(findAnnouncement().text()).not.toBe('Loading versions.');
      });
    });

    describe('when the fallback read fails', () => {
      beforeEach(async () => {
        const connectionResolver = jest
          .fn()
          .mockResolvedValueOnce(mockSecondVersionPage)
          .mockResolvedValueOnce(mockEmptyVersionPage)
          .mockRejectedValue(new Error('Unavailable'));
        await createResolvedComponent({
          query: { after: FIRST_PAGE_END_CURSOR },
          connectionResolver,
          stubs: { VersionsSection },
        });
        await acceptDelete(VersionsTable);
      });

      it('shows the rows error and says once that the list could not be refreshed', () => {
        expect(wrapper.findByTestId('versions-error').exists()).toBe(true);
        expect(createAlert).toHaveBeenCalledTimes(1);
        expect(createAlert).toHaveBeenCalledWith({
          message:
            'Deletion scheduled, but the list could not be refreshed. Please reload the page to see the latest changes.',
          variant: 'warning',
          error: expect.objectContaining({ message: expect.stringContaining('Unavailable') }),
          captureError: true,
        });
      });
    });

    it('reads the previous page when the rendered page loses its last row', async () => {
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockSecondVersionPage)
        .mockImplementation((_, { before }) =>
          before === SECOND_PAGE_START_CURSOR ? mockFirstVersionPage : mockEmptyVersionPage,
        );
      await createResolvedComponent({
        query: { after: FIRST_PAGE_END_CURSOR },
        connectionResolver,
        stubs: { VersionsSection },
      });

      await acceptDelete(VersionsTable);

      expect(lastPageArguments(connectionResolver)).toMatchObject({
        before: SECOND_PAGE_START_CURSOR,
        last: GRAPHQL_PAGE_SIZE,
      });
      expect(findVersionsSection().props('rows')).toEqual(mockFirstVersionPage.nodes);
    });

    it('does not apply the old page cursor after the user changes sort during the refetch', async () => {
      let finish;
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockSecondVersionPage)
        .mockImplementationOnce(
          () =>
            new Promise((resolve) => {
              finish = resolve;
            }),
        )
        .mockResolvedValue(mockFirstVersionPage);
      await createResolvedComponent({
        query: { after: FIRST_PAGE_END_CURSOR },
        connectionResolver,
        stubs: { VersionsSection },
      });
      await acceptDelete(VersionsTable);
      const query = { sort: 'created_at_asc' };
      await router.push({ path: router.currentRoute.path, query });
      await waitForPromises();
      finish(mockEmptyVersionPage);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual(query);
      expect(findVersionsSection().props('rows')).toEqual(mockFirstVersionPage.nodes);
    });

    it('does not use a stale cursor when deletion is accepted while the new page is loading', async () => {
      let finish;
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockSecondVersionPage)
        .mockImplementationOnce(
          () =>
            new Promise((resolve) => {
              finish = resolve;
            }),
        )
        .mockResolvedValue(mockEmptyVersionPage);
      await createResolvedComponent({
        query: { after: FIRST_PAGE_END_CURSOR },
        connectionResolver,
        stubs: { VersionsSection },
      });
      await router.push({ path: router.currentRoute.path, query: { after: 'another-page' } });
      await waitForPromises();
      await acceptDelete(VersionsTable);
      finish(mockEmptyVersionPage);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({});
    });

    it('redirects when the fallback page resolves the list null', async () => {
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockSecondVersionPage)
        .mockResolvedValueOnce(mockEmptyVersionPage)
        .mockResolvedValue(null);
      await createResolvedComponent({
        query: { after: FIRST_PAGE_END_CURSOR },
        connectionResolver,
        stubs: { VersionsSection },
      });

      await acceptDelete(VersionsTable);

      expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}`);
      expect(toast.show).toHaveBeenCalledWith(expect.stringMatching(/package.*removed/i));
    });

    it('redirects when the fallback read nulls the cached npm package', async () => {
      const handler = repositoryHandler('NPM');
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockSecondVersionPage)
        .mockImplementation(() => {
          handler.mockResolvedValue(
            mockRepositoryResponse({ ...serverRepository('NPM'), package: null }),
          );
          return mockEmptyVersionPage;
        });
      await createResolvedComponent({
        format: 'NPM',
        query: { after: FIRST_PAGE_END_CURSOR },
        handler,
        connectionResolver,
        stubs: { VersionsSection },
      });

      await acceptDelete(VersionsTable);

      expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}`);
      expect(toast.show).toHaveBeenCalledWith(expect.stringMatching(/package.*removed/i));
    });

    it.each([true, false])(
      'applies the pending null-package result only to the same artifact (same path: %s)',
      async (sameArtifact) => {
        const handler = repositoryHandler('NPM');
        await createResolvedComponent({ format: 'NPM', handler, stubs: { VersionsSection } });
        let finish;
        handler.mockImplementationOnce(
          () =>
            new Promise((resolve) => {
              finish = resolve;
            }),
        );
        await acceptDelete(VersionsTable);
        const path = sameArtifact
          ? router.currentRoute.path
          : `/${REPOSITORY_NAME}/another-package`;
        await router.push({ path, query: { sort: 'created_at_asc' } });
        await waitForPromises();
        finish(mockRepositoryResponse({ ...serverRepository('NPM'), package: null }));
        await waitForPromises();

        expect(router.currentRoute.path).toBe(sameArtifact ? `/${REPOSITORY_NAME}` : path);
        expect(toast.show).toHaveBeenCalledTimes(sameArtifact ? 1 : 0);
      },
    );

    it('keeps the loading state until navigation to the repository completes', async () => {
      const handler = repositoryHandler('NPM');
      await createResolvedComponent({ format: 'NPM', handler, stubs: { VersionsSection } });
      let continueNavigation;
      router.beforeEach((to, from, next) => {
        continueNavigation = next;
      });
      handler.mockResolvedValue(
        mockRepositoryResponse({ ...serverRepository('NPM'), package: null }),
      );
      await acceptDelete(VersionsTable);

      expect(findAnnouncement().text()).toBe('Loading versions.');
      expect(findNotFound().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
      expect(toast.show).not.toHaveBeenCalled();
      continueNavigation();
      await waitForPromises();
      expect(toast.show).toHaveBeenCalledTimes(1);
    });

    it('clears the loading state without a removal notice when the redirect is aborted', async () => {
      const handler = repositoryHandler('NPM');
      await createResolvedComponent({ format: 'NPM', handler, stubs: { VersionsSection } });
      router.beforeEach((to, from, next) => next(false));
      handler.mockResolvedValue(
        mockRepositoryResponse({ ...serverRepository('NPM'), package: null }),
      );

      await acceptDelete(VersionsTable);

      expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}/${ARTIFACT_ID_FOR.NPM}`);
      expect(findAnnouncement().text()).not.toBe('Loading versions.');
      expect(toast.show).not.toHaveBeenCalled();
    });

    it('shows the read error without redirecting when refetching a populated page fails', async () => {
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockFirstVersionPage)
        .mockRejectedValue(new Error('Unavailable'));
      await createResolvedComponent({ connectionResolver, stubs: { VersionsSection } });
      const route = router.currentRoute;

      await acceptDelete(VersionsTable);

      expect(wrapper.findByTestId('versions-error').exists()).toBe(true);
      expect(createAlert).toHaveBeenCalledTimes(1);
      expect(createAlert).toHaveBeenCalledWith({
        message:
          'Deletion scheduled, but the list could not be refreshed. Please reload the page to see the latest changes.',
        variant: 'warning',
        error: expect.objectContaining({ message: expect.stringContaining('Unavailable') }),
        captureError: true,
      });
      expect(router.currentRoute).toBe(route);
      expect(toast.show).not.toHaveBeenCalled();
    });

    it('ignores a null fallback response after the user navigates to another sort', async () => {
      let finishFallback;
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce(mockSecondVersionPage)
        .mockResolvedValueOnce(mockEmptyVersionPage)
        .mockImplementationOnce(
          () =>
            new Promise((resolve) => {
              finishFallback = resolve;
            }),
        )
        .mockResolvedValue(mockFirstVersionPage);
      await createResolvedComponent({
        query: { after: FIRST_PAGE_END_CURSOR },
        connectionResolver,
        stubs: { VersionsSection },
      });

      await acceptDelete(VersionsTable);
      const fallbackRoute = router.currentRoute.fullPath;
      expect(findAnnouncement().text()).toBe('Loading versions.');
      expect(wrapper.findComponent(VersionListEmptyState).exists()).toBe(false);
      await router.push({ path: router.currentRoute.path, query: { sort: 'created_at_asc' } });
      finishFallback(null);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({ sort: 'created_at_asc' });
      expect(toast.show).not.toHaveBeenCalled();
      connectionResolver.mockResolvedValue(null);
      await router.push(fallbackRoute);
      await waitForPromises();
      expect(wrapper.findByTestId('versions-error').exists()).toBe(true);
      expect(router.currentRoute.fullPath).toBe(fallbackRoute);
      expect(toast.show).not.toHaveBeenCalled();
    });

    it('reads the first page when there is no previous page and shows the surviving empty artifact', async () => {
      const connectionResolver = jest
        .fn()
        .mockResolvedValueOnce({
          ...mockFirstVersionPage,
          pageInfo: { ...mockFirstVersionPage.pageInfo, startCursor: 'first-row' },
        })
        .mockResolvedValue(mockEmptyVersionPage);
      await createResolvedComponent({
        query: { before: SECOND_PAGE_START_CURSOR },
        connectionResolver,
        stubs: { VersionsSection },
      });
      connectionResolver.mockClear();

      await acceptDelete(VersionsTable);

      expect(connectionResolver).toHaveBeenCalled();
      expect(lastPageArguments(connectionResolver)).toEqual({
        first: GRAPHQL_PAGE_SIZE,
        sort: ARTIFACT_SORT_DEFAULT,
      });
      expect(wrapper.findComponent(VersionListEmptyState).exists()).toBe(true);
      expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}/${ARTIFACT_ID_FOR.MAVEN}`);
    });
  });

  it('asks the server for the repository the route names', async () => {
    const handler = repositoryHandler('OCI');

    await createResolvedComponent({
      format: 'OCI',
      handler,
      path: `/payment-core/${ARTIFACT_ID_FOR.OCI}`,
    });

    expect(handler).toHaveBeenCalledWith({
      organizationId: ORGANIZATION_GID,
      name: 'payment-core',
      artifactId: ARTIFACT_ID_FOR.OCI,
    });
  });

  // The format is the schema's answer, so the shape the page renders follows the repository
  // rather than anything the route carried.
  it('reads the artifact off the repository the schema resolved', async () => {
    await createResolvedComponent({ format: 'NPM' });

    expect(findVersionsSection().props('artifact')).toMatchObject(serverArtifacts('NPM').package);
  });

  it('reads a container artifact through the manifests document, not the versions one', async () => {
    await createResolvedComponent({ format: 'DOCKER' });

    expect(manifestsHandler).toHaveBeenCalled();
    expect(versionsHandler).not.toHaveBeenCalled();
  });

  it('hands the sort and the cursor to the server as variables of the versions document', async () => {
    await createResolvedComponent({
      query: { sort: 'created_at_asc', after: FIRST_PAGE_END_CURSOR },
    });

    expect(versionsHandler).toHaveBeenLastCalledWith({
      organizationId: ORGANIZATION_GID,
      name: REPOSITORY_NAME,
      artifactId: ARTIFACT_ID_FOR.MAVEN,
      sort: 'CREATED_AT_ASC',
      first: GRAPHQL_PAGE_SIZE,
      after: FIRST_PAGE_END_CURSOR,
    });
  });

  it('hands the sort, the referrer preference, and the cursor to the server as variables of the manifests document', async () => {
    await createResolvedComponent({
      format: 'DOCKER',
      query: { sort: 'created_at_asc', after: FIRST_PAGE_END_CURSOR },
    });

    expect(manifestsHandler).toHaveBeenLastCalledWith({
      organizationId: ORGANIZATION_GID,
      name: REPOSITORY_NAME,
      artifactId: ARTIFACT_ID_FOR.DOCKER,
      sort: 'CREATED_AT_ASC',
      includeReferrers: true,
      first: GRAPHQL_PAGE_SIZE,
      after: FIRST_PAGE_END_CURSOR,
    });
  });

  it('reads a package artifact through the versions document, not the manifests one', async () => {
    await createResolvedComponent({ format: 'MAVEN' });

    expect(versionsHandler).toHaveBeenCalled();
    expect(manifestsHandler).not.toHaveBeenCalled();
  });

  describe('while the query is in flight', () => {
    beforeEach(async () => {
      await createComponent({ handler: jest.fn(() => new Promise(() => {})) });
    });

    it('renders the skeleton rather than the header', () => {
      expect(findSkeleton().exists()).toBe(true);
      expect(findHeading().exists()).toBe(false);
    });

    it('announces that the artifact details are loading', () => {
      expect(findAnnouncement().text()).toBe('Loading artifact details.');
    });
  });

  describe.each(CONNECTIONS)('for a %s artifact', (format, page, rows) => {
    const createArtifactComponent = (options) => createResolvedComponent({ format, ...options });

    describe('once the artifact has resolved', () => {
      beforeEach(() => createArtifactComponent());

      it('renders the artifact display name', () => {
        expect(findName().text()).toBe(ARTIFACT_DISPLAY_NAMES[format]);
      });

      it('renders the format logo, naming the format for assistive technology', () => {
        expect(findLogo().props('format')).toBe(format);
        expect(findFormatName().exists()).toBe(true);
      });

      it('renders no error, skeleton, or not-found state', () => {
        expect(findAlert().exists()).toBe(false);
        expect(findSkeleton().exists()).toBe(false);
        expect(findNotFound().exists()).toBe(false);
      });

      it('hands the artifact, the format, and the repository to the heading actions', () => {
        expect(findArtifactActions().props()).toMatchObject({
          format,
          name: REPOSITORY_NAME,
          artifact: expect.objectContaining({ id: ARTIFACT_ID_FOR[format] }),
        });
      });

      it('hands the heading actions the repository verdicts the read carried', () => {
        expect(findArtifactActions().props('permissions')).toEqual(
          serverRepository(format).userPermissions,
        );
      });

      it('hands the table region the same verdicts, which its row delete reads', () => {
        expect(findVersionsSection().props('permissions')).toEqual(
          serverRepository(format).userPermissions,
        );
      });

      it('hands the rows, the format, the artifact, and the repository to the table region', () => {
        expect(findVersionsSection().props()).toMatchObject({
          format,
          name: REPOSITORY_NAME,
          rows,
          artifact: expect.objectContaining({ id: ARTIFACT_ID_FOR[format] }),
          loading: false,
          hasError: false,
        });
      });

      it('announces the version list by name, never by the artifact id', () => {
        expect(findAnnouncement().text()).toBe(
          `Version list for ${ARTIFACT_DISPLAY_NAMES[format]} updated.`,
        );
        expect(findAnnouncement().text()).not.toContain(ARTIFACT_ID_FOR[format]);
      });
    });

    it('reads the connection of the artifact the route names', async () => {
      const connectionResolver = jest.fn().mockResolvedValue(page);

      await createArtifactComponent({ connectionResolver });

      expect(connectionResolver).toHaveBeenCalled();
    });

    describe('while the connection is in flight', () => {
      beforeEach(async () => {
        await createArtifactComponent({ connectionResolver: () => new Promise(() => {}) });
      });

      it('renders the header with the table region loading', () => {
        expect(findHeading().exists()).toBe(true);
        expect(findVersionsSection().props('loading')).toBe(true);
      });

      it('announces that the versions are loading', () => {
        expect(findAnnouncement().text()).toBe('Loading versions.');
      });
    });

    describe('when the connection holds nothing', () => {
      const { page: emptyPage, holds } = EMPTY_READ_FOR[format];

      beforeEach(async () => {
        await createArtifactComponent({
          connectionResolver: jest.fn().mockResolvedValue(emptyPage),
        });
      });

      it('hands an empty page to the table region as a resolved read, not a failed one', () => {
        expect(findVersionsSection().props()).toMatchObject({
          format,
          name: REPOSITORY_NAME,
          rows: [],
          loading: false,
          hasError: false,
        });
      });

      it(`announces that no ${holds} were found, by name rather than by artifact id`, () => {
        expect(findAnnouncement().text()).toBe(
          `No ${holds} found for ${ARTIFACT_DISPLAY_NAMES[format]}.`,
        );
        expect(findAnnouncement().text()).not.toContain(ARTIFACT_ID_FOR[format]);
      });
    });

    describe.each`
      scenario                      | connectionResolver
      ${'the read fails'}           | ${() => Promise.reject(new Error('Unavailable'))}
      ${'the service returns null'} | ${() => null}
    `('when $scenario', ({ connectionResolver }) => {
      beforeEach(async () => {
        await createArtifactComponent({ connectionResolver });
      });

      it('reports the failure in the table region, keeping the header rendered', () => {
        expect(findVersionsSection().props('hasError')).toBe(true);
        expect(findHeading().exists()).toBe(true);
      });

      it('announces that the rows failed to load', () => {
        expect(findAnnouncement().text()).toBe(ROWS_FAILURE_FOR[format]);
      });
    });
  });

  describe.each`
    format      | firstPage                | secondPage                | extraArguments
    ${'MAVEN'}  | ${mockFirstVersionPage}  | ${mockSecondVersionPage}  | ${{}}
    ${'DOCKER'} | ${mockFirstManifestPage} | ${mockSecondManifestPage} | ${{ includeReferrers: true }}
  `('the $format pager', ({ format, firstPage, secondPage, extraArguments }) => {
    const argumentsFor = (window) => ({
      sort: ARTIFACT_SORT_DEFAULT,
      ...extraArguments,
      ...window,
    });

    const pagedConnectionResolver = () =>
      jest.fn((_, { after }) => (after === FIRST_PAGE_END_CURSOR ? secondPage : firstPage));

    const pagedComponent = (options = {}) =>
      createResolvedComponent({
        format,
        connectionResolver: pagedConnectionResolver(),
        ...options,
      });

    const renderedIds = () =>
      findVersionsSection()
        .props('rows')
        .map(({ id }) => id);

    const idsOf = ({ nodes }) => nodes.map(({ id }) => id);

    const pageTo = async (query) => {
      await router.push({ query });
      await waitForPromises();
    };

    it('drives the pager from the page info the connection returns', async () => {
      await pagedComponent();

      expect(findPagination().props()).toMatchObject({
        hasNextPage: true,
        hasPreviousPage: false,
        startCursor: null,
        endCursor: FIRST_PAGE_END_CURSOR,
      });
    });

    // `GlKeysetPagination` renders its nav only when one of the two flags is set, so a failed
    // read hides the pager rather than needing it disabled.
    it('hands the pager no page either way when the read failed, which hides it', async () => {
      await createResolvedComponent({
        format,
        connectionResolver: () => Promise.reject(new Error('Unavailable')),
      });

      expect(findPagination().props()).toMatchObject({
        hasNextPage: false,
        hasPreviousPage: false,
      });
    });

    // The previous page stays rendered while the next one loads, so both buttons are still live
    // and a second click would push another cursor over the one in flight.
    it('disables the pager while a page is in flight', async () => {
      await pagedComponent();
      expect(findPagination().props('disabled')).toBe(false);

      await router.push({ query: { after: FIRST_PAGE_END_CURSOR } });
      await nextTick();

      expect(findPagination().props('disabled')).toBe(true);

      await waitForPromises();

      expect(findPagination().props('disabled')).toBe(false);
    });

    it('hands the pager no page either way for a single-page connection, which hides it', async () => {
      await createResolvedComponent({ format });

      expect(findPagination().props()).toMatchObject({
        hasNextPage: false,
        hasPreviousPage: false,
      });
    });

    it('writes the end cursor to the route query, so a page is shareable and survives a reload', async () => {
      await pagedComponent();

      findPagination().vm.$emit('next', FIRST_PAGE_END_CURSOR);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({ after: FIRST_PAGE_END_CURSOR });
    });

    it('clears the cursor pointing the other way, so the page just asked for is the one read', async () => {
      await pagedComponent();
      await pageTo({ after: FIRST_PAGE_END_CURSOR });

      findPagination().vm.$emit('prev', SECOND_PAGE_START_CURSOR);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({ before: SECOND_PAGE_START_CURSOR });
    });

    it('leaves query parameters it does not own alone', async () => {
      await pagedComponent({ query: { unrelated: 'kept' } });

      findPagination().vm.$emit('next', FIRST_PAGE_END_CURSOR);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({
        unrelated: 'kept',
        after: FIRST_PAGE_END_CURSOR,
      });
    });

    it.each`
      page          | query                                   | window
      ${'first'}    | ${{}}                                   | ${{ first: GRAPHQL_PAGE_SIZE }}
      ${'next'}     | ${{ after: FIRST_PAGE_END_CURSOR }}     | ${{ first: GRAPHQL_PAGE_SIZE, after: FIRST_PAGE_END_CURSOR }}
      ${'previous'} | ${{ before: SECOND_PAGE_START_CURSOR }} | ${{ last: GRAPHQL_PAGE_SIZE, before: SECOND_PAGE_START_CURSOR }}
    `('asks the connection for the $page page the route query names', async ({ query, window }) => {
      const connectionResolver = pagedConnectionResolver();

      await pagedComponent({ connectionResolver, query });

      expect(lastPageArguments(connectionResolver)).toStrictEqual(argumentsFor(window));
    });

    describe('paging forward', () => {
      beforeEach(async () => {
        await pagedComponent();
        await pageTo({ after: FIRST_PAGE_END_CURSOR });
      });

      it('renders the next page alone, so a page replaces the previous one rather than extending it', () => {
        expect(renderedIds()).toEqual(idsOf(secondPage));
      });

      it('announces the page it arrived at', () => {
        expect(findAnnouncement().text()).toBe(
          `Version list for ${ARTIFACT_DISPLAY_NAMES[format]} updated.`,
        );
      });
    });

    describe('paging back', () => {
      beforeEach(async () => {
        await pagedComponent();
        await pageTo({ after: FIRST_PAGE_END_CURSOR });
        await pageTo({ before: SECOND_PAGE_START_CURSOR });
      });

      it('renders the first page again', () => {
        expect(renderedIds()).toEqual(idsOf(firstPage));
      });
    });

    describe('returning to a cursor already visited', () => {
      beforeEach(async () => {
        await pagedComponent();
        await pageTo({ after: FIRST_PAGE_END_CURSOR });
        await pageTo({ before: SECOND_PAGE_START_CURSOR });
        await pageTo({ after: FIRST_PAGE_END_CURSOR });
      });

      it('renders the second page rather than the entry the cursor already held', () => {
        expect(renderedIds()).toEqual(idsOf(secondPage));
      });
    });

    it('announces again on a page change, so an unchanged message still reaches a reader', async () => {
      await pagedComponent();

      const populated = findAnnouncement().text();

      await router.push({ query: { after: FIRST_PAGE_END_CURSOR } });
      await nextTick();

      expect(findAnnouncement().text()).toBe('Loading versions.');

      await waitForPromises();

      expect(findAnnouncement().text()).toBe(populated);
    });

    describe('sorting', () => {
      const applySort = async (sort) => {
        findVersionsSection().vm.$emit('sort-changed', sort);
        await waitForPromises();
      };

      it('reads the default sort when the route query names none', async () => {
        const connectionResolver = pagedConnectionResolver();

        await pagedComponent({ connectionResolver });

        expect(lastPageArguments(connectionResolver).sort).toBe(ARTIFACT_SORT_DEFAULT);
        expect(findVersionsSection().props('sort')).toEqual({
          sortBy: 'createdAt',
          sortDesc: true,
        });
      });

      it('writes the sort to the route query lowercased, so an order is shareable', async () => {
        await pagedComponent();

        await applySort({ sortBy: 'createdAt', sortDesc: false });

        expect(router.currentRoute.query).toEqual({ sort: 'created_at_asc' });
      });

      it('reads the sort the route query names back out of it', async () => {
        const connectionResolver = pagedConnectionResolver();

        await pagedComponent({ connectionResolver, query: { sort: 'created_at_asc' } });

        expect(lastPageArguments(connectionResolver).sort).toBe('CREATED_AT_ASC');
        expect(findVersionsSection().props('sort')).toEqual({
          sortBy: 'createdAt',
          sortDesc: false,
        });
      });

      // A cursor is an opaque keyset over the ordering it was cut against, so it cannot carry
      // across a reordering.
      it('drops the active cursor, so a sort change resets to the first page', async () => {
        await pagedComponent();
        await pageTo({ after: FIRST_PAGE_END_CURSOR });

        await applySort({ sortBy: 'createdAt', sortDesc: false });

        expect(router.currentRoute.query).toEqual({ sort: 'created_at_asc' });
        expect(renderedIds()).toEqual(idsOf(firstPage));
      });

      it('keeps the active cursor when the header reports the sort the route already names', async () => {
        await pagedComponent({ query: { sort: 'created_at_asc' } });
        await pageTo({ sort: 'created_at_asc', after: FIRST_PAGE_END_CURSOR });

        await applySort({ sortBy: 'createdAt', sortDesc: false });

        expect(router.currentRoute.query).toEqual({
          sort: 'created_at_asc',
          after: FIRST_PAGE_END_CURSOR,
        });
        expect(renderedIds()).toEqual(idsOf(secondPage));
      });

      it('announces the reordered result set', async () => {
        await pagedComponent();

        await router.push({ query: { sort: 'created_at_asc' } });
        await nextTick();

        expect(findAnnouncement().text()).toBe('Loading versions.');

        await waitForPromises();

        expect(findAnnouncement().text()).toContain('updated');
      });

      it('reads a sort the route query names that the format does not offer as the default', async () => {
        const connectionResolver = pagedConnectionResolver();

        await pagedComponent({ connectionResolver, query: { sort: 'downloads_count_asc' } });

        expect(lastPageArguments(connectionResolver).sort).toBe(ARTIFACT_SORT_DEFAULT);
      });
    });
  });

  describe('the referrer-inclusion argument', () => {
    const referrersFor = async ({ format, query }) => {
      const connectionResolver = jest.fn().mockResolvedValue(PAGE_FOR[format]);

      await createResolvedComponent({ format, connectionResolver, query });

      return lastPageArguments(connectionResolver).includeReferrers;
    };

    it.each(['DOCKER', 'OCI'])("sends true on a %s artifact's first load", async (format) => {
      expect(await referrersFor({ format })).toBe(true);
    });

    it.each(['DOCKER', 'OCI'])('sends false for a %s route query naming it off', async (format) => {
      expect(await referrersFor({ format, query: { include_referrers: 'false' } })).toBe(false);
    });

    it.each(['true', 'maybe', ''])('reads the route value %p as on', async (value) => {
      expect(await referrersFor({ format: 'DOCKER', query: { include_referrers: value } })).toBe(
        true,
      );
    });

    it.each(['MAVEN', 'NPM'])('sends nothing at all on a %s artifact', async (format) => {
      expect(await referrersFor({ format, query: { include_referrers: 'false' } })).toBeUndefined();
    });
  });

  describe('toggling the referrer manifests preference', () => {
    const pagedComponent = (options = {}) =>
      createResolvedComponent({
        format: 'DOCKER',
        connectionResolver: jest.fn((_, { after }) =>
          after === FIRST_PAGE_END_CURSOR ? mockSecondManifestPage : mockFirstManifestPage,
        ),
        ...options,
      });

    const renderedIds = () =>
      findVersionsSection()
        .props('rows')
        .map(({ id }) => id);

    const applyPreference = async (includeReferrers) => {
      findViewOptions().vm.$emit('referrers-changed', includeReferrers);
      await waitForPromises();
    };

    it('drops the active cursor, so a change resets to the first page', async () => {
      await pagedComponent();

      await router.push({ query: { after: FIRST_PAGE_END_CURSOR } });
      await waitForPromises();

      await applyPreference(false);

      expect(router.currentRoute.query).toEqual({ include_referrers: 'false' });
      expect(renderedIds()).toEqual(mockFirstManifestPage.nodes.map(({ id }) => id));
    });

    it('leaves no key behind when switched back on', async () => {
      await pagedComponent({ query: { include_referrers: 'false' } });

      await applyPreference(true);

      expect(router.currentRoute.query).toEqual({});
    });

    it('re-reads the connection with the changed argument', async () => {
      const connectionResolver = jest.fn().mockResolvedValue(mockFirstManifestPage);

      await pagedComponent({ connectionResolver });

      await applyPreference(false);

      expect(lastPageArguments(connectionResolver).includeReferrers).toBe(false);
    });

    it('announces the changed result set', async () => {
      await pagedComponent();

      await router.push({ query: { include_referrers: 'false' } });
      await nextTick();

      expect(findAnnouncement().text()).toBe('Loading versions.');

      await waitForPromises();

      expect(findAnnouncement().text()).toContain('updated');
    });

    it('hands the popover the value the route query names', async () => {
      await pagedComponent({ query: { include_referrers: 'false' } });

      expect(findViewOptions().props('includeReferrers')).toBe(false);
    });
  });

  // Only the versions endpoint sorts on the version column, so the container table is offered
  // no such sort and a route query naming one does not reach the read.
  describe('the sort columns each format offers', () => {
    const sortFor = async ({ format, query }) => {
      const connectionResolver = jest.fn().mockResolvedValue(PAGE_FOR[format]);

      await createResolvedComponent({ format, connectionResolver, query });

      return lastPageArguments(connectionResolver).sort;
    };

    it.each(['MAVEN', 'NPM'])('sorts a %s artifact by version', async (format) => {
      expect(await sortFor({ format, query: { sort: 'version_asc' } })).toBe('VERSION_ASC');
    });

    it.each(['DOCKER', 'OCI'])('does not sort a %s artifact by version', async (format) => {
      expect(await sortFor({ format, query: { sort: 'version_asc' } })).toBe(ARTIFACT_SORT_DEFAULT);
    });
  });

  describe('the column selection', () => {
    useLocalStorageSpy();

    beforeEach(() => {
      jest.spyOn(AccessorUtilities, 'canUseLocalStorage').mockReturnValue(true);
    });

    it('hides nothing on a first visit', async () => {
      await createResolvedComponent();

      expect(findVersionsSection().props('hiddenColumns')).toEqual([]);
      expect(findViewOptions().props('hiddenColumns')).toEqual([]);
    });

    // A write on arrival would seed a key the user never touched.
    it('writes nothing until the user changes something', async () => {
      await createResolvedComponent();

      expect(localStorage.setItem).not.toHaveBeenCalled();
    });

    it('restores a stored selection and hands it to the table region', async () => {
      storeColumns('packages', ['source']);

      await createResolvedComponent();

      expect(findVersionsSection().props('hiddenColumns')).toEqual(['source']);
    });

    it('reads the selection of the family the format belongs to', async () => {
      storeColumns('containers', ['size']);

      await createResolvedComponent({ format: 'DOCKER' });

      expect(findVersionsSection().props('hiddenColumns')).toEqual(['size']);
    });

    it('holds a change under the key of the active format family', async () => {
      await createResolvedComponent();

      findViewOptions().vm.$emit('input', ['source']);
      await nextTick();

      expect(findStorageSync().props()).toMatchObject({
        storageKey: columnsKey('packages'),
        value: ['source'],
      });
    });

    // The two families offer different columns, so one selection must never be read as the other.
    it.each`
      format      | family
      ${'MAVEN'}  | ${'packages'}
      ${'DOCKER'} | ${'containers'}
    `('keys a $format selection on the $family family', async ({ format, family }) => {
      await createResolvedComponent({ format });

      expect(findStorageSync().props('storageKey')).toBe(columnsKey(family));
    });

    // The route component is reused across artifacts, so the format flips on a live instance --
    // and the two families must not read or write each other's selection.
    it('re-reads the selection when the format changes under it', async () => {
      storeColumns('packages', ['source']);
      storeColumns('containers', ['size']);

      // The repository the route names answers per artifact, so navigating between a package and
      // a container artifact changes `format` on the mounted component rather than remounting it.
      const formatOf = (artifactId) => (artifactId === ARTIFACT_ID_FOR.DOCKER ? 'DOCKER' : 'MAVEN');

      await createResolvedComponent({
        handler: jest.fn(({ name, artifactId }) =>
          mockRepositoryResponse({ ...serverRepository(formatOf(artifactId)), name }),
        ),
      });

      expect(findVersionsSection().props('hiddenColumns')).toEqual(['source']);

      localStorage.setItem.mockClear();

      await wrapper.vm.$router.push(`/${REPOSITORY_NAME}/${ARTIFACT_ID_FOR.DOCKER}`);
      await waitForPromises();

      expect(findVersionsSection().props('hiddenColumns')).toEqual(['size']);
      expect(findStorageSync().props('storageKey')).toBe(columnsKey('containers'));
      expect(localStorage.setItem).not.toHaveBeenCalled();
    });

    // The popover offers no switch for these, so a stored value naming one would otherwise hide a
    // column with no way to bring it back.
    it.each(['version', 'actions', 'size'])(
      'ignores a stored %s column, which a package artifact offers no switch for',
      async (column) => {
        storeColumns('packages', [column, 'source']);

        await createResolvedComponent();

        expect(findVersionsSection().props('hiddenColumns')).toEqual(['source']);
      },
    );
  });

  describe('the version list filters', () => {
    // 2026-11-27T12:00:00Z, so 30 days back is 2026-10-28T12:00:00Z.
    useFakeDate(2026, 10, 27, 12);

    const THIRTY_DAYS_BACK = '2026-10-28T12:00:00.000Z';
    const NINETY_DAYS_BACK = '2026-08-29T12:00:00.000Z';

    const findToolbar = () => wrapper.findComponent(VersionListToolbar);

    const pagedResolver = () =>
      jest.fn((_, { after }) =>
        after === FIRST_PAGE_END_CURSOR ? mockSecondVersionPage : mockFirstVersionPage,
      );

    const filteredComponent = (options = {}) =>
      createResolvedComponent({ connectionResolver: pagedResolver(), ...options });

    const applyFilters = async (payload) => {
      findToolbar().vm.$emit('apply-filters', payload);
      await waitForPromises();
    };

    const filterArguments = (resolver) =>
      pick(lastPageArguments(resolver), ['createdAfter', 'createdBefore', 'search']);

    const passTime = (now) => jest.spyOn(Date, 'now').mockReturnValue(now);

    it.each(['MAVEN', 'NPM'])(
      'renders the toolbar on a hosted %s versions list, with the route filters and the search',
      async (format) => {
        await filteredComponent({
          format,
          query: { published_more_than: '30', published_less_than: '90', search: 'rc 1' },
        });

        expect(findToolbar().props()).toEqual({
          filters: { moreThanDays: 30, lessThanDays: 90, search: 'rc 1' },
          searchable: true,
        });
      },
    );

    it('reads what the real toolbar applies through the filtered document, on the first page', async () => {
      const connectionResolver = pagedResolver();
      await createResolvedComponent({
        connectionResolver,
        query: { after: FIRST_PAGE_END_CURSOR },
        stubs: { VersionListToolbar },
      });

      wrapper.findComponent(FilteredSearchBarRoot).vm.$emit('on-filter', [
        { type: 'published', value: { data: '30', operator: '>' } },
        { type: FILTERED_SEARCH_TERM, value: { data: '  rc   1 ' } },
      ]);
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({ published_more_than: '30', search: 'rc 1' });
      expect(filteredVersionsHandler).toHaveBeenCalledTimes(1);
      expect(lastPageArguments(connectionResolver)).toEqual({
        sort: 'CREATED_AT_DESC',
        createdBefore: THIRTY_DAYS_BACK,
        search: 'rc 1',
        first: 20,
      });
    });

    it('reads an unfiltered list through the document without filter arguments, which an older server accepts', async () => {
      await filteredComponent();

      expect(versionsHandler).toHaveBeenCalledTimes(1);
      expect(filteredVersionsHandler).not.toHaveBeenCalled();
    });

    it('reads a filtered list through the document that names the filter arguments', async () => {
      await filteredComponent({ query: { search: 'rc' } });

      expect(filteredVersionsHandler).toHaveBeenCalledTimes(1);
      expect(versionsHandler).not.toHaveBeenCalled();
    });

    it('renders the toolbar to a viewer the registry denies delete_artifact', async () => {
      await filteredComponent({
        handler: repositoryHandler('MAVEN', { userPermissions: mockDeniedRepositoryPermissions() }),
      });

      expect(findToolbar().exists()).toBe(true);
    });

    describe('on a remote repository', () => {
      let connectionResolver;

      beforeEach(async () => {
        connectionResolver = jest.fn().mockResolvedValue(mockVersionPage);
        await createResolvedComponent({
          handler: repositoryHandler('MAVEN', { kind: 'REMOTE' }),
          connectionResolver,
          query: { published_more_than: '30', search: 'rc' },
        });
      });

      it('renders no toolbar', () => {
        expect(findToolbar().exists()).toBe(false);
      });

      it('ignores the filter keys in the route query, so the read sends no filter', () => {
        expect(filterArguments(connectionResolver)).toEqual({});
        expect(findVersionsSection().props('filtered')).toBe(false);
      });
    });

    it('renders no toolbar on an RPM artifact, whose versions list Artifact Registry does not filter', async () => {
      const connectionResolver = jest.fn().mockResolvedValue(mockVersionPage);

      await createResolvedComponent({
        handler: repositoryHandler('MAVEN', { format: 'RPM' }),
        connectionResolver,
        query: { published_more_than: '30', search: 'rc' },
      });

      expect(findToolbar().exists()).toBe(false);
      expect(filterArguments(connectionResolver)).toEqual({});
    });

    it('renders no toolbar on a container artifact, and sends its read no filter', async () => {
      const connectionResolver = jest.fn().mockResolvedValue(mockManifestPage);

      await createResolvedComponent({
        format: 'DOCKER',
        connectionResolver,
        query: { published_more_than: '30' },
      });

      expect(findToolbar().exists()).toBe(false);
      expect(manifestsHandler.mock.calls.at(-1)[0]).not.toHaveProperty('createdBefore');
    });

    describe('when the page loads with filters in the route query', () => {
      let connectionResolver;

      beforeEach(async () => {
        connectionResolver = pagedResolver();
        await createResolvedComponent({
          connectionResolver,
          query: { published_more_than: '30', published_less_than: '90', search: 'rc 1' },
        });
      });

      it('turns each day count into one instant, N days before the load, and sends the search', () => {
        expect(filterArguments(connectionResolver)).toEqual({
          createdBefore: THIRTY_DAYS_BACK,
          createdAfter: NINETY_DAYS_BACK,
          search: 'rc 1',
        });
      });

      it('sends the same instant on the next page, however much later it is read', async () => {
        passTime(Date.UTC(2026, 10, 29, 12));

        await router.push({
          query: { ...router.currentRoute.query, after: FIRST_PAGE_END_CURSOR },
        });
        await waitForPromises();

        expect(lastPageArguments(connectionResolver)).toMatchObject({
          createdBefore: THIRTY_DAYS_BACK,
          createdAfter: NINETY_DAYS_BACK,
          after: FIRST_PAGE_END_CURSOR,
        });
      });

      it('marks the table region filtered', () => {
        expect(findVersionsSection().props('filtered')).toBe(true);
      });

      it('keeps the load-time instant when the loaded filters are applied again from a later page', async () => {
        await router.push({
          query: { ...router.currentRoute.query, after: FIRST_PAGE_END_CURSOR },
        });
        await waitForPromises();
        const reads = filteredVersionsHandler.mock.calls.length;

        await applyFilters({
          query: { published_more_than: '30', published_less_than: '90', search: 'rc 1' },
          variables: { createdBefore: '2026-10-30T08:00:00.000Z', search: 'rc 1' },
        });

        expect(filteredVersionsHandler).toHaveBeenCalledTimes(reads + 1);
        expect(lastPageArguments(connectionResolver)).toMatchObject({
          createdBefore: THIRTY_DAYS_BACK,
          createdAfter: NINETY_DAYS_BACK,
        });
        expect(lastPageArguments(connectionResolver).after).toBeUndefined();
      });

      it('reads the loaded filters at the load-time instant when the route returns to them', async () => {
        const { query } = router.currentRoute;
        await applyFilters({
          query: { published_more_than: '29', published_less_than: null, search: null },
          variables: { createdBefore: '2026-10-30T08:00:00.000Z' },
        });

        await router.push({ query });
        await waitForPromises();

        expect(lastPageArguments(connectionResolver)).toMatchObject({
          createdBefore: THIRTY_DAYS_BACK,
          createdAfter: NINETY_DAYS_BACK,
        });
      });
    });

    describe('applying filters', () => {
      let connectionResolver;

      beforeEach(async () => {
        connectionResolver = pagedResolver();
        await createResolvedComponent({
          connectionResolver,
          query: { sort: 'created_at_asc', after: FIRST_PAGE_END_CURSOR },
        });
      });

      it('writes them to the route query and drops the cursor, keeping the sort', async () => {
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: 'Core 1.' },
          variables: { createdBefore: THIRTY_DAYS_BACK, search: 'Core 1.' },
        });

        expect(router.currentRoute.query).toEqual({
          sort: 'created_at_asc',
          published_more_than: '30',
          search: 'Core 1.',
        });
      });

      it('reads the first page with the instant the toolbar measured when they were applied', async () => {
        const appliedInstant = '2026-10-29T08:00:00.000Z';

        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: appliedInstant },
        });

        expect(lastPageArguments(connectionResolver)).toEqual({
          sort: 'CREATED_AT_ASC',
          createdBefore: appliedInstant,
          first: GRAPHQL_PAGE_SIZE,
        });
      });

      it('reads each newly applied set once, with the instant measured when it was applied', async () => {
        const firstInstant = '2026-10-29T08:00:00.000Z';
        const secondInstant = '2026-10-30T08:00:00.000Z';
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: firstInstant },
        });
        const callsBefore = filteredVersionsHandler.mock.calls.length;

        await applyFilters({
          query: { published_more_than: '29', published_less_than: null, search: null },
          variables: { createdBefore: secondInstant },
        });

        expect(filteredVersionsHandler.mock.calls.length - callsBefore).toBe(1);
        expect(lastPageArguments(connectionResolver).createdBefore).toBe(secondInstant);
      });

      it('reads a set with the instant of its first apply when the route returns to it', async () => {
        const firstInstant = '2026-10-29T08:00:00.000Z';
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: firstInstant },
        });
        const { query } = router.currentRoute;
        await applyFilters({
          query: { published_more_than: '29', published_less_than: null, search: null },
          variables: { createdBefore: '2026-10-30T08:00:00.000Z' },
        });

        await router.push({ query });
        await waitForPromises();

        expect(lastPageArguments(connectionResolver).createdBefore).toBe(firstInstant);
      });

      it('keeps the instant of the rendered filters when they are applied again', async () => {
        const firstInstant = '2026-10-29T08:00:00.000Z';
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: firstInstant },
        });
        await router.push({
          query: { ...router.currentRoute.query, after: FIRST_PAGE_END_CURSOR },
        });
        await waitForPromises();
        const callsBefore = filteredVersionsHandler.mock.calls.length;

        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: '2026-10-31T08:00:00.000Z' },
        });

        expect(filteredVersionsHandler.mock.calls.length - callsBefore).toBe(1);
        expect(lastPageArguments(connectionResolver)).toEqual({
          sort: 'CREATED_AT_ASC',
          createdBefore: firstInstant,
          first: GRAPHQL_PAGE_SIZE,
        });
      });

      it('clears them from the route query and the read, back on the first page', async () => {
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: THIRTY_DAYS_BACK },
        });
        await router.push({
          query: { ...router.currentRoute.query, after: FIRST_PAGE_END_CURSOR },
        });
        await waitForPromises();

        const unfilteredReads = versionsHandler.mock.calls.length;
        const filteredReads = filteredVersionsHandler.mock.calls.length;

        await applyFilters({
          query: { published_more_than: null, published_less_than: null, search: null },
          variables: {},
        });

        expect(router.currentRoute.query).toEqual({ sort: 'created_at_asc' });
        expect(lastPageArguments(connectionResolver)).toEqual({
          sort: 'CREATED_AT_ASC',
          first: GRAPHQL_PAGE_SIZE,
        });
        expect(versionsHandler).toHaveBeenCalledTimes(unfilteredReads + 1);
        expect(filteredVersionsHandler).toHaveBeenCalledTimes(filteredReads);
      });

      it('measures a new instant when an earlier set is applied again from the toolbar', async () => {
        const thirdInstant = '2026-10-31T08:00:00.000Z';
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: '2026-10-29T08:00:00.000Z' },
        });
        await applyFilters({
          query: { published_more_than: '29', published_less_than: null, search: null },
          variables: { createdBefore: '2026-10-30T08:00:00.000Z' },
        });

        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: thirdInstant },
        });

        expect(lastPageArguments(connectionResolver).createdBefore).toBe(thirdInstant);
      });

      it('keeps the filters and their instant when the sort changes', async () => {
        const appliedInstant = '2026-10-29T08:00:00.000Z';
        await applyFilters({
          query: { published_more_than: '30', published_less_than: null, search: null },
          variables: { createdBefore: appliedInstant },
        });

        findVersionsSection().vm.$emit('sort-changed', { sortBy: 'createdAt', sortDesc: true });
        await waitForPromises();

        expect(router.currentRoute.query).toEqual({
          sort: 'created_at_desc',
          published_more_than: '30',
        });
        expect(lastPageArguments(connectionResolver)).toMatchObject({
          sort: 'CREATED_AT_DESC',
          createdBefore: appliedInstant,
        });
      });

      it('matches a payload the toolbar helpers build to the rendered filters', async () => {
        const filters = { moreThanDays: 30, lessThanDays: null, search: 'rc' };
        await applyFilters({
          query: toFilterQuery(filters),
          variables: toFilterVariables(filters, Date.UTC(2026, 10, 27, 12)),
        });
        const reads = filteredVersionsHandler.mock.calls.length;

        await applyFilters({
          query: toFilterQuery(filters),
          variables: toFilterVariables(filters, Date.UTC(2026, 10, 29, 12)),
        });

        expect(filteredVersionsHandler).toHaveBeenCalledTimes(reads);
        expect(lastPageArguments(connectionResolver).createdBefore).toBe(THIRTY_DAYS_BACK);
      });
    });

    it('announces the filtered result set', async () => {
      let finishFilteredRead;
      const connectionResolver = jest.fn((_, { createdBefore }) =>
        createdBefore
          ? new Promise((resolve) => {
              finishFilteredRead = resolve;
            })
          : mockVersionPage,
      );
      await createResolvedComponent({ connectionResolver });

      await applyFilters({
        query: { published_more_than: '30', published_less_than: null, search: null },
        variables: { createdBefore: THIRTY_DAYS_BACK },
      });

      expect(findAnnouncement().text()).toBe('Loading versions.');

      finishFilteredRead(mockVersionPage);
      await waitForPromises();

      expect(findAnnouncement().text()).toBe(
        `Version list for ${ARTIFACT_DISPLAY_NAMES.MAVEN} updated.`,
      );
    });

    describe('when the range is empty', () => {
      beforeEach(async () => {
        await createResolvedComponent({
          query: { published_more_than: '30', published_less_than: '10' },
        });
      });

      it('sends no versions read', () => {
        expect(versionsHandler).not.toHaveBeenCalled();
        expect(filteredVersionsHandler).not.toHaveBeenCalled();
      });

      it('hands the table region a filtered, settled, empty page, which renders the no-match state', () => {
        expect(findVersionsSection().props()).toMatchObject({
          rows: [],
          loading: false,
          hasError: false,
          filtered: true,
        });
      });

      it('announces that no versions match the filters', () => {
        expect(findAnnouncement().text()).toBe(
          `No versions of ${ARTIFACT_DISPLAY_NAMES.MAVEN} match your filters.`,
        );
      });
    });

    it('drops the rows of the previous read when the filters become an empty range', async () => {
      await filteredComponent();

      await applyFilters({
        query: { published_more_than: '30', published_less_than: '10', search: null },
        variables: null,
      });

      expect(findVersionsSection().props('rows')).toEqual([]);
      expect(findPagination().props('hasNextPage')).toBe(false);
      expect(versionsHandler).toHaveBeenCalledTimes(1);
      expect(filteredVersionsHandler).not.toHaveBeenCalled();
    });

    it('renders an empty range applied after a failed read as no match, not as the failure', async () => {
      await filteredComponent({
        connectionResolver: () => Promise.reject(new Error('Unavailable')),
      });

      await applyFilters({
        query: { published_more_than: '30', published_less_than: '10', search: null },
        variables: null,
      });

      expect(findVersionsSection().props()).toMatchObject({
        rows: [],
        hasError: false,
        filtered: true,
      });
    });

    describe('when a filtered first page holds nothing', () => {
      beforeEach(async () => {
        await createResolvedComponent({
          connectionResolver: jest.fn().mockResolvedValue(mockEmptyVersionPage),
          query: { sort: 'created_at_asc', search: 'nothing-matches' },
        });
      });

      it('hands the table region a filtered empty page, which renders the no-match state', () => {
        expect(findVersionsSection().props()).toMatchObject({ rows: [], filtered: true });
      });

      it('announces that no versions match the filters', () => {
        expect(findAnnouncement().text()).toBe(
          `No versions of ${ARTIFACT_DISPLAY_NAMES.MAVEN} match your filters.`,
        );
      });

      it('clears every filter from the route query on clear filters, keeping the sort', async () => {
        findVersionsSection().vm.$emit('clear-filters');
        await waitForPromises();

        expect(router.currentRoute.query).toEqual({ sort: 'created_at_asc' });
        expect(findVersionsSection().props('filtered')).toBe(false);
      });
    });

    it('marks an unfiltered empty list unfiltered, which keeps the empty state', async () => {
      await createResolvedComponent({
        connectionResolver: jest.fn().mockResolvedValue(mockEmptyVersionPage),
      });

      expect(findVersionsSection().props('filtered')).toBe(false);
    });
  });

  describe('the artifact name it publishes for the breadcrumb', () => {
    it('publishes the id-free display name once the artifact resolves', async () => {
      await createResolvedComponent({ format: 'NPM' });

      expect(state.artifactName).toBe(ARTIFACT_DISPLAY_NAMES.NPM);
    });

    it('publishes nothing until the artifact resolves', async () => {
      await createComponent({ handler: jest.fn(() => new Promise(() => {})) });

      expect(state.artifactName).toBe('');
    });

    it('leaves the published name in place when the page goes away', async () => {
      await createResolvedComponent();
      wrapper.destroy();

      expect(state.artifactName).toBe(ARTIFACT_DISPLAY_NAMES.MAVEN);
    });

    it('publishes nothing for an artifact that does not resolve', async () => {
      await createResolvedComponent({
        handler: repositoryHandler('MAVEN', { image: null, package: null }),
      });

      expect(state.artifactName).toBe('');
    });
  });

  // A repository Artifact Registry does not hold and an artifact it holds nothing under render
  // one outcome, so the page never confirms that either exists.
  describe('when the repository is gone', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        handler: jest.fn(() => mockRepositoryResponse(null)),
      });
    });

    it('renders the not-found state alone', () => {
      expect(findNotFound().exists()).toBe(true);
      expect(findHeading().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });

    it('announces the not-found state rather than an artifact with no name', () => {
      expect(findAnnouncement().text()).toBe('Page not found');
    });

    it('reads no connection off it, so neither document leaves the browser', () => {
      expect(versionsHandler).not.toHaveBeenCalled();
      expect(manifestsHandler).not.toHaveBeenCalled();
    });
  });

  describe('when the artifact is gone', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        handler: repositoryHandler('MAVEN', { image: null, package: null }),
      });
    });

    it('renders the not-found state alone', () => {
      expect(router.currentRoute.path).toBe(`/${REPOSITORY_NAME}/${ARTIFACT_ID_FOR.MAVEN}`);
      expect(toast.show).not.toHaveBeenCalled();
      expect(findNotFound().exists()).toBe(true);
      expect(findHeading().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });

    it('announces the not-found state rather than an artifact with no name', () => {
      expect(findAnnouncement().text()).toBe('Page not found');
    });
  });

  describe('when the read fails', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        handler: jest.fn().mockRejectedValue(new Error('Unavailable')),
      });
    });

    it('renders the service-unavailable alert rather than the not-found state', () => {
      expect(findAlert().text()).toBe('The Artifact Central service is unavailable.');
      expect(findNotFound().exists()).toBe(false);
    });

    it('announces the failure', () => {
      expect(findAnnouncement().text()).toBe('The Artifact Central service is unavailable.');
    });
  });

  describe('when the cache already holds a denying verdict', () => {
    const artifactPath = `/${REPOSITORY_NAME}/${ARTIFACT_ID_FOR.MAVEN}`;

    let handler;
    let answer;

    const repositoryWith = (userPermissions) => ({ ...serverRepository('MAVEN'), userPermissions });

    const versionsFor = (repository) =>
      jest.fn().mockResolvedValue(
        mockRepositoryResponse({
          ...repository,
          package: { ...repository.package, versions: mockVersionPage },
        }),
      );

    const mountAgainst = async (apolloProvider) => {
      state = createBreadCrumbState();
      router = createRouter(BASE_PATH, state);
      await router.push({ path: artifactPath });

      return shallowMountExtended(VersionList, {
        router,
        apolloProvider,
        provide: { breadCrumbState: state, organizationGid: ORGANIZATION_GID },
      });
    };

    beforeEach(async () => {
      handler = jest
        .fn()
        .mockResolvedValueOnce(
          mockRepositoryResponse(repositoryWith(mockDeniedRepositoryPermissions())),
        )
        .mockReturnValueOnce(
          new Promise((resolve) => {
            answer = resolve;
          }),
        );
      const apolloProvider = createMockApollo(
        [
          [getArtifactQuery, handler],
          [getArtifactVersionsQuery, versionsFor(serverRepository('MAVEN'))],
        ],
        {},
        {
          typePolicies: { ...globalTypePolicies, ...artifactRegistryTypePolicies },
        },
      );

      const first = await mountAgainst(apolloProvider);
      await waitForPromises();
      first.destroy();

      wrapper = await mountAgainst(apolloProvider);
      await nextTick();
    });

    it('re-reads the repository from the network', () => {
      expect(handler).toHaveBeenCalledTimes(2);
    });

    it('renders the cached artifact rather than the skeleton', () => {
      expect(findSkeleton().exists()).toBe(false);
      expect(findName().text()).toBe(ARTIFACT_DISPLAY_NAMES.MAVEN);
    });

    it('hands the heading actions no verdict while the re-read is in flight', () => {
      expect(findArtifactActions().props('permissions')).toBeNull();
    });

    it('hands the table region no verdict while the re-read is in flight', () => {
      expect(findVersionsSection().props('permissions')).toBeNull();
    });

    it('hands them the verdict once the network answer allows', async () => {
      answer(mockRepositoryResponse(repositoryWith(mockRepositoryPermissions())));
      await waitForPromises();

      expect(findArtifactActions().props('permissions')).toEqual(mockRepositoryPermissions());
      expect(findVersionsSection().props('permissions')).toEqual(mockRepositoryPermissions());
    });

    it('hands them a denying verdict when the network answer denies again', async () => {
      answer(mockRepositoryResponse(repositoryWith(mockDeniedRepositoryPermissions())));
      await waitForPromises();

      expect(findArtifactActions().props('permissions')).toEqual(mockDeniedRepositoryPermissions());
    });
  });
});
