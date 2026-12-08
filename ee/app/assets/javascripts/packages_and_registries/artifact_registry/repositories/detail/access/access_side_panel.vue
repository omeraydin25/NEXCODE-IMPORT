<script>
import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { GlAlert, GlLink, GlSprintf, GlToastMixin } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { MountingPortal } from 'portal-vue';
import { fetchPolicies } from '~/lib/graphql';
import { __, s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import { REPOSITORIES_LIST_ROUTE_NAME } from '../../../constants';
import revokeRepositoryRoleMutation from '../../../graphql/mutations/revoke_repository_role.mutation.graphql';
import getRepositoryCurrentUserAccessQuery from '../../../graphql/queries/get_repository_current_user_access.query.graphql';
import getRepositoryRoleAssignmentsQuery from '../../../graphql/queries/get_repository_role_assignments.query.graphql';
import { removeRevokedRoleAssignment } from '../../../graphql/utils/cache_update';
import AddMembersModal from './add_members_modal.vue';
import {
  ROLE_ASSIGNMENTS_ERROR_DENIED,
  ROLE_ASSIGNMENTS_ERROR_UNKNOWN,
  ROLE_NAMES,
} from './constants';
import DirectMembersCard from './direct_members_card.vue';
import EditAccessModal from './edit_access_modal.vue';
import RevokeAccessModal from './revoke_access_modal.vue';

export default {
  name: 'ArtifactRegistryAccessSidePanel',
  components: {
    AddMembersModal,
    DirectMembersCard,
    DynamicPanel,
    EditAccessModal,
    GlAlert,
    GlLink,
    GlSprintf,
    MountingPortal,
    RevokeAccessModal,
  },
  mixins: [GlToastMixin],
  inject: {
    organizationGid: { from: 'organizationGid' },
    organizationAccessPath: { default: null },
  },
  props: {
    open: {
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
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['close', 'own-role-changed'],
  data() {
    return {
      headingId: uniqueId('access-side-panel-heading-'),
      showAddMembers: false,
      addMembersTrigger: null,
      showRemoveMember: false,
      rowMember: null,
      rowIndex: null,
      rowTrigger: null,
      isRevoking: false,
      removeErrors: [],
      removedIndex: null,
      showLeaveRepository: false,
      leaveErrors: [],
      currentUserAccess: null,
      currentUserAccessErrorCode: null,
      inheritedRoleErrorCode: null,
      showEditAccess: false,
      rowRole: null,
      rowGrantedBy: null,
      rowInheritedRoleAnswer: null,
      isOwnRow: false,
      hasOwnRoleChanged: false,
    };
  },
  apollo: {
    currentUserAccess: {
      query: getRepositoryCurrentUserAccessQuery,
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
      variables() {
        return { organizationId: this.organizationGid, name: this.repositoryName };
      },
      skip() {
        return !this.open;
      },
      update: ({ organization }) =>
        organization?.artifactRegistryRepository?.currentUserAccess ?? null,
      result({ loading, error }) {
        if (!loading && !error) this.currentUserAccessErrorCode = null;
      },
      error({ graphQLErrors = [] }) {
        this.currentUserAccess = null;
        this.currentUserAccessErrorCode =
          graphQLErrors[0]?.extensions?.code ?? ROLE_ASSIGNMENTS_ERROR_UNKNOWN;
      },
    },
  },
  computed: {
    hasCurrentUserAccess() {
      return !this.$apollo.queries.currentUserAccess.loading && Boolean(this.currentUserAccess);
    },
    hasInheritedRoleError() {
      return this.inheritedRoleErrorCode !== null;
    },
    isOwnAccessKnown() {
      return this.hasCurrentUserAccess && !this.hasInheritedRoleError;
    },
    canReadInheritedRoles() {
      return this.hasCurrentUserAccess && this.currentUserAccess.canReadInheritedRoles === true;
    },
    rowInheritedRole() {
      if (this.isOwnRow) return this.isOwnAccessKnown ? this.rowInheritedRoleAnswer : null;

      return this.hasInheritedRoleError ? null : this.rowInheritedRoleAnswer;
    },
    isRowInheritedRoleRead() {
      return (
        !this.hasInheritedRoleError &&
        (Boolean(this.rowInheritedRoleAnswer) || this.canReadInheritedRoles)
      );
    },
    showsInheritedRolesAlert() {
      return this.hasInheritedRoleError || this.currentUserAccessErrorCode !== null;
    },
    showsInheritedRolesRetry() {
      return ![this.inheritedRoleErrorCode, this.currentUserAccessErrorCode].includes(
        ROLE_ASSIGNMENTS_ERROR_DENIED,
      );
    },
    ownAccess() {
      return this.isOwnAccessKnown ? this.currentUserAccess : null;
    },
    retainsAccess() {
      return this.ownAccess?.retainsAccess === true;
    },
    remainsAdmin() {
      return this.ownAccess?.remainsAdmin === true;
    },
    leaveConsequence() {
      if (!this.retainsAccess)
        return s__("ArtifactRegistry|You'll lose access to this repository.");

      return this.rowInheritedRole
        ? sprintf(
            s__("ArtifactRegistry|You'll still have access with your inherited %{role} role."),
            { role: ROLE_NAMES[this.rowInheritedRole] },
            false,
          )
        : s__("ArtifactRegistry|You'll still have access as an organization owner.");
    },
    title() {
      return sprintf(
        s__('ArtifactRegistry|Access for %{name}'),
        { name: this.repositoryName },
        false,
      );
    },
    rowMemberName() {
      return this.rowMember?.name ?? '';
    },
  },
  watch: {
    open(open) {
      if (open) {
        this.removeErrors = [];
        this.currentUserAccessErrorCode = null;
        this.inheritedRoleErrorCode = null;
        this.focus();
      }
    },
  },
  mounted() {
    document.addEventListener('keydown', this.handleKeydown);
  },
  beforeUnmount() {
    document.removeEventListener('keydown', this.handleKeydown);
  },
  methods: {
    focus() {
      this.$nextTick(() => this.$refs.panel?.$el.focus());
    },
    hasPriorEscapeHandler() {
      const active = document.activeElement;

      return (
        document.body.classList.contains('modal-open') ||
        document.querySelector('.gl-drawer') != null ||
        active?.closest('.js-editor') != null ||
        active?.closest('[contenteditable]:not([contenteditable="false"])') != null ||
        active?.tagName === 'INPUT' ||
        active?.tagName === 'TEXTAREA'
      );
    },
    handleKeydown({ key }) {
      if (key === 'Escape' && this.open && !this.hasPriorEscapeHandler()) {
        this.$emit('close');
      }
    },
    openAddMembers({ trigger }) {
      this.addMembersTrigger = trigger;
      this.showAddMembers = true;
    },
    openRemoveMember({ member, inheritedRole, index, trigger }) {
      this.rowMember = member;
      this.rowInheritedRoleAnswer = inheritedRole;
      this.isOwnRow = false;
      this.rowIndex = index;
      this.rowTrigger = trigger;
      this.showRemoveMember = true;
    },
    openEditAccess({ member, role, grantedBy, isCurrentUser, inheritedRole, trigger }) {
      this.rowMember = member;
      this.rowRole = role;
      this.rowGrantedBy = grantedBy;
      this.rowInheritedRoleAnswer = inheritedRole;
      this.isOwnRow = isCurrentUser;
      this.rowTrigger = trigger;
      this.showEditAccess = true;
    },
    closeAfterOwnRoleChange() {
      if (!this.hasOwnRoleChanged) return;

      this.hasOwnRoleChanged = false;
      // The modal returns focus to the row's control on the tick after `hidden`; the close runs after it.
      this.$nextTick(() => {
        this.$emit('own-role-changed');
        this.$emit('close');
      });
    },
    async revokeRole() {
      const input = { assigneeId: this.rowMember.id, resourceId: this.repositoryId };

      const { data } = await this.$apollo.mutate({
        mutation: revokeRepositoryRoleMutation,
        variables: { input },
        update: removeRevokedRoleAssignment(input),
      });

      return data.revokeRole.errors;
    },
    async removeMember() {
      this.isRevoking = true;
      this.removeErrors = [];

      try {
        const errors = await this.revokeRole();

        if (errors.length) {
          this.removeErrors = errors;
        } else {
          this.$toast.show(
            sprintf(
              s__(
                'ArtifactRegistry|%{name} was removed from %{repository}. Changes might not take effect right away.',
              ),
              { name: this.rowMemberName, repository: this.repositoryName },
              false,
            ),
          );
          this.removedIndex = this.rowIndex;
        }
      } catch (error) {
        Sentry.captureException(error);
        this.removeErrors = [__('Something went wrong. Please try again.')];
      } finally {
        this.isRevoking = false;
        this.showRemoveMember = false;
        this.refetchRoleAssignments();
      }
    },
    refetchRoleAssignments() {
      this.$apollo
        .getClient()
        .refetchQueries({ include: [getRepositoryRoleAssignmentsQuery] })
        .catch(() => {});
    },
    openLeaveRepository({ member, inheritedRole, trigger }) {
      this.rowMember = member;
      this.rowInheritedRoleAnswer = inheritedRole;
      this.isOwnRow = true;
      this.rowTrigger = trigger;
      this.leaveErrors = [];
      this.showLeaveRepository = true;
    },
    async leaveRepository() {
      this.isRevoking = true;
      this.leaveErrors = [];

      try {
        const errors = await this.revokeRole();

        if (!errors.length) {
          const message = sprintf(
            s__(
              'ArtifactRegistry|You left the "%{repository}" repository. Changes might not take effect right away.',
            ),
            { repository: this.repositoryName },
            false,
          );

          if (this.retainsAccess) {
            this.$toast.show(message);
            this.hasOwnRoleChanged = true;
            this.isRevoking = false;
            this.showLeaveRepository = false;
            return;
          }

          visitUrlWithAlerts(this.$router.resolve({ name: REPOSITORIES_LIST_ROUTE_NAME }).href, [
            { id: 'artifact-registry-left-repository', message, variant: 'info' },
          ]);
          return;
        }

        this.leaveErrors = errors;
      } catch (error) {
        Sentry.captureException(error);
        this.leaveErrors = [__('Something went wrong. Please try again.')];
      }

      this.isRevoking = false;
      this.refetchRoleAssignments();
    },
    retryInheritedRoles() {
      this.currentUserAccessErrorCode = null;
      this.$apollo.queries.currentUserAccess.refetch().catch(() => {});
      this.$refs.directMembers?.reloadFromFirstPage();
    },
    onRemoveMemberHidden() {
      if (this.removedIndex === null) return;

      const index = this.removedIndex;
      this.removedIndex = null;
      // The modal returns focus to the removed row's toggle on the tick after `hidden`; this runs after it.
      this.$nextTick(() => {
        if (!this.$refs.directMembers?.focusAfterRemoval(index)) this.focus();
      });
    },
  },
};
</script>

<template>
  <mounting-portal v-if="open" mount-to="#contextual-panel-portal" append>
    <dynamic-panel
      ref="panel"
      role="region"
      :aria-labelledby="headingId"
      tabindex="-1"
      data-testid="access-side-panel"
      @close="$emit('close')"
    >
      <template #header>
        <h2 :id="headingId" class="panel-header-inner-text gl-m-0" data-testid="access-heading">
          {{ title }}
        </h2>
      </template>

      <div class="gl-my-5 gl-flex gl-flex-col gl-gap-5">
        <gl-alert
          v-if="removeErrors.length"
          variant="danger"
          data-testid="remove-member-errors"
          @dismiss="removeErrors = []"
        >
          <ul v-if="removeErrors.length > 1" class="gl-mb-0 gl-pl-5">
            <li v-for="(line, index) in removeErrors" :key="index">{{ line }}</li>
          </ul>
          <template v-else>{{ removeErrors[0] }}</template>
        </gl-alert>

        <gl-alert
          v-if="showsInheritedRolesAlert"
          variant="danger"
          :dismissible="false"
          :primary-button-text="showsInheritedRolesRetry ? s__('ArtifactRegistry|Retry') : ''"
          data-testid="inherited-roles-error"
          @primary-action="retryInheritedRoles"
        >
          {{ s__('ArtifactRegistry|Inherited roles could not be loaded.') }}
        </gl-alert>

        <direct-members-card
          ref="directMembers"
          :repository-id="repositoryId"
          :permissions="permissions"
          :has-current-user-access="hasCurrentUserAccess"
          @inherited-role-error="inheritedRoleErrorCode = $event"
          @add-members="openAddMembers"
          @edit-access="openEditAccess"
          @remove-member="openRemoveMember"
          @leave-repository="openLeaveRepository"
        />
        <div class="gl-flex gl-flex-col gl-items-start gl-gap-1">
          <p class="gl-mb-0 gl-text-subtle" data-testid="organization-access-note">
            {{
              s__(
                'ArtifactRegistry|Members with a role in Organization access also have access to this repository.',
              )
            }}
          </p>
          <gl-link
            v-if="organizationAccessPath"
            :href="organizationAccessPath"
            data-testid="organization-access-link"
          >
            {{ s__('ArtifactRegistry|Manage Organization access') }}
          </gl-link>
        </div>
      </div>

      <add-members-modal
        v-model="showAddMembers"
        :repository-id="repositoryId"
        :repository-name="repositoryName"
        :return-focus="addMembersTrigger"
      />

      <edit-access-modal
        v-model="showEditAccess"
        :repository-id="repositoryId"
        :repository-name="repositoryName"
        :member="rowMember"
        :current-role="rowRole"
        :granted-by="rowGrantedBy"
        :is-current-user="isOwnRow"
        :inherited-role="rowInheritedRole"
        :is-inherited-role-read="isRowInheritedRoleRead"
        :remains-admin="remainsAdmin"
        :return-focus="rowTrigger"
        @own-role-changed="hasOwnRoleChanged = true"
        @hidden="closeAfterOwnRoleChange"
      />

      <revoke-access-modal
        v-model="showRemoveMember"
        :title="s__('ArtifactRegistry|Remove member')"
        :action-text="s__('ArtifactRegistry|Remove member')"
        :loading="isRevoking"
        :return-focus="rowTrigger"
        @confirm="removeMember"
        @hidden="onRemoveMemberHidden"
      >
        <p class="gl-mb-2 gl-wrap-anywhere" data-testid="remove-member-question">
          <gl-sprintf
            :message="
              s__('ArtifactRegistry|Are you sure you want to remove %{name} from %{repository}?')
            "
          >
            <template #name>
              <strong>{{ rowMemberName }}</strong>
            </template>
            <template #repository>
              <strong>{{ repositoryName }}</strong>
            </template>
          </gl-sprintf>
        </p>

        <p
          v-if="!isRowInheritedRoleRead"
          class="gl-mb-0"
          data-testid="remove-member-organization-role"
        >
          {{
            s__(
              "ArtifactRegistry|This member may also have a role at the organization level. Removing them here won't affect that role.",
            )
          }}
        </p>
      </revoke-access-modal>

      <revoke-access-modal
        v-model="showLeaveRepository"
        :title="s__('ArtifactRegistry|Leave repository')"
        :action-text="__('Leave')"
        :loading="isRevoking"
        :return-focus="rowTrigger"
        :errors="leaveErrors"
        @confirm="leaveRepository"
        @hidden="closeAfterOwnRoleChange"
      >
        <p class="gl-mb-2 gl-wrap-anywhere" data-testid="leave-repository-question">
          <gl-sprintf
            :message="s__('ArtifactRegistry|Are you sure you want to leave %{repository}?')"
          >
            <template #repository>
              <strong>{{ repositoryName }}</strong>
            </template>
          </gl-sprintf>
        </p>

        <p class="gl-mb-0" data-testid="leave-repository-consequence">
          {{ leaveConsequence }}
        </p>
      </revoke-access-modal>
    </dynamic-panel>
  </mounting-portal>
</template>
