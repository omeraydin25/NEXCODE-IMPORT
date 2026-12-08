<script>
import {
  GlAlert,
  GlFormGroup,
  GlLink,
  GlModal,
  GlSprintf,
  GlTableLite,
  GlToastMixin,
} from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { __, s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import RoleSelector from '~/members/components/role_selector.vue';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import { CELL_CLASS } from '../../../constants';
import grantRepositoryRoleMutation from '../../../graphql/mutations/grant_repository_role.mutation.graphql';
import { updateGrantedRoleAssignment } from '../../../graphql/utils/cache_update';
import { ROLE_ITEMS, ROLE_NAMES } from './constants';
import RoleAccessSummary from './role_access_summary.vue';
import RolePermissionComparison from './role_permission_comparison.vue';

const ADMIN_ROLE = 'ARTIFACT_ADMIN';

export default {
  name: 'ArtifactRegistryEditAccessModal',
  components: {
    CrudComponent,
    GlAlert,
    GlFormGroup,
    GlLink,
    GlModal,
    GlSprintf,
    GlTableLite,
    RoleAccessSummary,
    RolePermissionComparison,
    RoleSelector,
  },
  mixins: [GlToastMixin],
  inject: {
    organizationAccessPath: { default: null },
  },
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
    member: {
      type: Object,
      required: false,
      default: null,
    },
    currentRole: {
      type: String,
      required: false,
      default: null,
    },
    grantedBy: {
      type: Object,
      required: false,
      default: null,
    },
    isCurrentUser: {
      type: Boolean,
      required: false,
      default: false,
    },
    inheritedRole: {
      type: String,
      required: false,
      default: null,
    },
    isInheritedRoleRead: {
      type: Boolean,
      required: false,
      default: false,
    },
    remainsAdmin: {
      type: Boolean,
      required: false,
      default: false,
    },
    returnFocus: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['change', 'hidden', 'own-role-changed'],
  data() {
    return {
      role: this.currentRole,
      errors: [],
      isSubmitting: false,
      modalId: uniqueId('edit-access-modal-'),
      roleToggleId: uniqueId('edit-access-role-'),
    };
  },
  computed: {
    memberName() {
      return this.member?.name ?? '';
    },
    title() {
      return sprintf(
        s__('ArtifactRegistry|Edit access for %{name}'),
        { name: this.memberName },
        false,
      );
    },
    selectedRole() {
      return ROLE_ITEMS.find(({ value }) => value === this.role);
    },
    showsOwnRoleWarning() {
      return (
        this.isCurrentUser &&
        !this.remainsAdmin &&
        this.currentRole === ADMIN_ROLE &&
        this.role !== ADMIN_ROLE
      );
    },
    sources() {
      const sources = [{ source: s__('ArtifactRegistry|Direct member') }];

      if (this.inheritedRole) sources.push({ inheritedRoleName: ROLE_NAMES[this.inheritedRole] });

      return sources;
    },
    showsComparison() {
      return !this.isCurrentUser && Boolean(this.inheritedRole && this.role);
    },
    showsOrganizationRole() {
      return !this.isCurrentUser && !this.isInheritedRoleRead;
    },
    primaryAction() {
      return {
        text: __('Save'),
        attributes: { variant: 'confirm', loading: this.isSubmitting },
      };
    },
  },
  watch: {
    visible(visible) {
      if (visible) {
        this.role = this.currentRole;
        this.errors = [];
      }
    },
  },
  methods: {
    onPrimary(event) {
      event.preventDefault();
      this.submit();
    },
    async submit() {
      if (this.role === this.currentRole) {
        this.$toast.show(
          sprintf(
            s__('ArtifactRegistry|No changes to access for %{name}.'),
            { name: this.memberName },
            false,
          ),
        );
        this.$emit('change', false);
        return;
      }

      const { role } = this;
      this.isSubmitting = true;
      this.errors = [];

      try {
        const errors = await this.grantRole(role);

        if (errors.length) {
          this.errors = errors;
          return;
        }

        this.$toast.show(this.successMessage(role));
        if (this.isCurrentUser) this.$emit('own-role-changed');
        this.$emit('change', false);
      } catch (error) {
        Sentry.captureException(error);
        this.errors = [__('Something went wrong. Please try again.')];
      } finally {
        this.isSubmitting = false;
      }
    },
    async grantRole(role) {
      const input = { assigneeId: this.member.id, resourceId: this.repositoryId, role };

      const { data } = await this.$apollo.mutate({
        mutation: grantRepositoryRoleMutation,
        variables: { input },
        update: updateGrantedRoleAssignment(input),
      });

      return data.grantRole.errors;
    },
    successMessage(role) {
      const roleName = ROLE_NAMES[role];
      const repository = this.repositoryName;

      return this.isCurrentUser
        ? sprintf(
            s__(
              'ArtifactRegistry|You are now %{role} for %{repository}. Changes might not take effect right away.',
            ),
            { role: roleName, repository },
            false,
          )
        : sprintf(
            s__(
              'ArtifactRegistry|%{name} is now %{role} for %{repository}. Changes might not take effect right away.',
            ),
            { name: this.memberName, role: roleName, repository },
            false,
          );
    },
    onHide(event) {
      if (this.isSubmitting) event.preventDefault();
    },
  },
  cancelAction: { text: __('Cancel') },
  roles: { formatted: ROLE_ITEMS, flatten: ROLE_ITEMS },
  fields: [
    {
      key: 'source',
      label: s__('ArtifactRegistry|Source'),
      thClass: 'sm:gl-w-31',
      tdClass: CELL_CLASS,
    },
    { key: 'role', label: s__('ArtifactRegistry|Role'), tdClass: CELL_CLASS },
  ],
};
</script>

<template>
  <gl-modal
    :return-focus="returnFocus"
    :modal-id="modalId"
    :visible="visible"
    :title="title"
    :action-primary="primaryAction"
    :action-cancel="$options.cancelAction"
    size="md"
    no-close-on-backdrop
    data-testid="edit-access-modal"
    @primary="onPrimary"
    @change="$emit('change', $event)"
    @hide="onHide"
    @hidden="$emit('hidden')"
  >
    <gl-alert
      v-if="errors.length"
      variant="danger"
      :dismissible="false"
      class="gl-mb-3"
      data-testid="edit-access-errors"
    >
      <ul v-if="errors.length > 1" class="gl-mb-0 gl-pl-5">
        <li v-for="(line, index) in errors" :key="index">{{ line }}</li>
      </ul>
      <template v-else>{{ errors[0] }}</template>
    </gl-alert>

    <gl-alert
      v-if="showsOwnRoleWarning"
      variant="warning"
      :dismissible="false"
      class="gl-mb-3"
      data-testid="own-role-warning"
    >
      <p class="gl-mb-0 gl-wrap-anywhere">
        <gl-sprintf
          :message="
            s__(
              'ArtifactRegistry|Once saved, you will no longer be able to manage access for %{repository}.',
            )
          "
        >
          <template #repository>
            <strong>{{ repositoryName }}</strong>
          </template>
        </gl-sprintf>
      </p>
      <p class="gl-mb-0">
        {{ s__('ArtifactRegistry|Only another Artifact Admin can restore your access.') }}
      </p>
    </gl-alert>

    <gl-table-lite :fields="$options.fields" :items="sources" class="gl-mb-0">
      <template #cell(source)="{ item, value }">
        <gl-sprintf
          v-if="item.inheritedRoleName"
          :message="
            s__('ArtifactRegistry|Inherited from %{linkStart}Organization access%{linkEnd}')
          "
        >
          <template #link="{ content }">
            <gl-link
              v-if="organizationAccessPath"
              :href="organizationAccessPath"
              class="gl-block"
              data-testid="edit-access-organization-access-link"
            >
              {{ content }}
            </gl-link>
            <span v-else class="gl-block">{{ content }}</span>
          </template>
        </gl-sprintf>
        <template v-else>
          <div>{{ value }}</div>
          <div v-if="grantedBy" data-testid="edit-access-granter">
            <gl-sprintf :message="s__('ArtifactRegistry|by %{name}')">
              <template #name>
                <gl-link :href="grantedBy.webPath">{{ grantedBy.name }}</gl-link>
              </template>
            </gl-sprintf>
          </div>
        </template>
      </template>

      <template #cell(role)="{ item }">
        <template v-if="item.inheritedRoleName">{{ item.inheritedRoleName }}</template>
        <gl-form-group
          v-else
          :label="s__('ArtifactRegistry|Role')"
          :label-for="roleToggleId"
          label-sr-only
          class="gl-mb-0 gl-w-full gl-max-w-full sm:gl-w-31"
        >
          <role-selector
            :roles="$options.roles"
            :value="selectedRole"
            :toggle-id="roleToggleId"
            :loading="isSubmitting"
            :header-text="s__('ArtifactRegistry|Select a role')"
            @input="role = $event.value"
          />
        </gl-form-group>
      </template>
    </gl-table-lite>

    <crud-component
      :title="s__('ArtifactRegistry|Permission summary')"
      title-tag="h3"
      is-collapsible
      :collapsed="!showsComparison"
      :body-class="{ '!gl-m-0': showsComparison }"
    >
      <role-permission-comparison
        v-if="showsComparison"
        :direct-role="role"
        :inherited-role="inheritedRole"
      />
      <role-access-summary v-else-if="role" :role="role" hide-title />
    </crud-component>

    <p
      v-if="showsOrganizationRole"
      class="gl-mb-0 gl-mt-3 gl-text-subtle"
      data-testid="edit-access-organization-role"
    >
      {{
        s__(
          "ArtifactRegistry|This member may also have a role at the organization level. Changes made here won't affect that role.",
        )
      }}
    </p>
  </gl-modal>
</template>
