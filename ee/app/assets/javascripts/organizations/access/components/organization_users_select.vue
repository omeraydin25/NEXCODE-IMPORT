<script>
import { GlAvatar, GlCollapsibleListbox } from '@gitlab/ui';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import { s__, sprintf } from '~/locale';
import searchOrganizationUsers from '../graphql/queries/search_organization_users.query.graphql';

const MAX_RESULTS = 20;

export default {
  name: 'OrganizationAccessUsersSelect',
  components: { GlAvatar, GlCollapsibleListbox },
  inject: ['organizationGid'],
  props: {
    toggleId: {
      type: String,
      required: true,
    },
  },
  emits: ['input'],
  data() {
    return {
      search: '',
      organizationUsers: [],
      selectedIds: [],
      // Kept so a selected user stays listed and named after a new search.
      selectedUsers: {},
      hasError: false,
    };
  },
  apollo: {
    organizationUsers: {
      query: searchOrganizationUsers,
      variables() {
        return {
          organizationId: this.organizationGid,
          search: this.search || null,
          first: MAX_RESULTS,
        };
      },
      debounce: DEFAULT_DEBOUNCE_AND_THROTTLE_MS,
      update({ organization }) {
        return (organization?.organizationUsers?.nodes ?? [])
          .map((node) => node?.user)
          .filter(Boolean);
      },
      error() {
        this.hasError = true;
      },
    },
  },
  computed: {
    isSearching() {
      return this.$apollo.queries.organizationUsers.loading;
    },
    items() {
      const found = new Set(this.organizationUsers.map(({ id }) => id));
      const selected = this.selectedIds
        .filter((id) => !found.has(id))
        .map((id) => this.selectedUsers[id]);

      return [...selected, ...this.organizationUsers].map((user) => ({
        value: user.id,
        text: user.name,
        user,
      }));
    },
    toggleText() {
      const names = this.selectedIds.map((id) => this.selectedUsers[id].name);

      if (!names.length) return s__('OrganizationAccess|Select members');
      if (names.length <= 2) return names.join(', ');

      return sprintf(s__('OrganizationAccess|%{names}, and %{count} more'), {
        names: names.slice(0, 2).join(', '),
        count: names.length - 2,
      });
    },
    noResultsText() {
      return this.hasError
        ? s__('OrganizationAccess|Members could not be searched. Try again later.')
        : s__('OrganizationAccess|No matching organization members.');
    },
  },
  methods: {
    onSearch(search) {
      this.hasError = false;
      this.search = search.trim();
    },
    onSelect(ids) {
      const known = Object.fromEntries(this.items.map(({ value, user }) => [value, user]));

      this.selectedIds = ids;
      this.selectedUsers = Object.fromEntries(ids.map((id) => [id, known[id]]));
      this.$emit(
        'input',
        ids.map((id) => this.selectedUsers[id]),
      );
    },
  },
};
</script>

<template>
  <gl-collapsible-listbox
    :toggle-id="toggleId"
    :items="items"
    :selected="selectedIds"
    :toggle-text="toggleText"
    :searching="isSearching"
    :no-results-text="noResultsText"
    :search-placeholder="s__('OrganizationAccess|Search by name or username')"
    multiple
    searchable
    block
    @search="onSearch"
    @select="onSelect"
  >
    <template #list-item="{ item }">
      <div class="gl-flex gl-items-center gl-gap-3">
        <gl-avatar :size="24" :src="item.user.avatarUrl" :entity-name="item.user.name" :alt="''" />
        <span class="gl-flex gl-flex-col">
          <span>{{ item.user.name }}</span>
          <span class="gl-text-subtle">@{{ item.user.username }}</span>
        </span>
      </div>
    </template>
  </gl-collapsible-listbox>
</template>
