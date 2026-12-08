<script>
import {
  GlAlert,
  GlAvatarLabeled,
  GlBadge,
  GlButton,
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlSprintf,
  GlTableLite,
  GlTooltipDirective,
} from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { TYPENAME_USER } from '~/graphql_shared/constants';
import { convertToGraphQLId, getIdFromGraphQLId } from '~/graphql_shared/utils';
import { fetchPolicies } from '~/lib/graphql';
import { s__, sprintf } from '~/locale';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import {
  CELL_CLASS,
  REPOSITORY_PERMISSION_CREATE_ROLE_ASSIGNMENT,
  REPOSITORY_PERMISSION_DELETE_ROLE_ASSIGNMENT,
  REPOSITORY_PERMISSION_UPDATE_ROLE_ASSIGNMENT,
} from '../../../constants';
import getRepositoryRoleAssignmentsQuery from '../../../graphql/queries/get_repository_role_assignments.query.graphql';
import { permissionAllows } from '../../../graphql/utils/permissions';
import {
  ROLE_ASSIGNMENTS_ERROR_DENIED,
  ROLE_ASSIGNMENTS_ERROR_INVALID_REQUEST,
  ROLE_ASSIGNMENTS_ERROR_UNKNOWN,
  ROLE_ASSIGNMENTS_ERROR_UNAVAILABLE,
  ROLE_ASSIGNMENTS_PAGE_SIZE,
  ROLE_NAMES,
} from './constants';

const KNOWN_ERROR_CODES = [
  ROLE_ASSIGNMENTS_ERROR_DENIED,
  ROLE_ASSIGNMENTS_ERROR_UNAVAILABLE,
  ROLE_ASSIGNMENTS_ERROR_INVALID_REQUEST,
];

const isInheritedRoleError = ({ path }) => path?.[path.length - 1] === 'inheritedRole';

const knownCode = (code) =>
  KNOWN_ERROR_CODES.includes(code) ? code : ROLE_ASSIGNMENTS_ERROR_UNKNOWN;

const inheritedRoleErrorCode = (errors = []) => {
  const error = errors.find((graphQLError) => isInheritedRoleError(graphQLError));

  return error ? knownCode(error.extensions?.code) : null;
};

// `inheritedRole` is a separate IAM read from the one that lists the rows, so its errors fail no page.
const pageErrors = (errors = []) => errors.filter((error) => !isInheritedRoleError(error));

const errorCode = (error) => knownCode(pageErrors(error?.graphQLErrors)[0]?.extensions?.code);

const rowActionsRef = (index) => `rowActions${index}`;

