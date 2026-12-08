<script>
import { GlAvatar, GlCollapsibleListbox, GlLoadingIcon, GlButton } from '@gitlab/ui';
import { debounce } from 'lodash-es';
import axios from '~/lib/utils/axios_utils';
import { s__, __ } from '~/locale';
import { autocompleteUsersPath } from '~/lib/utils/path_helpers/autocomplete';
import alertSetAssignees from '../../graphql/mutations/alert_set_assignees.mutation.graphql';
import SidebarAssignee from './sidebar_assignee.vue';

const DATA_REFETCH_DELAY = 250;
const UNASSIGNED_VALUE = '';

export default {
  name: 'SidebarAssignees',
  components: {
    GlAvatar,
    GlCollapsibleListbox,
    GlLoadingIcon,
    GlButton,
    SidebarAssignee,
  },
  props: {
    projectId: {
      type: String,
      required: true,
    },
    projectPath: {
      type: String,
      required: true,
    },
    alert: {
      type: Object,
      required: true,
    },
    isEditable: {
      type: Boolean,
      required: false,
      default: true,
    },
  },
  emits: ['alert-error', 'toggle-sidebar'],
  data() {
    return {
      isDropdownShowing: false,
      isDropdownSearching: false,
      isUpdating: false,
      search: '',
      users: [],
    };
  },
  computed: {
    currentUser() {
      return gon?.current_username;
    },
    userName() {
      return this.alert?.assignees?.nodes[0]?.username;
    },
    userFullName() {
      return this.alert?.assignees?.nodes[0]?.name;
    },
    userImg() {
      return this.alert?.assignees?.nodes[0]?.avatarUrl;
    },
    sortedUsers() {
      return this.users
        .map((user) => ({ ...user, active: this.isActive(user.username) }))
        .sort((a, b) => (a.active === b.active ? 0 : a.active ? -1 : 1)); // eslint-disable-line no-nested-ternary
    },
    dropdownClass() {
      return this.isDropdownShowing ? '' : 'gl-hidden';
    },
    dropDownTitle() {
      return this.userName ?? __('Select assignee');
    },
    items() {
      if (!this.users.length) {
        return [];
      }

      return [
        {
          text: __('Unassigned'),
          textSrOnly: true,
          options: [{ value: UNASSIGNED_VALUE, text: __('Unassigned') }],
        },
        {
          text: __('Assignee'),
          options: this.sortedUsers.map((user) => ({
            value: user.username,
            text: user.name,
            user,
          })),
        },
      ];
    },
    selected() {
      return this.userName ?? UNASSIGNED_VALUE;
    },
  },
  watch: {
    search: debounce(function debouncedUserSearch() {
      this.updateAssigneesDropdown();
    }, DATA_REFETCH_DELAY),
  },
  mounted() {
    this.updateAssigneesDropdown();
  },
  methods: {
    hideDropdown() {
      this.isDropdownShowing = false;
    },
    toggleFormDropdown() {
      this.isDropdownShowing = !this.isDropdownShowing;

      if (this.isDropdownShowing) {
        this.$refs.dropdown.open();
      }
    },
    onSearch(search) {
      this.search = search.trim();
    },
    isActive(name) {
      return this.alert.assignees.nodes.some(({ username }) => username === name);
    },
    updateAssigneesDropdown() {
      this.isDropdownSearching = true;
      return axios
        .get(autocompleteUsersPath({ format: 'json' }), {
          params: {
            search: this.search,
            per_page: 20,
            active: true,
            current_user: true,
            project_id: this.projectId,
          },
        })
        .then(({ data }) => {
          this.users = data;
        })
        .catch(() => {
          this.$emit(
            'alert-error',
            s__(
              'AlertManagement|There was an error while updating the assignees list. Please try again.',
            ),
          );
        })
        .finally(() => {
          this.isDropdownSearching = false;
        });
    },
    updateAlertAssignees(assignees) {
      this.isUpdating = true;
      this.$apollo
        .mutate({
          mutation: alertSetAssignees,
          variables: {
            iid: this.alert.iid,
            assigneeUsernames: [assignees],
            fullPath: this.projectPath,
          },
        })
        .then(({ data: { issuableSetAssignees: { errors } = [] } = {} } = {}) => {
          this.hideDropdown();

          if (errors[0]) {
            this.$emit(
              'alert-error',
              `${s__(
                'AlertManagement|This assignee cannot be assigned to this alert.',
              )} ${errors[0]}.`,
            );
          }
        })
        .catch(() => {
          this.$emit(
            'alert-error',
            s__(
              'AlertManagement|There was an error while updating the assignees of the alert. Please try again.',
            ),
          );
        })
        .finally(() => {
          this.isUpdating = false;
        });
    },
  },
};
</script>

<template>
  <div>
    <p class="gl-mb-2 gl-flex gl-justify-between gl-leading-20 gl-text-default">
      {{ __('Assignee') }}
      <gl-button
        v-if="isEditable"
        ref="editButton"
        data-testid="edit-button"
        category="tertiary"
        size="small"
        class="!gl-text-default"
        @click="toggleFormDropdown"
        @keydown.esc="hideDropdown"
      >
        {{ __('Edit') }}
      </gl-button>
    </p>

    <gl-collapsible-listbox
      ref="dropdown"
      :class="dropdownClass"
      :toggle-text="dropDownTitle"
      :header-text="__('Select assignees')"
      :items="items"
      :selected="selected"
      :searching="isDropdownSearching"
      :search-placeholder="__('Search users')"
      :no-results-text="__('No Matching Results')"
      positioning-strategy="fixed"
      searchable
      block
      @search="onSearch"
      @select="updateAlertAssignees"
      @hidden="hideDropdown"
    >
      <template #list-item="{ item }">
        <sidebar-assignee v-if="item.user" :user="item.user" />
        <template v-else>{{ item.text }}</template>
      </template>
    </gl-collapsible-listbox>

    <gl-loading-icon v-if="isUpdating" size="sm" :inline="true" />
    <div
      v-else-if="!isDropdownShowing"
      class="hide-collapsed value gl-m-0"
      :class="{ 'no-value': !userName }"
    >
      <div v-if="userName" class="gl-mt-2 gl-inline-flex" data-testid="assigned-users">
        <span class="gl-relative gl-mr-4">
          <gl-avatar :src="userImg" :size="32" :alt="userName" />
        </span>
        <span class="gl-flex gl-flex-col gl-overflow-hidden">
          <strong class="dropdown-menu-user-full-name">
            {{ userFullName }}
          </strong>
          <span class="dropdown-menu-user-username">@{{ userName }}</span>
        </span>
      </div>
      <span v-else class="gl-flex gl-items-center gl-leading-normal">
        {{ __('None') }} -
        <gl-button
          class="gl-ml-2"
          href="#"
          category="tertiary"
          variant="link"
          size="small"
          data-testid="unassigned-users"
          @click="updateAlertAssignees(currentUser)"
        >
          {{ __('assign yourself') }}
        </gl-button>
      </span>
    </div>
  </div>
</template>
