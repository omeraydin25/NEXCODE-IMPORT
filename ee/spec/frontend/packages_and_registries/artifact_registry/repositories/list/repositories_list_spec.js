import { removeStorageValue } from '@gitlab/frontend-utils';
import {
  GlAlert,
  GlDisclosureDropdown,
  GlEmptyState,
  GlKeysetPagination,
  GlSkeletonLoader,
} from '@gitlab/ui';
import { isUndefined, omitBy } from 'lodash-es';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { MountingPortal } from 'portal-vue';
import namespaceStatisticsFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_namespace_statistics.query.graphql.json';
import repositoriesFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_repositories.query.graphql.json';
import createMockApollo from 'helpers/mock_apollo_helper';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import { useLocalStorageSpy } from 'helpers/local_storage_helper';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { getTableHeaderLabel } from 'helpers/gl_table_helper';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import AccessorUtilities from '~/lib/utils/accessor';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import NotFound from 'ee/packages_and_registries/artifact_registry/components/not_found.vue';
import CreateButton from 'ee/packages_and_registries/artifact_registry/repositories/components/create_button.vue';
import { GRAPHQL_PAGE_SIZE } from 'ee/packages_and_registries/artifact_registry/constants';
import { typePolicies as artifactRegistryTypePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import getNamespaceStatisticsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_namespace_statistics.query.graphql';
import getRegistryPermissionsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_registry_permissions.query.graphql';
import getRepositoriesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repositories.query.graphql';
import getRpmSigningKeysQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_rpm_signing_keys.query.graphql';
import RepositoriesHeader from 'ee/packages_and_registries/artifact_registry/repositories/list/repositories_header.vue';
import RepositoriesList from 'ee/packages_and_registries/artifact_registry/repositories/list/repositories_list.vue';
import RepositoriesTable from 'ee/packages_and_registries/artifact_registry/repositories/list/repositories_table.vue';
import RepositoriesToolbar from 'ee/packages_and_registries/artifact_registry/repositories/list/repositories_toolbar.vue';
import SigningKeysPanel from 'ee/packages_and_registries/artifact_registry/repositories/signing_keys/signing_keys_panel.vue';
import { createRouter } from 'ee/packages_and_registries/artifact_registry/router';
import {
  BASE_PATH,
  CLIENT_BASE_URL,
  ORGANIZATION_GID,
  SLUG,
  mockArtifactRegistryResponse,
  mockDeniedNamespacePermissions,
  mockNamespacePermissions,
  mockNamespaceStatisticsResponse,
  mockRegistryPermissionsResponse,
  mockRepositoriesResponse,
  mockRpmSigningKeysResponse,
} from '../../mock_data';

jest.mock('@gitlab/frontend-utils', () => {
  const actual = jest.requireActual('@gitlab/frontend-utils');
  return {
    ...actual,
    getStorageValue: jest.fn((key) => {
      const val = globalThis.localStorage.getItem(key);
      return val === null ? { exists: false } : { exists: true, value: JSON.parse(val) };
    }),
    removeStorageValue: jest.fn((key) => globalThis.localStorage.removeItem(key)),
  };
});

Vue.use(VueApollo);

// From the generated GraphQL fixture rather than a transcription of it, so a change to its node
// or page-info shape fails here rather than drifting.
const fixtureConnection = repositoriesFixture.data.organization.artifactRegistryRepositories;

const mockRepositories = fixtureConnection.nodes;

const fixtureStatistics = namespaceStatisticsFixture.data.organization.artifactRegistry.statistics;

const FIRST_PAGE_END_CURSOR = fixtureConnection.pageInfo.endCursor;

const SECOND_PAGE_START_CURSOR = fixtureConnection.pageInfo.startCursor;

// The fixture is one page part-way through a walk, so its own edges are not the edges every
// page reports: a page keeps its typenames and replaces its rows and its edges.
const connectionPage = (nodes, pageInfo = {}) => ({
  ...fixtureConnection,
  nodes,
  pageInfo: {
    ...fixtureConnection.pageInfo,
    hasNextPage: false,
    hasPreviousPage: false,
    startCursor: null,
    endCursor: null,
    ...pageInfo,
  },
});

const mockRepositoryPage = connectionPage(mockRepositories);

const mockEmptyRepositoryPage = connectionPage([]);

// A pair of single-row pages, so which page is rendered is legible from the row itself.
const mockFirstRepositoryPage = connectionPage([mockRepositories[0]], {
  hasNextPage: true,
  endCursor: FIRST_PAGE_END_CURSOR,
});

const mockSecondRepositoryPage = connectionPage([mockRepositories[1]], {
  hasPreviousPage: true,
  startCursor: SECOND_PAGE_START_CURSOR,
});

describe('ArtifactRegistryRepositoriesList', () => {
  let wrapper;
  let router;
  let routerPush;
  let routerReplace;

  // Named here rather than imported, because a key already written into a user's browser
  // is harder to change than a constant.
  const STICKY_SORT_STORAGE_KEY = 'artifact-registry-repositories-sort';

  const COLUMNS_STORAGE_KEY = 'artifact-registry-repositories-columns';

  const DEFAULT_SORT = { sortBy: 'lastUpdatedAt', sortDesc: true };

  // The default in the spelling the query carries.
  const DEFAULT_SORT_VALUE = 'LAST_UPDATED_AT_DESC';

  const findHeader = () => wrapper.findComponent(RepositoriesHeader);
  const findCreateButton = () => wrapper.findComponent(CreateButton);
  const findCreateDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findEmptyState = () => wrapper.findComponent(GlEmptyState);
  const findSkeletonLoader = () => wrapper.findComponent(GlSkeletonLoader);
  const findTable = () => wrapper.findComponent(RepositoriesTable);
  const findToolbar = () => wrapper.findComponent(RepositoriesToolbar);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findNotFound = () => wrapper.findComponent(NotFound);
  const findLiveRegion = () => wrapper.findByTestId('result-announcement');
  const findClearFilters = () => wrapper.findComponentByTestId('clear-filters');
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);
  const findLocalStorageSyncFor = (storageKey) =>
    wrapper
      .findAllComponents(LocalStorageSync)
      .wrappers.find((sync) => sync.props('storageKey') === storageKey);

  const renderedNames = () =>
    findTable()
      .props('repositories')
      .map(({ name }) => name);

  // A variable the page leaves out is absent from the operation, and one it passes as undefined
  // is a key holding undefined. Dropping those makes the variables comparable whole, so an
  // unexpected one fails rather than passing through a partial match.
  const lastQueryVariables = (repositoriesHandler) =>
    omitBy(repositoriesHandler.mock.calls.at(-1)[0], isUndefined);

  // An override of undefined drops its variable, which is how a backward page loses `first`.
  const queryVariables = (overrides = {}) =>
    omitBy(
      {
        organizationId: ORGANIZATION_GID,
        format: null,
        kind: null,
        sort: DEFAULT_SORT_VALUE,
        first: GRAPHQL_PAGE_SIZE,
        ...overrides,
      },
      isUndefined,
    );

  const repositoriesHandlerFor = (connection) =>
    jest.fn().mockResolvedValue(mockRepositoriesResponse(connection));

  // Never settles, so an in-flight assertion cannot be raced away by however many microtasks a
  // mount happens to take.
  const pendingRepositoriesHandler = () => jest.fn().mockReturnValue(new Promise(() => {}));

  const statisticsHandlerFor = (statistics = fixtureStatistics) =>
    jest.fn().mockResolvedValue(mockNamespaceStatisticsResponse(statistics));

  const permissionsHandlerFor = (userPermissions = mockNamespacePermissions()) =>
    jest.fn().mockResolvedValue(mockRegistryPermissionsResponse(userPermissions));

  const denyingPermissionsHandler = () => permissionsHandlerFor(mockDeniedNamespacePermissions());

  const applyFilter = async (filters) => {
    findToolbar().vm.$emit('apply-filter', filters);
    await waitForPromises();
  };

  const pageForward = async () => {
    findPagination().vm.$emit('next', findPagination().props('endCursor'));
    await waitForPromises();
  };

  const pageBack = async () => {
    findPagination().vm.$emit('prev', findPagination().props('startCursor'));
    await waitForPromises();
  };

  const applySort = async (sort) => {
    findTable().vm.$emit('sort-changed', sort);
    await waitForPromises();
  };

  const createComponent = async ({
    query = {},
    stubs = {},
    mountFn = shallowMountExtended,
    repositoriesHandler = repositoriesHandlerFor(mockRepositoryPage),
    statisticsHandler = statisticsHandlerFor(),
    permissionsHandler = permissionsHandlerFor(),
    primedPermissions = null,
    glFeatures = {},
    attachTo,
  } = {}) => {
    router = createRouter(BASE_PATH);
    await router.push({ path: '/', query });

    routerPush = jest.spyOn(router, 'push');
    routerReplace = jest.spyOn(router, 'replace');

    const mockApollo = createMockApollo(
      [
        [getRepositoriesQuery, repositoriesHandler],
        [getNamespaceStatisticsQuery, statisticsHandler],
        [getRegistryPermissionsQuery, permissionsHandler],
        [getRpmSigningKeysQuery, jest.fn().mockResolvedValue(mockRpmSigningKeysResponse())],
      ],
      {},
      // The mock cache is built from whatever options it is handed rather than from a merge,
      // so passing the view's own policies alone would drop every global one. Handing it the
      // view's connection policy puts the cursor-agnostic cache key under test.
      { typePolicies: { ...globalTypePolicies, ...artifactRegistryTypePolicies } },
    );

    if (primedPermissions) {
      mockApollo.clients.defaultClient.cache.writeQuery({
        query: getRegistryPermissionsQuery,
        variables: { organizationId: ORGANIZATION_GID },
        data: mockRegistryPermissionsResponse(primedPermissions).data,
      });
    }

    wrapper = mountFn(RepositoriesList, {
      router,
      apolloProvider: mockApollo,
      // `slug` and `clientBaseUrl` are the table's injections, needed by a full mount.
      provide: {
        organizationGid: ORGANIZATION_GID,
        slug: SLUG,
        clientBaseUrl: CLIENT_BASE_URL,
        glFeatures,
      },
      stubs,
      attachTo,
    });

    await nextTick();
  };

  const createResolvedComponent = async (options) => {
    await createComponent(options);
    await waitForPromises();
  };

  it('renders the header, which names the view and carries the create entry', async () => {
    await createResolvedComponent();

    expect(findHeader().exists()).toBe(true);
  });

  it('renders no skeleton once the first page has arrived', async () => {
    await createResolvedComponent();

    expect(findSkeletonLoader().exists()).toBe(false);
  });

  describe('while the first page is in flight', () => {
    beforeEach(async () => {
      await createComponent({ repositoriesHandler: pendingRepositoriesHandler() });
    });

    it('stands in for the page with a skeleton', () => {
      expect(findSkeletonLoader().exists()).toBe(true);
    });

    it('renders none of the shapes the result decides between', () => {
      expect(findHeader().exists()).toBe(false);
      expect(findToolbar().exists()).toBe(false);
      expect(findTable().exists()).toBe(false);
      expect(findEmptyState().exists()).toBe(false);
    });

    it('renders no create entry, because no block has answered for it yet', () => {
      expect(findCreateButton().exists()).toBe(false);
    });
  });

  describe('while a refetch is in flight', () => {
    beforeEach(async () => {
      const repositoriesHandler = jest
        .fn()
        .mockResolvedValueOnce(mockRepositoriesResponse(mockRepositoryPage))
        .mockReturnValueOnce(new Promise(() => {}));

      await createResolvedComponent({ repositoriesHandler });
      await applyFilter({ format: 'npm' });
    });

    it('renders no skeleton, because the page already holds the shape it is refilling', () => {
      expect(findSkeletonLoader().exists()).toBe(false);
    });

    it('holds the outgoing page under a loading table rather than blanking the rows', () => {
      expect(findTable().props()).toMatchObject({
        isLoading: true,
        repositories: mockRepositories,
      });
    });

    it('renders no empty state, so an in-flight query is not mistaken for no repositories', () => {
      expect(findEmptyState().exists()).toBe(false);
    });

    it('keeps the header and the toolbar mounted, so the filters stay operable', () => {
      expect(findHeader().exists()).toBe(true);
      expect(findToolbar().exists()).toBe(true);
    });
  });

  describe('when the query returns repositories', () => {
    beforeEach(async () => {
      await createResolvedComponent();
    });

    it('hands the returned page to the table', () => {
      expect(findTable().props()).toMatchObject({
        isLoading: false,
        repositories: mockRepositories,
      });
    });

    it('renders neither the empty state nor an error', () => {
      expect(findEmptyState().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });

    it('renders the toolbar', () => {
      expect(findToolbar().exists()).toBe(true);
    });
  });

  describe('when the query returns no repositories', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        stubs: { GlEmptyState },
        repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
      });
    });

    it('tells the viewer there are no repositories yet', () => {
      expect(findEmptyState().props()).toMatchObject({
        title: 'No repositories yet',
        description: 'Use repositories to store and distribute artifacts for your organization.',
      });
    });

    it('carries the create entry, so the first repository can be created from here', () => {
      expect(findCreateButton().exists()).toBe(true);
    });

    it('opens the create menu below its toggle, which the centred layout leaves room for', () => {
      expect(findCreateButton().props('placement')).toBe('bottom-start');
    });

    it('renders no header, so the create entry is not drawn twice', () => {
      expect(findHeader().exists()).toBe(false);
    });

    it('titles the empty state as the page heading, which the header no longer supplies', () => {
      expect(findEmptyState().props('headerLevel')).toBe(1);
    });

    it('renders no table', () => {
      expect(findTable().exists()).toBe(false);
    });

    it('renders no toolbar, because an organization with no repositories has nothing to filter', () => {
      expect(findToolbar().exists()).toBe(false);
    });
  });

  describe('the signing keys panel', () => {
    const focusToggle = jest.fn();
    const focusPanel = jest.fn();

    const findSigningKeysPanel = () => wrapper.findComponent(SigningKeysPanel);

    const openPanel = async () => {
      findHeader().vm.$emit('open-signing-keys');
      await nextTick();
    };

    beforeEach(async () => {
      await createResolvedComponent({
        stubs: {
          RepositoriesHeader: stubComponent(RepositoriesHeader, { methods: { focusToggle } }),
          SigningKeysPanel: stubComponent(SigningKeysPanel, { methods: { focus: focusPanel } }),
        },
      });
    });

    it('stays closed until the header asks for it', () => {
      expect(findSigningKeysPanel().props('open')).toBe(false);
    });

    it('receives the namespace permissions', () => {
      expect(findSigningKeysPanel().props('permissions')).toEqual(
        findHeader().props('permissions'),
      );
      expect(findSigningKeysPanel().props('permissions')).not.toBeNull();
    });

    it('opens when the header asks for it', async () => {
      await openPanel();

      expect(findSigningKeysPanel().props('open')).toBe(true);
    });

    it('moves focus back into the open panel when asked again', async () => {
      await openPanel();
      await openPanel();

      expect(focusPanel).toHaveBeenCalledTimes(1);
    });

    describe('when the panel reports it was closed', () => {
      beforeEach(async () => {
        await openPanel();
        findSigningKeysPanel().vm.$emit('close');
        await nextTick();
      });

      it('closes the panel', () => {
        expect(findSigningKeysPanel().props('open')).toBe(false);
      });

      it('returns focus to the header menu toggle', () => {
        expect(focusToggle).toHaveBeenCalled();
      });
    });
  });

  describe('with the real header and panel, opened from the header menu', () => {
    const findToggle = () => wrapper.findByTestId('header-actions').find('button');

    const chooseSigningKeys = async () => {
      await findToggle().trigger('click');
      const item = wrapper.findByTestId('signing-keys');
      item.element.focus();
      await item.find('button').trigger('click');
      await waitForPromises();
    };

    beforeEach(async () => {
      await createResolvedComponent({
        mountFn: mountExtended,
        glFeatures: { artifactRegistryRpmUi: true },
        stubs: { MountingPortal: stubComponent(MountingPortal, { name: 'MountingPortal' }) },
        attachTo: document.body,
      });
      await chooseSigningKeys();
    });

    it('leaves focus in the panel when Signing keys is chosen again', async () => {
      await chooseSigningKeys();

      expect(document.activeElement).toBe(wrapper.findByTestId('signing-keys-panel').element);
    });

    it('returns focus to the More actions toggle when the panel is closed', async () => {
      await wrapper.findByTestId('panel-close-button').trigger('click');
      await waitForPromises();

      expect(document.activeElement).toBe(findToggle().element);
    });
  });

  describe('the create verdict', () => {
    const gatedStubs = { RepositoriesHeader, PageHeading, CreateButton };

    it('hands the registry block to the header', async () => {
      await createResolvedComponent();

      expect(findHeader().props('permissions')).toEqual(mockNamespacePermissions());
    });

    it('hands the registry block to the empty state create entry', async () => {
      await createResolvedComponent({
        stubs: { GlEmptyState },
        repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
      });

      expect(findCreateButton().props('permissions')).toEqual(mockNamespacePermissions());
    });

    it('reads the verdict once for the organization, not once per page, filter, or sort', async () => {
      const permissionsHandler = permissionsHandlerFor();
      const repositoriesHandler = jest
        .fn()
        .mockImplementation(({ after }) =>
          mockRepositoriesResponse(
            after === FIRST_PAGE_END_CURSOR ? mockSecondRepositoryPage : mockFirstRepositoryPage,
          ),
        );
      await createResolvedComponent({ repositoriesHandler, permissionsHandler });

      await pageForward();
      await applyFilter({ format: 'npm' });
      await applySort({ sortBy: 'name', sortDesc: false });

      expect(repositoriesHandler).toHaveBeenCalledTimes(4);
      expect(permissionsHandler).toHaveBeenCalledTimes(1);
      expect(permissionsHandler).toHaveBeenCalledWith({
        organizationId: 'gid://gitlab/Organizations::Organization/1',
      });
    });

    describe('when it allows', () => {
      it('renders the create dropdown in the header', async () => {
        await createResolvedComponent({ stubs: gatedStubs });

        expect(findCreateDropdown().exists()).toBe(true);
      });

      it('renders the create dropdown in the empty state', async () => {
        await createResolvedComponent({
          stubs: { ...gatedStubs, GlEmptyState },
          repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
        });

        expect(findEmptyState().exists()).toBe(true);
        expect(findCreateDropdown().exists()).toBe(true);
      });
    });

    describe('when it denies', () => {
      it('renders the header with no create dropdown', async () => {
        await createResolvedComponent({
          stubs: gatedStubs,
          permissionsHandler: denyingPermissionsHandler(),
        });

        expect(findHeader().exists()).toBe(true);
        expect(findCreateDropdown().exists()).toBe(false);
      });

      it('renders the empty state with no create dropdown', async () => {
        await createResolvedComponent({
          stubs: { ...gatedStubs, GlEmptyState },
          repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
          permissionsHandler: denyingPermissionsHandler(),
        });

        expect(findEmptyState().exists()).toBe(true);
        expect(findCreateDropdown().exists()).toBe(false);
      });

      it('hints at a missing role without saying the organization has no repositories', async () => {
        await createResolvedComponent({
          stubs: { GlEmptyState },
          repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
          permissionsHandler: denyingPermissionsHandler(),
        });

        expect(findEmptyState().props()).toMatchObject({
          title: 'No repositories found',
          description:
            'The registry either has no repositories, or you cannot view them. If you need access, contact an Artifact Admin.',
        });
        expect(findLiveRegion().text()).toBe('No repositories found.');
      });

      it('announces an updated list, not a missing role, when the list has repositories', async () => {
        await createResolvedComponent({
          stubs: { GlEmptyState },
          permissionsHandler: denyingPermissionsHandler(),
        });

        expect(findEmptyState().exists()).toBe(false);
        expect(findLiveRegion().text()).toBe('Repositories list updated.');
      });
    });

    describe('while a refetch is in flight', () => {
      beforeEach(async () => {
        const repositoriesHandler = jest
          .fn()
          .mockResolvedValueOnce(mockRepositoriesResponse(mockRepositoryPage))
          .mockReturnValueOnce(new Promise(() => {}));

        await createResolvedComponent({ stubs: gatedStubs, repositoriesHandler });
        await applyFilter({ format: 'npm' });
      });

      it('keeps the create dropdown, because the verdict does not depend on the page', () => {
        expect(findHeader().exists()).toBe(true);
        expect(findCreateDropdown().exists()).toBe(true);
      });
    });

    describe('while the verdict is in flight', () => {
      const pendingPermissionsHandler = () => jest.fn().mockReturnValue(new Promise(() => {}));

      it('renders the table and the header with no create dropdown', async () => {
        await createResolvedComponent({
          stubs: gatedStubs,
          permissionsHandler: pendingPermissionsHandler(),
        });

        expect(findTable().exists()).toBe(true);
        expect(findHeader().exists()).toBe(true);
        expect(findCreateDropdown().exists()).toBe(false);
      });

      it('holds an empty organization on the skeleton, because the empty state wording waits for the verdict', async () => {
        await createResolvedComponent({
          stubs: { GlEmptyState },
          repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
          permissionsHandler: pendingPermissionsHandler(),
        });

        expect(findSkeletonLoader().exists()).toBe(true);
        expect(findEmptyState().exists()).toBe(false);
        expect(findLiveRegion().text()).toBe('Loading repositories.');
      });
    });

    describe('when the verdict read fails', () => {
      it('renders the table with no create dropdown and no error', async () => {
        await createResolvedComponent({
          stubs: gatedStubs,
          permissionsHandler: jest.fn().mockRejectedValue(new Error('Artifact Registry is down')),
        });

        expect(findTable().exists()).toBe(true);
        expect(findCreateDropdown().exists()).toBe(false);
        expect(findAlert().exists()).toBe(false);
      });

      it.each`
        outcome                         | permissionsHandler
        ${'fails'}                      | ${() => jest.fn().mockRejectedValue(new Error('Artifact Registry is down'))}
        ${'resolves no registry block'} | ${() => jest.fn().mockResolvedValue(mockArtifactRegistryResponse(null))}
      `(
        'releases an empty organization from the skeleton to the no-role hint when it $outcome',
        async ({ permissionsHandler }) => {
          await createResolvedComponent({
            stubs: { GlEmptyState },
            repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
            permissionsHandler: permissionsHandler(),
          });

          expect(findSkeletonLoader().exists()).toBe(false);
          expect(findEmptyState().props('title')).toBe('No repositories found');
        },
      );
    });

    describe('when the cache already holds a verdict that denies', () => {
      let permissionsHandler;
      let resolvePermissions;

      beforeEach(async () => {
        permissionsHandler = jest.fn().mockReturnValue(
          new Promise((resolve) => {
            resolvePermissions = resolve;
          }),
        );

        await createResolvedComponent({
          stubs: gatedStubs,
          permissionsHandler,
          primedPermissions: mockDeniedNamespacePermissions(),
        });
      });

      it('re-reads the verdict from the network', () => {
        expect(permissionsHandler).toHaveBeenCalledTimes(1);
      });

      it('renders no create dropdown until the network answers', () => {
        expect(findCreateDropdown().exists()).toBe(false);
      });

      it('renders the create dropdown once the network answer allows', async () => {
        resolvePermissions(mockRegistryPermissionsResponse());
        await waitForPromises();

        expect(findCreateDropdown().exists()).toBe(true);
      });
    });

    describe('when the cache already holds a verdict that allows', () => {
      it('renders no create dropdown once the network re-read fails', async () => {
        await createResolvedComponent({
          stubs: gatedStubs,
          permissionsHandler: jest.fn().mockRejectedValue(new Error('Artifact Registry is down')),
          primedPermissions: mockNamespacePermissions(),
        });

        expect(findCreateDropdown().exists()).toBe(false);
      });
    });
  });

  describe('the statistics summary', () => {
    it('hands the resolved statistics to the header', async () => {
      await createResolvedComponent();

      expect(findHeader().props('statistics')).toEqual(
        expect.objectContaining({ repositoriesCount: '1234', deduplicatedSizeBytes: '987654' }),
      );
    });

    it('reads the statistics once for the organization, not once per page', async () => {
      const statisticsHandler = statisticsHandlerFor();
      const repositoriesHandler = jest
        .fn()
        .mockImplementation(({ after }) =>
          mockRepositoriesResponse(
            after === FIRST_PAGE_END_CURSOR ? mockSecondRepositoryPage : mockFirstRepositoryPage,
          ),
        );
      await createResolvedComponent({ repositoriesHandler, statisticsHandler });

      await pageForward();

      expect(repositoriesHandler).toHaveBeenCalledTimes(2);
      expect(statisticsHandler).toHaveBeenCalledTimes(1);
      expect(statisticsHandler).toHaveBeenCalledWith({ organizationId: ORGANIZATION_GID });
    });

    it('omits the figures while the table still renders when the registry parent resolves null', async () => {
      await createResolvedComponent({ statisticsHandler: statisticsHandlerFor(null) });

      expect(findHeader().props('statistics')).toBe(null);
      expect(findTable().exists()).toBe(true);
      expect(findAlert().exists()).toBe(false);
    });

    it('omits the figures while the table still renders when the statistics read fails', async () => {
      await createResolvedComponent({
        statisticsHandler: jest.fn().mockRejectedValue(new Error('Artifact Registry is down')),
      });

      expect(findHeader().props('statistics')).toBe(null);
      expect(findTable().exists()).toBe(true);
      expect(findAlert().exists()).toBe(false);
    });

    it('drops the figures when a re-read fails, rather than keeping the ones from before', async () => {
      const statisticsHandler = jest
        .fn()
        .mockResolvedValueOnce(mockNamespaceStatisticsResponse(fixtureStatistics))
        .mockRejectedValue(new Error('Artifact Registry is down'));
      await createResolvedComponent({ statisticsHandler });

      expect(findHeader().props('statistics')).not.toBe(null);

      wrapper.vm.$apollo.queries.statistics.refetch().catch(() => {});
      await waitForPromises();

      expect(findHeader().props('statistics')).toBe(null);
    });

    it('keeps the list in its error state independent of a statistics read that succeeded', async () => {
      await createResolvedComponent({
        repositoriesHandler: jest.fn().mockRejectedValue(new Error('Artifact Registry is down')),
      });

      expect(findAlert().text()).toBe('The Artifact Central service is unavailable.');
      expect(findHeader().props('statistics')).toEqual(
        expect.objectContaining({ repositoriesCount: '1234' }),
      );
    });

    it('raises the error state on a full failure after an earlier success, not a stale table', async () => {
      const repositoriesHandler = jest
        .fn()
        .mockResolvedValueOnce(mockRepositoriesResponse(mockFirstRepositoryPage))
        .mockRejectedValue(new Error('Artifact Registry is down'));
      await createResolvedComponent({ repositoriesHandler });

      expect(findTable().exists()).toBe(true);

      await pageForward();

      expect(findTable().exists()).toBe(false);
      expect(findAlert().text()).toBe('The Artifact Central service is unavailable.');
    });
  });

  describe('when the query fails', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        repositoriesHandler: jest.fn().mockRejectedValue(new Error('Artifact Registry is down')),
      });
    });

    it('renders the service-unavailable alert', () => {
      expect(findAlert().text()).toBe('The Artifact Central service is unavailable.');
    });

    it('keeps the header, so the surrounding shell still renders', () => {
      expect(findHeader().exists()).toBe(true);
    });

    it('renders no table', () => {
      expect(findTable().exists()).toBe(false);
    });
  });

  describe('when the connection resolves null', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        repositoriesHandler: repositoriesHandlerFor(null),
      });
    });

    it('renders the not-found state', () => {
      expect(findNotFound().exists()).toBe(true);
    });

    it('renders no header, so the view never confirms the namespace exists', () => {
      expect(findHeader().exists()).toBe(false);
    });

    it('renders no table, toolbar, empty state, or error', () => {
      expect(findTable().exists()).toBe(false);
      expect(findToolbar().exists()).toBe(false);
      expect(findEmptyState().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });
  });

  describe('the filter selection', () => {
    it('hands the toolbar the filters the route query carries', async () => {
      await createResolvedComponent({ query: { format: 'maven', kind: 'hosted' } });

      expect(findToolbar().props('filters')).toEqual({ format: 'MAVEN', kind: 'HOSTED' });
    });

    it('hands the toolbar unfiltered filters when the route query carries none', async () => {
      await createResolvedComponent();

      expect(findToolbar().props('filters')).toEqual({ format: null, kind: null });
    });

    it('reads a value the enum does not carry as no filter, so a stale link still renders', async () => {
      await createResolvedComponent({ query: { format: 'rubygems', kind: 'constructor' } });

      expect(findToolbar().props('filters')).toEqual({ format: null, kind: null });
    });

    it('reads an RPM filter as no filter while its feature flag is off', async () => {
      await createResolvedComponent({ query: { format: 'rpm' } });

      expect(findToolbar().props('filters')).toEqual({ format: null, kind: null });
    });

    it('reads a Go filter as no filter while its feature flag is off', async () => {
      await createResolvedComponent({ query: { format: 'go' } });

      expect(findToolbar().props('filters')).toEqual({ format: null, kind: null });
    });

    it('honors a Go filter once its feature flag is on', async () => {
      await createResolvedComponent({
        query: { format: 'go' },
        glFeatures: { artifactRegistryGoDebianRpm: true },
      });

      expect(findToolbar().props('filters')).toEqual({ format: 'GO', kind: null });
    });

    it('honors an RPM filter once its feature flag is on', async () => {
      await createResolvedComponent({
        query: { format: 'rpm' },
        glFeatures: { artifactRegistryRpmUi: true },
      });

      expect(findToolbar().props('filters')).toEqual({ format: 'RPM', kind: null });
    });

    it('writes an applied selection to the route query in lowercase, so it survives a reload', async () => {
      await createResolvedComponent();

      await applyFilter({ format: 'NPM', kind: 'VIRTUAL' });

      expect(router.currentRoute.query).toEqual({ format: 'npm', kind: 'virtual' });
    });

    it('drops a cleared dimension rather than writing it empty', async () => {
      await createResolvedComponent({ query: { format: 'npm', kind: 'virtual' } });

      await applyFilter({ format: 'NPM', kind: null });

      expect(router.currentRoute.query).toEqual({ format: 'npm' });
    });

    it('drops the active cursor, so a changed selection renders from its first page', async () => {
      await createResolvedComponent({ query: { after: 'END_CURSOR', format: 'npm' } });

      await applyFilter({ format: 'MAVEN', kind: null });

      expect(router.currentRoute.query).toEqual({ format: 'maven' });
    });

    it('keeps the active cursor when the selection is unchanged', async () => {
      await createResolvedComponent({ query: { after: 'END_CURSOR', format: 'npm' } });

      await applyFilter({ format: 'NPM', kind: null });

      expect(router.currentRoute.query).toEqual({ after: 'END_CURSOR', format: 'npm' });
    });

    it('sends the selection to the query, so the rendered list reflects the filters', async () => {
      const repositoriesHandler = repositoriesHandlerFor(mockRepositoryPage);

      await createResolvedComponent({
        query: { format: 'maven', kind: 'hosted' },
        repositoriesHandler,
      });

      expect(lastQueryVariables(repositoriesHandler)).toStrictEqual(
        queryVariables({ format: 'MAVEN', kind: 'HOSTED' }),
      );
    });

    it('re-runs the query when the selection changes', async () => {
      const repositoriesHandler = repositoriesHandlerFor(mockRepositoryPage);

      await createResolvedComponent({ repositoriesHandler });
      await applyFilter({ format: 'NPM', kind: null });

      expect(lastQueryVariables(repositoriesHandler)).toStrictEqual(
        queryVariables({ format: 'NPM' }),
      );
    });
  });

  describe('when a filter matches no repositories', () => {
    beforeEach(async () => {
      await createResolvedComponent({
        query: { format: 'npm' },
        stubs: { GlEmptyState },
        repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
      });
    });

    it('distinguishes a filtered miss from an organization with no repositories', () => {
      expect(findEmptyState().props()).toMatchObject({
        title: 'No results found',
        description: 'Edit or clear your filters to see more repositories.',
      });
    });

    it('leaves the toolbar operable, so the filters can be changed from here', () => {
      expect(findToolbar().exists()).toBe(true);
    });

    it('keeps the header, unlike the empty state, which replaces it', () => {
      expect(findHeader().exists()).toBe(true);
    });

    it('renders no table', () => {
      expect(findTable().exists()).toBe(false);
    });

    it('clears every filter from the route query on request', async () => {
      findClearFilters().vm.$emit('click');
      await waitForPromises();

      expect(router.currentRoute.query).toEqual({});
    });
  });

  describe('the sort selection', () => {
    it('hands the table the sort the route query carries', async () => {
      await createResolvedComponent({ query: { sort: 'downloads_count_asc' } });

      expect(findTable().props('sort')).toEqual({ sortBy: 'downloadsCount', sortDesc: false });
    });

    it('sorts by the newest content first when the route query carries no sort', async () => {
      await createResolvedComponent();

      expect(findTable().props('sort')).toEqual(DEFAULT_SORT);
      expect(router.currentRoute.query).toEqual({});
    });

    it('reads a sort the enum does not carry as the default, so a stale link still renders', async () => {
      // A column Artifact Registry sorts on but the list does not render.
      await createResolvedComponent({ query: { sort: 'artifacts_count_desc' } });

      expect(findTable().props('sort')).toEqual(DEFAULT_SORT);
    });

    it('writes a sort change to the route query in lowercase, so it survives a reload', async () => {
      await createResolvedComponent();

      await applySort({ sortBy: 'sizeBytes', sortDesc: true });

      expect(router.currentRoute.query).toEqual({ sort: 'size_bytes_desc' });
    });

    it('keeps the active filters when the sort changes', async () => {
      await createResolvedComponent({ query: { format: 'npm', kind: 'virtual' } });

      await applySort({ sortBy: 'name', sortDesc: false });

      expect(router.currentRoute.query).toEqual({
        format: 'npm',
        kind: 'virtual',
        sort: 'name_asc',
      });
    });

    it('drops the active cursor, so a re-sorted list renders from its first page', async () => {
      await createResolvedComponent({ query: { after: 'END_CURSOR', sort: 'name_asc' } });

      await applySort({ sortBy: 'name', sortDesc: true });

      expect(router.currentRoute.query).toEqual({ sort: 'name_desc' });
    });

    it('sends the sort to the query, so the rendered order is the one the server applied', async () => {
      const repositoriesHandler = repositoriesHandlerFor(mockRepositoryPage);

      await createResolvedComponent({ repositoriesHandler });

      expect(lastQueryVariables(repositoriesHandler)).toStrictEqual(queryVariables());
    });

    it('re-runs the query when the sort changes', async () => {
      const repositoriesHandler = repositoriesHandlerFor(mockRepositoryPage);

      await createResolvedComponent({ repositoriesHandler });
      await applySort({ sortBy: 'name', sortDesc: false });

      expect(lastQueryVariables(repositoriesHandler)).toStrictEqual(
        queryVariables({ sort: 'NAME_ASC' }),
      );
    });
  });

  describe('the sticky sort', () => {
    useLocalStorageSpy();

    beforeEach(() => {
      jest.spyOn(AccessorUtilities, 'canUseLocalStorage').mockReturnValue(true);
    });

    const storeSort = (sort) => localStorage.setItem(STICKY_SORT_STORAGE_KEY, JSON.stringify(sort));

    it('holds the active sort under the sticky-sort key', async () => {
      await createResolvedComponent();

      expect(findLocalStorageSyncFor(STICKY_SORT_STORAGE_KEY).props('value')).toBe(
        'LAST_UPDATED_AT_DESC',
      );
    });

    it('writes a sort change to storage, so it outlives the visit', async () => {
      await createResolvedComponent({ stubs: { LocalStorageSync } });

      await applySort({ sortBy: 'name', sortDesc: false });

      expect(localStorage.setItem).toHaveBeenCalledWith(
        STICKY_SORT_STORAGE_KEY,
        JSON.stringify('NAME_ASC'),
      );
    });

    it('restores the stored sort into the route query when the query carries none', async () => {
      storeSort('NAME_ASC');

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(router.currentRoute.query).toEqual({ sort: 'name_asc' });
      expect(findTable().props('sort')).toEqual({ sortBy: 'name', sortDesc: false });
    });

    it('replaces the route on a restore, so returning to the list adds no history entry', async () => {
      storeSort('NAME_ASC');

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(routerReplace).toHaveBeenCalledTimes(1);
      expect(routerPush).not.toHaveBeenCalled();
    });

    it('renders the sort the route query carries even when the stored sort differs', async () => {
      storeSort('SIZE_BYTES_ASC');

      await createResolvedComponent({
        query: { sort: 'downloads_count_desc' },
        stubs: { LocalStorageSync },
      });

      expect(router.currentRoute.query).toEqual({ sort: 'downloads_count_desc' });
      expect(findTable().props('sort')).toEqual({ sortBy: 'downloadsCount', sortDesc: true });
    });

    it('falls back to the default sort when the stored sort is one the enum does not carry', async () => {
      storeSort('ARTIFACTS_COUNT_DESC');

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(router.currentRoute.query).toEqual({});
      expect(findTable().props('sort')).toEqual(DEFAULT_SORT);
    });

    it('evicts a stored sort the enum does not carry, so it does not outlive the visit', async () => {
      storeSort('ARTIFACTS_COUNT_DESC');

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(removeStorageValue).toHaveBeenCalledWith(STICKY_SORT_STORAGE_KEY);
    });

    it('leaves storage alone when it holds no sort at all', async () => {
      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(removeStorageValue).not.toHaveBeenCalled();
    });

    it('issues one query on a restore rather than one for the default and another for the stored sort', async () => {
      storeSort('SIZE_BYTES_ASC');
      const repositoriesHandler = repositoriesHandlerFor(mockRepositoryPage);

      await createResolvedComponent({ repositoriesHandler, stubs: { LocalStorageSync } });

      expect(repositoriesHandler.mock.calls.map(([{ sort }]) => sort)).toEqual(['SIZE_BYTES_ASC']);
    });

    // A shallow mount stubs the table away, so only a full one sees the rendered header.
    it('renders the restored sort in the header, not only in the table prop', async () => {
      storeSort('SIZE_BYTES_ASC');

      await createResolvedComponent({
        mountFn: mountExtended,
        stubs: { LocalStorageSync },
      });

      const sortStates = Object.fromEntries(
        wrapper
          .findAllByRole('columnheader')
          .wrappers.map((header) => [getTableHeaderLabel(header), header.attributes('aria-sort')]),
      );

      expect(sortStates).toMatchObject({ Size: 'ascending', 'Last updated': 'none' });
    });

    it('leaves the route query bare when the stored sort is the default one', async () => {
      storeSort(DEFAULT_SORT_VALUE);

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(router.currentRoute.query).toEqual({});
      expect(routerReplace).not.toHaveBeenCalled();
      expect(findTable().props('sort')).toEqual(DEFAULT_SORT);
    });
  });

  describe('the hidden columns', () => {
    useLocalStorageSpy();

    const storeColumns = (columns) =>
      localStorage.setItem(COLUMNS_STORAGE_KEY, JSON.stringify(columns));

    const hideColumns = async (columns) => {
      findToolbar().vm.$emit('hidden-columns-changed', columns);
      await nextTick();
    };

    it('hides nothing on a first visit', async () => {
      await createResolvedComponent();

      expect(findToolbar().props('hiddenColumns')).toEqual([]);
      expect(findTable().props('hiddenColumns')).toEqual([]);
    });

    it('holds the hidden columns under the columns key', async () => {
      await createResolvedComponent();

      expect(findLocalStorageSyncFor(COLUMNS_STORAGE_KEY).props('value')).toEqual([]);
    });

    it('hands a change from the toolbar to the table', async () => {
      await createResolvedComponent();

      await hideColumns(['kind', 'sizeBytes']);

      expect(findTable().props('hiddenColumns')).toEqual(['kind', 'sizeBytes']);
    });

    it('writes a change to storage, so it outlives the visit', async () => {
      await createResolvedComponent({ stubs: { LocalStorageSync } });

      await hideColumns(['kind', 'sizeBytes']);

      expect(localStorage.setItem).toHaveBeenCalledWith(
        COLUMNS_STORAGE_KEY,
        JSON.stringify(['kind', 'sizeBytes']),
      );
    });

    it('restores a stored selection into the toolbar and the table', async () => {
      storeColumns(['kind', 'sizeBytes']);

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(findToolbar().props('hiddenColumns')).toEqual(['kind', 'sizeBytes']);
      expect(findTable().props('hiddenColumns')).toEqual(['kind', 'sizeBytes']);
    });

    it('drops a stored column the toolbar offers no switch for', async () => {
      storeColumns(['name', 'kind']);

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(findTable().props('hiddenColumns')).toEqual(['kind']);
    });

    it('hides nothing when the stored value is not a list', async () => {
      storeColumns('kind');

      await createResolvedComponent({ stubs: { LocalStorageSync } });

      expect(findTable().props('hiddenColumns')).toEqual([]);
    });
  });

  describe('the result-state live region', () => {
    it('is in the DOM before the first result arrives, so a later change is announced', async () => {
      await createComponent();

      expect(findLiveRegion().attributes()).toMatchObject({
        'aria-live': 'polite',
        'aria-atomic': 'true',
      });
    });

    it('announces that the list is loading while the query is in flight', async () => {
      await createComponent({ repositoriesHandler: pendingRepositoriesHandler() });

      expect(findLiveRegion().text()).toBe('Loading repositories.');
    });

    it('announces the result set once the query resolves', async () => {
      await createResolvedComponent();

      expect(findLiveRegion().text()).toBe('Repositories list updated.');
    });

    it('announces the empty state when the query returns no repositories', async () => {
      await createResolvedComponent({
        repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
      });

      expect(findLiveRegion().text()).toBe('This organization has no repositories yet.');
    });

    it('announces the failure when the query fails', async () => {
      await createResolvedComponent({
        repositoriesHandler: jest.fn().mockRejectedValue(new Error('Artifact Registry is down')),
      });

      expect(findLiveRegion().text()).toBe('The Artifact Central service is unavailable.');
    });

    it('announces the not-found state when the connection resolves null', async () => {
      await createResolvedComponent({
        repositoriesHandler: repositoriesHandlerFor(null),
      });

      expect(findLiveRegion().text()).toBe('Page not found');
    });

    it('announces the zero-result state when a filter matches nothing', async () => {
      await createResolvedComponent({
        query: { format: 'npm' },
        repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
      });

      expect(findLiveRegion().text()).toBe('No repositories match your filters.');
    });

    it('announces the updated result set when a filter changes', async () => {
      await createResolvedComponent({
        query: { format: 'npm' },
        repositoriesHandler: repositoriesHandlerFor(mockEmptyRepositoryPage),
      });

      await applyFilter({ format: null, kind: null });

      expect(findLiveRegion().text()).toBe('This organization has no repositories yet.');
    });

    // A sort change leaves the result state itself untouched, so the region only announces again
    // because its content is replaced while the re-sorted page loads.
    it('replaces its content while a re-sorted page is in flight', async () => {
      let resolveResortedPage;
      const repositoriesHandler = jest
        .fn()
        .mockResolvedValueOnce(mockRepositoriesResponse(mockRepositoryPage))
        .mockReturnValueOnce(
          new Promise((resolve) => {
            resolveResortedPage = resolve;
          }),
        );

      await createResolvedComponent({ repositoriesHandler });

      await applySort({ sortBy: 'name', sortDesc: false });

      expect(findLiveRegion().text()).toBe('Loading repositories.');

      resolveResortedPage(mockRepositoriesResponse(mockRepositoryPage));
      await waitForPromises();

      expect(findLiveRegion().text()).toBe('Repositories list updated.');
    });
  });

  describe('keyset pagination', () => {
    // The request after the first page's end cursor answers the second page; every other
    // request answers the first, including the walk back from the second page's start cursor.
    const pagedRepositoriesHandler = () =>
      jest
        .fn()
        .mockImplementation(({ after }) =>
          mockRepositoriesResponse(
            after === FIRST_PAGE_END_CURSOR ? mockSecondRepositoryPage : mockFirstRepositoryPage,
          ),
        );

    const namesOf = ({ nodes }) => nodes.map(({ name }) => name);

    it('drives the pager from the page info the connection returns', async () => {
      await createResolvedComponent({ repositoriesHandler: pagedRepositoriesHandler() });

      expect(findPagination().props()).toMatchObject({
        hasNextPage: true,
        hasPreviousPage: false,
        startCursor: null,
        endCursor: FIRST_PAGE_END_CURSOR,
      });
    });

    it.each`
      page          | query                                   | pageArguments
      ${'first'}    | ${{}}                                   | ${{ first: GRAPHQL_PAGE_SIZE }}
      ${'next'}     | ${{ after: FIRST_PAGE_END_CURSOR }}     | ${{ first: GRAPHQL_PAGE_SIZE, after: FIRST_PAGE_END_CURSOR }}
      ${'previous'} | ${{ before: SECOND_PAGE_START_CURSOR }} | ${{ first: undefined, last: GRAPHQL_PAGE_SIZE, before: SECOND_PAGE_START_CURSOR }}
    `('requests the $page page the route query names', async ({ query, pageArguments }) => {
      const repositoriesHandler = pagedRepositoriesHandler();

      await createResolvedComponent({ query, repositoriesHandler });

      expect(lastQueryVariables(repositoriesHandler)).toStrictEqual(queryVariables(pageArguments));
    });

    describe('paging forward', () => {
      beforeEach(async () => {
        await createResolvedComponent({ repositoriesHandler: pagedRepositoriesHandler() });
        await pageForward();
      });

      it('writes the end cursor to the route query, so the page is shareable and survives a reload', () => {
        expect(router.currentRoute.query).toEqual({ after: FIRST_PAGE_END_CURSOR });
      });

      it('renders the next page alone, so a page replaces the previous one rather than extending it', () => {
        expect(renderedNames()).toEqual(namesOf(mockSecondRepositoryPage));
      });
    });

    describe('paging back', () => {
      beforeEach(async () => {
        await createResolvedComponent({ repositoriesHandler: pagedRepositoriesHandler() });
        await pageForward();
        await pageBack();
      });

      it('replaces the forward cursor in the route query with the start cursor', () => {
        expect(router.currentRoute.query).toEqual({ before: SECOND_PAGE_START_CURSOR });
      });

      it('renders the first page again', () => {
        expect(renderedNames()).toEqual(namesOf(mockFirstRepositoryPage));
      });
    });

    it('drops an active backward cursor when the selection changes, so it renders from its first page', async () => {
      await createResolvedComponent({
        query: { before: SECOND_PAGE_START_CURSOR, format: 'npm' },
        repositoriesHandler: pagedRepositoriesHandler(),
      });

      await applyFilter({ format: 'MAVEN', kind: null });

      expect(router.currentRoute.query).toEqual({ format: 'maven' });
    });

    it('announces the result set again on a page change, so an unchanged message still reaches a reader', async () => {
      await createResolvedComponent({ repositoriesHandler: pagedRepositoriesHandler() });

      expect(findLiveRegion().text()).toBe('Repositories list updated.');

      await router.push({ path: '/', query: { after: FIRST_PAGE_END_CURSOR } });
      await nextTick();

      // A live region reads what changed, so a page landing in the same result state
      // needs the message to leave before it comes back.
      expect(findLiveRegion().text()).not.toBe('Repositories list updated.');

      await waitForPromises();

      expect(findLiveRegion().text()).toBe('Repositories list updated.');
    });
  });
});
