import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import App from 'ee/packages_and_registries/artifact_registry/repositories/app.vue';
import NotFound from 'ee/packages_and_registries/artifact_registry/components/not_found.vue';
import RegistryReadOnlyAlert from 'ee/packages_and_registries/artifact_registry/components/registry_read_only_alert.vue';
import RepositoriesCreateForm from 'ee/packages_and_registries/artifact_registry/repositories/create/repositories_create_form.vue';
import RepositoriesEditForm from 'ee/packages_and_registries/artifact_registry/repositories/edit/repositories_edit_form.vue';
import getRepositoriesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repositories.query.graphql';
import getRepositoryQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository.query.graphql';
import { createRouter } from 'ee/packages_and_registries/artifact_registry/router';
import {
  ARTIFACT_ID_FOR,
  BASE_PATH,
  CLIENT_BASE_URL,
  ORGANIZATION_GID,
  SLUG,
  createBreadCrumbState,
  mockRepositoriesResponse,
  mockRepositoryResponse,
  resetBreadCrumbState,
  mockRepository,
  mockRepositoryPage,
} from '../mock_data';

Vue.use(VueApollo);

const BASE_TITLE = 'Repositories · GitLab';

describe('ArtifactRegistryRepositoriesApp', () => {
  let wrapper;
  let router;
  let state;

  afterEach(() => {
    resetBreadCrumbState();
  });

  const findShell = () => wrapper.findByTestId('repositories-shell');
  const findNotFound = () => wrapper.findComponent(NotFound);
  const findCreateForm = () => wrapper.findComponent(RepositoriesCreateForm);
  const findEditForm = () => wrapper.findComponent(RepositoriesEditForm);
  const findReadOnlyAlert = () => wrapper.findByTestId('registry-read-only-alert');

  const createComponent = async ({
    initialPath = '/',
    registryStatus = 'active',
    gitlabComSubscriptions = false,
  } = {}) => {
    document.title = BASE_TITLE;

    state = createBreadCrumbState();
    router = createRouter(BASE_PATH, state);
    await router.push(initialPath);

    wrapper = mountExtended(App, {
      router,
      apolloProvider: createMockApollo([
        [
          getRepositoriesQuery,
          jest.fn().mockResolvedValue(mockRepositoriesResponse(mockRepositoryPage)),
        ],
        [getRepositoryQuery, jest.fn().mockResolvedValue(mockRepositoryResponse(mockRepository))],
      ]),
      propsData: {
        gitlabComSubscriptions,
        supportUrl: 'https://support.gitlab.com',
        subscriptionsUrl: 'https://customers.gitlab.com',
      },
      provide: {
        breadCrumbState: state,
        organizationGid: ORGANIZATION_GID,
        slug: SLUG,
        clientBaseUrl: CLIENT_BASE_URL,
        registryStatus,
      },
      attachTo: document.body,
    });
    await nextTick();
  };

  it('hosts the router outlet inside a focusable container', async () => {
    await createComponent();

    expect(findShell().attributes('tabindex')).toBe('-1');
  });

  describe('when the registry is not read-only', () => {
    beforeEach(async () => {
      await createComponent();
    });

    it('renders no read-only alert', () => {
      expect(findReadOnlyAlert().exists()).toBe(false);
    });
  });

  // The alert sits outside the router outlet, so one route stands for every route.
  describe('when the registry is read-only', () => {
    beforeEach(async () => {
      await createComponent({ registryStatus: 'suspended' });
    });

    it('renders the read-only alert outside the focusable view', () => {
      expect(findReadOnlyAlert().exists()).toBe(true);
      expect(findShell().findComponent(RegistryReadOnlyAlert).exists()).toBe(false);
    });

    it('moves focus on a route change to a view that does not contain the alert', async () => {
      document.body.focus();

      await router.push('/new/hosted');
      await nextTick();

      expect(document.activeElement).toBe(findShell().element);
      expect(document.activeElement.contains(findReadOnlyAlert().element)).toBe(false);
    });
  });

  describe('when the registry is limit-blocked on GitLab.com', () => {
    beforeEach(async () => {
      await createComponent({
        registryStatus: 'limit_blocked',
        gitlabComSubscriptions: true,
      });
    });

    it('renders the alert that names every cause', () => {
      expect(findReadOnlyAlert().text()).toContain(
        'The Artifact Central spend control must be increased in the Customers Portal.',
      );
      expect(findReadOnlyAlert().text()).toContain('contact Support');
    });
  });

  describe('when navigating to a path no slice has registered', () => {
    beforeEach(async () => {
      await createComponent({ initialPath: '/some/unregistered/tab' });
    });

    it('renders the in-SPA not-found fallback rather than crashing', () => {
      expect(findNotFound().exists()).toBe(true);
    });
  });

  describe('when navigating to the hosted create route', () => {
    beforeEach(async () => {
      await createComponent({ initialPath: '/new/hosted' });
    });

    it('renders the create form', () => {
      expect(findCreateForm().exists()).toBe(true);
    });
  });

  describe('when navigating to the edit route', () => {
    beforeEach(async () => {
      await createComponent({ initialPath: '/my-repository/edit' });
    });

    it('renders the edit form', () => {
      expect(findEditForm().exists()).toBe(true);
    });
  });

  describe('client-side route changes', () => {
    it('moves focus to the newly rendered view', async () => {
      await createComponent({ initialPath: '/' });

      // Focus starts outside the shell, so the assertion below shows the route change moved it.
      document.body.focus();

      await router.push('/some/unregistered/tab');
      await nextTick();

      expect(document.activeElement).toBe(findShell().element);
    });

    it('moves focus when entering the create route', async () => {
      await createComponent({ initialPath: '/' });

      document.body.focus();

      await router.push('/new/hosted');
      await nextTick();

      expect(document.activeElement).toBe(findShell().element);
    });

    it('moves focus into the newly rendered remote create view', async () => {
      await createComponent({ initialPath: '/' });

      document.body.focus();

      await router.push('/new/remote');
      await nextTick();

      expect(findCreateForm().exists()).toBe(true);
      expect(document.activeElement).toBe(findShell().element);
    });

    it('moves focus when entering the edit route', async () => {
      await createComponent({ initialPath: '/' });

      document.body.focus();

      await router.push('/my-repository/edit');
      await nextTick();

      expect(document.activeElement).toBe(findShell().element);
    });

    it('leaves focus alone on a query-only change, so an announcement is not interrupted', async () => {
      await createComponent({ initialPath: '/' });

      document.body.focus();

      await router.push({ path: '/', query: { format: 'MAVEN' } });
      await nextTick();

      expect(document.activeElement).toBe(document.body);
    });
  });

  describe('the document title', () => {
    it('leaves the Rails title alone on the list route, which already names itself', async () => {
      await createComponent({ initialPath: '/' });

      expect(document.title).toBe(BASE_TITLE);
    });

    // The kind that would name this page in full only arrives with the prefill, so the
    // crumb is what the title has to work from.
    it('names a route by its crumb, behind the repository it belongs to', async () => {
      await createComponent({ initialPath: '/my-repository/edit' });

      expect(document.title).toBe(`Edit · my-repository · ${BASE_TITLE}`);
    });

    it('announces the remote create view by naming it in the title', async () => {
      await createComponent({ initialPath: '/' });

      await router.push('/new/remote');
      await nextTick();

      expect(document.title).toBe(`New remote repository · ${BASE_TITLE}`);
    });

    it('retitles on a client-side route change', async () => {
      await createComponent({ initialPath: '/' });

      await router.push('/my-repository');
      await nextTick();

      expect(document.title).toBe(`my-repository · ${BASE_TITLE}`);
    });

    it('retitles when a route resolves its name after navigating', async () => {
      await createComponent({ initialPath: `/my-repository/${ARTIFACT_ID_FOR.MAVEN}` });

      expect(document.title).toBe(`${ARTIFACT_ID_FOR.MAVEN} · my-repository · ${BASE_TITLE}`);

      state.updateArtifactName('com.company.payment:core');
      await nextTick();

      expect(document.title).toBe(`com.company.payment:core · my-repository · ${BASE_TITLE}`);
    });
  });

  describe('page view tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    it('tracks a view of the repositories list', async () => {
      await createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      expect(trackEventSpy).toHaveBeenCalledTimes(1);
      expect(trackEventSpy).toHaveBeenCalledWith(
        'view_artifact_registry_repository_list',
        {},
        undefined,
      );
    });

    it.each`
      path                                                          | label
      ${'/my-repository'}                                           | ${'repository'}
      ${`/my-repository/${ARTIFACT_ID_FOR.MAVEN}`}                  | ${'package'}
      ${`/my-repository/${ARTIFACT_ID_FOR.MAVEN}/versions/1`}       | ${'version'}
      ${`/my-repository/${ARTIFACT_ID_FOR.MAVEN}/manifests/sha256`} | ${'manifest'}
    `('tracks a view of the $label page', async ({ path, label }) => {
      await createComponent({ initialPath: path });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      expect(trackEventSpy).toHaveBeenCalledTimes(1);
      expect(trackEventSpy).toHaveBeenCalledWith(
        'view_artifact_registry_repository',
        { label },
        undefined,
      );
    });

    it('tracks each client-side route change', async () => {
      await createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      await router.push('/my-repository');
      await nextTick();

      expect(trackEventSpy).toHaveBeenCalledTimes(2);
      expect(trackEventSpy).toHaveBeenLastCalledWith(
        'view_artifact_registry_repository',
        { label: 'repository' },
        undefined,
      );
    });

    it('does not track a query-only change as a new view', async () => {
      await createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      await router.push({ path: '/', query: { format: 'MAVEN' } });
      await nextTick();

      expect(trackEventSpy).toHaveBeenCalledTimes(1);
    });

    it.each(['/new/hosted', '/my-repository/edit', '/some/unregistered/tab'])(
      'does not track a view of %s',
      async (path) => {
        await createComponent({ initialPath: path });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        expect(trackEventSpy).not.toHaveBeenCalled();
      },
    );
  });
});
