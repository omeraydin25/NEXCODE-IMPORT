import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import gql from 'graphql-tag';
import { RouterLinkStub } from '@vue/test-utils';
import {
  GlAlert,
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlKeysetPagination,
  GlSkeletonLoader,
  GlTab,
  GlTabs,
} from '@gitlab/ui';
import mavenVersionFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version.query.graphql.json';
import npmVersionFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version.npm.query.graphql.json';
import goVersionFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version.go.query.graphql.json';
import mavenFilesFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version_files.query.graphql.json';
import npmFilesFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version_files.npm.query.graphql.json';
import { createAlert } from '~/alert';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import { observable, resetObservable } from '~/lib/utils/observable';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import { typePolicies as artifactRegistryTypePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import waitForPromises from 'helpers/wait_for_promises';
import BaseLayout from '~/vue_shared/components/base_layout.vue';
import DetailLayout from '~/vue_shared/components/detail_layout.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import NotFound from 'ee/packages_and_registries/artifact_registry/components/not_found.vue';
import FormatLogo from 'ee/packages_and_registries/artifact_registry/repositories/components/format_logo.vue';
import TagBadges from 'ee/packages_and_registries/artifact_registry/repositories/components/tag_badges.vue';
import VersionSidebar from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/version_sidebar.vue';
import VersionDetail from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/version_detail.vue';
import VersionOverview from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/version_overview.vue';
import getRepositoryPermissionsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_permissions.query.graphql';
import getVersionQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_version.query.graphql';
import getArtifactQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_artifact.query.graphql';
import getVersionFilesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_version_files.query.graphql';
import deleteVersionMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/delete_version.mutation.graphql';
import DeleteConfirmationModal from 'ee/packages_and_registries/artifact_registry/repositories/components/delete_confirmation_modal.vue';
import FilesEmptyState from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/files_empty_state.vue';
import FilesSection from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/files_section.vue';
import FilesTable from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/files_table.vue';
import {
  CLIENT_BASE_URL,
  FIRST_PAGE_END_CURSOR,
  SECOND_PAGE_START_CURSOR,
  ORGANIZATION_GID,
  SLUG,
  mockRepositoryResponse,
  mockDeleteVersionResponse,
  mockDeniedRepositoryPermissions,
  mockRepositoryPermissions,
} from '../../../mock_data';

jest.mock('~/alert');

Vue.use(VueApollo);

const VERSION_FIXTURE = {
  GO: goVersionFixture,
  MAVEN: mavenVersionFixture,
  NPM: npmVersionFixture,
};
const FILES_FIXTURE = { GO: mavenFilesFixture, MAVEN: mavenFilesFixture, NPM: npmFilesFixture };

const fixtureRepository = (fixture) => fixture.data.organization.artifactRegistryRepository;

const MAVEN_FILES = fixtureRepository(mavenFilesFixture).version.files;

const MAVEN_VERSION = fixtureRepository(mavenVersionFixture).version;

const versionRepository = ({ format = 'MAVEN', ...overrides } = {}) => ({
  ...fixtureRepository(VERSION_FIXTURE[format]),
  ...overrides,
});

const filePage = ({ nodes = MAVEN_FILES.nodes, ...pageInfo } = {}) => ({
  ...MAVEN_FILES,
  nodes,
  pageInfo: { ...MAVEN_FILES.pageInfo, ...pageInfo },
});

const filesRepository = ({ format = 'MAVEN', files, ...overrides } = {}) => {
  const repository = fixtureRepository(FILES_FIXTURE[format]);

  return {
    ...repository,
    version: files ? { ...repository.version, files } : repository.version,
    ...overrides,
  };
};

const routeParams = (format) => {
  const { name, package: artifact, version } = fixtureRepository(VERSION_FIXTURE[format]);

  return { id: name, artifactId: artifact.id, versionId: version.id };
};

const versionPath = (format) => {
  const { id, artifactId, versionId } = routeParams(format);

  return `/${id}/${artifactId}/versions/${versionId}`;
};

const VERSION_PATH = versionPath('MAVEN');

const successHandler = (repository = versionRepository()) =>
  jest.fn().mockResolvedValue(mockRepositoryResponse(repository));

const filesHandler = (repository = filesRepository()) =>
  jest.fn().mockResolvedValue(mockRepositoryResponse(repository));

const permissionsResponse = (userPermissions) => {
  const { __typename, id, name } = fixtureRepository(mavenVersionFixture);

  return mockRepositoryResponse({ __typename, id, name, userPermissions });
};

const permissionsHandler = (userPermissions = mockRepositoryPermissions()) =>
  jest.fn().mockResolvedValue(permissionsResponse(userPermissions));

const parentResponse = (overrides = {}) =>
  mockRepositoryResponse(
    versionRepository({ image: null, userPermissions: mockRepositoryPermissions(), ...overrides }),
  );

const ROUTE_STATE_KEY = 'artifact_registry_version_detail_spec_route';

describe('ArtifactRegistryVersionDetail', () => {
  let wrapper;
  let mockApollo;
  let route;

  const updateArtifactName = jest.fn();
  const updateVersionName = jest.fn();

  const push = jest.fn();
  const mockToast = { show: jest.fn() };

  const createComponent = ({
    format = 'MAVEN',
    handler = successHandler(versionRepository({ format })),
    files = filesHandler(filesRepository({ format })),
    deleteHandler = jest.fn().mockResolvedValue(mockDeleteVersionResponse()),
    parentHandler = jest.fn().mockResolvedValue(parentResponse()),
    permissions = permissionsHandler(),
    query = {},
    mountFn = shallowMountExtended,
    apolloProvider,
    provide = {},
  } = {}) => {
    mockApollo =
      apolloProvider ??
      createMockApollo(
        [
          [getVersionQuery, handler],
          [getArtifactQuery, parentHandler],
          [getVersionFilesQuery, files],
          [getRepositoryPermissionsQuery, permissions],
          [deleteVersionMutation, deleteHandler],
        ],
        {},
        {
          typePolicies: { ...globalTypePolicies, ...artifactRegistryTypePolicies },
        },
      );

    resetObservable(ROUTE_STATE_KEY);
    route = observable(ROUTE_STATE_KEY, {
      path: versionPath(format),
      params: routeParams(format),
      query,
    });

    wrapper = mountFn(VersionDetail, {
      apolloProvider: mockApollo,
      provide: {
        breadCrumbState: { updateArtifactName, updateVersionName },
        organizationGid: ORGANIZATION_GID,
        slug: SLUG,
        clientBaseUrl: CLIENT_BASE_URL,
        ...provide,
      },
      mocks: {
        $route: route,
        $router: { push, currentRoute: route },
        $toast: mockToast,
      },
      stubs: { BaseLayout, DetailLayout, PageHeading, RouterLink: RouterLinkStub },
    });
  };

  const findSkeleton = () => wrapper.findComponent(GlSkeletonLoader);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findNotFound = () => wrapper.findComponent(NotFound);
  const findFormatLogo = () => wrapper.findComponent(FormatLogo);
  const findHeading = () => wrapper.findByTestId('page-heading');
  const findVersionName = () => wrapper.findByTestId('version-name');
  const findArtifactName = () => wrapper.findByTestId('artifact-name');
  const findFormatName = () => wrapper.findByTestId('version-format-name');
  const findAnnouncement = () => wrapper.findByTestId('version-announcement');
  const findSidebar = () => wrapper.findComponent(VersionSidebar);
  const findSidebarLandmark = () => wrapper.findByRole('complementary', { name: 'Sidebar' });

  afterEach(() => {
    mockApollo = null;
  });

  describe('the query it issues', () => {
    it('names the repository, the artifact, and the version the route addresses', async () => {
      const handler = successHandler();
      createComponent({ handler });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith({
        organizationId: ORGANIZATION_GID,
        name: 'maven-releases',
        artifactId: 'e5f6a7b8-0000-0000-0000-000000000000',
        versionId: 'b8c9d0e1-0000-0000-0000-000000000000',
      });
    });

    it('issues the version read once and no files read when it lands on Overview', async () => {
      const handler = successHandler();
      const files = filesHandler();
      createComponent({ handler, files });
      await waitForPromises();

      expect(handler).toHaveBeenCalledTimes(1);
      expect(files).not.toHaveBeenCalled();
    });
  });

  describe('while the read is in flight', () => {
    beforeEach(() => createComponent({ handler: jest.fn(() => new Promise(() => {})) }));

    it('renders a loading affordance', () => {
      expect(findSkeleton().exists()).toBe(true);
    });

    it('renders no sidebar while loading', () => {
      expect(findSidebar().exists()).toBe(false);
    });

    it('renders neither the header nor an outcome state', () => {
      expect(findHeading().exists()).toBe(false);
      expect(findVersionName().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
      expect(findNotFound().exists()).toBe(false);
    });

    it('announces that the read is in flight', () => {
      expect(findAnnouncement().text()).toBe('Loading version details.');
    });
  });

  describe('when the version loads', () => {
    it.each`
      format     | formatName | versionNumber | artifactName
      ${'GO'}    | ${'Go'}    | ${'v1.2.0'}   | ${'gitlab.example.com/group/module'}
      ${'MAVEN'} | ${'Maven'} | ${'3.2.1'}    | ${'com.example.tools:payment-core'}
      ${'NPM'}   | ${'npm'}   | ${'3.2.1'}    | ${'@acme/ui-components'}
    `(
      'names the $format version, its format, and its artifact in the heading',
      async ({ format, formatName, versionNumber, artifactName }) => {
        createComponent({ format });
        await waitForPromises();

        expect(findVersionName().text()).toBe(versionNumber);
        expect(findFormatLogo().props('format')).toBe(format);
        expect(findFormatName().text()).toBe(formatName);
        expect(findArtifactName().text()).toBe(artifactName);
      },
    );
  });

  describe('when a Go version loads', () => {
    it('shows only the Overview tab and never queries files, even with ?tab=files', async () => {
      const files = filesHandler();
      createComponent({ format: 'GO', files, query: { tab: 'files' } });
      await waitForPromises();

      const tabs = wrapper.findAllComponents(GlTab).wrappers;

      expect(tabs).toHaveLength(1);
      expect(tabs[0].attributes('title')).toBe('Overview');
      expect(files).not.toHaveBeenCalled();
    });
  });

  describe('the dist-tag badges', () => {
    const findTagBadges = () => wrapper.findComponent(TagBadges);

    it('hands the npm version dist-tags to the badges in the order served', async () => {
      createComponent({ format: 'NPM' });
      await waitForPromises();

      expect(findTagBadges().props('tags')).toEqual(['latest', 'next']);
    });

    it('renders the badges after the version name in the heading row', async () => {
      createComponent({ format: 'NPM', mountFn: mountExtended });
      await waitForPromises();

      const order = wrapper
        .findAll('[data-testid="version-name"], [data-testid="tag-badge"]')
        .wrappers.map((node) => node.text());

      expect(order).toEqual(['3.2.1', 'latest', 'next']);
    });

    it.each`
      case                 | format     | distTags
      ${'a Maven version'} | ${'MAVEN'} | ${[]}
      ${'a null list'}     | ${'NPM'}   | ${null}
    `('hands an empty list for $case', async ({ format, distTags }) => {
      const version = { ...fixtureRepository(VERSION_FIXTURE[format]).version, distTags };

      createComponent({ format, handler: successHandler(versionRepository({ format, version })) });
      await waitForPromises();

      expect(findTagBadges().props('tags')).toEqual([]);
    });
  });

  describe('when the Maven version loads', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders no loading, error, or not-found affordance', () => {
      expect(findSkeleton().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
      expect(findNotFound().exists()).toBe(false);
    });

    it('announces the active tab, the version, and the artifact it belongs to', () => {
      expect(findAnnouncement().text()).toBe(
        'Overview tab for version 3.2.1 of com.example.tools:payment-core.',
      );
    });

    it('publishes both the artifact name and the version into the breadcrumb slots', () => {
      expect(updateArtifactName).toHaveBeenCalledWith('com.example.tools:payment-core');
      expect(updateVersionName).toHaveBeenCalledWith('3.2.1');
    });

    it('renders the sidebar inside the layout sidebar landmark', () => {
      expect(findSidebarLandmark().element.contains(findSidebar().element)).toBe(true);
    });

    it('passes the resolved version to the sidebar', () => {
      expect(findSidebar().props('version')).toEqual(versionRepository().version);
    });

    it('passes the repository the version belongs to', () => {
      expect(findSidebar().props('repository')).toMatchObject({
        name: 'maven-releases',
        kind: 'HOSTED',
      });
    });
  });

  describe('when a refetch fails after the version loaded', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest
          .fn()
          .mockResolvedValueOnce(mockRepositoryResponse(versionRepository()))
          .mockRejectedValue(new Error('Unavailable')),
      });
      await waitForPromises();

      wrapper.vm.$apollo.queries.repository.refetch().catch(() => {});
      await waitForPromises();
    });

    it('renders the alert without the stale header, sidebar, or actions', () => {
      expect(findAlert().exists()).toBe(true);
      expect(findHeading().exists()).toBe(false);
      expect(findSidebar().exists()).toBe(false);
      expect(wrapper.findComponent(GlDisclosureDropdown).exists()).toBe(false);
    });
  });

  describe('when the read fails', () => {
    beforeEach(async () => {
      createComponent({ handler: jest.fn().mockRejectedValue(new Error('Unavailable')) });
      await waitForPromises();
    });

    it('renders a service-unavailable alert that cannot be dismissed', () => {
      expect(findAlert().text()).toBe('The Artifact Central service is unavailable.');
      expect(findAlert().props('dismissible')).toBe(false);
    });

    it('renders no header and no not-found state', () => {
      expect(findHeading().exists()).toBe(false);
      expect(findVersionName().exists()).toBe(false);
      expect(findNotFound().exists()).toBe(false);
    });

    it('leaves the live region silent, because the alert announces the failure itself', () => {
      expect(findAlert().props('variant')).toBe('danger');
      expect(findAnnouncement().text()).toBe('');
    });

    it('renders no sidebar, because there is no version to describe', () => {
      expect(findSidebar().exists()).toBe(false);
    });
  });

  describe.each`
    outcome                              | repository
    ${'the repository does not resolve'} | ${null}
    ${'the version does not resolve'}    | ${versionRepository({ version: null })}
  `('when $outcome', ({ repository }) => {
    beforeEach(async () => {
      createComponent({ handler: successHandler(repository) });
      await waitForPromises();
    });

    it('renders the not-found state', () => {
      expect(findNotFound().exists()).toBe(true);
    });

    it('renders no header and no alert', () => {
      expect(findHeading().exists()).toBe(false);
      expect(findVersionName().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });

    it('announces the not-found outcome', () => {
      expect(findAnnouncement().text()).toBe('Page not found');
    });

    it('renders no sidebar, because there is no version to describe', () => {
      expect(findSidebar().exists()).toBe(false);
    });

    describe('with the Files tab selected and a files read that comes back empty', () => {
      beforeEach(async () => {
        createComponent({
          handler: successHandler(repository),
          files: filesHandler(filesRepository({ files: filePage({ nodes: [] }) })),
          query: { tab: 'files' },
        });
        await waitForPromises();
      });

      it('announces the not-found outcome, rather than an empty Files tab', () => {
        expect(findAnnouncement().text()).toBe('Page not found');
      });
    });
  });

  describe('the tab set', () => {
    const findTabs = () => wrapper.findComponent(GlTabs);
    const findTabTitles = () =>
      wrapper.findAllComponents(GlTab).wrappers.map((tab) => tab.attributes('title'));

    const createWithFormat = async (format, query = {}) => {
      createComponent({ format, query });
      await waitForPromises();
    };

    it('renders the Maven tabs', async () => {
      await createWithFormat('MAVEN');

      expect(findTabTitles()).toEqual(['Overview', 'Files']);
    });

    it('renders the npm tabs', async () => {
      await createWithFormat('NPM');

      expect(findTabTitles()).toEqual(['Overview', 'File']);
    });

    it('renders no tabs until the version resolves', async () => {
      createComponent({ handler: jest.fn(() => new Promise(() => {})) });
      await waitForPromises();

      expect(findTabs().exists()).toBe(false);
    });

    describe('the tab the route selects', () => {
      it.each`
        query                  | index | outcome
        ${{}}                  | ${0}  | ${'an absent value lands on Overview'}
        ${{ tab: 'overview' }} | ${0}  | ${'overview selects Overview'}
        ${{ tab: 'files' }}    | ${1}  | ${'files selects Files'}
        ${{ tab: 'nonsense' }} | ${0}  | ${'an unrecognized value lands on Overview'}
      `('$outcome', async ({ query, index }) => {
        await createWithFormat('MAVEN', query);

        expect(findTabs().props('value')).toBe(index);
      });

      it('selects the npm files tab, which the format names in the singular', async () => {
        await createWithFormat('NPM', { tab: 'files' });

        expect(findTabs().props('value')).toBe(1);
      });
    });

    describe('the Files tab', () => {
      const findFilesSection = () => wrapper.findComponent(FilesSection);
      const findFilesCount = () => wrapper.findByTestId('tab-counter-badge');
      const findCountSrText = () => findFilesCount().element.nextElementSibling;
      const findFileNames = () =>
        findFilesSection()
          .props('files')
          .map(({ fileName }) => fileName);

      it('issues no files read while Overview is the tab on screen', async () => {
        const files = filesHandler();
        createComponent({ files, mountFn: mountExtended });
        await waitForPromises();

        expect(files).not.toHaveBeenCalled();
        expect(findFilesSection().exists()).toBe(false);
      });

      it('issues the version read and the files read once each when it lands on the tab', async () => {
        const handler = successHandler();
        const files = filesHandler();
        createComponent({ handler, files, query: { tab: 'files' } });
        await waitForPromises();

        expect(handler).toHaveBeenCalledTimes(1);
        expect(files).toHaveBeenCalledTimes(1);
      });

      it('reads the files the version holds once the tab is on screen', async () => {
        const files = filesHandler();
        createComponent({ files, query: { tab: 'files' } });
        await waitForPromises();

        expect(files).toHaveBeenCalledWith({
          organizationId: ORGANIZATION_GID,
          name: 'maven-releases',
          artifactId: 'e5f6a7b8-0000-0000-0000-000000000000',
          versionId: 'b8c9d0e1-0000-0000-0000-000000000000',
          first: 20,
        });
        expect(findFileNames()).toEqual(MAVEN_FILES.nodes.map(({ fileName }) => fileName));
      });

      it('renders the one file an npm version holds', async () => {
        createComponent({ format: 'NPM', query: { tab: 'files' } });
        await waitForPromises();

        expect(findFileNames()).toEqual(
          fixtureRepository(npmFilesFixture).version.files.nodes.map(({ fileName }) => fileName),
        );
      });

      it('carries the statistics count on the Maven tab, naming the unit beside it', async () => {
        createComponent({ mountFn: mountExtended });
        await waitForPromises();

        expect(findFilesCount().text()).toBe('2');
        expect(findFilesCount().attributes('aria-hidden')).toBe('true');
        expect(findCountSrText()).toHaveClass('gl-sr-only');
        expect(findCountSrText().textContent).toBe('2 files');
      });

      it('carries no count on the npm tab', async () => {
        createComponent({ format: 'NPM', mountFn: mountExtended });
        await waitForPromises();

        expect(findFilesCount().exists()).toBe(false);
      });

      const statisticsHandler = (filesCount) =>
        successHandler(
          versionRepository({
            version: { ...MAVEN_VERSION, statistics: { ...MAVEN_VERSION.statistics, filesCount } },
          }),
        );

      describe('when the statistics resolve without a count', () => {
        beforeEach(async () => {
          createComponent({ handler: statisticsHandler(null), mountFn: mountExtended });
          await waitForPromises();
        });

        it('carries no count on the Maven tab', () => {
          expect(findFilesCount().exists()).toBe(false);
        });
      });

      it('carries a zero as a zero, rather than dropping the badge', async () => {
        createComponent({ handler: statisticsHandler('0'), mountFn: mountExtended });
        await waitForPromises();

        expect(findFilesCount().text()).toBe('0');
        expect(findCountSrText().textContent).toBe('0 files');
      });

      it('carries no count when the statistics answer something that is not a number', async () => {
        createComponent({ handler: statisticsHandler('many'), mountFn: mountExtended });
        await waitForPromises();

        const filesTab = wrapper.findAllComponents(GlTab).at(1);

        expect(filesTab.props('tabCount')).toBe(null);
        expect(findFilesCount().exists()).toBe(false);
      });

      describe('paging', () => {
        const findPager = () => wrapper.findComponent(GlKeysetPagination);

        const pagedFiles = (pageInfo) =>
          filesHandler(filesRepository({ files: filePage(pageInfo) }));

        const onFirstPage = () =>
          createComponent({
            files: pagedFiles({ hasNextPage: true, endCursor: FIRST_PAGE_END_CURSOR }),
            query: { tab: 'files' },
          });

        it('hands the pager the connection’s own page info', async () => {
          onFirstPage();
          await waitForPromises();

          expect(findPager().props()).toMatchObject({
            hasNextPage: true,
            hasPreviousPage: false,
            endCursor: FIRST_PAGE_END_CURSOR,
          });
        });

        it('reads the first page with no cursor at all', async () => {
          const files = pagedFiles({ hasNextPage: true, endCursor: FIRST_PAGE_END_CURSOR });
          createComponent({ files, query: { tab: 'files' } });
          await waitForPromises();

          expect(files).toHaveBeenCalledWith({
            organizationId: ORGANIZATION_GID,
            name: 'maven-releases',
            artifactId: 'e5f6a7b8-0000-0000-0000-000000000000',
            versionId: 'b8c9d0e1-0000-0000-0000-000000000000',
            first: 20,
          });
        });

        it('carries the forward cursor into the route, so a page survives a reload', async () => {
          onFirstPage();
          await waitForPromises();

          findPager().vm.$emit('next', FIRST_PAGE_END_CURSOR);

          expect(push).toHaveBeenCalledWith({
            path: VERSION_PATH,
            query: { tab: 'files', after: FIRST_PAGE_END_CURSOR },
          });
        });

        it('replaces the forward cursor with the backward one, never carrying both', async () => {
          createComponent({
            files: pagedFiles({ hasPreviousPage: true, startCursor: SECOND_PAGE_START_CURSOR }),
            query: { tab: 'files', after: FIRST_PAGE_END_CURSOR },
          });
          await waitForPromises();

          findPager().vm.$emit('prev', SECOND_PAGE_START_CURSOR);

          expect(push).toHaveBeenCalledWith({
            path: VERSION_PATH,
            query: { tab: 'files', before: SECOND_PAGE_START_CURSOR },
          });
        });

        it('asks for a forward page when the route names a forward cursor', async () => {
          const files = pagedFiles({ hasPreviousPage: true });
          createComponent({ files, query: { tab: 'files', after: FIRST_PAGE_END_CURSOR } });
          await waitForPromises();

          expect(files).toHaveBeenCalledWith(
            expect.objectContaining({ first: 20, after: FIRST_PAGE_END_CURSOR, last: undefined }),
          );
        });

        it('asks for a backward page, dropping first, when the route names a backward cursor', async () => {
          const files = pagedFiles({ hasNextPage: true });
          createComponent({ files, query: { tab: 'files', before: SECOND_PAGE_START_CURSOR } });
          await waitForPromises();

          expect(files).toHaveBeenCalledWith(
            expect.objectContaining({
              first: undefined,
              last: 20,
              before: SECOND_PAGE_START_CURSOR,
            }),
          );
        });

        it('offers previous and next alone, since the list carries no total', async () => {
          createComponent({
            files: pagedFiles({ hasNextPage: true, endCursor: FIRST_PAGE_END_CURSOR }),
            query: { tab: 'files' },
            mountFn: mountExtended,
          });
          await waitForPromises();

          expect(
            findPager()
              .findAll('button')
              .wrappers.map((b) => b.text()),
          ).toEqual(['Previous', 'Next']);
        });

        it('announces the read in flight, rather than leaving the page silent', async () => {
          createComponent({
            files: jest.fn(() => new Promise(() => {})),
            query: { tab: 'files' },
          });
          await waitForPromises();

          expect(findAnnouncement().text()).toBe('Loading files.');
        });
      });

      describe('a version that stores no files', () => {
        const emptyFiles = () =>
          createComponent({
            files: filesHandler(filesRepository({ files: filePage({ nodes: [] }) })),
            query: { tab: 'files' },
            mountFn: mountExtended,
          });

        it('hands the section the version string, so the empty state can name it', async () => {
          emptyFiles();
          await waitForPromises();

          expect(findFilesSection().props('versionString')).toBe('3.2.1');
        });

        it('renders the empty state in place of the table', async () => {
          emptyFiles();
          await waitForPromises();

          expect(wrapper.findComponent(FilesEmptyState).exists()).toBe(true);
          expect(wrapper.findComponent(FilesTable).exists()).toBe(false);
        });

        it('keeps the header and the whole tab set rendered around it', async () => {
          emptyFiles();
          await waitForPromises();

          expect(findVersionName().text()).toBe('3.2.1');
          expect(findArtifactName().text()).toBe('com.example.tools:payment-core');
          expect(wrapper.findAllComponents(GlTab)).toHaveLength(2);
        });

        it('announces the empty result rather than leaving it a visual change', async () => {
          emptyFiles();
          await waitForPromises();

          expect(findAnnouncement().text()).toBe('Version 3.2.1 stores no files');
        });

        it('says nothing about files while Overview is the tab on screen', async () => {
          createComponent({
            files: filesHandler(filesRepository({ files: filePage({ nodes: [] }) })),
            mountFn: mountExtended,
          });
          await waitForPromises();

          expect(findAnnouncement().text()).toBe(
            'Overview tab for version 3.2.1 of com.example.tools:payment-core.',
          );
        });
      });

      it('hands the section a loading state while the files read is in flight', async () => {
        createComponent({
          files: jest.fn(() => new Promise(() => {})),
          query: { tab: 'files' },
        });
        await waitForPromises();

        expect(findFilesSection().props('loading')).toBe(true);
      });

      describe('when the files read resolves the version to null', () => {
        beforeEach(async () => {
          createComponent({
            files: filesHandler(filesRepository({ version: null })),
            query: { tab: 'files' },
            mountFn: mountExtended,
          });
          await waitForPromises();
        });

        it('marks the section errored, since the version went away between the two reads', () => {
          expect(findFilesSection().props('hasError')).toBe(true);
          expect(wrapper.findComponent(FilesEmptyState).exists()).toBe(false);
        });

        it('leaves the live region silent rather than stating a cause it cannot know', () => {
          expect(findAnnouncement().text()).toBe('');
        });
      });

      it('keeps the header when the files read fails, and marks the section errored', async () => {
        createComponent({
          files: jest.fn().mockRejectedValue(new Error('Unavailable')),
          query: { tab: 'files' },
        });
        await waitForPromises();

        expect(findFilesSection().props('hasError')).toBe(true);
        expect(findVersionName().text()).toBe('3.2.1');
        expect(findAlert().exists()).toBe(false);
      });

      it('leaves the failed tab to its own alert rather than announcing it loaded', async () => {
        createComponent({
          files: jest.fn().mockRejectedValue(new Error('Unavailable')),
          query: { tab: 'files' },
        });
        await waitForPromises();

        expect(findAnnouncement().text()).toBe('');
      });
    });

    describe('selecting a tab', () => {
      it('writes the tab into the query without touching the path', async () => {
        await createWithFormat('MAVEN');

        findTabs().vm.$emit('input', 1);

        expect(push).toHaveBeenCalledWith({ path: VERSION_PATH, query: { tab: 'files' } });
      });

      it('keeps the rest of the query, so another page-level selection survives', async () => {
        await createWithFormat('MAVEN', { some_other: 'value' });

        findTabs().vm.$emit('input', 1);

        expect(push).toHaveBeenCalledWith({
          path: VERSION_PATH,
          query: { some_other: 'value', tab: 'files' },
        });
      });

      it('pushes nothing when the tab selected is the one already active', async () => {
        await createWithFormat('MAVEN', { tab: 'files' });

        findTabs().vm.$emit('input', 1);

        expect(push).not.toHaveBeenCalled();
      });

      it('announces the Files tab when the route selects it', async () => {
        await createWithFormat('MAVEN', { tab: 'files' });

        expect(findAnnouncement().text()).toBe(
          'Files tab for version 3.2.1 of com.example.tools:payment-core.',
        );
      });
    });
  });

  describe('when the package does not resolve beside a resolved version', () => {
    beforeEach(async () => {
      createComponent({ handler: successHandler(versionRepository({ package: null })) });
      await waitForPromises();
    });

    it('still renders the version, because the page is the version rather than its parent', () => {
      expect(findVersionName().text()).toBe('3.2.1');
      expect(findNotFound().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });

    it('renders no artifact name rather than an empty one', () => {
      expect(findArtifactName().exists()).toBe(false);
    });

    it('still renders the sidebar, which describes the version rather than the package', () => {
      expect(findSidebar().exists()).toBe(true);
    });

    it('announces the version alone, with no empty gap where the artifact would be', () => {
      expect(findAnnouncement().text()).toBe('Overview tab for version 3.2.1.');
    });

    it('publishes an empty artifact name, so the crumb falls back to the id', () => {
      expect(updateArtifactName).toHaveBeenCalledWith('');
      expect(updateVersionName).toHaveBeenCalledWith('3.2.1');
    });

    it('hands the Overview tab a null artifact, which is what its guard reads', () => {
      expect(wrapper.findComponent(VersionOverview).props('artifact')).toBe(null);
    });
  });

  describe('what it publishes into the breadcrumb slots', () => {
    it('publishes nothing in flight, so the name the version list set stands', async () => {
      createComponent({ handler: jest.fn(() => new Promise(() => {})) });
      await waitForPromises();

      expect(updateArtifactName).not.toHaveBeenCalled();
      expect(updateVersionName).not.toHaveBeenCalled();
    });

    it('publishes an empty version name once the read settles without one', async () => {
      createComponent({ handler: successHandler(versionRepository({ version: null })) });
      await waitForPromises();

      expect(updateVersionName).toHaveBeenCalledWith('');
      expect(updateVersionName).not.toHaveBeenCalledWith('3.2.1');
    });

    it('publishes both names once, not an empty pair then the resolved one', async () => {
      createComponent();
      await waitForPromises();

      expect(updateArtifactName.mock.calls).toEqual([['com.example.tools:payment-core']]);
      expect(updateVersionName.mock.calls).toEqual([['3.2.1']]);
    });
  });

  describe('the Overview tab', () => {
    const findOverview = () => wrapper.findComponent(VersionOverview);

    it.each`
      format     | name                | artifactId
      ${'MAVEN'} | ${'maven-releases'} | ${'e5f6a7b8-0000-0000-0000-000000000000'}
      ${'NPM'}   | ${'npm-releases'}   | ${'f6a7b8c9-0000-0000-0000-000000000000'}
    `('renders the install panel for a $format version', async ({ format, name, artifactId }) => {
      createComponent({ format });
      await waitForPromises();

      expect(findOverview().props()).toMatchObject({
        format,
        name,
        artifact: expect.objectContaining({ id: artifactId }),
        version: expect.objectContaining({ version: '3.2.1' }),
      });
    });

    it('renders it once, in the Overview panel and in no other', async () => {
      createComponent();
      await waitForPromises();

      const [overview] = wrapper.findAllComponents(GlTab).wrappers;

      expect(wrapper.findAllComponents(VersionOverview)).toHaveLength(1);
      expect(overview.findComponent(VersionOverview).exists()).toBe(true);
    });
  });

  describe('deleting the version', () => {
    const VERSION_ID = 'b8c9d0e1-0000-0000-0000-000000000000';
    const ARTIFACT_ID = 'e5f6a7b8-0000-0000-0000-000000000000';

    const findActions = () => wrapper.findComponent(GlDisclosureDropdown);
    const findDeleteItem = () => wrapper.findComponent(GlDisclosureDropdownItem);
    const findDeleteButton = () => wrapper.findByTestId('delete-version');
    const findDeleteModal = () => wrapper.findComponent(DeleteConfirmationModal);

    const mountLoaded = async (options = {}) => {
      createComponent({ mountFn: mountExtended, ...options });
      await waitForPromises();
    };

    const openConfirmation = async () => {
      await findActions().find('button[aria-expanded]').trigger('click');
      findDeleteButton().find('button').trigger('click');
      await nextTick();
    };

    const confirmDeletion = async () => {
      findDeleteModal().vm.$emit('confirm', findDeleteModal().props('target'));
      await waitForPromises();
    };

    it('offers a delete action in the kebab, marked destructive', async () => {
      await mountLoaded();

      expect(findActions().props('toggleText')).toBe('More actions for 3.2.1');
      expect(findDeleteItem().props('item')).toMatchObject({
        text: 'Delete version',
        variant: 'danger',
      });
    });

    it('offers neither a delete nor a toggle on a remote repository', async () => {
      await mountLoaded({ handler: successHandler(versionRepository({ kind: 'REMOTE' })) });
      expect(findDeleteItem().exists()).toBe(false);
      expect(findActions().exists()).toBe(false);
    });

    it('starts with the confirmation closed', async () => {
      await mountLoaded();

      expect(findDeleteModal().props('target')).toBeNull();
    });

    describe.each`
      outcome                           | handler
      ${'the read is still loading'}    | ${() => new Promise(() => {})}
      ${'the read fails'}               | ${() => Promise.reject(new Error('Unavailable'))}
      ${'the version does not resolve'} | ${successHandler(versionRepository({ version: null }))}
    `('when $outcome', ({ handler }) => {
      it('offers no actions', async () => {
        await mountLoaded({ handler });

        expect(findActions().exists()).toBe(false);
      });
    });

    describe('the delete verdict', () => {
      it('renders the delete item when the verdict allows', async () => {
        await mountLoaded();

        expect(findDeleteItem().exists()).toBe(true);
      });

      it('renders no delete item and no toggle while the registry is read-only', async () => {
        await mountLoaded({ provide: { isRegistryReadOnly: true } });

        expect(findDeleteItem().exists()).toBe(false);
        expect(findActions().exists()).toBe(false);
      });

      it.each`
        case                                     | permissions
        ${'the verdict denies'}                  | ${() => permissionsHandler(mockDeniedRepositoryPermissions())}
        ${'the permission block is null'}        | ${() => permissionsHandler(null)}
        ${'the permission block has no verdict'} | ${() => permissionsHandler({ __typename: 'ArtifactRegistryRepositoryPermissions' })}
        ${'the repository does not resolve'}     | ${() => jest.fn().mockResolvedValue(mockRepositoryResponse(null))}
        ${'the permission read fails'}           | ${() => jest.fn().mockRejectedValue(new Error('Unavailable'))}
        ${'the permission read is in flight'}    | ${() => jest.fn().mockReturnValue(new Promise(() => {}))}
      `('renders no delete item and no toggle when $case', async ({ permissions }) => {
        await mountLoaded({ permissions: permissions() });

        expect(findDeleteItem().exists()).toBe(false);
        expect(findActions().exists()).toBe(false);
      });

      describe('when the cache already holds a denying verdict', () => {
        let handler;
        let permissions;
        let answer;

        beforeEach(async () => {
          handler = successHandler();
          permissions = jest
            .fn()
            .mockResolvedValueOnce(permissionsResponse(mockDeniedRepositoryPermissions()))
            .mockReturnValueOnce(
              new Promise((resolve) => {
                answer = resolve;
              }),
            );

          await mountLoaded({ handler, permissions });
          const apolloProvider = mockApollo;
          wrapper.destroy();

          createComponent({ mountFn: mountExtended, apolloProvider });
          await nextTick();
        });

        it('renders the version from the cache without reading it again', () => {
          expect(handler).toHaveBeenCalledTimes(1);
          expect(findVersionName().text()).toBe('3.2.1');
        });

        it('re-reads the verdict from the network', () => {
          expect(permissions).toHaveBeenCalledTimes(2);
        });

        it('renders no delete item while the re-read is in flight', () => {
          expect(findDeleteItem().exists()).toBe(false);
        });

        it('renders the delete item once the network answer allows', async () => {
          answer(permissionsResponse(mockRepositoryPermissions()));
          await waitForPromises();

          expect(findDeleteItem().exists()).toBe(true);
        });
      });
    });

    describe('when the cache already holds an allowing verdict', () => {
      let answer;
      let fail;

      beforeEach(async () => {
        const permissions = jest
          .fn()
          .mockResolvedValueOnce(permissionsResponse(mockRepositoryPermissions()))
          .mockReturnValueOnce(
            new Promise((resolve, reject) => {
              answer = resolve;
              fail = reject;
            }),
          );

        await mountLoaded({ permissions });
        const apolloProvider = mockApollo;
        wrapper.destroy();

        createComponent({ mountFn: mountExtended, apolloProvider });
        await waitForPromises();
      });

      it('renders no delete item from the cached verdict alone', () => {
        expect(findDeleteItem().exists()).toBe(false);
      });

      it('renders no delete item once the network answer denies', async () => {
        answer(permissionsResponse(mockDeniedRepositoryPermissions()));
        await waitForPromises();

        expect(findDeleteItem().exists()).toBe(false);
      });

      it('renders no delete item once the network read fails rather than falling back to the cached verdict', async () => {
        fail(new Error('Unavailable'));
        await waitForPromises();

        expect(findDeleteItem().exists()).toBe(false);
      });
    });

    it('closes the confirmation when the route moves to another version', async () => {
      await mountLoaded();
      await openConfirmation();

      expect(findDeleteModal().props('target')).not.toBeNull();

      route.params = { ...route.params, versionId: 'another-version-id' };
      await nextTick();

      expect(findDeleteModal().props('target')).toBeNull();
    });

    it('names no files in the confirmation for a Go version, which has no file rows', async () => {
      await mountLoaded({ format: 'GO' });
      await openConfirmation();

      expect(findDeleteModal().props('body')).toBe(
        'This action permanently deletes version %{name}. This action cannot be undone.',
      );
    });

    describe('when the delete action is chosen', () => {
      let deleteHandler;

      beforeEach(async () => {
        deleteHandler = jest.fn().mockResolvedValue(mockDeleteVersionResponse());
        await mountLoaded({ deleteHandler });
        await openConfirmation();
      });

      it('opens the confirmation on this version and sends nothing yet', () => {
        expect(findDeleteModal().props()).toMatchObject({
          title: 'Delete version?',
          name: '3.2.1',
          actionText: 'Delete version',
          body: 'This action permanently deletes version %{name} and all of its files. This action cannot be undone.',
        });
        expect(findDeleteModal().props('target')).toMatchObject({ id: VERSION_ID });
        expect(deleteHandler).not.toHaveBeenCalled();
      });
    });

    describe('when the confirmation is accepted', () => {
      let deleteHandler;

      beforeEach(async () => {
        deleteHandler = jest.fn().mockResolvedValue(mockDeleteVersionResponse());
        await mountLoaded({ deleteHandler });
        mockApollo.defaultClient.cache.writeQuery({
          query: gql`
            {
              versions {
                id
              }
            }
          `,
          data: { versions: [{ __typename: 'ArtifactRegistryVersion', id: VERSION_ID }] },
        });
        await openConfirmation();
        await confirmDeletion();
      });

      it('addresses the version by id within its repository', () => {
        expect(deleteHandler).toHaveBeenCalledTimes(1);
        expect(deleteHandler).toHaveBeenCalledWith({
          input: { name: 'maven-releases', id: VERSION_ID },
        });
      });

      it('evicts both the list row and the detail record', () => {
        const { cache } = mockApollo.defaultClient;
        expect(cache.extract()[cache.identify(MAVEN_VERSION)]).toBeUndefined();
        expect(
          cache.readQuery({
            query: gql`
              {
                versions {
                  id
                }
              }
            `,
          }).versions,
        ).toEqual([]);
      });

      it('reports the delete as scheduled rather than done', () => {
        expect(mockToast.show).toHaveBeenCalledWith('Version successfully scheduled for deletion.');
      });

      it('navigates to the version list', () => {
        expect(push).toHaveBeenCalledWith({
          name: 'artifact_versions',
          params: { id: 'maven-releases', artifactId: ARTIFACT_ID },
        });
      });

      it('raises no alert', () => {
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    it('does not reload the deleted version through the active Files tab', async () => {
      const files = filesHandler();
      await mountLoaded({ files, query: { tab: 'files' } });
      await openConfirmation();
      await confirmDeletion();

      expect(files).toHaveBeenCalledTimes(1);
      const { cache } = mockApollo.defaultClient;
      expect(cache.extract()[cache.identify(MAVEN_VERSION)]).toBeUndefined();
    });

    describe.each([
      [
        'removed',
        () => jest.fn().mockResolvedValue(parentResponse({ package: null })),
        ['Package was removed because it has no versions left.'],
      ],
      ['unavailable', () => jest.fn().mockRejectedValue(new Error('Unavailable')), []],
    ])('when the package is %s', (_, createParentHandler, additionalToasts) => {
      let parentHandler;
      const variables = {
        organizationId: ORGANIZATION_GID,
        name: 'maven-releases',
        artifactId: ARTIFACT_ID,
      };
      beforeEach(async () => {
        parentHandler = createParentHandler();
        await mountLoaded({ parentHandler });
        const { cache } = mockApollo.defaultClient;
        cache.writeQuery({ query: getArtifactQuery, variables, data: parentResponse().data });
        await openConfirmation();
        await confirmDeletion();
      });

      it('re-reads the package and leaves for the repository', () => {
        expect(parentHandler).toHaveBeenCalledWith(variables);
        expect(push).toHaveBeenCalledWith({
          name: 'repository_detail',
          params: { id: 'maven-releases' },
        });
        expect(mockToast.show.mock.calls.flat()).toEqual([
          'Version successfully scheduled for deletion.',
          ...additionalToasts,
        ]);
      });
    });

    describe.each([
      [
        'refused',
        () =>
          jest
            .fn()
            .mockResolvedValue(mockDeleteVersionResponse({ errors: ['Version not found.'] })),
        'Version not found.',
      ],
      [
        'failed',
        () => jest.fn().mockRejectedValue(new Error('Unavailable')),
        'Something went wrong. Please try again.',
      ],
    ])('when the delete is %s', (_, createDeleteHandler, message) => {
      const parentHandler = jest.fn();

      beforeEach(async () => {
        await mountLoaded({ deleteHandler: createDeleteHandler(), parentHandler });
        await openConfirmation();
        await confirmDeletion();
      });

      it('surfaces the error and claims nothing', () => {
        expect(createAlert).toHaveBeenCalledWith(expect.objectContaining({ message }));
        expect(mockToast.show).not.toHaveBeenCalled();
      });

      it('keeps the user on the page without reading the package', () => {
        expect(parentHandler).not.toHaveBeenCalled();
        expect(push).not.toHaveBeenCalled();
      });

      it('releases the menu rather than leaving it pending', () => {
        expect(findActions().props('loading')).toBe(false);
      });
    });

    describe('when it is confirmed twice while the first is in flight', () => {
      let release;
      let deleteHandler;

      beforeEach(async () => {
        deleteHandler = jest.fn().mockReturnValue(
          new Promise((resolve) => {
            release = () => resolve(mockDeleteVersionResponse());
          }),
        );
        await mountLoaded({ deleteHandler });
        await openConfirmation();
        findDeleteModal().vm.$emit('confirm', findDeleteModal().props('target'));
        findDeleteModal().vm.$emit('confirm', findDeleteModal().props('target'));
        await nextTick();
      });

      it('sends one mutation', () => {
        expect(deleteHandler).toHaveBeenCalledTimes(1);
      });

      it('marks the menu as pending until the request settles', async () => {
        expect(findActions().props('loading')).toBe(true);

        release();
        await waitForPromises();

        expect(findActions().props('loading')).toBe(false);
      });
    });

    describe('when the route moves to a sibling version during the parent read', () => {
      const sibling = { ...MAVEN_VERSION, id: 'another-version-id', version: '3.2.2' };
      let files;

      beforeEach(async () => {
        let resolveParent;
        const parentHandler = jest.fn(
          () =>
            new Promise((resolve) => {
              resolveParent = resolve;
            }),
        );
        const handler = successHandler(
          versionRepository({ version: sibling }),
        ).mockResolvedValueOnce(mockRepositoryResponse(versionRepository()));
        const siblingFiles = { ...filesRepository().version, id: sibling.id };
        files = filesHandler(filesRepository({ version: siblingFiles })).mockResolvedValueOnce(
          mockRepositoryResponse(filesRepository()),
        );
        await mountLoaded({ handler, files, parentHandler, query: { tab: 'files' } });
        await openConfirmation();
        await confirmDeletion();
        route.path = VERSION_PATH.replace(VERSION_ID, sibling.id);
        route.params = { ...route.params, versionId: sibling.id };
        resolveParent(parentResponse({ package: null }));
        await waitForPromises();
      });

      it('loads the sibling version and its files', () => {
        expect(findVersionName().text()).toBe(sibling.version);
        expect(files).toHaveBeenCalledTimes(2);
        expect(files).toHaveBeenLastCalledWith(expect.objectContaining({ versionId: sibling.id }));
      });

      it('stays on the sibling page and shows only the scheduled toast', () => {
        expect(push).not.toHaveBeenCalled();
        expect(mockToast.show.mock.calls.flat()).toEqual([
          'Version successfully scheduled for deletion.',
        ]);
      });
    });

    it('navigates to the original version list when the route moves while the delete is in flight', async () => {
      let release;
      const deleteHandler = jest.fn().mockReturnValue(
        new Promise((resolve) => {
          release = () => resolve(mockDeleteVersionResponse());
        }),
      );
      await mountLoaded({ deleteHandler });
      await openConfirmation();
      findDeleteModal().vm.$emit('confirm', findDeleteModal().props('target'));
      await nextTick();

      route.params = {
        ...route.params,
        artifactId: 'another-artifact-id',
        versionId: 'another-version-id',
      };
      await nextTick();

      release();
      await waitForPromises();

      expect(deleteHandler).toHaveBeenCalledWith({
        input: { name: 'maven-releases', id: VERSION_ID },
      });
      expect(push).toHaveBeenCalledWith({
        name: 'artifact_versions',
        params: { id: 'maven-releases', artifactId: ARTIFACT_ID },
      });
    });
  });
});