export default {
  name: 'ArtifactRegistryDirectMembersCard',
  components: {
    CrudComponent,
    GlAlert,
    GlAvatarLabeled,
    GlBadge,
    GlButton,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlSprintf,
    GlTableLite,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    repositoryId: {
      type: String,
      required: true,
    },
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
    hasCurrentUserAccess: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: [
    'add-members',
    'edit-access',
    'remove-member',
    'leave-repository',
    'inherited-role-error',
  ],
  data() {
    return {
      roleAssignments: undefined,
      error: null,
      inheritedRoleErrorCode: null,
      hasReloaded: false,
      isLoadingMore: false,
      rowToggleIdPrefix: uniqueId('member-actions-'),
    };
  },
  apollo: {
    roleAssignments: {
      query: getRepositoryRoleAssignmentsQuery,
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
      nextFetchPolicy: fetchPolicies.CACHE_FIRST,
      notifyOnNetworkStatusChange: true,
      errorPolicy: 'all',
      variables() {
        return { resourceId: this.repositoryId, first: ROLE_ASSIGNMENTS_PAGE_SIZE };
      },
      update: ({ artifactRegistryRoleAssignments }) => artifactRegistryRoleAssignments,
      result({ loading, error, errors }) {
        // Only a read of the first page loads, and it replaces every row.
        if (loading) this.inheritedRoleErrorCode = null;
        if (!error && !pageErrors(errors).length) this.error = null;
      },
      error(error) {
        const { graphQLErrors = [] } = error;

        this.inheritedRoleErrorCode ??= inheritedRoleErrorCode(graphQLErrors);
        if (!graphQLErrors.length || pageErrors(graphQLErrors).length) {
          this.showFirstPageError(error);
        }
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.roleAssignments.loading;
    },
    showsRows() {
      return !this.isLoading && (!this.error || this.error.onLoadMore);
    },
    rows() {
      if (!this.showsRows) return [];

      return (this.roleAssignments?.nodes ?? []).filter(({ assignee }) => assignee);
    },
    pageInfo() {
      return this.roleAssignments?.pageInfo ?? {};
    },
    showsLoadMore() {
      return this.showsRows && !this.isDenied && Boolean(this.pageInfo.hasNextPage);
    },
    count() {
      if (!this.showsRows) return null;
      if (!this.pageInfo.hasNextPage) return this.rows.length;

      return sprintf(s__('ArtifactRegistry|%{count}+'), { count: this.rows.length });
    },
    isEmpty() {
      return this.showsRows && Boolean(this.roleAssignments) && this.rows.length === 0;
    },
    isDenied() {
      return this.error?.code === ROLE_ASSIGNMENTS_ERROR_DENIED;
    },
    showsRetry() {
      if (!this.error || this.isDenied) return false;

      return !this.error.onLoadMore || this.error.code === ROLE_ASSIGNMENTS_ERROR_INVALID_REQUEST;
    },
    errorMessage() {
      return this.isDenied
        ? s__("ArtifactRegistry|You don't have permission to view access for this repository.")
        : s__('ArtifactRegistry|Direct members could not be loaded.');
    },
    hasInheritedRoleError() {
      return this.inheritedRoleErrorCode !== null;
    },
    isOwnAccessKnown() {
      return this.hasCurrentUserAccess && !this.hasInheritedRoleError;
    },
    currentUserGid() {
      return gon.current_user_id ? convertToGraphQLId(TYPENAME_USER, gon.current_user_id) : null;
    },
    canAddMembers() {
      return permissionAllows(this.permissions, REPOSITORY_PERMISSION_CREATE_ROLE_ASSIGNMENT);
    },
    canRemoveMembers() {
      return permissionAllows(this.permissions, REPOSITORY_PERMISSION_DELETE_ROLE_ASSIGNMENT);
    },
    canEditMembers() {
      return permissionAllows(this.permissions, REPOSITORY_PERMISSION_UPDATE_ROLE_ASSIGNMENT);
    },
    fields() {
      const hasActions = this.canRemoveMembers || this.rows.some(({ role }) => this.canEdit(role));

      return hasActions
        ? this.$options.fields
        : this.$options.fields.filter(({ key }) => key !== 'actions');
    },
  },
  watch: {
    inheritedRoleErrorCode(code) {
      this.$emit('inherited-role-error', code);
    },
  },
  methods: {
    showFirstPageError(error) {
      this.error = { code: errorCode(error), onLoadMore: false };
    },
    reloadFromFirstPage({ isAutomatic = false } = {}) {
      this.hasReloaded = isAutomatic;
      this.error = null;
      this.inheritedRoleErrorCode = null;
      this.$apollo.queries.roleAssignments.refetch().catch(this.showFirstPageError);
    },
    async loadMore() {
      this.isLoadingMore = true;

      try {
        const variables = {
          resourceId: this.repositoryId,
          first: ROLE_ASSIGNMENTS_PAGE_SIZE,
          after: this.pageInfo.endCursor,
        };
        // Not `fetchMore`: under `errorPolicy: 'all'` it also writes a page that failed to the cache.
        const { data, errors = [] } = await this.$apollo.query({
          query: getRepositoryRoleAssignmentsQuery,
          variables,
          fetchPolicy: fetchPolicies.NO_CACHE,
          errorPolicy: 'all',
        });

        if (pageErrors(errors).length) {
          this.handleLoadMoreError(errorCode({ graphQLErrors: errors }));
          return;
        }

        this.inheritedRoleErrorCode ??= inheritedRoleErrorCode(errors);
        this.$apollo
          .getClient()
          .writeQuery({ query: getRepositoryRoleAssignmentsQuery, variables, data });
        this.error = null;
        this.hasReloaded = false;
      } catch (error) {
        this.handleLoadMoreError(errorCode(error));
      } finally {
        this.isLoadingMore = false;
      }
    },
    handleLoadMoreError(code) {
      if (code === ROLE_ASSIGNMENTS_ERROR_INVALID_REQUEST && !this.hasReloaded) {
        this.reloadFromFirstPage({ isAutomatic: true });
        return;
      }

      this.error = { code, onLoadMore: true };
    },
    isCurrentUser(assignee) {
      return assignee.id === this.currentUserGid;
    },
    rowInheritedRole({ assignee, inheritedRole }) {
      const isKnown = this.isCurrentUser(assignee)
        ? this.isOwnAccessKnown
        : !this.hasInheritedRoleError;

      return isKnown ? inheritedRole : null;
    },
    addMembers() {
      this.$emit('add-members', { trigger: this.$refs.addMembers.$el });
    },
    roleName(role) {
      return ROLE_NAMES[role] ?? s__('ArtifactRegistry|Unavailable role');
    },
    canEdit(role) {
      return this.canEditMembers && Boolean(ROLE_NAMES[role]);
    },
    editAccessLabel({ name }) {
      return sprintf(s__('ArtifactRegistry|Edit access for %{name}'), { name }, false);
    },
    editAccessId({ id }) {
      return `${this.rowToggleIdPrefix}-edit-${getIdFromGraphQLId(id)}`;
    },
    // Resolved on click: on Vue 3 the button keeps its first click listener until another
    // attribute changes, so a listener closing over the row would send its pre-save role.
    editAccess(assigneeId) {
      const row = this.rows.find(({ assignee }) => assignee.id === assigneeId);
      const { assignee, role, grantedBy, inheritedRole } = row;

      this.$emit('edit-access', {
        member: assignee,
        role,
        grantedBy,
        isCurrentUser: this.isCurrentUser(assignee),
        inheritedRole,
        trigger: `#${this.editAccessId(assignee)}`,
      });
    },
    rowActionsLabel({ name }) {
      return sprintf(s__('ArtifactRegistry|More actions for %{name}'), { name }, false);
    },
    rowToggleId({ id }) {
      return `${this.rowToggleIdPrefix}-${getIdFromGraphQLId(id)}`;
    },
    rowAction(row, index) {
      const { assignee, inheritedRole } = row;
      const trigger = `#${this.rowToggleId(assignee)}`;

      if (this.isCurrentUser(assignee)) {
        return {
          text: s__('ArtifactRegistry|Leave repository'),
          variant: 'danger',
          action: () =>
            this.$emit('leave-repository', { member: assignee, inheritedRole, trigger }),
        };
      }

      return {
        text: s__('ArtifactRegistry|Remove member'),
        variant: 'danger',
        action: () =>
          this.$emit('remove-member', { member: assignee, inheritedRole, index, trigger }),
      };
    },
    // eslint-disable-next-line vue/no-unused-properties -- called by the side panel via $refs
    focusAfterRemoval(index) {
      const rowActions = this.$refs[rowActionsRef(Math.min(index, this.rows.length - 1))];
      const addMembers = this.$refs.addMembers?.$el;

      if (rowActions) {
        rowActions.focusToggle();
      } else if (addMembers && this.showsRows) {
        addMembers.focus();
      } else {
        return false;
      }

      return true;
    },
    rowActionsRef,
  },
  fields: [
    { key: 'member', label: s__('ArtifactRegistry|Member') },
    { key: 'role', label: s__('ArtifactRegistry|Role'), tdClass: CELL_CLASS },
    {
      key: 'actions',
      label: s__('ArtifactRegistry|Actions'),
      thClass: 'gl-text-right',
      tdClass: `${CELL_CLASS} gl-text-right`,
    },
  ],
  avatarSize: 32,
};
</script>

<template>
  <crud-component
    :title="s__('ArtifactRegistry|Direct members')"
    title-tag="h3"
    :count="count"
    :show-zero-count="showsRows"
    :is-loading="isLoading"
    body-class="!gl-m-0"
    data-testid="direct-members-card"
  >
    <template #actions>
      <gl-button
        v-if="canAddMembers"
        ref="addMembers"
        size="small"
        :disabled="!showsRows"
        data-testid="add-members"
        @click="addMembers"
      >
        {{ s__('ArtifactRegistry|Add members') }}
      </gl-button>
    </template>

    <template v-if="isEmpty" #empty>
      {{ s__('ArtifactRegistry|There are no direct members for this repository.') }}
    </template>

    <gl-alert
      v-if="error"
      variant="danger"
      :dismissible="false"
      :primary-button-text="showsRetry ? s__('ArtifactRegistry|Retry') : ''"
      class="gl-m-3"
      data-testid="direct-members-error"
      @primary-action="reloadFromFirstPage()"
    >
      {{ errorMessage }}
    </gl-alert>

    <gl-table-lite v-if="rows.length" :fields="fields" :items="rows" class="gl-mb-0">
      <template #cell(member)="{ item: { assignee } }">
        <gl-avatar-labeled
          :label="assignee.name"
          :label-link="assignee.webPath"
          :sub-label="`@${assignee.username}`"
          :src="assignee.avatarUrl"
          :entity-name="assignee.name"
          :size="$options.avatarSize"
          class="gl-wrap-anywhere"
        >
          <template v-if="isCurrentUser(assignee)" #meta>
            <gl-badge variant="success" class="gl-ml-2" data-testid="current-user-badge">
              {{ s__("ArtifactRegistry|It's you") }}
            </gl-badge>
          </template>
        </gl-avatar-labeled>
      </template>

      <template #cell(role)="{ item }">
        <div v-if="rowInheritedRole(item)" data-testid="direct-and-inherited-role">
          <gl-sprintf :message="s__('ArtifactRegistry|%{directRole}, %{inheritedRole}')">
            <template #directRole>
              <span class="gl-sr-only">{{ s__('ArtifactRegistry|Direct role:') }}</span>
              <span data-testid="direct-role">{{ roleName(item.role) }}</span>
            </template>
            <template #inheritedRole>
              <span class="sm:gl-whitespace-nowrap" data-testid="inherited-role">
                <span class="gl-sr-only">{{ s__('ArtifactRegistry|Inherited role:') }}</span>
                <span>{{ roleName(rowInheritedRole(item)) }}</span>
                <gl-badge class="gl-ml-2" aria-hidden="true" data-testid="inherited-badge">
                  {{ s__('ArtifactRegistry|Inherited') }}
                </gl-badge>
              </span>
            </template>
          </gl-sprintf>
        </div>
        <template v-else>{{ roleName(item.role) }}</template>
      </template>

      <template #cell(actions)="{ item, item: { assignee, role }, index }">
        <div class="gl-flex gl-justify-end gl-gap-2">
          <gl-button
            v-if="canEdit(role)"
            :id="editAccessId(assignee)"
            v-gl-tooltip
            :title="s__('ArtifactRegistry|Edit access')"
            :aria-label="editAccessLabel(assignee)"
            icon="pencil"
            category="tertiary"
            data-testid="edit-access"
            @click="editAccess(assignee.id)"
          />
          <gl-disclosure-dropdown
            v-if="canRemoveMembers"
            :ref="rowActionsRef(index)"
            :toggle-id="rowToggleId(assignee)"
            icon="ellipsis_v"
            :toggle-text="rowActionsLabel(assignee)"
            text-sr-only
            category="tertiary"
            no-caret
            placement="bottom-end"
            data-testid="member-actions"
          >
            <gl-disclosure-dropdown-item :item="rowAction(item, index)" />
          </gl-disclosure-dropdown>
        </div>
      </template>
    </gl-table-lite>

    <template v-if="showsLoadMore" #pagination>
      <div class="crud-pagination-container">
        <gl-button :loading="isLoadingMore" data-testid="load-more" @click="loadMore">
          {{ s__('ArtifactRegistry|Load more') }}
        </gl-button>
      </div>
    </template>
  </crud-component>
</template>
