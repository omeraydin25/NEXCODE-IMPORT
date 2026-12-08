import {
  GlAlert,
  GlAvatar,
  GlAvatarLabeled,
  GlBadge,
  GlFormGroup,
  GlIntersectionObserver,
  GlLoadingIcon,
  GlModal,
  GlSprintf,
  GlTokenSelector,
} from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import assignableUsersFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_repository_assignable_users.query.graphql.json';
import createMockApollo from 'helpers/mock_apollo_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import RoleSelector from '~/members/components/role_selector.vue';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import { typePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import bulkGrantRepositoryRolesMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/bulk_grant_repository_roles.mutation.graphql';
import getRepositoryAssignableUsersQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_assignable_users.query.graphql';
import getRepositoryRoleAssignmentsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_role_assignments.query.graphql';
import AddMembersModal from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/add_members_modal.vue';
import RoleAccessSummary from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/role_access_summary.vue';
import {
  ORGANIZATION_GID,
  REPOSITORY_ID,
  mockAssignableUser,
  mockAssignableUsers,
  mockAssignableUsersErrorResponse,
  mockAssignableUsersInheritedRoleErrorResponse,
  mockAssignableUsersPageInfo,
  mockAssignableUsersResponse,
  mockBulkGrantRolesResponse,
  mockRoleAssignmentsLastPage,
} from '../../../mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const [morgan, alix, ali] = mockAssignableUsers.map(({ user, inheritedRole }) => ({
  ...user,
  inheritedRole,
}));
const token = ({ id, name, username, avatarUrl, inheritedRole = null }) => ({
  id,
  name,
  username,
  avatarUrl,
  inheritedRole,
});

const assignmentsVariables = { resourceId: REPOSITORY_ID, first: 100 };
const assignmentsResponse = {
  data: { artifactRegistryRoleAssignments: mockRoleAssignmentsLastPage },
};

