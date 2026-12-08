import { GlDisclosureDropdown, GlDisclosureDropdownItem, GlLoadingIcon } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import { typePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import clearRepositoryCacheMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/clear_repository_cache.mutation.graphql';
import dissociateUpstreamRepositoryMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/dissociate_upstream_repository.mutation.graphql';
import UpstreamRepositoryActions from 'ee/packages_and_registries/artifact_registry/repositories/detail/upstream_repository_actions.vue';
import {
  mockClearRepositoryCacheResponse,
  mockDeniedRepositoryPermissions,
  mockDissociateUpstreamRepositoryResponse,
  mockRepositoryPermissions,
  mockUpstreamSummary,
} from '../../mock_data';

jest.mock('~/alert');

Vue.use(VueApollo);

describe('ArtifactRegistryUpstreamRepositoryActions', () => {
  let wrapper;
  let mockApollo;
  let cache;
  let clearHandler;
  let dissociateHandler;

  const mockToast = { show: jest.fn() };
  const closeAndFocus = jest.fn();

  const remoteUpstream = mockUpstreamSummary({ name: 'maven-central-proxy', kind: 'REMOTE' });
  const hostedUpstream = mockUpstreamSummary({ name: 'payments-releases', kind: 'HOSTED' });

  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findItems = () => wrapper.findAllComponents(GlDisclosureDropdownItem);
  const findItemTexts = () => findItems().wrappers.map((item) => item.props('item').text);
  const findEditItem = () => wrapper.findComponentByTestId('edit-upstream-repository');
  const findClearCacheItem = () => wrapper.findComponentByTestId('clear-upstream-cache');
  const findRemoveItem = () => wrapper.findComponentByTestId('remove-upstream-repository');
  const findClearCacheLoadingIcon = () => findClearCacheItem().findComponent(GlLoadingIcon);

  const createComponent = ({
    upstreamRepository = remoteUpstream,
    repositoryPermissions = mockRepositoryPermissions(),
    provide = {},
  } = {}) => {
    clearHandler = jest.fn().mockResolvedValue(mockClearRepositoryCacheResponse());
    dissociateHandler = jest.fn().mockResolvedValue(mockDissociateUpstreamRepositoryResponse());

    mockApollo = createMockApollo(
      [
        [clearRepositoryCacheMutation, clearHandler],
        [dissociateUpstreamRepositoryMutation, dissociateHandler],
      ],
      {},
      {
        typePolicies: { ...globalTypePolicies, ...typePolicies },
      },
    );
    cache = mockApollo.clients.defaultClient.cache;

    wrapper = shallowMountExtended(UpstreamRepositoryActions, {
      apolloProvider: mockApollo,
      propsData: {
        upstreamRepository,
        associationId: 'a1000000-0000-4000-8000-000000000001',
        repository: {
          name: 'maven-virtual',
          format: 'MAVEN',
        },
        permissions: repositoryPermissions,
      },
      provide,
      mocks: { $toast: mockToast },
      stubs: {
        GlDisclosureDropdown: stubComponent(GlDisclosureDropdown, {
          methods: { closeAndFocus },
        }),
        GlDisclosureDropdownItem: stubComponent(GlDisclosureDropdownItem, {
          template: RENDER_ALL_SLOTS_TEMPLATE,
        }),
      },
    });
  };

  const clearCache = async () => {
    findClearCacheItem().props('item').action();
    await waitForPromises();
  };

  const detailKey = (name) =>
    cache.identify({ __typename: 'ArtifactRegistryRepositoryDetails', name });

  const cachedDetails = (name) => cache.extract()[detailKey(name)];

  // Referenced from ROOT_QUERY, as a real read leaves them: an unreachable entry would be swept
  // by the helper's own `cache.gc()` and the eviction would look broader than it is.
  const seedDetailEntries = (...names) => {
    cache.restore({
      ROOT_QUERY: {
        __typename: 'Query',
        ...Object.fromEntries(names.map((name) => [name, { __ref: detailKey(name) }])),
      },
      ...Object.fromEntries(
        names.map((name) => [
          detailKey(name),
          { __typename: 'ArtifactRegistryRepositoryDetails', name },
        ]),
      ),
    });
  };

  beforeEach(() => {
    createComponent();
  });

  it('names the upstream in the toggle, which renders as an icon alone', () => {
    expect(findDropdown().props('toggleText')).toBe('More actions for maven-central-proxy');
  });

  it('renders the toggle as an icon-only tertiary button', () => {
    expect(findDropdown().props()).toMatchObject({
      icon: 'ellipsis_v',
      textSrOnly: true,
      category: 'tertiary',
      noCaret: true,
      placement: 'bottom-end',
    });
  });

  it('leaves closing the menu to the items, so a clear can keep it open', () => {
    expect(findDropdown().props('autoClose')).toBe(false);
  });

  describe('the Edit repository item', () => {
    it('routes to the edit form for the upstream, addressed by its name', () => {
      expect(findEditItem().props('item').to).toEqual({
        name: 'repository_edit',
        params: { id: 'maven-central-proxy' },
      });
    });

    it('closes the menu when chosen', () => {
      findEditItem().vm.$emit('action');

      expect(closeAndFocus).toHaveBeenCalledTimes(1);
    });
  });

  describe('on a remote-source row', () => {
    it('starts with Edit repository, then Clear all cache, and ends with Remove repository', () => {
      expect(findItemTexts()).toEqual(['Edit repository', 'Clear all cache', 'Remove repository']);
    });
  });

  describe('on a hosted-source row', () => {
    beforeEach(() => {
      createComponent({ upstreamRepository: hostedUpstream });
    });

    it('carries Edit repository and ends with Remove repository', () => {
      expect(findItemTexts()).toEqual(['Edit repository', 'Remove repository']);
      expect(findClearCacheItem().exists()).toBe(false);
    });
  });

  describe('permission gating', () => {
    describe.each`
      description                                                         | upstreamPermissions                    | repositoryPermissions                                 | items
      ${'the upstream denies updateRepository'}                           | ${{ updateRepository: false }}         | ${{}}                                                 | ${['Clear all cache', 'Remove repository']}
      ${'the upstream denies deleteArtifact'}                             | ${{ deleteArtifact: false }}           | ${{}}                                                 | ${['Edit repository', 'Remove repository']}
      ${'the page repository denies deleteRepositoryUpstream'}            | ${{}}                                  | ${{ deleteRepositoryUpstream: false }}                | ${['Edit repository', 'Clear all cache']}
      ${'the page repository denies updateRepository and deleteArtifact'} | ${{}}                                  | ${{ updateRepository: false, deleteArtifact: false }} | ${['Edit repository', 'Clear all cache', 'Remove repository']}
      ${'the upstream denies deleteRepositoryUpstream only'}              | ${{ deleteRepositoryUpstream: false }} | ${{}}                                                 | ${['Edit repository', 'Clear all cache', 'Remove repository']}
    `('when $description', ({ upstreamPermissions, repositoryPermissions, items }) => {
      beforeEach(() => {
        createComponent({
          upstreamRepository: mockUpstreamSummary({
            name: 'maven-central-proxy',
            kind: 'REMOTE',
            userPermissions: mockRepositoryPermissions(upstreamPermissions),
          }),
          repositoryPermissions: mockRepositoryPermissions(repositoryPermissions),
        });
      });

      it('renders only the allowed items', () => {
        expect(findItemTexts()).toEqual(items);
      });
    });

    describe('when every item is denied', () => {
      beforeEach(() => {
        createComponent({
          upstreamRepository: mockUpstreamSummary({
            name: 'maven-central-proxy',
            kind: 'REMOTE',
            userPermissions: mockDeniedRepositoryPermissions(),
          }),
          repositoryPermissions: mockDeniedRepositoryPermissions(),
        });
      });

      it('renders no toggle', () => {
        expect(findDropdown().exists()).toBe(false);
      });
    });

    describe('when a hosted row allows Clear all cache alone', () => {
      beforeEach(() => {
        createComponent({
          upstreamRepository: mockUpstreamSummary({
            name: 'payments-releases',
            kind: 'HOSTED',
            userPermissions: mockDeniedRepositoryPermissions({ deleteArtifact: true }),
          }),
          repositoryPermissions: mockDeniedRepositoryPermissions(),
        });
      });

      it('renders no toggle', () => {
        expect(findDropdown().exists()).toBe(false);
      });
    });

    describe('when every verdict allows but the registry is read-only', () => {
      beforeEach(() => {
        createComponent({ provide: { isRegistryReadOnly: true } });
      });

      it('renders no toggle, since every item writes to the registry', () => {
        expect(findDropdown().exists()).toBe(false);
      });
    });

    describe('when neither verdict block arrived', () => {
      beforeEach(() => {
        createComponent({
          upstreamRepository: mockUpstreamSummary({
            name: 'maven-central-proxy',
            kind: 'REMOTE',
            userPermissions: null,
          }),
          repositoryPermissions: null,
        });
      });

      it('renders no toggle', () => {
        expect(findDropdown().exists()).toBe(false);
      });
    });
  });

  describe('clearing the cache', () => {
    it('renders the item as a danger action', () => {
      expect(findClearCacheItem().props('item')).toMatchObject({
        text: 'Clear all cache',
        variant: 'danger',
      });
    });

    it('renders the label with no loading icon while idle', () => {
      expect(findClearCacheItem().text()).toBe('Clear all cache');
      expect(findClearCacheLoadingIcon().exists()).toBe(false);
    });

    describe('when the mutation resolves', () => {
      beforeEach(async () => {
        await clearCache();
      });

      it('issues the mutation once, addressing the upstream by name', () => {
        expect(clearHandler).toHaveBeenCalledTimes(1);
        expect(clearHandler).toHaveBeenCalledWith({ input: { name: 'maven-central-proxy' } });
      });

      it('reports acceptance through the toast, naming the upstream and no count', () => {
        expect(mockToast.show).toHaveBeenCalledTimes(1);
        expect(mockToast.show).toHaveBeenCalledWith(
          'Cache clear successfully scheduled for maven-central-proxy.',
        );
      });

      it('raises no alert', () => {
        expect(createAlert).not.toHaveBeenCalled();
      });

      it('closes the menu and drops the loading icon', () => {
        expect(closeAndFocus).toHaveBeenCalledTimes(1);
        expect(findClearCacheLoadingIcon().exists()).toBe(false);
      });
    });

    describe('the cached details of the repositories on the page', () => {
      beforeEach(async () => {
        seedDetailEntries('maven-central-proxy', 'platform-snapshots');
        await clearCache();
      });

      it('drops the entry of the upstream that was cleared', () => {
        expect(cachedDetails('maven-central-proxy')).toBeUndefined();
      });

      it('leaves the other upstreams, which the clear does not touch', () => {
        expect(cachedDetails('platform-snapshots')).toBeDefined();
      });
    });

    describe('while a clear is in flight', () => {
      beforeEach(async () => {
        findClearCacheItem().props('item').action();
        await nextTick();
      });

      it('shows an inline loading icon before the label', () => {
        expect(findClearCacheLoadingIcon().props('inline')).toBe(true);
        expect(findClearCacheItem().text()).toBe('Clear all cache');
      });

      it('keeps the menu open', () => {
        expect(closeAndFocus).not.toHaveBeenCalled();
      });

      it('leaves the toggle free, which signals a removal alone', () => {
        expect(findDropdown().props('loading')).toBe(false);
      });

      it('ignores a second attempt, so one clear cannot be issued twice', async () => {
        await clearCache();

        expect(clearHandler).toHaveBeenCalledTimes(1);
        expect(mockToast.show).toHaveBeenCalledTimes(1);
      });

      it('still runs a removal, which closes the menu at once', async () => {
        findRemoveItem().props('item').action();

        expect(closeAndFocus).toHaveBeenCalledTimes(1);

        await waitForPromises();

        expect(dissociateHandler).toHaveBeenCalledTimes(1);
      });
    });

    it('does not throw when the component is destroyed before the mutation resolves', async () => {
      const clearPromise = findClearCacheItem().props('item').action();
      wrapper.destroy();

      await expect(clearPromise).resolves.toBeUndefined();
      expect(clearHandler).toHaveBeenCalledTimes(1);
    });

    describe('when the payload carries errors', () => {
      beforeEach(async () => {
        clearHandler.mockResolvedValue(
          mockClearRepositoryCacheResponse({ errors: ['Repository not found.'] }),
        );
        await clearCache();
      });

      it('surfaces the error and shows no toast', () => {
        expect(createAlert).toHaveBeenCalledWith({ message: 'Repository not found.' });
        expect(mockToast.show).not.toHaveBeenCalled();
      });
    });

    describe('when the mutation fails outright', () => {
      beforeEach(async () => {
        clearHandler.mockRejectedValue(new Error('Artifact Registry is down'));
        await clearCache();
      });

      it('reports the failure as an alert and shows no toast', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong. Please try again.',
          error: expect.any(Error),
          captureError: true,
        });
        expect(mockToast.show).not.toHaveBeenCalled();
      });

      it('closes the menu and drops the loading icon, so the clear can be retried', () => {
        expect(closeAndFocus).toHaveBeenCalledTimes(1);
        expect(findClearCacheLoadingIcon().exists()).toBe(false);
      });
    });
  });

  describe('removing the upstream', () => {
    const remove = async () => {
      findRemoveItem().props('item').action();
      await waitForPromises();
    };

    const cachedUpstreams = (name) => cachedDetails(name)?.upstreamRepositories;

    const seedUpstreamLists = (...names) => {
      cache.restore({
        ROOT_QUERY: {
          __typename: 'Query',
          ...Object.fromEntries(names.map((name) => [name, { __ref: detailKey(name) }])),
        },
        ...Object.fromEntries(
          names.map((name) => [
            detailKey(name),
            { __typename: 'ArtifactRegistryRepositoryDetails', name, upstreamRepositories: [] },
          ]),
        ),
      });
    };

    it('renders the item as a danger action', () => {
      expect(findRemoveItem().props('item')).toMatchObject({
        text: 'Remove repository',
        variant: 'danger',
      });
    });

    it('names the upstream in the accessible name of the item', () => {
      expect(findRemoveItem().props('item').extraAttrs).toEqual({
        'aria-label': 'Remove repository maven-central-proxy',
      });
    });

    describe.each([
      ['remote-source', remoteUpstream, 'maven-central-proxy'],
      ['hosted-source', hostedUpstream, 'payments-releases'],
    ])('on a %s row', (_, upstreamRepository, upstreamName) => {
      beforeEach(async () => {
        createComponent({ upstreamRepository });
        seedUpstreamLists('maven-virtual', 'npm-virtual');
        await remove();
      });

      it('issues one dissociate for the page repository and the row association', () => {
        expect(dissociateHandler).toHaveBeenCalledTimes(1);
        expect(dissociateHandler).toHaveBeenCalledWith({
          input: {
            name: 'maven-virtual',
            format: 'MAVEN',
            associationId: 'a1000000-0000-4000-8000-000000000001',
          },
        });
      });

      it('toasts, naming the upstream it removed', () => {
        expect(mockToast.show).toHaveBeenCalledWith(
          `${upstreamName} removed from this virtual repository.`,
        );
      });

      it('evicts the upstream list of the page repository alone', () => {
        expect(cachedDetails('maven-virtual')).toBeDefined();
        expect(cachedUpstreams('maven-virtual')).toBeUndefined();
        expect(cachedUpstreams('npm-virtual')).toEqual([]);
      });

      it('raises no alert', () => {
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    describe('while a removal is in flight', () => {
      beforeEach(async () => {
        findRemoveItem().props('item').action();
        await nextTick();
      });

      it('marks the toggle busy', () => {
        expect(findDropdown().props('loading')).toBe(true);
      });

      it('closes the menu at once, before the mutation settles', () => {
        expect(closeAndFocus).toHaveBeenCalledTimes(1);
        expect(mockToast.show).not.toHaveBeenCalled();
      });

      it('ignores a second attempt', async () => {
        await remove();

        expect(dissociateHandler).toHaveBeenCalledTimes(1);
      });
    });

    describe('when Artifact Registry refuses the removal', () => {
      beforeEach(async () => {
        seedUpstreamLists('maven-virtual');
        dissociateHandler.mockResolvedValue(
          mockDissociateUpstreamRepositoryResponse({ errors: ['Repository is not virtual.'] }),
        );
        await remove();
      });

      it('renders the refusal in an alert and shows no toast', () => {
        expect(createAlert).toHaveBeenCalledWith({ message: 'Repository is not virtual.' });
        expect(mockToast.show).not.toHaveBeenCalled();
      });

      it('leaves the cached upstream list unchanged', () => {
        expect(cachedUpstreams('maven-virtual')).toEqual([]);
      });

      it('frees the toggle', () => {
        expect(findDropdown().props('loading')).toBe(false);
      });
    });

    describe('when the mutation fails outright', () => {
      beforeEach(async () => {
        dissociateHandler.mockRejectedValue(new Error('Artifact Registry is down'));
        await remove();
      });

      it('reports the failure as an alert and shows no toast', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong. Please try again.',
          error: expect.any(Error),
          captureError: true,
        });
        expect(mockToast.show).not.toHaveBeenCalled();
      });
    });
  });
});
