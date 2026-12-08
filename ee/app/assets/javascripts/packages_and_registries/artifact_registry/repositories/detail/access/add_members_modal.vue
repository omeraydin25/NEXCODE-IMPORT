<script>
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
  GlToastMixin,
  GlTokenSelector,
} from '@gitlab/ui';
import { debounce, uniqueId } from 'lodash-es';
import { fetchPolicies } from '~/lib/graphql';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import { __, n__, s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import RoleSelector from '~/members/components/role_selector.vue';
import bulkGrantRepositoryRolesMutation from '../../../graphql/mutations/bulk_grant_repository_roles.mutation.graphql';
import getRepositoryAssignableUsersQuery from '../../../graphql/queries/get_repository_assignable_users.query.graphql';
import getRepositoryRoleAssignmentsQuery from '../../../graphql/queries/get_repository_role_assignments.query.graphql';
import {
  ROLE_ASSIGNMENTS_ERROR_DENIED,
  ROLE_ASSIGNMENTS_ERROR_SEARCH_TOO_BROAD,
  ROLE_ASSIGNMENTS_ERROR_UNKNOWN,
  ROLE_ITEMS,
  ROLE_NAMES,
} from './constants';
import RoleAccessSummary from './role_access_summary.vue';

const DEFAULT_ROLE = 'ARTIFACT_VIEWER';

// `assignableUsers(search:)` only matches partial terms of three characters or more.
const MIN_SEARCH_LENGTH = 3;

const SEARCH_PAGE_SIZE = 20;

const MAX_LOAD_MORE_COUNT = 5;

const assignableUsersOf = (data) => data?.organization?.artifactRegistryRepository?.assignableUsers;

const toMember = ({ user, inheritedRole }) => ({
  id: user.id,
  name: user.name,
  username: user.username,
  avatarUrl: user.avatarUrl,
  inheritedRole,
});

const isInheritedRoleError = ({ path }) => path?.[path.length - 1] === 'inheritedRole';

const searchErrorCode = (errors) =>
  [ROLE_ASSIGNMENTS_ERROR_DENIED, ROLE_ASSIGNMENTS_ERROR_SEARCH_TOO_BROAD].find((code) =>
    errors.some((error) => error.extensions?.code === code),
  ) ?? ROLE_ASSIGNMENTS_ERROR_UNKNOWN;

export default {
  name: 'ArtifactRegistryAddMembersModal',
  components: {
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
    RoleAccessSummary,
    RoleSelector,
  },
  mixins: [GlToastMixin],
  inject: ['organizationGid'],
  model: {
    prop: 'visible',
    event: 'change',
  },
  props: {
    visible: {
      type: Boolean,
      required: true,
    },
    repositoryId: {
      type: String,
      required: true,
    },
    repositoryName: {
      type: String,
      required: true,
    },
    returnFocus: {
      type: HTMLElement,
      required: false,
      default: null,
    },
  },
  emits: ['change'],
  data() {
    return {
      members: [],
      search: '',
      debouncedSearch: '',
      selectedMembers: [],
      role: DEFAULT_ROLE,
      errors: [],
      isSubmitting: false,
      hasSearchFailed: false,
      searchError: null,
      hasInheritedRoleError: false,
      pageInfo: {},
      isLoadingMore: false,
      loadMoreCount: 0,
      announcement: '',
      modalId: uniqueId('add-members-modal-'),
      memberInputId: uniqueId('add-members-search-'),
      roleToggleId: uniqueId('add-members-role-'),
    };
  },
  apollo: {
    members: {
      query: getRepositoryAssignableUsersQuery,
      // A cached result can still offer a member granted a role since it was read.
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
      errorPolicy: 'all',
      variables() {
        return {
          organizationId: this.organizationGid,
          name: this.repositoryName,
          search: this.debouncedSearch,
          first: SEARCH_PAGE_SIZE,
        };
      },
      skip() {
        return this.debouncedSearch.length < MIN_SEARCH_LENGTH;
      },
      update: (data) => (assignableUsersOf(data)?.nodes ?? []).map((node) => toMember(node)),
      result({ data, loading, error, errors = [] }) {
        if (loading || error || !errors.every((e) => isInheritedRoleError(e))) return;

        this.pageInfo = assignableUsersOf(data)?.pageInfo ?? {};
        this.loadMoreCount = 0;
        this.cancelLoadMore();
        this.hasSearchFailed = false;
        this.hasInheritedRoleError = errors.length > 0;
        this.searchError = errors.length ? searchErrorCode(errors) : null;
        if (!this.isSearchPending) {
          this.announcement = this.resultsAnnouncement;
        }
      },
      error({ graphQLErrors = [] }) {
        const searchErrors = graphQLErrors.filter((error) => !isInheritedRoleError(error));
        if (graphQLErrors.length && !searchErrors.length) return;

        this.hasSearchFailed = true;
        this.hasInheritedRoleError = false;
        this.pageInfo = {};
        this.searchError = searchErrorCode(searchErrors);
        this.announcement = this.searchAnnouncementError;
        this.$refs.memberPicker?.closeDropdown();
      },
    },
  },
  computed: {
    selectedRole() {
      return ROLE_ITEMS.find(({ value }) => value === this.role);
    },
    searchTerm() {
      return this.search.trim();
    },
    isSearchable() {
      return this.searchTerm.length >= MIN_SEARCH_LENGTH;
    },
    isSearchPending() {
      return this.isSearchable && this.searchTerm !== this.debouncedSearch;
    },
    isSearching() {
      return this.isSearchPending || this.$apollo.queries.members.loading;
    },
    candidates() {
      if (!this.isSearchable || this.isSearching || this.hasSearchFailed) return [];

      const selectedIds = this.selectedMembers.map(({ id }) => id);

      return this.members.filter(({ id }) => !selectedIds.includes(id));
    },
    hasNextPage() {
      return Boolean(this.pageInfo.hasNextPage);
    },
    hasReachedLoadMoreLimit() {
      return this.hasNextPage && this.loadMoreCount >= MAX_LOAD_MORE_COUNT;
    },
    showsNextPageSentinel() {
      return (
        this.hasNextPage &&
        this.isSearchable &&
        !this.isSearching &&
        !this.hasSearchFailed &&
        !this.isLoadingMore &&
        !this.hasReachedLoadMoreLimit
      );
    },
    noResultsText() {
      if (this.hasReachedLoadMoreLimit) return this.$options.i18n.refineSearch;
      if (this.hasNextPage) return this.$options.i18n.loadingMore;

      return s__('ArtifactRegistry|No matches found.');
    },
    resultsAnnouncement() {
      if (!this.candidates.length) return this.noResultsText;
      if (this.hasReachedLoadMoreLimit) return this.$options.i18n.refineSearch;
      return this.$options.i18n.membersFound(this.candidates.length);
    },
    isSearchTooBroad() {
      return this.searchError === ROLE_ASSIGNMENTS_ERROR_SEARCH_TOO_BROAD;
    },
    showsSearchErrorAlert() {
      return Boolean(this.searchError) && !this.isSearchTooBroad;
    },
    searchErrorMessage() {
      if (this.hasInheritedRoleError)
        return s__('ArtifactRegistry|Inherited roles could not be loaded.');

      if (this.searchError === ROLE_ASSIGNMENTS_ERROR_DENIED)
        return s__(
          "ArtifactRegistry|You don't have permission to search members for this repository.",
        );

      return s__('ArtifactRegistry|Members could not be loaded.');
    },
    showsSearchRetry() {
      return this.searchError !== ROLE_ASSIGNMENTS_ERROR_DENIED;
    },
    searchAnnouncementError() {
      return this.isSearchTooBroad ? this.$options.i18n.searchTooBroad : this.searchErrorMessage;
    },
    placeholder() {
      return this.selectedMembers.length ? '' : s__('ArtifactRegistry|Search by name or username');
    },
    primaryAction() {
      return {
        text: s__('ArtifactRegistry|Add'),
        attributes: {
          variant: 'confirm',
          disabled: this.selectedMembers.length === 0,
          loading: this.isSubmitting,
        },
      };
    },
  },
  watch: {
    isSearchable(searchable) {
      if (!searchable) {
        this.updateDebouncedSearch.cancel();
        this.debouncedSearch = '';
        this.members = [];
        this.pageInfo = {};
        this.cancelLoadMore();
        this.resetSearchErrors();
      }
    },
  },
  created() {
    this.updateDebouncedSearch = debounce(() => {
      this.debouncedSearch = this.searchTerm;
    }, DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
  },
  beforeUnmount() {
    this.updateDebouncedSearch.cancel();
  },
  methods: {
    onSearchInput(term) {
      this.search = term;
      if (this.isSearchPending) {
        this.resetSearchErrors();
        this.cancelLoadMore();
        this.debouncedSearch = '';
      }
      this.updateDebouncedSearch();
    },
    async retrySearch() {
      this.announcement = '';

      try {
        await this.$apollo.queries.members.refetch();
      } catch {
        return;
      }

      await this.$nextTick();
      this.$refs.memberPicker?.focusTextInput();
    },
    // A page can hold fewer users than asked for while more match, so keep loading while the end
    // of the list is in view. Not `fetchMore`: it sets the query loading, which empties the list,
    // then refetches the first page under network-only.
    async loadMore() {
      const search = this.debouncedSearch;
      const request = {};
      this.loadMoreRequest = request;
      this.isLoadingMore = true;
      this.loadMoreCount += 1;
      this.announcement = this.$options.i18n.loadingMore;

      try {
        const { data, errors = [] } = await this.$apollo.query({
          query: getRepositoryAssignableUsersQuery,
          variables: {
            organizationId: this.organizationGid,
            name: this.repositoryName,
            search,
            first: SEARCH_PAGE_SIZE,
            after: this.pageInfo.endCursor,
          },
          fetchPolicy: fetchPolicies.NO_CACHE,
          errorPolicy: 'all',
        });
        if (request !== this.loadMoreRequest) return;

        const searchErrors = errors.filter((error) => !isInheritedRoleError(error));
        if (searchErrors.length) {
          this.showLoadMoreError(searchErrors);
          return;
        }

        const page = assignableUsersOf(data);
        const knownIds = new Set(this.members.map(({ id }) => id));

        if (errors.length) {
          this.hasInheritedRoleError = true;
          this.searchError = searchErrorCode(errors);
        }
        this.members = [
          ...this.members,
          ...(page?.nodes ?? [])
            .map((node) => toMember(node))
            .filter(({ id }) => !knownIds.has(id)),
        ];
        this.pageInfo = page?.pageInfo ?? {};
        this.announcement = this.resultsAnnouncement;
      } catch ({ graphQLErrors = [] }) {
        if (request === this.loadMoreRequest) this.showLoadMoreError(graphQLErrors);
      } finally {
        if (request === this.loadMoreRequest) this.cancelLoadMore();
      }
    },
    // A new result set drops the page that loads for the old one, even when the term is the same.
    cancelLoadMore() {
      this.loadMoreRequest = null;
      this.isLoadingMore = false;
    },
    showLoadMoreError(errors) {
      this.pageInfo = {};
      this.hasInheritedRoleError = false;
      this.searchError = searchErrorCode(errors);
      this.announcement = this.searchAnnouncementError;
      if (!this.candidates.length) this.$refs.memberPicker?.closeDropdown();
    },
    resetSearchErrors() {
      this.hasSearchFailed = false;
      this.searchError = null;
      this.hasInheritedRoleError = false;
    },
    showsInheritedBadge({ inheritedRole }) {
      return Boolean(inheritedRole) && !this.hasInheritedRoleError;
    },
    onPrimary(event) {
      event.preventDefault();
      this.submit();
    },
    async submit() {
      this.isSubmitting = true;
      this.errors = [];

      try {
        const errors = await this.grantRoles();

        if (errors.length) {
          this.errors = errors.flatMap((error) => error.split('\n'));
          return;
        }

        this.$toast.show(this.successMessage());
        this.$emit('change', false);
      } catch (error) {
        Sentry.captureException(error);
        this.errors = [__('Something went wrong. Please try again.')];
      } finally {
        this.isSubmitting = false;
      }
    },
    async grantRoles() {
      const assignments = this.selectedMembers.map(({ id }) => ({
        assigneeId: id,
        resourceId: this.repositoryId,
        role: this.role,
      }));

      const { data } = await this.$apollo.mutate({
        mutation: bulkGrantRepositoryRolesMutation,
        variables: { input: { assignments } },
        // A refetch keeps the Direct members rows until the new page arrives, unlike an eviction.
        refetchQueries: ({ data: result }) =>
          result.bulkGrantRoles.errors.length ? [] : [getRepositoryRoleAssignmentsQuery],
      });

      return data.bulkGrantRoles.errors;
    },
    successMessage() {
      const count = this.selectedMembers.length;

      return sprintf(
        this.$options.i18n.membersAdded(count),
        { count, role: ROLE_NAMES[this.role] },
        false,
      );
    },
    onMemberSearchEscape(event) {
      if (event.target.getAttribute('aria-expanded') !== 'true') this.$refs.modal.hide();
    },
    onHide(event) {
      if (this.isSubmitting) event.preventDefault();
    },
    onHidden() {
      this.selectedMembers = [];
      this.role = DEFAULT_ROLE;
      this.errors = [];
      this.updateDebouncedSearch.cancel();
      this.search = '';
      this.debouncedSearch = '';
      this.announcement = '';
      this.pageInfo = {};
      this.loadMoreCount = 0;
      this.cancelLoadMore();
      this.resetSearchErrors();
    },
  },
  cancelAction: { text: __('Cancel') },
  roles: { formatted: ROLE_ITEMS, flatten: ROLE_ITEMS },
  avatarSize: 32,
  tokenAvatarSize: 16,
  i18n: {
    loadingMore: s__('ArtifactRegistry|Loading more members…'),
    refineSearch: s__('ArtifactRegistry|More members match. Try a more specific search term.'),
    searchTooBroad: s__(
      'ArtifactRegistry|The user search took too long. Try a more specific search term.',
    ),
    membersFound: (count) =>
      n__('ArtifactRegistry|%d member found.', 'ArtifactRegistry|%d members found.', count),
    membersAdded: (count) =>
      n__(
        'ArtifactRegistry|%{count} member added as %{role}. Changes might not take effect right away.',
        'ArtifactRegistry|%{count} members added as %{role}. Changes might not take effect right away.',
        count,
      ),
  },
};
</script>

<template>
  <gl-modal
    ref="modal"
    :return-focus="returnFocus"
    :modal-id="modalId"
    :visible="visible"
    :title="s__('ArtifactRegistry|Add members')"
    :action-primary="primaryAction"
    :action-cancel="$options.cancelAction"
    size="sm"
    no-close-on-backdrop
    data-testid="add-members-modal"
    @primary="onPrimary"
    @change="$emit('change', $event)"
    @hide="onHide"
    @hidden="onHidden"
  >
    <p class="gl-wrap-anywhere" data-testid="add-members-intro">
      <gl-sprintf
        :message="s__(`ArtifactRegistry|You're adding members to the %{name} repository.`)"
      >
        <template #name>
          <strong>{{ repositoryName }}</strong>
        </template>
      </gl-sprintf>
    </p>

    <gl-alert
      v-if="errors.length"
      variant="danger"
      :dismissible="false"
      class="gl-mb-5"
      data-testid="add-members-errors"
    >
      <ul class="gl-mb-0 gl-pl-5">
        <li v-for="(line, index) in errors" :key="index">{{ line }}</li>
      </ul>
    </gl-alert>

    <gl-alert
      v-if="showsSearchErrorAlert"
      variant="danger"
      :dismissible="false"
      :primary-button-text="showsSearchRetry ? s__('ArtifactRegistry|Retry') : ''"
      class="gl-mb-5"
      data-testid="member-search-error"
      @primary-action="retrySearch"
    >
      {{ searchErrorMessage }}
    </gl-alert>

    <gl-form-group
      :label="s__('ArtifactRegistry|Organization members')"
      :label-for="memberInputId"
      :description="s__('ArtifactRegistry|Select from GitLab usernames.')"
      :state="isSearchTooBroad ? false : null"
      :invalid-feedback="isSearchTooBroad ? $options.i18n.searchTooBroad : ''"
    >
      <!-- GlTokenSelector stops Esc from reaching the modal, so close it here unless its dropdown is open. -->
      <div @keydown.esc.capture="onMemberSearchEscape">
        <gl-token-selector
          ref="memberPicker"
          :selected-tokens="selectedMembers"
          :dropdown-items="candidates"
          :loading="isSearching"
          :hide-dropdown-with-no-items="!isSearchable || hasSearchFailed || Boolean(searchError)"
          :placeholder="placeholder"
          :state="isSearchTooBroad ? false : null"
          :text-input-attrs="{ id: memberInputId, 'data-testid': 'member-search' }"
          menu-class="gl-w-auto gl-min-w-full"
          data-testid="member-picker"
          @text-input="onSearchInput"
          @input="selectedMembers = $event"
        >
          <template #token-content="{ token }">
            <gl-avatar
              v-if="token.avatarUrl"
              :src="token.avatarUrl"
              :size="$options.tokenAvatarSize"
              :alt="''"
            />
            {{ token.name }}
          </template>

          <template #dropdown-item-content="{ dropdownItem }">
            <div class="gl-flex gl-items-center gl-justify-between gl-gap-3">
              <gl-avatar-labeled
                :src="dropdownItem.avatarUrl"
                :entity-name="dropdownItem.name"
                :label="dropdownItem.name"
                :sub-label="`@${dropdownItem.username}`"
                :size="$options.avatarSize"
              />
              <gl-badge
                v-if="showsInheritedBadge(dropdownItem)"
                variant="info"
                data-testid="inherited-member-badge"
              >
                {{ s__('ArtifactRegistry|Inherited member') }}
              </gl-badge>
            </div>
          </template>

          <template #no-results-content>{{ noResultsText }}</template>

          <template #dropdown-footer>
            <gl-intersection-observer v-if="showsNextPageSentinel" @appear="loadMore" />
            <template v-if="candidates.length">
              <li v-if="isLoadingMore && !isSearching" aria-hidden="true">
                <gl-loading-icon size="sm" class="gl-my-3" />
              </li>
              <li
                v-else-if="hasReachedLoadMoreLimit"
                aria-hidden="true"
                data-testid="member-search-limit"
              >
                <div class="gl-px-5 gl-py-3 gl-text-subtle">{{ $options.i18n.refineSearch }}</div>
              </li>
              <li
                v-else-if="isSearchTooBroad"
                aria-hidden="true"
                data-testid="member-search-too-broad"
              >
                <div class="gl-px-5 gl-py-3 gl-text-subtle">{{ $options.i18n.searchTooBroad }}</div>
              </li>
            </template>
          </template>
        </gl-token-selector>
      </div>
    </gl-form-group>

    <gl-form-group :label="s__('ArtifactRegistry|Role')" :label-for="roleToggleId">
      <role-selector
        :roles="$options.roles"
        :value="selectedRole"
        :toggle-id="roleToggleId"
        :header-text="s__('ArtifactRegistry|Select a role')"
        @input="role = $event.value"
      />
    </gl-form-group>

    <role-access-summary :role="role" />

    <span
      class="gl-sr-only"
      aria-live="polite"
      aria-atomic="true"
      data-testid="member-search-announcement"
      >{{ announcement }}</span
    >
  </gl-modal>
</template>
