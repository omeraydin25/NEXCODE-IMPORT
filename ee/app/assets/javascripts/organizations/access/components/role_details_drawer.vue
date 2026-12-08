<script>
import { GlAlert, GlAvatarLabeled, GlAvatarLink, GlButton, GlDrawer, GlIcon } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { DRAWER_Z_INDEX } from '~/lib/utils/constants';
import { getContentWrapperHeight } from '~/lib/utils/dom_utils';
import { s__ } from '~/locale';
import RoleSelector from '~/members/components/role_selector.vue';
import { ACCESS_SUMMARY_I18N } from '../constants';
import grantRole from '../graphql/mutations/grant_role.mutation.graphql';

export default {
  name: 'OrganizationAccessRoleDetailsDrawer',
  components: {
    GlAlert,
    GlAvatarLabeled,
    GlAvatarLink,
    GlButton,
    GlDrawer,
    GlIcon,
    RoleSelector,
  },
  props: {
    resource: {
      type: Object,
      required: true,
    },
    member: {
      type: Object,
      required: false,
      default: null,
    },
    // UUID of the Artifact Registry namespace the role is granted on.
    resourceId: {
      type: String,
      required: true,
    },
  },
  emits: ['close', 'update-role'],
  data() {
    return {
      selectedRoleValue: null,
      isUpdating: false,
      errorMessage: null,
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
      return this.resource.roles.find(({ value }) => value === this.selectedRoleValue);
    },
    isRoleChanged() {
      return Boolean(this.member) && this.selectedRoleValue !== this.member.role;
    },
  },
  watch: {
    member: {
      immediate: true,
      // The parent rebuilds row objects on every list change, so reset only when
      // the member or their saved role changes, not on every new object.
      handler(member, previous) {
        if (member?.assignee.id !== previous?.assignee.id || member?.role !== previous?.role) {
          this.selectedRoleValue = member?.role ?? null;
          this.errorMessage = null;
        }
        // The drawer opens when a member is set. GlDrawer doesn't move focus, so land on the title.
        if (member && !previous) this.$nextTick(() => this.$refs.title?.focus());
      },
    },
  },
  methods: {
    onRoleInput({ value }) {
      this.selectedRoleValue = value;
    },
    async onUpdateRole() {
      const { member, selectedRoleValue: role } = this;

      this.isUpdating = true;
      this.errorMessage = null;

      try {
        // A grant replaces the member's existing role on the resource.
        const { data } = await this.$apollo.mutate({
          mutation: grantRole,
          variables: { assigneeId: member.assignee.id, resourceId: this.resourceId, role },
        });
        const [error] = data?.artifactRegistryRoleGrant?.errors ?? [];

        if (error) {
          this.errorMessage = error;
          return;
        }

        this.$emit('update-role', { member, role });
        this.$emit('close');
      } catch {
        this.errorMessage = s__('OrganizationAccess|The role could not be updated. Try again.');
      } finally {
        this.isUpdating = false;
      }
    },
  },
  i18n: ACCESS_SUMMARY_I18N,
  avatarSize: 48,
  roleToggleId: 'organization-access-role-details-role-toggle',
  titleId: 'organization-access-role-details-title',
  permissionsHelpPath: helpPagePath('user/permissions'),
  getContentWrapperHeight,
  DRAWER_Z_INDEX,
};
</script>

<template>
  <!-- Mounted on each open because GlDrawer reads its footer slot only once. -->
  <gl-drawer
    v-if="member"
    :header-height="$options.getContentWrapperHeight()"
    :z-index="$options.DRAWER_Z_INDEX"
    :aria-labelledby="$options.titleId"
    header-sticky
    open
    class="gl-overscroll-contain"
    @close="$emit('close')"
  >
    <template #title>
      <h2 :id="$options.titleId" ref="title" tabindex="-1" class="gl-m-0 gl-text-size-h2">
        {{ s__('OrganizationAccess|Role details') }}
      </h2>
    </template>

    <!-- A single root keeps the drawer from padding and bordering each section. -->
    <div>
      <gl-alert v-if="errorMessage" variant="danger" :dismissible="false" class="gl-mb-5">
        {{ errorMessage }}
      </gl-alert>
      <h3 class="gl-mb-3 gl-mt-0 gl-text-base">{{ s__('OrganizationAccess|Account') }}</h3>
      <gl-avatar-link :href="member.assignee.webPath" data-testid="drawer-avatar-link">
        <gl-avatar-labeled
          :size="$options.avatarSize"
          :src="member.assignee.avatarUrl"
          :entity-name="member.assignee.name"
          :label="member.assignee.name"
          :sub-label="`@${member.assignee.username}`"
        />
      </gl-avatar-link>

      <hr />

      <dl class="gl-mb-0">
        <dt class="gl-mb-3">
          <label :for="$options.roleToggleId" class="gl-mb-0">{{
            s__('OrganizationAccess|Role')
          }}</label>
        </dt>
        <dd>
          <role-selector
            :roles="roles"
            :value="selectedRole"
            :toggle-id="$options.roleToggleId"
            :header-text="s__('OrganizationAccess|Select a role')"
            @input="onRoleInput"
          />
        </dd>

        <template v-if="selectedRole">
          <dt class="gl-mb-3 gl-mt-6">{{ s__('OrganizationAccess|Description') }}</dt>
          <dd data-testid="drawer-role-description">{{ selectedRole.detailedDescription }}</dd>

          <dt class="gl-mb-3 gl-mt-6">{{ s__('OrganizationAccess|Permission summary') }}</dt>
          <dd class="gl-mb-0">
            <ul class="gl-mb-4 gl-list-none gl-p-0" data-testid="drawer-permission-summary">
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
            <gl-button
              :href="$options.permissionsHelpPath"
              icon="external-link"
              variant="link"
              target="_blank"
              data-testid="view-permissions-button"
            >
              {{ s__('OrganizationAccess|View permissions') }}
              <span class="gl-sr-only">{{ $options.i18n.newTabNote }}</span>
            </gl-button>
          </dd>
        </template>
      </dl>
    </div>

    <template #footer>
      <div>
        <gl-button
          variant="confirm"
          :disabled="!isRoleChanged"
          :loading="isUpdating"
          data-testid="update-role-button"
          @click="onUpdateRole"
        >
          {{ s__('OrganizationAccess|Update role') }}
        </gl-button>
        <gl-button
          :disabled="isUpdating"
          class="gl-ml-2"
          data-testid="cancel-button"
          @click="$emit('close')"
        >
          {{ __('Cancel') }}
        </gl-button>
      </div>
    </template>
  </gl-drawer>
</template>
