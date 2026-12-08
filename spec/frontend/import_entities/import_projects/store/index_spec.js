import { createTestingPinia } from '@pinia/testing';
import MockAdapter from 'axios-mock-adapter';
import { TEST_HOST } from 'helpers/test_constants';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import { STATUSES, PROVIDERS } from '~/import_entities/constants';
import { useImportProjects } from '~/import_entities/import_projects/store';
import axios from '~/lib/utils/axios_utils';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import {
  HTTP_STATUS_INTERNAL_SERVER_ERROR,
  HTTP_STATUS_NOT_FOUND,
  HTTP_STATUS_OK,
  HTTP_STATUS_TOO_MANY_REQUESTS,
} from '~/lib/utils/http_status';
import { visitUrl } from '~/lib/utils/url_utility';

jest.mock('~/alert');
jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

const MOCK_ENDPOINT = `${TEST_HOST}/endpoint.json`;

describe('import_projects store', () => {
  let mock;
  let store;

  const importRepoId = 1;
  const otherImportRepoId = 2;

  const createInitializedStore = (initialState = {}) => {
    createTestingPinia({ stubActions: false });
    store = useImportProjects();
    Object.assign(store, {
      endpoints: {
        reposPath: MOCK_ENDPOINT,
        importPath: MOCK_ENDPOINT,
        jobsPath: MOCK_ENDPOINT,
        cancelPath: MOCK_ENDPOINT,
      },
      ...initialState,
    });
    return store;
  };

  const storeWithRepos = (initialState = {}) =>
    createInitializedStore({
      defaultTargetNamespace: 'default',
      repositories: [
        {
          importSource: { id: importRepoId, sanitizedName: 'sanitizedName' },
          importedProject: { importStatus: STATUSES.NONE },
        },
        {
          importSource: { id: otherImportRepoId, sanitizedName: 's2' },
          importedProject: { importStatus: STATUSES.NONE },
        },
        {
          importSource: { id: 3, sanitizedName: 's3', incompatible: true },
          importedProject: { importStatus: STATUSES.NONE },
        },
      ],
      provider: 'provider',
      ...initialState,
    });

  beforeEach(() => {
    mock = new MockAdapter(axios);
  });

  afterEach(() => {
    mock.restore();
    useImportProjects().stopJobsPolling();
    useImportProjects().clearJobsEtagPoll();
  });

  describe('initial state', () => {
    beforeEach(() => {
      createInitializedStore();
    });

    it('matches the default state', () => {
      expect(store.provider).toBe('');
      expect(store.repositories).toEqual([]);
      expect(store.customImportTargets).toEqual({});
      expect(store.isLoadingRepos).toBe(false);
      expect(store.ciCdOnly).toBe(false);
      expect(store.filter).toEqual({});
      expect(store.pageInfo).toEqual({
        page: 0,
        startCursor: null,
        endCursor: null,
        hasNextPage: false,
      });
      expect(store.workspacePagingInfo).toEqual({});
    });

    it('sets initial state and endpoints', () => {
      store.setInitialState({
        provider: 'github',
        ciCdOnly: true,
        endpoints: { reposPath: MOCK_ENDPOINT },
      });

      expect(store.provider).toBe('github');
      expect(store.ciCdOnly).toBe(true);
      expect(store.endpoints).toEqual({
        reposPath: MOCK_ENDPOINT,
        jobsPath: MOCK_ENDPOINT,
        importPath: MOCK_ENDPOINT,
        cancelPath: MOCK_ENDPOINT,
      });
    });
  });

  describe('getters', () => {
    const IMPORTED_REPO = {
      importSource: {},
      importedProject: { fullPath: 'some/path', importStatus: STATUSES.FINISHED },
    };

    const IMPORTABLE_REPO = {
      importSource: { id: 'some-id', sanitizedName: 'sanitized' },
      importedProject: null,
    };

    const INCOMPATIBLE_REPO = {
      importSource: { incompatible: true },
    };

    beforeEach(() => {
      createInitializedStore();
    });

    it.each`
      importStatus           | value
      ${STATUSES.NONE}       | ${false}
      ${STATUSES.SCHEDULING} | ${true}
      ${STATUSES.SCHEDULED}  | ${true}
      ${STATUSES.STARTED}    | ${true}
      ${STATUSES.FINISHED}   | ${false}
    `(
      'isImportingAnyRepo returns $value when project with $importStatus status is available',
      ({ importStatus, value }) => {
        store.repositories = [{ importedProject: { importStatus } }];

        expect(store.isImportingAnyRepo).toBe(value);
      },
    );

    it('isImportingAnyRepo returns false when project with no defined importStatus status is available', () => {
      store.repositories = [{ importSource: {} }];

      expect(store.isImportingAnyRepo).toBe(false);
    });

    describe('hasIncompatibleRepos', () => {
      it('returns true if there are any incompatible projects', () => {
        store.repositories = [IMPORTABLE_REPO, IMPORTED_REPO, INCOMPATIBLE_REPO];

        expect(store.hasIncompatibleRepos).toBe(true);
      });

      it('returns false if there are no incompatible projects', () => {
        store.repositories = [IMPORTABLE_REPO, IMPORTED_REPO];

        expect(store.hasIncompatibleRepos).toBe(false);
      });
    });

    describe('hasImportableRepos', () => {
      it('returns true if there are any importable projects', () => {
        store.repositories = [IMPORTABLE_REPO, IMPORTED_REPO, INCOMPATIBLE_REPO];

        expect(store.hasImportableRepos).toBe(true);
      });

      it('returns false if there are no importable projects', () => {
        store.repositories = [IMPORTED_REPO, INCOMPATIBLE_REPO];

        expect(store.hasImportableRepos).toBe(false);
      });
    });

    describe('importAllCount', () => {
      it('returns count of available importable projects', () => {
        store.repositories = [IMPORTABLE_REPO, IMPORTABLE_REPO, IMPORTED_REPO, INCOMPATIBLE_REPO];

        expect(store.importAllCount).toBe(2);
      });
    });

    describe('getImportTarget', () => {
      it('returns default value if no custom target available', () => {
        store.defaultTargetNamespace = 'default';
        store.repositories = [IMPORTABLE_REPO];

        expect(store.getImportTarget(IMPORTABLE_REPO.importSource.id)).toStrictEqual({
          newName: IMPORTABLE_REPO.importSource.sanitizedName,
          targetNamespace: store.defaultTargetNamespace,
        });
      });

      it('returns custom import target if available', () => {
        const fakeTarget = { newName: 'something', targetNamespace: 'ns' };
        store.repositories = [IMPORTABLE_REPO];
        store.customImportTargets[IMPORTABLE_REPO.importSource.id] = fakeTarget;

        expect(store.getImportTarget(IMPORTABLE_REPO.importSource.id)).toStrictEqual(fakeTarget);
      });
    });
  });

  describe('setImportTarget', () => {
    const PROJECT = {
      id: 2,
      sanitizedName: 'sanitizedName',
    };

    it('stores custom target if it differs from defaults', () => {
      createInitializedStore({
        repositories: [{ importSource: PROJECT }],
      });
      const importTarget = { targetNamespace: 'ns', newName: 'name ' };

      store.setImportTarget({ repoId: PROJECT.id, importTarget });

      expect(store.customImportTargets[PROJECT.id]).toStrictEqual(importTarget);
    });

    it('removes custom target if it is equal to defaults', () => {
      const importTarget = { targetNamespace: 'ns', newName: 'name ' };
      createInitializedStore({
        defaultTargetNamespace: 'default',
        customImportTargets: { [PROJECT.id]: importTarget },
        repositories: [{ importSource: PROJECT }],
      });

      store.setImportTarget({
        repoId: PROJECT.id,
        importTarget: {
          targetNamespace: store.defaultTargetNamespace,
          newName: PROJECT.sanitizedName,
        },
      });

      expect(store.customImportTargets[PROJECT.id]).toBeUndefined();
    });
  });

  describe('fetchRepos', () => {
    const payload = {
      imported_projects: [{}],
      provider_repos: [{}],
      page_info: { start_cursor: 'start', end_cursor: 'end', has_next_page: true },
    };

    beforeEach(() => {
      createInitializedStore({ provider: 'provider' });
    });

    describe('with a successful request', () => {
      it('appends repositories and increments the page', async () => {
        const response = [{ id: 1, full_name: 'first/repo' }];
        mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, response);

        store.fetchRepos();

        expect(store.isLoadingRepos).toBe(true);

        await waitForPromises();

        expect(store.isLoadingRepos).toBe(false);
        expect(store.pageInfo.page).toBe(1);
        expect(store.repositories).toEqual(convertObjectPropsToCamelCase(response, { deep: true }));
      });

      describe('when provider is GITHUB', () => {
        beforeEach(() => {
          store.provider = PROVIDERS.GITHUB;
        });

        it('sets page cursors instead of incrementing the page', async () => {
          mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, payload);

          store.fetchRepos();
          await waitForPromises();

          expect(store.pageInfo).toMatchObject({
            page: 0,
            startCursor: 'start',
            endCursor: 'end',
            hasNextPage: true,
          });
        });
      });

      describe('when provider is BITBUCKET_SERVER', () => {
        beforeEach(() => {
          store.provider = PROVIDERS.BITBUCKET_SERVER;
        });

        it.each`
          reposLength | expectedHasNextPage
          ${0}        | ${false}
          ${12}       | ${false}
          ${20}       | ${false}
          ${25}       | ${true}
        `(
          'sets hasNextPage to $expectedHasNextPage when reposLength is $reposLength',
          async ({ reposLength, expectedHasNextPage }) => {
            mock
              .onGet(MOCK_ENDPOINT)
              .reply(HTTP_STATUS_OK, { ...payload, provider_repos: Array(reposLength).fill({}) });

            store.fetchRepos();
            await waitForPromises();

            expect(store.pageInfo.hasNextPage).toBe(expectedHasNextPage);
          },
        );
      });
    });

    it('shows generic error and stops loading on an unsuccessful request', async () => {
      mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);

      store.fetchRepos();
      await waitForPromises();

      expect(store.isLoadingRepos).toBe(false);
      expect(createAlert).toHaveBeenCalledWith({
        message: 'Requesting your provider repositories failed',
      });
    });

    it('correctly keeps current page on an unsuccessful request', async () => {
      mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);
      createInitializedStore({ provider: 'provider', pageInfo: { page: 5 } });

      store.fetchRepos();
      await waitForPromises();

      expect(store.pageInfo.page).toBe(5);
    });

    describe('with pagination params', () => {
      it('includes page in url query params', async () => {
        let requestedUrl;
        mock.onGet().reply((config) => {
          requestedUrl = config.url;
          return [HTTP_STATUS_OK, payload];
        });

        createInitializedStore({ provider: 'provider', pageInfo: { page: 2 } });

        store.fetchRepos();
        await waitForPromises();

        expect(requestedUrl).toBe(`${MOCK_ENDPOINT}?page=3`);
      });

      describe('when provider is GITHUB', () => {
        it('includes cursor in url query params', async () => {
          let requestedUrl;
          mock.onGet().reply((config) => {
            requestedUrl = config.url;
            return [HTTP_STATUS_OK, payload];
          });

          createInitializedStore({
            provider: PROVIDERS.GITHUB,
            pageInfo: { endCursor: 'endTest' },
          });

          store.fetchRepos();
          await waitForPromises();

          expect(requestedUrl).toBe(`${MOCK_ENDPOINT}?after=endTest`);
        });
      });

      describe('when provider is BITBUCKET', () => {
        it('sends workspace_paging_info and filters out workspaces without next page', async () => {
          const requestWorkspaceInfos = [
            { workspace: 'workspace-1', page_info: { next_page: 2, has_next_page: true } },
          ];
          const responseWorkspaceInfos = [
            { workspace: 'workspace-1', page_info: { next_page: 3, has_next_page: true } },
          ];

          const encodedWorkspaceInfos = btoa(JSON.stringify(requestWorkspaceInfos));
          mock
            .onGet(`${MOCK_ENDPOINT}?workspace_paging_info=${encodedWorkspaceInfos}`)
            .reply(HTTP_STATUS_OK, { ...payload, workspace_paging_info: responseWorkspaceInfos });

          createInitializedStore({
            provider: PROVIDERS.BITBUCKET,
            workspacePagingInfo: {
              'workspace-1': { nextPage: 2, hasNextPage: true },
              'workspace-2': { nextPage: 3, hasNextPage: false },
            },
          });

          store.fetchRepos();
          await waitForPromises();

          expect(store.pageInfo).toMatchObject({
            startCursor: 'start',
            endCursor: 'end',
            hasNextPage: true,
          });
          expect(store.workspacePagingInfo).toEqual({
            'workspace-1': { nextPage: 3, hasNextPage: true },
          });
        });

        it('keeps existing workspace paging info when response does not include it', async () => {
          mock.onGet().reply(HTTP_STATUS_OK, payload);

          createInitializedStore({
            provider: PROVIDERS.BITBUCKET,
            workspacePagingInfo: { 'workspace-1': { nextPage: 2, hasNextPage: true } },
          });

          store.fetchRepos();
          await waitForPromises();

          expect(store.workspacePagingInfo).toEqual({
            'workspace-1': { nextPage: 2, hasNextPage: true },
          });
        });
      });
    });

    describe('when rate limited', () => {
      it('stops loading and shows rate limited error message', async () => {
        mock
          .onGet(`${TEST_HOST}/endpoint.json?filtered_field=filter`)
          .reply(HTTP_STATUS_TOO_MANY_REQUESTS);

        createInitializedStore({ provider: 'provider', filter: { filtered_field: 'filter' } });

        store.fetchRepos();
        await waitForPromises();

        expect(store.isLoadingRepos).toBe(false);
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Provider rate limit exceeded. Try again later',
        });
      });
    });

    describe('when filtered', () => {
      it('fetches repos with filter applied', async () => {
        let requestedUrl;
        mock.onGet().reply((config) => {
          requestedUrl = config.url;
          return [HTTP_STATUS_OK, payload];
        });

        createInitializedStore({ filter: { some_filter: 'filter' } });

        store.fetchRepos();
        await waitForPromises();

        expect(requestedUrl).toBe(`${MOCK_ENDPOINT}?some_filter=filter`);
      });
    });

    describe('when reposPath already has a query string', () => {
      it('appends additional params with & instead of a second ?', async () => {
        const reposPath = `${TEST_HOST}/endpoint.json?namespace_id=42`;
        mock.onGet(`${reposPath}&some_filter=filter`).reply(HTTP_STATUS_OK, payload);

        createInitializedStore({
          endpoints: { reposPath },
          filter: { some_filter: 'filter' },
        });

        store.fetchRepos();
        await waitForPromises();

        expect(store.isLoadingRepos).toBe(false);
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    describe('when ciCdOnly is enabled', () => {
      it.each`
        description                               | expectedUrl
        ${'includes ci_cd_only parameter'}        | ${'ci_cd_only=true'}
        ${'combines ciCdOnly with other filters'} | ${'some_filter=filter&ci_cd_only=true'}
      `('$description in request', async ({ expectedUrl }) => {
        let requestedUrl;
        mock.onGet().reply((config) => {
          requestedUrl = config.url;
          return [HTTP_STATUS_OK, payload];
        });

        const initialState =
          expectedUrl === 'ci_cd_only=true'
            ? { ciCdOnly: true }
            : { filter: { some_filter: 'filter' }, ciCdOnly: true };
        createInitializedStore(initialState);

        store.fetchRepos();
        await waitForPromises();

        expect(requestedUrl).toBe(`${MOCK_ENDPOINT}?${expectedUrl}`);
      });
    });

    describe('with legacy response format', () => {
      const SOURCE_PROJECT = {
        id: 1,
        full_name: 'full/name',
        sanitized_name: 'name',
        provider_link: 'https://demo.link/full/name',
      };
      const IMPORTED_PROJECT = {
        name: 'demo',
        import_source: 'something',
        provider_link: 'https://demo.link/full/name',
        import_status: 'status',
        full_name: 'fullName',
      };

      it('adds importedProject to relevant provider repo', async () => {
        mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, {
          importedProjects: [IMPORTED_PROJECT],
          providerRepos: [SOURCE_PROJECT],
        });

        store.fetchRepos();
        await waitForPromises();

        expect(store.repositories).toHaveLength(1);
        expect(store.repositories[0].importedProject).toStrictEqual(
          convertObjectPropsToCamelCase(IMPORTED_PROJECT, { deep: true }),
        );
        expect(store.repositories[0].importSource).toStrictEqual(
          convertObjectPropsToCamelCase(SOURCE_PROJECT, { deep: true }),
        );
      });

      it('sets incompatible flag for incompatible repos', async () => {
        mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, {
          imported_projects: [],
          provider_repos: [],
          incompatible_repos: [SOURCE_PROJECT],
        });

        store.fetchRepos();
        await waitForPromises();

        expect(store.repositories[0].importSource.incompatible).toBe(true);
      });

      it('keeps the page when no projects are returned', async () => {
        createInitializedStore({ provider: 'provider', pageInfo: { page: 2 } });

        mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, {
          imported_projects: [],
          provider_repos: [],
        });

        store.fetchRepos();
        await waitForPromises();

        expect(store.pageInfo.page).toBe(2);
      });

      describe('for imported projects whose source repo no longer exists', () => {
        const ORPHANED_PROJECT = {
          id: 99,
          import_source: 'TEST/gone',
          provider_link: 'https://demo.link/TEST/gone',
          import_status: 'failed',
          full_path: '/bitbucket-server-imports/gone-12',
        };

        it('includes them in repositories list', async () => {
          mock
            .onGet(MOCK_ENDPOINT)
            .reply(HTTP_STATUS_OK, { imported_projects: [ORPHANED_PROJECT], provider_repos: [] });

          store.fetchRepos();
          await waitForPromises();

          expect(store.repositories).toHaveLength(1);
          expect(store.repositories[0].importedProject).toStrictEqual(
            convertObjectPropsToCamelCase(ORPHANED_PROJECT, { deep: true }),
          );
          expect(store.repositories[0].importSource.id).toBe(99);
          expect(store.repositories[0].importSource.fullName).toBe('TEST/gone');
        });

        it('handles fullPath being null', async () => {
          mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, {
            imported_projects: [{ ...ORPHANED_PROJECT, full_path: null }],
            provider_repos: [],
          });

          store.fetchRepos();
          await waitForPromises();

          expect(store.repositories).toHaveLength(1);
          expect(store.repositories[0].importSource.target).toBe('');
        });

        it('handles providerLink being null', async () => {
          mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, {
            imported_projects: [{ ...ORPHANED_PROJECT, provider_link: null }],
            provider_repos: [],
          });

          store.fetchRepos();
          await waitForPromises();

          expect(store.repositories).toHaveLength(1);
          expect(store.repositories[0].importSource.providerLink).toBeNull();
        });

        it('does not duplicate orphaned projects across paginated page loads', async () => {
          mock.onGet(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, {
            imported_projects: [ORPHANED_PROJECT],
            provider_repos: [SOURCE_PROJECT],
          });

          store.fetchRepos();
          await waitForPromises();
          expect(store.repositories).toHaveLength(2);
          expect(store.repositories.filter((r) => r.importSource.id === 99)).toHaveLength(1);

          const PAGE_2_SOURCE = {
            id: 2,
            full_name: 'another/repo',
            sanitized_name: 'repo',
            provider_link: 'https://demo.link/another/repo',
          };
          // the second request is paginated, so it is sent with a page query param
          mock.onGet().reply(HTTP_STATUS_OK, {
            imported_projects: [ORPHANED_PROJECT],
            provider_repos: [PAGE_2_SOURCE],
          });

          store.fetchRepos();
          await waitForPromises();

          expect(store.repositories.filter((r) => r.importSource.id === 99)).toHaveLength(1);
          expect(store.repositories).toHaveLength(3);
        });
      });
    });
  });

  describe('fetchImport', () => {
    const importedProject = { name: 'imported/project' };
    const defaultImportTarget = { newName: 'sanitizedName', targetNamespace: 'default' };

    beforeEach(() => {
      storeWithRepos();
    });

    it('sets the target to scheduling before the request resolves', async () => {
      let resolveRequest;
      mock.onPost(MOCK_ENDPOINT).reply(
        () =>
          new Promise((resolve) => {
            resolveRequest = resolve;
          }),
      );

      store.fetchImport({ repoId: importRepoId, optionalStages: {} });
      await waitForPromises();

      expect(store.repositories[0].importedProject).toStrictEqual({
        importStatus: STATUSES.SCHEDULING,
        fullPath: `/${defaultImportTarget.targetNamespace}/${defaultImportTarget.newName}`,
      });

      resolveRequest([HTTP_STATUS_OK, importedProject]);
      await waitForPromises();
    });

    it('stores the imported project on a successful request', async () => {
      mock.onPost(MOCK_ENDPOINT).reply(HTTP_STATUS_OK, importedProject);

      await store.fetchImport({ repoId: importRepoId, optionalStages: {} });

      expect(store.repositories[0].importedProject).toStrictEqual(
        convertObjectPropsToCamelCase(importedProject, { deep: true }),
      );
      expect(createAlert).not.toHaveBeenCalled();
    });

    it('shows generic error message and sets failed status on an unsuccessful request', async () => {
      mock.onPost(MOCK_ENDPOINT).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);

      await store.fetchImport({ repoId: importRepoId, optionalStages: {} });

      expect(store.repositories[0].importedProject.importStatus).toBe(STATUSES.FAILED);
      expect(createAlert).toHaveBeenCalledWith({
        message: 'Importing the project failed',
      });
    });

    it('shows detailed error message on an unsuccessful request with errors field in response', async () => {
      const ERROR_MESSAGE = 'dummy';
      mock
        .onPost(MOCK_ENDPOINT)
        .reply(HTTP_STATUS_INTERNAL_SERVER_ERROR, { errors: ERROR_MESSAGE });

      await store.fetchImport({ repoId: importRepoId, optionalStages: {} });

      expect(store.repositories[0].importedProject.importStatus).toBe(STATUSES.FAILED);
      expect(createAlert).toHaveBeenCalledWith({
        message: `Importing the project failed: ${ERROR_MESSAGE}`,
      });
    });

    it('redirects when the error response includes a redirect and does not mark the import as failed', async () => {
      const redirect = '/import/bitbucket/authorize?id=1';
      mock.onPost(MOCK_ENDPOINT).reply(HTTP_STATUS_NOT_FOUND, { error: { redirect } });

      await store.fetchImport({ repoId: importRepoId, optionalStages: {} });

      expect(visitUrl).toHaveBeenCalledWith(redirect);
      expect(createAlert).not.toHaveBeenCalled();
      expect(store.repositories[0].importedProject.importStatus).toBe(STATUSES.SCHEDULING);
    });
  });

  describe('fetchJobs', () => {
    beforeEach(() => {
      storeWithRepos();
    });

    it('updates imported projects with a successful request', async () => {
      store.repositories[0].importedProject = { id: 1, importStatus: STATUSES.NONE };
      mock
        .onGet(MOCK_ENDPOINT)
        .reply(HTTP_STATUS_OK, [
          { id: 1, import_status: STATUSES.FINISHED, stats: { fetched: 10 } },
        ]);

      store.fetchJobs();
      await waitForPromises();

      expect(store.repositories[0].importedProject).toStrictEqual({
        id: 1,
        importStatus: STATUSES.FINISHED,
        stats: { fetched: 10 },
      });
    });

    describe('when filtered', () => {
      it('fetches realtime changes with filter applied', async () => {
        let requestedUrl;
        mock.onGet().reply((config) => {
          requestedUrl = config.url;
          return [HTTP_STATUS_OK, []];
        });

        store.filter = { some_filter: 'filter' };

        store.fetchJobs();
        await waitForPromises();

        expect(requestedUrl).toBe(`${MOCK_ENDPOINT}?some_filter=filter`);
      });
    });
  });

  describe('importAll', () => {
    it('imports all importable repositories', async () => {
      storeWithRepos();
      jest.spyOn(store, 'fetchImport').mockImplementation(() => {});

      const OPTIONAL_STAGES = { stage1: true, stage2: false };
      await store.importAll({ optionalStages: OPTIONAL_STAGES });

      expect(store.fetchImport).toHaveBeenCalledTimes(2);
      expect(store.fetchImport).toHaveBeenNthCalledWith(1, {
        repoId: importRepoId,
        optionalStages: OPTIONAL_STAGES,
      });
      expect(store.fetchImport).toHaveBeenNthCalledWith(2, {
        repoId: otherImportRepoId,
        optionalStages: OPTIONAL_STAGES,
      });
    });
  });

  describe('setFilter', () => {
    it('merges filter updates, resets repositories and pagination, and fetches repos', async () => {
      storeWithRepos({
        filter: { someField: 'some-value' },
        pageInfo: {
          page: 1,
          startCursor: 'Y3Vyc30yOjI2',
          endCursor: 'Y3Vyc29yOjI1',
          hasNextPage: false,
        },
        workspacePagingInfo: { 'workspace-1': { nextPage: 2, hasNextPage: true } },
      });
      jest.spyOn(store, 'fetchRepos').mockImplementation(() => {});

      await store.setFilter({ anotherField: 'another-value' });

      expect(store.filter).toStrictEqual({
        someField: 'some-value',
        anotherField: 'another-value',
      });
      expect(store.repositories).toEqual([]);
      expect(store.pageInfo).toEqual({
        page: 0,
        startCursor: null,
        endCursor: null,
        hasNextPage: true,
      });
      expect(store.workspacePagingInfo).toEqual({});
      expect(store.fetchRepos).toHaveBeenCalledTimes(1);
    });
  });

  describe('cancelImport', () => {
    beforeEach(() => {
      storeWithRepos();
    });

    it('sets status to canceled on success', async () => {
      mock.onPost(MOCK_ENDPOINT).reply(HTTP_STATUS_OK);

      await store.cancelImport({ repoId: importRepoId });

      expect(store.repositories[0].importedProject.importStatus).toBe(STATUSES.CANCELED);
    });

    it('shows generic error message on an unsuccessful request', async () => {
      mock.onPost(MOCK_ENDPOINT).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);

      await store.cancelImport({ repoId: importRepoId });

      expect(createAlert).toHaveBeenCalledWith({
        message: 'Cancelling project import failed',
      });
    });

    it('shows detailed error message on an unsuccessful request with errors field in response', async () => {
      const ERROR_MESSAGE = 'dummy';
      mock
        .onPost(MOCK_ENDPOINT)
        .reply(HTTP_STATUS_INTERNAL_SERVER_ERROR, { errors: ERROR_MESSAGE });

      await store.cancelImport({ repoId: importRepoId });

      expect(createAlert).toHaveBeenCalledWith({
        message: `Cancelling project import failed: ${ERROR_MESSAGE}`,
      });
    });
  });
});
