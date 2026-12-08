<script>
import {
  GlButton,
  GlEmptyState,
  GlFilteredSearch,
  GlFilteredSearchToken,
  GlModalDirective,
} from '@gitlab/ui';
import { createAlert } from '~/alert';
import { parseErrorMessage } from '~/lib/utils/error_message';
import { n__, s__, sprintf } from '~/locale';
import { OPERATOR_IS, OPERATORS_IS } from '~/vue_shared/components/filtered_search_bar/constants';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import showGlobalToast from '~/vue_shared/plugins/global_toast';
import { MAX_MEMBERS, RESOURCES, TOKEN_TYPE_ROLE } from '../constants';
import getOrganizationArtifactRegistry from '../graphql/queries/get_organization_artifact_registry.query.graphql';
import getResourceMemberCounts from '../graphql/queries/get_resource_member_counts.query.graphql';
import getResourceMembers from '../graphql/queries/get_resource_members.query.graphql';
import InviteMembersModal, { INVITE_MEMBERS_MODAL_ID } from './invite_members_modal.vue';
import LeaveModal from './leave_modal.vue';
import MemberStats from './member_stats.vue';
import MembersTable from './members_table.vue';
import RemoveMemberModal from './remove_member_modal.vue';
import RoleDetailsDrawer from './role_details_drawer.vue';

// Codes RoleAssignmentsResolver::ERROR_CODES sets on its GraphQL errors.
const ERROR_CODE_DENIED = 'denied';
const ERROR_CODE_UNAVAILABLE = 'unavailable';

const ERROR_MESSAGE = s__(
  'OrganizationAccess|An error occurred loading members. Please refresh the page to try again.',
);
const UNAVAILABLE_MESSAGE = s__(
  'OrganizationAccess|Members could not be loaded because the access service is unavailable. Try again later.',
);
const DENIED_MESSAGE = s__("OrganizationAccess|You don't have permission to view these members.");

const roleToken = (data) => ({ type: TOKEN_TYPE_ROLE, value: { data, operator: OPERATOR_IS } });