describe('ArtifactRegistryAddMembersModal', () => {
  let wrapper;
  const hideModal = jest.fn();
  const focusTextInput = jest.fn();
  const closeDropdown = jest.fn();
  let mockApollo;
  let searchHandler;
  let grantHandler;
  let assignmentsHandler;
  let mockToast;

  const findModal = () => wrapper.findComponent(GlModal);
  const findIntro = () => wrapper.findByTestId('add-members-intro');
  const findErrors = () => wrapper.findComponentByTestId('add-members-errors');
  const findErrorLines = () =>
    findErrors()
      .findAll('li')
      .wrappers.map((li) => li.text());
  const findMembersGroup = () => wrapper.findAllComponents(GlFormGroup).at(0);
  const findRoleGroup = () => wrapper.findAllComponents(GlFormGroup).at(1);
  const findPicker = () => wrapper.findComponent(GlTokenSelector);
  const findNoResults = () => wrapper.findByTestId('member-search-no-results');
  const findRoleSelect = () => wrapper.findComponent(RoleSelector);
  const findSummary = () => wrapper.findComponent(RoleAccessSummary);
  const findAnnouncement = () => wrapper.findByTestId('member-search-announcement');
  const findSearchError = () => wrapper.findComponentByTestId('member-search-error');
  const findSentinel = () => wrapper.findComponent(GlIntersectionObserver);
  const findLoadingMore = () => wrapper.findComponent(GlLoadingIcon);
  const findInheritedBadges = () => wrapper.findAllComponents(GlBadge);
  const findPrimaryAttributes = () => findModal().props('actionPrimary').attributes;

  const createComponent = ({
    visible = true,
    repositoryName = 'payment-core',
    returnFocus = null,
  } = {}) => {
    mockApollo = createMockApollo(
      [
        [getRepositoryAssignableUsersQuery, searchHandler],
        [bulkGrantRepositoryRolesMutation, grantHandler],
        [getRepositoryRoleAssignmentsQuery, assignmentsHandler],
      ],
      {},
      { typePolicies: { ...globalTypePolicies, ...typePolicies } },
    );

    wrapper = shallowMountExtended(AddMembersModal, {
      apolloProvider: mockApollo,
      provide: { organizationGid: ORGANIZATION_GID },
      propsData: {
        visible,
        repositoryId: REPOSITORY_ID,
        repositoryName,
        returnFocus,
      },
      stubs: {
        GlModal: stubComponent(GlModal, {
          template: RENDER_ALL_SLOTS_TEMPLATE,
          methods: { hide: hideModal },
        }),
        GlSprintf,
        GlTokenSelector: stubComponent(GlTokenSelector, {
          template: `<div>
            <input v-bind="textInputAttrs" aria-expanded="false" @keydown.stop />
            <div v-for="token in selectedTokens" :key="token.id">
              <slot name="token-content" :token="token"></slot>
            </div>
            <div v-for="item in dropdownItems" :key="item.id">
              <slot name="dropdown-item-content" :dropdown-item="item"></slot>
            </div>
            <div data-testid="member-search-no-results"><slot name="no-results-content"></slot></div>
            <slot name="dropdown-footer"></slot>
          </div>`,
          methods: { focusTextInput, closeDropdown },
        }),
      },
      mocks: { $toast: mockToast },
    });
  };

  const typeWithoutWaiting = async (term) => {
    findPicker().vm.$emit('text-input', term);
    await nextTick();
  };

  const type = async (term) => {
    await typeWithoutWaiting(term);
    jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
  };

  const search = async (term) => {
    await type(term);
    await waitForPromises();
  };

  const select = async (users) => {
    findPicker().vm.$emit(
      'input',
      users.map((user) => token(user)),
    );
    await nextTick();
  };

  // Stands in for the Direct members card, which keeps the assignments query active.
  const watchAssignments = async () => {
    mockApollo.defaultClient
      .watchQuery({ query: getRepositoryRoleAssignmentsQuery, variables: assignmentsVariables })
      .subscribe(() => {});
    await waitForPromises();
  };

  const submit = async () => {
    const event = { preventDefault: jest.fn() };
    findModal().vm.$emit('primary', event);
    await waitForPromises();

    return event;
  };

  beforeAll(() => {
    global.JEST_DEBOUNCE_THROTTLE_TIMEOUT = DEFAULT_DEBOUNCE_AND_THROTTLE_MS;
  });

  afterAll(() => {
    global.JEST_DEBOUNCE_THROTTLE_TIMEOUT = undefined;
  });

  beforeEach(() => {
    searchHandler = jest.fn().mockResolvedValue(mockAssignableUsersResponse());
    grantHandler = jest.fn().mockResolvedValue(mockBulkGrantRolesResponse());
    assignmentsHandler = jest.fn().mockResolvedValue(assignmentsResponse);
    mockToast = { show: jest.fn() };
  });

  describe('the dialog', () => {
    beforeEach(() => {
      createComponent();
    });

    it('is titled Add members, with Add and Cancel actions', () => {
      expect(findModal().props()).toMatchObject({
        visible: true,
        title: 'Add members',
        actionCancel: { text: 'Cancel' },
      });
      expect(findModal().props('actionPrimary')).toMatchObject({
        text: 'Add',
        attributes: { variant: 'confirm' },
      });
    });

    it('stays open on an overlay click', () => {
      expect(findModal().attributes()).toHaveProperty('no-close-on-backdrop');
    });

    it('returns focus to the control it is given once it closes', () => {
      const trigger = document.createElement('button');
      createComponent({ returnFocus: trigger });

      expect(findModal().vm.$attrs['return-focus']).toBe(trigger);
    });

    it('names the repository in its intro', () => {
      expect(findIntro().text()).toBe("You're adding members to the payment-core repository.");
    });

    it('bolds the repository name in its intro', () => {
      expect(findIntro().find('strong').text()).toBe('payment-core');
    });

    it('does not escape the repository name, which renders as text', () => {
      createComponent({ repositoryName: 'a&b' });

      expect(findIntro().text()).toBe("You're adding members to the a&b repository.");
    });

    it('disables Add until a member is selected', async () => {
      expect(findPrimaryAttributes()).toMatchObject({ disabled: true, loading: false });

      await select([alix]);

      expect(findPrimaryAttributes()).toMatchObject({ disabled: false, loading: false });
    });

    it('relays visibility changes to its owner', () => {
      findModal().vm.$emit('change', false);

      expect(wrapper.emitted('change')).toEqual([[false]]);
    });
  });

  describe('the member picker', () => {
    it('closes the modal on Esc in the search input', async () => {
      createComponent();

      await wrapper.findByTestId('member-search').trigger('keydown.esc');

      expect(hideModal).toHaveBeenCalled();
    });

    it('leaves the modal open on Esc while the dropdown is open', async () => {
      createComponent();
      const input = wrapper.findByTestId('member-search');
      input.element.setAttribute('aria-expanded', 'true');

      await input.trigger('keydown.esc');

      expect(hideModal).not.toHaveBeenCalled();
    });

    it('is labeled Organization members with the helper text, and labels the search input', () => {
      createComponent();

      expect(findMembersGroup().props()).toMatchObject({
        label: 'Organization members',
        description: 'Select from GitLab usernames.',
      });
      expect(findMembersGroup().props('labelFor')).toBe(findPicker().props('textInputAttrs').id);
    });

    it('does not search below three characters, and offers nothing', async () => {
      createComponent();

      await search('al');

      expect(searchHandler).not.toHaveBeenCalled();
      expect(findPicker().props('dropdownItems')).toEqual([]);
      expect(findPicker().props('hideDropdownWithNoItems')).toBe(true);
    });

    it('drops the previous matches once the term is shorter than three characters', async () => {
      createComponent();

      await search('ali');
      await search('al');

      expect(findPicker().props('dropdownItems')).toEqual([]);
    });

    it('searches again when the same term is retyped before typing pauses', async () => {
      createComponent();

      await search('ali');
      await typeWithoutWaiting('al');
      await search('ali');

      expect(searchHandler).toHaveBeenCalledTimes(2);
      expect(findPicker().props('dropdownItems')).not.toEqual([]);
    });

    it('does not offer the previous matches while the next search is pending', async () => {
      createComponent();

      await search('ali');
      await typeWithoutWaiting('');
      await typeWithoutWaiting('mor');

      expect(findPicker().props('dropdownItems')).toEqual([]);
    });

    it('searches for the trimmed term, and ignores spaces when counting characters', async () => {
      createComponent();

      await search('  al  ');

      expect(searchHandler).not.toHaveBeenCalled();

      await search(' ali ');

      expect(searchHandler).toHaveBeenCalledTimes(1);
      expect(searchHandler).toHaveBeenCalledWith(expect.objectContaining({ search: 'ali' }));
    });

    it('waits for typing to pause before it searches', async () => {
      createComponent();

      await typeWithoutWaiting('ali');
      jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS - 1);
      await typeWithoutWaiting('alix');
      jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS - 1);
      await waitForPromises();

      expect(searchHandler).not.toHaveBeenCalled();

      jest.advanceTimersByTime(1);
      await waitForPromises();

      expect(searchHandler).toHaveBeenCalledTimes(1);
      expect(searchHandler).toHaveBeenCalledWith(expect.objectContaining({ search: 'alix' }));
    });

    it('searches the users who can be given a role on the repository once the term is long enough', async () => {
      createComponent();

      await search('ali');

      expect(searchHandler).toHaveBeenCalledTimes(1);
      expect(searchHandler).toHaveBeenCalledWith({
        organizationId: ORGANIZATION_GID,
        name: 'payment-core',
        search: 'ali',
        first: 20,
      });
      expect(findPicker().props('hideDropdownWithNoItems')).toBe(false);
      expect(findPicker().props('loading')).toBe(false);
    });

    it('searches again instead of reading a cached result', async () => {
      createComponent();
      await search('ali');

      findModal().vm.$emit('hidden');
      await nextTick();
      await search('ali');

      expect(searchHandler).toHaveBeenCalledTimes(2);
    });

    it('shows the picker as loading while the search is in flight', async () => {
      createComponent();

      await type('ali');
      await nextTick();

      expect(findPicker().props('loading')).toBe(true);
    });

    it('shows the picker as loading, with no matches, until typing pauses', async () => {
      createComponent();
      await search('ali');

      await typeWithoutWaiting('alix');

      expect(findPicker().props('loading')).toBe(true);
      expect(findPicker().props('dropdownItems')).toEqual([]);
    });

    it('offers every match the server returns', async () => {
      createComponent();

      await search('ali');

      expect(findPicker().props('dropdownItems')).toEqual([token(morgan), token(alix), token(ali)]);
    });

    it('offers the matches of a real search response, badging the inherited one', async () => {
      searchHandler.mockResolvedValue(assignableUsersFixture);
      createComponent();

      await search('searchable');

      expect(findSearchError().exists()).toBe(false);
      expect(
        findPicker()
          .props('dropdownItems')
          .map(({ username }) => username),
      ).toEqual(expect.arrayContaining(['namespace-viewer', 'free-user']));
      expect(findInheritedBadges()).toHaveLength(1);
    });

    it('shows each match with its avatar, name, and username', async () => {
      createComponent();

      await search('ali');

      expect(wrapper.findAllComponents(GlAvatarLabeled).at(1).props()).toMatchObject({
        src: alix.avatarUrl,
        entityName: alix.name,
        label: alix.name,
        subLabel: `@${alix.username}`,
      });
    });

    it('badges only the matches with an inherited role', async () => {
      createComponent();

      await search('ali');

      expect(findInheritedBadges()).toHaveLength(1);
      expect(findInheritedBadges().at(0).props('variant')).toBe('info');
      expect(findInheritedBadges().at(0).text()).toBe('Inherited member');
    });

    it('shows an avatar on a selected member token only when the member has one', async () => {
      createComponent();

      await select([alix, { ...ali, avatarUrl: null }]);

      const avatars = wrapper.findAllComponents(GlAvatar);
      expect(avatars).toHaveLength(1);
      expect(avatars.at(0).props('src')).toBe(alix.avatarUrl);
    });

    it('offers and counts only the members not already selected', async () => {
      createComponent();

      await select([alix]);
      await search('ali');

      expect(findPicker().props('dropdownItems')).toEqual([token(morgan), token(ali)]);
      expect(findAnnouncement().text()).toBe('2 members found.');
    });

    it('announces the result count through a live region', async () => {
      createComponent();

      expect(findAnnouncement().attributes()).toMatchObject({
        'aria-live': 'polite',
        'aria-atomic': 'true',
      });

      await search('ali');

      expect(findAnnouncement().text()).toBe('3 members found.');

      searchHandler.mockResolvedValue(mockAssignableUsersResponse([mockAssignableUsers[2]]));
      await search('ali ahmed');

      expect(findAnnouncement().text()).toBe('1 member found.');
    });

    it('tells the user when nothing matches', async () => {
      searchHandler.mockResolvedValue(mockAssignableUsersResponse([]));
      createComponent();

      await search('zzz');

      expect(findPicker().props('dropdownItems')).toEqual([]);
      expect(findNoResults().text()).toBe('No matches found.');
      expect(findAnnouncement().text()).toBe('No matches found.');
    });

    it('reports a failed search in the alert only, closing the dropdown', async () => {
      searchHandler.mockRejectedValue(new Error('offline'));
      createComponent();

      await search('ali');

      expect(findSearchError().text()).toBe('Members could not be loaded.');
      expect(findPicker().props('hideDropdownWithNoItems')).toBe(true);
      expect(closeDropdown).toHaveBeenCalled();
    });

    it('clears a failed search as soon as a new term is typed', async () => {
      searchHandler.mockRejectedValueOnce(new Error('offline'));
      createComponent();
      await search('ali');

      await typeWithoutWaiting('alix');

      expect(findSearchError().exists()).toBe(false);
      expect(findPicker().props('hideDropdownWithNoItems')).toBe(false);
    });

    it('searches again when the same term is retyped after a failure', async () => {
      searchHandler.mockRejectedValueOnce(new Error('offline'));
      createComponent();
      await search('ali');

      await typeWithoutWaiting('alix');
      await search('ali');

      expect(searchHandler).toHaveBeenCalledTimes(2);
      expect(findSearchError().exists()).toBe(false);
      expect(findPicker().props('dropdownItems')).toEqual([token(morgan), token(alix), token(ali)]);
    });

    it('ignores a failure that lands while a newer term waits, and shows its results', async () => {
      let rejectSearch;
      searchHandler.mockImplementationOnce(
        () =>
          new Promise((_resolve, reject) => {
            rejectSearch = reject;
          }),
      );
      createComponent();
      await type('ali');

      await typeWithoutWaiting('alix');
      rejectSearch(new Error('offline'));
      await waitForPromises();

      expect(findSearchError().exists()).toBe(false);
      expect(closeDropdown).not.toHaveBeenCalled();

      await search('alix');

      expect(findPicker().props('dropdownItems')).toEqual([token(morgan), token(alix), token(ali)]);
    });

    it('does not announce a response that lands while a newer term waits', async () => {
      let resolveSearch;
      searchHandler.mockImplementationOnce(
        () =>
          new Promise((resolve) => {
            resolveSearch = resolve;
          }),
      );
      createComponent();
      await type('ali');

      await typeWithoutWaiting('alix');
      resolveSearch(mockAssignableUsersResponse());
      await waitForPromises();

      expect(findAnnouncement().text()).toBe('');
    });

    it('cancels a pending search when destroyed', async () => {
      createComponent();
      await typeWithoutWaiting('ali');

      const clearTimeoutSpy = jest.spyOn(global, 'clearTimeout');
      wrapper.destroy();

      expect(clearTimeoutSpy).toHaveBeenCalled();
    });

    describe.each`
      description                        | response
      ${'a request that fails'}          | ${() => Promise.reject(new Error('offline'))}
      ${'an error with no code'}         | ${() => mockAssignableUsersErrorResponse()}
      ${'an error with unavailable'}     | ${() => mockAssignableUsersErrorResponse('unavailable')}
      ${'an error with invalid_request'} | ${() => mockAssignableUsersErrorResponse('invalid_request')}
    `('on $description', ({ response }) => {
      beforeEach(async () => {
        searchHandler.mockImplementationOnce(response);
        createComponent();
        await search('ali');
      });

      it('shows the unknown alert with a retry, and offers nothing', () => {
        expect(findSearchError().props()).toMatchObject({
          variant: 'danger',
          dismissible: false,
          primaryButtonText: 'Retry',
        });
        expect(findSearchError().text()).toBe('Members could not be loaded.');
        expect(findPicker().props('dropdownItems')).toEqual([]);
        expect(findAnnouncement().text()).toBe('Members could not be loaded.');
      });

      it('announces a retry that fails again', async () => {
        searchHandler.mockRejectedValueOnce(new Error('offline'));
        findSearchError().vm.$emit('primary-action');
        await nextTick();

        expect(findAnnouncement().text()).toBe('');

        await waitForPromises();

        expect(findAnnouncement().text()).toBe('Members could not be loaded.');
      });

      it('searches again on retry, and clears the alert once it succeeds', async () => {
        findSearchError().vm.$emit('primary-action');
        await waitForPromises();

        expect(searchHandler).toHaveBeenCalledTimes(2);
        expect(findSearchError().exists()).toBe(false);
        expect(findPicker().props('dropdownItems')).toEqual([
          token(morgan),
          token(alix),
          token(ali),
        ]);
      });

      it('returns focus to the search input once the retry succeeds', async () => {
        findSearchError().vm.$emit('primary-action');
        await waitForPromises();

        expect(focusTextInput).toHaveBeenCalled();
      });
    });

    describe('on an error with search_too_broad', () => {
      beforeEach(async () => {
        searchHandler.mockResolvedValueOnce(mockAssignableUsersErrorResponse('search_too_broad'));
        createComponent();
        await search('ali');
      });

      it('asks for a more specific term below the field, with no alert', () => {
        expect(findMembersGroup().props('state')).toBe(false);
        expect(findMembersGroup().props('invalidFeedback')).toBe(
          'The user search took too long. Try a more specific search term.',
        );
        expect(findPicker().props('state')).toBe(false);
        expect(findSearchError().exists()).toBe(false);
        expect(findPicker().props('dropdownItems')).toEqual([]);
        expect(findAnnouncement().text()).toBe(
          'The user search took too long. Try a more specific search term.',
        );
      });
    });

    describe('on a denied error', () => {
      beforeEach(async () => {
        searchHandler.mockResolvedValue(mockAssignableUsersErrorResponse('denied'));
        createComponent();
        await search('ali');
      });

      it('shows the denied alert with no retry, and offers nothing', () => {
        expect(findSearchError().props('primaryButtonText')).toBe('');
        expect(findSearchError().text()).toBe(
          "You don't have permission to search members for this repository.",
        );
        expect(findPicker().props('dropdownItems')).toEqual([]);
        expect(findPicker().props('hideDropdownWithNoItems')).toBe(true);
        expect(findAnnouncement().text()).toBe(
          "You don't have permission to search members for this repository.",
        );
      });
    });

    it('shows the denied alert when a later error is denied', async () => {
      const { errors } = mockAssignableUsersErrorResponse('unknown');
      searchHandler.mockResolvedValue({
        ...mockAssignableUsersErrorResponse('denied'),
        errors: [...errors, ...mockAssignableUsersErrorResponse('denied').errors],
      });
      createComponent();

      await search('ali');

      expect(findSearchError().props('primaryButtonText')).toBe('');
    });

    describe('on an error that reads inherited roles only', () => {
      it.each`
        code             | message                                   | retry
        ${'unavailable'} | ${'Inherited roles could not be loaded.'} | ${'Retry'}
        ${'denied'}      | ${'Inherited roles could not be loaded.'} | ${''}
      `(
        'keeps the matches with no badge, and shows the $code alert',
        async ({ code, message, retry }) => {
          searchHandler.mockResolvedValue(mockAssignableUsersInheritedRoleErrorResponse(code));
          createComponent();

          await search('ali');

          expect(findPicker().props('dropdownItems')).toEqual([
            token({ ...morgan, inheritedRole: null }),
            token(alix),
            token(ali),
          ]);
          expect(findInheritedBadges()).toHaveLength(0);
          expect(findSearchError().text()).toBe(message);
          expect(findSearchError().props('primaryButtonText')).toBe(retry);
          expect(findAnnouncement().text()).toBe('3 members found.');
        },
      );
    });

    it.each`
      description               | response                                                             | message                                                               | retry
      ${'a request that fails'} | ${() => Promise.reject(new Error('offline'))}                        | ${'Members could not be loaded.'}                                     | ${'Retry'}
      ${'a denied error'}       | ${() => Promise.resolve(mockAssignableUsersErrorResponse('denied'))} | ${"You don't have permission to search members for this repository."} | ${''}
    `(
      'reports $description after an inherited roles error with its own message',
      async ({ response, message, retry }) => {
        searchHandler.mockResolvedValueOnce(
          mockAssignableUsersInheritedRoleErrorResponse('unavailable'),
        );
        createComponent();
        await search('ali');

        searchHandler.mockImplementationOnce(response);
        await search('alix');

        expect(findSearchError().text()).toBe(message);
        expect(findSearchError().props('primaryButtonText')).toBe(retry);
        expect(findAnnouncement().text()).toBe(message);
      },
    );

    it('clears the alert once the term is shorter than three characters', async () => {
      searchHandler.mockResolvedValue(mockAssignableUsersErrorResponse('denied'));
      createComponent();
      await search('ali');

      await search('al');

      expect(findSearchError().exists()).toBe(false);
    });

    it('shows no alert on a successful search', async () => {
      createComponent();

      await search('ali');

      expect(wrapper.findAllComponents(GlAlert)).toHaveLength(0);
    });

    it('drops the previous matches when a later search fails', async () => {
      createComponent();
      await search('ali');

      searchHandler.mockRejectedValue(new Error('offline'));
      await search('alix');

      expect(findPicker().props('dropdownItems')).toEqual([]);
      expect(findPicker().props('hideDropdownWithNoItems')).toBe(true);
      expect(findAnnouncement().text()).toBe('Members could not be loaded.');
    });

    it('shows the matches again once a search succeeds after a failure', async () => {
      searchHandler.mockRejectedValueOnce(new Error('offline'));
      createComponent();
      await search('ali');

      await search('alix');

      expect(findPicker().props('dropdownItems')).toEqual([token(morgan), token(alix), token(ali)]);
    });
  });

  describe('loading more matches', () => {
    const FIRST_CURSOR = 'dTo5MDM=';
    const SECOND_CURSOR = 'dTo5MDQ=';
    const TOO_BROAD = 'The user search took too long. Try a more specific search term.';
    const REFINE_SEARCH = 'More members match. Try a more specific search term.';
    const sam = mockAssignableUser({ id: 904, name: 'Sam Alito', username: 'sam-ali' });
    const pageWithMore = (users = mockAssignableUsers, cursor = FIRST_CURSOR) =>
      mockAssignableUsersResponse(users, undefined, mockAssignableUsersPageInfo(cursor));

    const mountAndSearch = async (firstPage) => {
      searchHandler.mockResolvedValueOnce(firstPage);
      createComponent();
      await search('ali');
    };

    const loadMore = async () => {
      findSentinel().vm.$emit('appear');
      await waitForPromises();
    };

    describe('when the first page is the last one', () => {
      beforeEach(async () => {
        await mountAndSearch(mockAssignableUsersResponse());
      });

      it('renders no sentinel', () => {
        expect(findSentinel().exists()).toBe(false);
      });
    });

    describe('when pages bring back no one', () => {
      beforeEach(async () => {
        await mountAndSearch(pageWithMore([]));
        searchHandler
          .mockResolvedValueOnce(pageWithMore([], SECOND_CURSOR))
          .mockResolvedValueOnce(mockAssignableUsersResponse([]));
      });

      it('says more members are loading, not that none match', () => {
        expect(findNoResults().text()).toBe('Loading more members…');
        expect(findAnnouncement().text()).toBe('Loading more members…');
      });

      it('shows no spinner under the text while the next page loads', async () => {
        searchHandler.mockReset().mockReturnValueOnce(new Promise(() => {}));
        findSentinel().vm.$emit('appear');
        await nextTick();

        expect(findNoResults().text()).toBe('Loading more members…');
        expect(findLoadingMore().exists()).toBe(false);
      });

      it('keeps loading, and says no match only once no page is left', async () => {
        await loadMore();

        expect(findNoResults().text()).toBe('Loading more members…');

        await loadMore();

        expect(searchHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({ after: SECOND_CURSOR }),
        );
        expect(findNoResults().text()).toBe('No matches found.');
        expect(findAnnouncement().text()).toBe('No matches found.');
      });
    });

    describe('when the first page brings back no one and the next page fails', () => {
      beforeEach(async () => {
        await mountAndSearch(pageWithMore([]));
        searchHandler.mockResolvedValueOnce(mockAssignableUsersErrorResponse('unknown'));
        await loadMore();
      });

      it('closes the dropdown instead of saying no one matches', () => {
        expect(findSearchError().text()).toBe('Members could not be loaded.');
        expect(findPicker().props('hideDropdownWithNoItems')).toBe(true);
        expect(closeDropdown).toHaveBeenCalled();
      });
    });

    describe('when more pages remain', () => {
      beforeEach(async () => {
        await mountAndSearch(pageWithMore());
      });

      describe('and the next page arrives', () => {
        beforeEach(async () => {
          searchHandler.mockResolvedValueOnce(mockAssignableUsersResponse([sam]));
          await loadMore();
        });

        it('asks for the page after the cursor the last page carried', () => {
          expect(searchHandler).toHaveBeenCalledTimes(2);
          expect(searchHandler).toHaveBeenLastCalledWith({
            organizationId: ORGANIZATION_GID,
            name: 'payment-core',
            search: 'ali',
            first: 20,
            after: FIRST_CURSOR,
          });
        });

        it('offers the members it brought back, after the ones it held', () => {
          expect(findPicker().props('dropdownItems')).toEqual([
            token(morgan),
            token(alix),
            token(ali),
            token({ ...sam.user, inheritedRole: null }),
          ]);
        });

        it('counts the members it now offers', () => {
          expect(findAnnouncement().text()).toBe('4 members found.');
        });

        it('renders no sentinel once the last page has arrived', () => {
          expect(findSentinel().exists()).toBe(false);
        });
      });

      describe('while the next page loads', () => {
        beforeEach(async () => {
          searchHandler.mockReturnValueOnce(new Promise(() => {}));
          findSentinel().vm.$emit('appear');
          await nextTick();
        });

        it('shows a spinner that screen readers skip, and no sentinel', () => {
          expect(findLoadingMore().element.closest('[aria-hidden="true"]')).not.toBeNull();
          expect(findSentinel().exists()).toBe(false);
        });

        it('announces that more members are loading', () => {
          expect(findAnnouncement().text()).toBe('Loading more members…');
        });
      });

      it('hides the spinner of a page still loading once the search changes', async () => {
        searchHandler
          .mockReturnValueOnce(new Promise(() => {}))
          .mockReturnValueOnce(new Promise(() => {}));
        findSentinel().vm.$emit('appear');
        await nextTick();
        await type('alix');
        await nextTick();

        expect(findLoadingMore().exists()).toBe(false);
      });

      it('drops a page that arrives after the search changed', async () => {
        let resolvePage;
        searchHandler
          .mockReturnValueOnce(
            new Promise((resolve) => {
              resolvePage = resolve;
            }),
          )
          .mockResolvedValueOnce(mockAssignableUsersResponse([mockAssignableUsers[1]]));

        findSentinel().vm.$emit('appear');
        await search('alix');
        resolvePage(mockAssignableUsersResponse([sam]));
        await waitForPromises();

        expect(findPicker().props('dropdownItems')).toEqual([token(alix)]);
      });

      it('offers the next page of a new search while a page of the old one still loads', async () => {
        searchHandler
          .mockReturnValueOnce(new Promise(() => {}))
          .mockResolvedValueOnce(pageWithMore([mockAssignableUsers[1]]));
        findSentinel().vm.$emit('appear');
        await nextTick();
        await search('alix');

        expect(findLoadingMore().exists()).toBe(false);
        expect(findSentinel().exists()).toBe(true);
      });

      it('drops a page of an earlier search for the same term', async () => {
        let resolvePage;
        searchHandler
          .mockReturnValueOnce(
            new Promise((resolve) => {
              resolvePage = resolve;
            }),
          )
          .mockResolvedValueOnce(pageWithMore([mockAssignableUsers[1]]))
          .mockResolvedValueOnce(pageWithMore([mockAssignableUsers[2]]));

        findSentinel().vm.$emit('appear');
        await nextTick();
        await search('alix');
        await search('ali');
        resolvePage(mockAssignableUsersResponse([sam]));
        await waitForPromises();

        expect(findPicker().props('dropdownItems')).toEqual([token(ali)]);
        expect(findSentinel().exists()).toBe(true);
      });

      describe('and the next page fails', () => {
        beforeEach(async () => {
          searchHandler.mockResolvedValueOnce(mockAssignableUsersErrorResponse('unknown'));
          await loadMore();
        });

        it('keeps the members it held, and stops loading', () => {
          expect(findPicker().props('dropdownItems')).toEqual([
            token(morgan),
            token(alix),
            token(ali),
          ]);
          expect(findSentinel().exists()).toBe(false);
          expect(closeDropdown).not.toHaveBeenCalled();
        });

        it('shows and announces the error', () => {
          expect(findSearchError().text()).toBe('Members could not be loaded.');
          expect(findAnnouncement().text()).toBe('Members could not be loaded.');
        });

        it('searches again from the first page on retry', async () => {
          searchHandler.mockResolvedValueOnce(
            mockAssignableUsersResponse([mockAssignableUsers[1]]),
          );
          findSearchError().vm.$emit('primary-action');
          await waitForPromises();

          expect(searchHandler).toHaveBeenCalledTimes(3);
          expect(searchHandler).toHaveBeenLastCalledWith({
            organizationId: ORGANIZATION_GID,
            name: 'payment-core',
            search: 'ali',
            first: 20,
          });
          expect(findPicker().props('dropdownItems')).toEqual([token(alix)]);
        });
      });

      describe('and the next page search takes too long', () => {
        beforeEach(async () => {
          searchHandler.mockResolvedValueOnce(mockAssignableUsersErrorResponse('search_too_broad'));
          await loadMore();
        });

        it('asks for a more specific term below the field, with no alert', () => {
          expect(findMembersGroup().props('state')).toBe(false);
          expect(findMembersGroup().props('invalidFeedback')).toBe(TOO_BROAD);
          expect(findPicker().props('state')).toBe(false);
          expect(findSearchError().exists()).toBe(false);
          expect(findAnnouncement().text()).toBe(TOO_BROAD);
        });

        it('keeps the members it held, and asks for a more specific term at the end of the list', () => {
          expect(findPicker().props('dropdownItems')).toHaveLength(3);
          expect(wrapper.findByTestId('member-search-too-broad').text()).toBe(TOO_BROAD);
        });
      });

      it('shows the unknown alert when the next page request fails', async () => {
        searchHandler.mockRejectedValueOnce(new Error('offline'));
        await loadMore();

        expect(findSearchError().text()).toBe('Members could not be loaded.');
        expect(findPicker().props('dropdownItems')).toHaveLength(3);
      });

      it('hides inherited badges when the next page cannot read inherited roles', async () => {
        searchHandler.mockResolvedValueOnce(
          mockAssignableUsersInheritedRoleErrorResponse('unknown'),
        );

        expect(findInheritedBadges()).toHaveLength(1);

        await loadMore();

        expect(findInheritedBadges()).toHaveLength(0);
        expect(findSearchError().text()).toBe('Inherited roles could not be loaded.');
      });

      it('shows the error of a failed page over an earlier inherited role error', async () => {
        searchHandler
          .mockResolvedValueOnce(
            mockAssignableUsersInheritedRoleErrorResponse(
              'unknown',
              mockAssignableUsersPageInfo(SECOND_CURSOR),
            ),
          )
          .mockResolvedValueOnce(mockAssignableUsersErrorResponse('unknown'));
        await loadMore();
        await loadMore();

        expect(findSearchError().text()).toBe('Members could not be loaded.');
        expect(findAnnouncement().text()).toBe('Members could not be loaded.');
      });

      describe('and five more pages leave matches unread', () => {
        beforeEach(async () => {
          for (let i = 0; i < 5; i += 1) {
            searchHandler.mockResolvedValueOnce(pageWithMore([], SECOND_CURSOR));
          }
          for (let i = 0; i < 5; i += 1) {
            // eslint-disable-next-line no-await-in-loop
            await loadMore();
          }
        });

        it('stops loading, and asks for a more specific term', () => {
          expect(searchHandler).toHaveBeenCalledTimes(6);
          expect(findSentinel().exists()).toBe(false);
          expect(wrapper.findByTestId('member-search-limit').text()).toBe(REFINE_SEARCH);
          expect(findAnnouncement().text()).toBe(REFINE_SEARCH);
        });

        it('loads more again for a new search', async () => {
          searchHandler.mockResolvedValueOnce(pageWithMore([mockAssignableUsers[1]]));
          await search('alix');

          expect(findSentinel().exists()).toBe(true);
          expect(wrapper.findByTestId('member-search-limit').exists()).toBe(false);
        });
      });
    });
  });

  describe('the role', () => {
    beforeEach(() => {
      createComponent();
    });

    it('is labeled Role, defaults to Artifact Viewer, and summarizes that role', () => {
      expect(findRoleGroup().props('label')).toBe('Role');
      expect(findRoleGroup().props('labelFor')).toBe(findRoleSelect().props('toggleId'));
      expect(findRoleSelect().props('value')).toMatchObject({ value: 'ARTIFACT_VIEWER' });
      expect(findSummary().props('role')).toBe('ARTIFACT_VIEWER');
    });

    it('offers the four roles, Admin first, each with its description', () => {
      expect(findRoleSelect().props('roles').formatted).toEqual([
        {
          value: 'ARTIFACT_ADMIN',
          text: 'Artifact Admin',
          description: 'Manage repository configuration and access.',
        },
        {
          value: 'ARTIFACT_MANAGER',
          text: 'Artifact Manager',
          description: 'Manage artifacts and repository configuration.',
        },
        {
          value: 'ARTIFACT_CONTRIBUTOR',
          text: 'Artifact Contributor',
          description: 'Publish artifacts (for example, CI jobs).',
        },
        {
          value: 'ARTIFACT_VIEWER',
          text: 'Artifact Viewer',
          description: 'Pull and browse artifacts.',
        },
      ]);
    });

    it('summarizes the role as the selection changes', async () => {
      findRoleSelect().vm.$emit('input', { value: 'ARTIFACT_ADMIN' });
      await nextTick();

      expect(findRoleSelect().props('value')).toMatchObject({ value: 'ARTIFACT_ADMIN' });
      expect(findSummary().props('role')).toBe('ARTIFACT_ADMIN');
    });
  });

  describe('adding the selected members', () => {
    beforeEach(async () => {
      createComponent();
      await watchAssignments();
      await select([alix, ali]);
      findRoleSelect().vm.$emit('input', { value: 'ARTIFACT_MANAGER' });
      await nextTick();
    });

    it('keeps the dialog in charge of closing', async () => {
      const event = await submit();

      expect(event.preventDefault).toHaveBeenCalled();
    });

    it('grants the chosen role to every selected member in one request', async () => {
      await submit();

      expect(grantHandler).toHaveBeenCalledTimes(1);
      expect(grantHandler).toHaveBeenCalledWith({
        input: {
          assignments: [
            { assigneeId: alix.id, resourceId: REPOSITORY_ID, role: 'ARTIFACT_MANAGER' },
            { assigneeId: ali.id, resourceId: REPOSITORY_ID, role: 'ARTIFACT_MANAGER' },
          ],
        },
      });
    });

    it('shows Add as loading while the grant is in flight', async () => {
      grantHandler.mockReturnValue(new Promise(() => {}));

      findModal().vm.$emit('primary', { preventDefault: jest.fn() });
      await nextTick();

      expect(findPrimaryAttributes()).toMatchObject({ loading: true });
    });

    it('stays open while the grant is in flight', async () => {
      grantHandler.mockReturnValue(new Promise(() => {}));
      findModal().vm.$emit('primary', { preventDefault: jest.fn() });
      await nextTick();
      const hideEvent = { preventDefault: jest.fn() };

      findModal().vm.$emit('hide', hideEvent);

      expect(hideEvent.preventDefault).toHaveBeenCalled();
    });

    it('can close when no grant is in flight', () => {
      const hideEvent = { preventDefault: jest.fn() };

      findModal().vm.$emit('hide', hideEvent);

      expect(hideEvent.preventDefault).not.toHaveBeenCalled();
    });

    describe('on success', () => {
      beforeEach(async () => {
        await submit();
      });

      it('toasts the count and role, with the propagation notice', () => {
        expect(mockToast.show).toHaveBeenCalledWith(
          '2 members added as Artifact Manager. Changes might not take effect right away.',
        );
      });

      it('closes', () => {
        expect(wrapper.emitted('change')).toEqual([[false]]);
        expect(findErrors().exists()).toBe(false);
      });

      it('refetches the assignments so the Direct card lists the new members', () => {
        expect(assignmentsHandler).toHaveBeenCalledTimes(2);
        expect(assignmentsHandler).toHaveBeenLastCalledWith(assignmentsVariables);
      });

      it('can close once the grant settles', () => {
        const hideEvent = { preventDefault: jest.fn() };

        findModal().vm.$emit('hide', hideEvent);

        expect(hideEvent.preventDefault).not.toHaveBeenCalled();
      });
    });

    it('keeps the cached assignments while the refetch is in flight', async () => {
      assignmentsHandler.mockReturnValue(new Promise(() => {}));

      await submit();

      expect(
        mockApollo.defaultClient.readQuery({
          query: getRepositoryRoleAssignmentsQuery,
          variables: assignmentsVariables,
        }),
      ).toEqual(assignmentsResponse.data);
    });

    it('uses the singular for one member', async () => {
      await select([alix]);
      await submit();

      expect(mockToast.show).toHaveBeenCalledWith(
        '1 member added as Artifact Manager. Changes might not take effect right away.',
      );
    });

    describe('on payload errors', () => {
      beforeEach(async () => {
        grantHandler.mockResolvedValue(
          mockBulkGrantRolesResponse([
            `Assignment 1 on resource ${REPOSITORY_ID}: User is not a member of the organization.\nAssignment 2 on resource ${REPOSITORY_ID}: User could not be found.`,
          ]),
        );

        await submit();
      });

      it('lists each error line as an item in a danger alert', () => {
        expect(findErrors().props()).toMatchObject({ variant: 'danger', dismissible: false });
        expect(findErrorLines()).toEqual([
          `Assignment 1 on resource ${REPOSITORY_ID}: User is not a member of the organization.`,
          `Assignment 2 on resource ${REPOSITORY_ID}: User could not be found.`,
        ]);
      });

      it('stays open with the selection, and shows no toast', () => {
        expect(wrapper.emitted('change')).toBeUndefined();
        expect(mockToast.show).not.toHaveBeenCalled();
        expect(findPicker().props('selectedTokens')).toEqual([token(alix), token(ali)]);
        expect(findPrimaryAttributes()).toMatchObject({ disabled: false, loading: false });
      });

      it('does not refetch the assignments', () => {
        expect(assignmentsHandler).toHaveBeenCalledTimes(1);
      });

      it('clears the alert on the next attempt', async () => {
        grantHandler.mockResolvedValue(mockBulkGrantRolesResponse());

        await submit();

        expect(findErrors().exists()).toBe(false);
        expect(wrapper.emitted('change')).toEqual([[false]]);
      });
    });

    describe('when the request fails', () => {
      const error = new Error('offline');

      beforeEach(async () => {
        grantHandler.mockRejectedValue(error);

        await submit();
      });

      it('shows a generic error and stays open', () => {
        expect(findErrorLines()).toEqual(['Something went wrong. Please try again.']);
        expect(wrapper.emitted('change')).toBeUndefined();
        expect(mockToast.show).not.toHaveBeenCalled();
      });

      it('reports the failure', () => {
        expect(Sentry.captureException).toHaveBeenCalledWith(error);
      });

      it('can close once the grant settles', () => {
        const hideEvent = { preventDefault: jest.fn() };

        findModal().vm.$emit('hide', hideEvent);

        expect(hideEvent.preventDefault).not.toHaveBeenCalled();
      });
    });
  });

  describe('once hidden', () => {
    beforeEach(async () => {
      grantHandler.mockResolvedValue(mockBulkGrantRolesResponse(['Not allowed.']));
      createComponent();
      await search('ali');
      await select([alix]);
      findRoleSelect().vm.$emit('input', { value: 'ARTIFACT_ADMIN' });
      await submit();

      findModal().vm.$emit('hidden');
      await nextTick();
    });

    it('forgets the selection, role, search, and errors', () => {
      expect(findPicker().props('selectedTokens')).toEqual([]);
      expect(findRoleSelect().props('value')).toMatchObject({ value: 'ARTIFACT_VIEWER' });
      expect(findErrors().exists()).toBe(false);
      expect(findAnnouncement().text()).toBe('');
      expect(findPicker().props('dropdownItems')).toEqual([]);
    });
  });

  it('forgets a failed search once hidden', async () => {
    searchHandler.mockRejectedValue(new Error('offline'));
    createComponent();
    await search('ali');

    findModal().vm.$emit('hidden');
    await nextTick();

    expect(findSearchError().exists()).toBe(false);
  });
});
