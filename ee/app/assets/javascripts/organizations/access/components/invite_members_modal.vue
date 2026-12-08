<script>
import { GlAlert, GlButton, GlCard, GlFormGroup, GlIcon, GlModal, GlSprintf } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { __, s__ } from '~/locale';
import RoleSelector from '~/members/components/role_selector.vue';
import { ACCESS_SUMMARY_I18N } from '../constants';
import bulkGrantRoles from '../graphql/mutations/bulk_grant_roles.mutation.graphql';
import OrganizationUsersSelect from './organization_users_select.vue';

export const INVITE_MEMBERS_MODAL_ID = 'organization-access-invite-members-modal';

export default {
  name: 'OrganizationAccessInviteMembersModal',
  components: {
    GlAlert,
    GlButton,
    GlCard,
    GlFormGroup,
    GlIcon,
    GlModal,
    GlSprintf,
    OrganizationUsersSelect,
    RoleSelector,
  },
  props: {
    resource: {
      type: Object,
      required: true,
    },
    // UUID of the Artifact Registry namespace the roles are granted on.
    resourceId: {
      type: String,
      required: true,
    },
  },
  emits: ['invite'],
  data() {
    return {
      selectedUsers: [],
      roleValue: this.resource.defaultRole,
      isSubmitting: false,
      errorMessages: [],
      // Remounts the picker so a reopened modal starts empty.
      selectKey: 0,
    };
  },
  computed: {
    roleItems() {
      return this.resource.roles.map(({ value, text, description }) => ({
        value,
        text,
        description,
      }));
    },
    roles() {
      return { formatted: this.roleItems, flatten: this.roleItems };
    },
    selectedRole() {
      return this.resource.roles.find(({ value }) => value === this.roleValue);
    },
    actionPrimary() {
      return {
        text: s__('OrganizationAccess|Invite'),
        attributes: {
          variant: 'confirm',
          disabled: !this.selectedUsers.length,
          loading: this.isSubmitting,
        },
      };
    },
    actionCancel() {
      return { text: __('Cancel'), attributes: { disabled: this.isSubmitting } };
    },
  },
  methods: {
    onRoleInput({ value }) {
      this.roleValue = value;
    },
    async onPrimary(event) {
      // Stay open until the grant succeeds, so an error can be shown here.
      event.preventDefault();
      if (this.isSubmitting) return;
      this.isSubmitting = true;
      this.errorMessages = [];

      const users = this.selectedUsers;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: bulkGrantRoles,
          variables: {
            assignments: users.map(({ id }) => ({
              assigneeId: id,
              resourceId: this.resourceId,
              role: this.roleValue,
            })),
          },
        });
        const errors = data?.artifactRegistryRoleBulkGrant?.errors ?? [];

        if (errors.length) {
          this.errorMessages = errors;
          return;
        }

        this.$emit('invite', { users, role: this.roleValue });
        // Clear before hide(): onHide would otherwise cancel this close.
        this.isSubmitting = false;
        this.$refs.modal.hide();
      } catch {
        this.errorMessages = [s__('OrganizationAccess|Members could not be invited. Try again.')];
      } finally {
        this.isSubmitting = false;
      }
    },
    // Closing mid-request would reset the form under a grant that may still fail or succeed.
    onHide(event) {
      if (this.isSubmitting) event.preventDefault();
    },
    reset() {
      this.selectedUsers = [];
      this.roleValue = this.resource.defaultRole;
      this.errorMessages = [];
      this.selectKey += 1;
    },
  },
  i18n: ACCESS_SUMMARY_I18N,
  modalId: INVITE_MEMBERS_MODAL_ID,
  usersInputId: 'organization-access-invite-members-input',
  roleToggleId: 'organization-access-invite-members-role',
  rolesHelpPath: helpPagePath('user/permissions'),
};
</script>

<template>
  <gl-modal
    ref="modal"
    :modal-id="$options.modalId"
    :title="s__('OrganizationAccess|Invite members')"
    :action-primary="actionPrimary"
    :action-cancel="actionCancel"
    @primary="onPrimary"
    @hide="onHide"
    @hidden="reset"
  >
    <gl-alert
      v-if="errorMessages.length"
      variant="danger"
      :dismissible="false"
      class="gl-mb-5"
      data-testid="invite-error"
    >
      <!-- The service joins per-assignment errors with newlines in one string. -->
      <span v-if="errorMessages.length === 1" class="gl-whitespace-pre-line">{{
        errorMessages[0]
      }}</span>
      <ul v-else class="gl-m-0 gl-pl-5">
        <li v-for="msg in errorMessages" :key="msg" class="gl-whitespace-pre-line">{{ msg }}</li>
      </ul>
    </gl-alert>
    <p>
      <gl-sprintf :message="s__('OrganizationAccess|You\'re inviting members to %{resource}.')">
        <template #resource>
          <strong>{{ resource.label }}</strong>
        </template>
      </gl-sprintf>
    </p>
    <gl-form-group
      :label="s__('OrganizationAccess|GitLab usernames')"
      :label-for="$options.usersInputId"
    >
      <organization-users-select
        :key="selectKey"
        :toggle-id="$options.usersInputId"
        @input="selectedUsers = $event"
      />
    </gl-form-group>
    <gl-form-group :label="s__('OrganizationAccess|Role')" :label-for="$options.roleToggleId">
      <template #description>
        <gl-button
          :href="$options.rolesHelpPath"
          icon="external-link"
          variant="link"
          target="_blank"
          data-testid="what-are-roles-link"
        >
          {{ s__('OrganizationAccess|What are roles?') }}
          <span class="gl-sr-only">{{ $options.i18n.newTabNote }}</span>
        </gl-button>
      </template>
      <role-selector
        :roles="roles"
        :value="selectedRole"
        :toggle-id="$options.roleToggleId"
        :header-text="s__('OrganizationAccess|Select a role')"
        @input="onRoleInput"
      />
    </gl-form-group>
    <gl-card data-testid="access-summary">
      <template #header>
        <h3 class="gl-m-0 gl-text-base">{{ s__('OrganizationAccess|Permission summary') }}</h3>
      </template>
      <ul class="gl-m-0 gl-list-none gl-p-0">
        <li
          v-for="{ text, allowed } in selectedRole.accessSummary"
          :key="text"
          class="gl-mb-3 gl-flex gl-gap-3 last:gl-mb-0"
        >
          <gl-icon
            :name="allowed ? 'check' : 'close'"
            :aria-label="allowed ? $options.i18n.allowed : $options.i18n.notAllowed"
            class="gl-shrink-0"
          />
          <span>{{ text }}</span>
        </li>
      </ul>
    </gl-card>
  </gl-modal>
</template>