export default {
  name: 'OrganizationAccessResourceApp',
  components: {
    GlButton,
    GlEmptyState,
    GlFilteredSearch,
    InviteMembersModal,
    LeaveModal,
    MemberStats,
    MembersTable,
    PageHeading,
    RemoveMemberModal,
    RoleDetailsDrawer,
  },
  directives: { GlModal: GlModalDirective },
  inject: ['organizationGid', 'canInviteMembers'],
  props: {
    resourceKey: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      registry: null,
      roleAssignments: null,
      counts: null,
      hasError: false,
      hasCountsError: false,
      isLoadingMore: false,
      filterValue: [],
      filters: { search: null, role: null },
      selectedMemberId: null,
      drawerFocusCallback: null,
      memberToRemove: null,
      memberLeaving: null,
    };
  },
  apollo: {
    registry: {
      query: getOrganizationArtifactRegistry,
      variables() {
        return { organizationId: this.organizationGid };
      },
      update({ organization }) {
        return organization?.artifactRegistry ?? null;
      },
      error(error) {
        this.showError(error);
      },
    },
    roleAssignments: {
      query: getResourceMembers,
      variables() {
        // A role on Artifact Central is granted on the registry namespace.
        const { role } = this.filters;
        return { resourceId: this.registry.id, roles: role ? [role] : [], first: MAX_MEMBERS };
      },
      skip() {
        return !this.registry;
      },
      update({ artifactRegistryRoleAssignments }) {
        return artifactRegistryRoleAssignments ?? null;
      },
      error(error) {
        this.showError(error);
      },
    },
    // Mocked until https://gitlab.com/gitlab-org/gitlab/-/issues/632260.
    counts: {
      query: getResourceMemberCounts,
      variables() {
        return { resourceId: this.registry.id };
      },
      skip() {
        return !this.registry;
      },
      update({ artifactRegistryRoleAssignmentCounts }) {
        return artifactRegistryRoleAssignmentCounts ?? null;
      },
      // Counts only feed the stats, so a failure hides the stats but keeps the members table.
      error(error) {
        this.hasCountsError = true;
        createAlert({ message: this.errorMessage(error), error, captureError: true });
      },
    },
  },
  computed: {
    resource() {
      return RESOURCES[this.resourceKey];
    },
    hasNoRegistry() {
      return !this.$apollo.queries.registry.loading && !this.hasError && !this.registry;
    },
    showInviteButton() {
      return (
        this.canInviteMembers &&
        !this.hasError &&
        !this.$apollo.queries.registry.loading &&
        !this.hasNoRegistry
      );
    },
    members() {
      return (this.roleAssignments?.nodes ?? []).filter((node) => node?.assignee);
    },
    hasNextPage() {
      return Boolean(this.roleAssignments?.pageInfo?.hasNextPage);
    },
    selectedMember() {
      return this.members.find(({ assignee }) => assignee.id === this.selectedMemberId) || null;
    },
    isLoadingMembers() {
      return (
        this.$apollo.queries.registry.loading ||
        (this.$apollo.queries.roleAssignments.loading && !this.isLoadingMore)
      );
    },
    isLoadingStats() {
      return this.$apollo.queries.registry.loading || this.$apollo.queries.counts.loading;
    },
    stats() {
      const {
        adminRole,
        ownerRole,
        adminStatTitle,
        adminFilterLabel,
        ownerStatTitle,
        ownerFilterLabel,
      } = this.resource;
      const countRole = (value) =>
        this.counts?.byRole.find(({ role }) => role === value)?.count || 0;

      return [
        {
          title: adminStatTitle,
          value: countRole(adminRole),
          filter: roleToken(adminRole),
          filterLabel: adminFilterLabel,
        },
        {
          title: ownerStatTitle,
          value: countRole(ownerRole),
          filter: roleToken(ownerRole),
          filterLabel: ownerFilterLabel,
        },
        {
          title: s__('OrganizationAccess|Total members'),
          value: this.counts?.total || 0,
        },
      ];
    },
    availableTokens() {
      return [
        {
          type: TOKEN_TYPE_ROLE,
          title: s__('OrganizationAccess|Role'),
          icon: 'key',
          token: GlFilteredSearchToken,
          operators: OPERATORS_IS,
          unique: true,
          options: this.resource.roles.map(({ value, text }) => ({ value, title: text })),
        },
      ];
    },
    hasActiveFilters() {
      return Object.values(this.filters).some(Boolean);
    },
    filteredMembers() {
      const { search, role } = this.filters;
      const query = search?.toLowerCase().replace(/^@/, '');

      return this.members.filter((member) => {
        if (role && member.role !== role) return false;
        if (!query) return true;

        const { name, username } = member.assignee;
        return name.toLowerCase().includes(query) || username.toLowerCase().includes(query);
      });
    },
  },
  methods: {
    showError(error) {
      this.hasError = true;
      createAlert({ message: this.errorMessage(error), error, captureError: true });
    },
    errorMessage(error) {
      const code = error?.graphQLErrors?.[0]?.extensions?.code;

      if (code === ERROR_CODE_UNAVAILABLE) return UNAVAILABLE_MESSAGE;
      if (code === ERROR_CODE_DENIED) return DENIED_MESSAGE;

      return parseErrorMessage(error, ERROR_MESSAGE);
    },
    async loadMore() {
      this.isLoadingMore = true;

      try {
        await this.$apollo.queries.roleAssignments.fetchMore({
          variables: { after: this.roleAssignments.pageInfo.endCursor },
        });
      } catch (error) {
        createAlert({ message: this.errorMessage(error), error, captureError: true });
      } finally {
        this.isLoadingMore = false;
      }
    },
    onSelectMember(member, restoreFocus) {
      this.selectedMemberId = member.assignee.id;
      this.drawerFocusCallback = restoreFocus;
    },
    onDrawerClose() {
      this.selectedMemberId = null;

      this.$nextTick(() => {
        const restoreFocus = this.drawerFocusCallback;
        this.drawerFocusCallback = null;
        restoreFocus?.();
        this.focusMembersRegionIfLost();
      });
    },
    // A re-render or a removed row can take the focus target away, so fall back to
    // the members region, not <body>.
    focusMembersRegionIfLost() {
      if (!document.activeElement || document.activeElement === document.body) {
        this.$refs.membersRegion?.focus();
      }
    },
    onRemoveModalClose() {
      this.memberToRemove = null;
      this.$nextTick(this.focusMembersRegionIfLost);
    },
    onLeaveModalClose() {
      this.memberLeaving = null;
      this.$nextTick(this.focusMembersRegionIfLost);
    },
    onInput(value) {
      this.filterValue = value;
    },
    onSubmit(terms) {
      // The `submit` payload has free text as plain strings and tokens as
      // `{ type, value: { data } }`, even with `terms-as-tokens`.
      const search = terms
        .filter((term) => typeof term === 'string')
        .map((term) => term.trim())
        .join(' ');

      this.filters = {
        search: search || null,
        role: terms.find((term) => term.type === TOKEN_TYPE_ROLE)?.value.data ?? null,
      };
    },
    onClear() {
      this.filterValue = [];
      this.filters = { search: null, role: null };
    },
    onStatFilter(token) {
      this.filterValue = [token];
      this.onSubmit([token]);
    },
    onTokenDestroy({ type }) {
      if (type === TOKEN_TYPE_ROLE) this.filters = { ...this.filters, role: null };
    },
    // Shared by every write flow: drops every cached page and filter of the members
    // list, then reloads the current one. Counts stay on the client mock, so they don't refresh.
    // The arg-less evict also drops the summary's owners entry, so the Resources table refetches.
    async refreshMembers() {
      const { cache } = this.$apollo.provider.defaultClient;

      cache.evict({ id: 'ROOT_QUERY', fieldName: 'artifactRegistryRoleAssignments' });
      cache.gc();

      try {
        await this.$apollo.queries.roleAssignments.refetch();
      } catch (error) {
        createAlert({ message: this.errorMessage(error), error, captureError: true });
      }
    },
    onInvite({ users }) {
      this.refreshMembers();
      showGlobalToast(
        n__(
          'OrganizationAccess|Member was successfully added.',
          'OrganizationAccess|Members were successfully added.',
          users.length,
        ),
      );
    },
    onUpdateRole() {
      this.refreshMembers();

      showGlobalToast(s__('OrganizationAccess|Role updated successfully.'));
    },
    closeMember({ assignee: { id } }) {
      if (this.selectedMemberId === id) {
        this.selectedMemberId = null;
        this.drawerFocusCallback = null;
        this.$nextTick(this.focusMembersRegionIfLost);
      }
    },
    onRemoveMember({ member }) {
      this.closeMember(member);
      this.memberToRemove = null;
      this.refreshMembers();

      showGlobalToast(
        s__(
          'OrganizationAccess|Member was removed. It can take up to 60 seconds for Artifact Central to apply the change.',
        ),
      );
    },
    onLeave({ member }) {
      this.closeMember(member);
      this.memberLeaving = null;
      this.refreshMembers();

      showGlobalToast(
        sprintf(
          s__(
            'OrganizationAccess|You left %{resource}. It can take up to 60 seconds for Artifact Central to apply the change.',
          ),
          { resource: this.resource.label },
        ),
      );
    },
  },
  inviteMembersModalId: INVITE_MEMBERS_MODAL_ID,
};
</script>

<template>
  <div>
    <page-heading :heading="resource.label">
      <template v-if="showInviteButton" #actions>
        <gl-button v-gl-modal="$options.inviteMembersModalId" variant="confirm">
          {{ s__('OrganizationAccess|Invite members') }}
        </gl-button>
      </template>
    </page-heading>
    <gl-empty-state
      v-if="hasNoRegistry"
      illustration-name="empty-user-md"
      :title="s__('OrganizationAccess|Artifact Central isn\'t available for this organization.')"
      :description="
        s__('OrganizationAccess|It might not be turned on, or you might not have access.')
      "
      data-testid="no-registry-empty-state"
    />
    <template v-else-if="!hasError">
      <member-stats
        v-if="!hasCountsError"
        :stats="stats"
        :loading="isLoadingStats"
        class="gl-mb-5"
        @filter="onStatFilter"
      />
      <gl-filtered-search
        :value="filterValue"
        :placeholder="s__('OrganizationAccess|Search by name or username')"
        :available-tokens="availableTokens"
        :clear-button-title="__('Clear')"
        :close-button-title="__('Close')"
        terms-as-tokens
        @input="onInput"
        @submit="onSubmit"
        @clear="onClear"
        @token-destroy="onTokenDestroy"
      />
      <div ref="membersRegion" tabindex="-1" class="gl-mt-5" data-testid="members-region">
        <members-table
          :resource="resource"
          :members="filteredMembers"
          :loading="isLoadingMembers"
          :has-active-filters="hasActiveFilters"
          @select-member="onSelectMember"
          @remove-member="memberToRemove = $event"
          @leave="memberLeaving = $event"
        />
      </div>
      <div v-if="hasNextPage && !isLoadingMembers" class="gl-mt-5 gl-flex gl-justify-center">
        <gl-button :loading="isLoadingMore" data-testid="load-more-members" @click="loadMore">
          {{ __('Load more') }}
        </gl-button>
      </div>
      <invite-members-modal
        v-if="registry"
        :resource="resource"
        :resource-id="registry.id"
        @invite="onInvite"
      />
      <role-details-drawer
        v-if="registry"
        :resource="resource"
        :resource-id="registry.id"
        :member="selectedMember"
        @close="onDrawerClose"
        @update-role="onUpdateRole"
      />
      <remove-member-modal
        v-if="registry"
        :resource="resource"
        :resource-id="registry.id"
        :member="memberToRemove"
        @close="onRemoveModalClose"
        @remove="onRemoveMember"
      />
      <leave-modal
        v-if="registry"
        :resource="resource"
        :resource-id="registry.id"
        :member="memberLeaving"
        @close="onLeaveModalClose"
        @leave="onLeave"
      />
    </template>
  </div>
</template>
