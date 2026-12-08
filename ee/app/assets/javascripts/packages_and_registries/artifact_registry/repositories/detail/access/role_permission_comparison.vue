<script>
import { GlIcon, GlTableLite } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { CELL_CLASS } from '../../../constants';
import { ROLE_NAMES } from './constants';

const PERMISSIONS = [
  { key: 'read_artifact', label: s__('ArtifactRegistry|Read artifact') },
  { key: 'create_artifact', label: s__('ArtifactRegistry|Create artifact') },
  { key: 'delete_artifact', label: s__('ArtifactRegistry|Delete artifact') },
  { key: 'read_repository', label: s__('ArtifactRegistry|Read repository') },
  { key: 'update_repository', label: s__('ArtifactRegistry|Update repository') },
  { key: 'delete_repository', label: s__('ArtifactRegistry|Delete repository') },
  { key: 'manage_repository_access', label: s__('ArtifactRegistry|Manage repository access') },
  { key: 'create_repository_upstream', label: s__('ArtifactRegistry|Create repository upstream') },
  { key: 'update_repository_upstream', label: s__('ArtifactRegistry|Update repository upstream') },
  { key: 'delete_repository_upstream', label: s__('ArtifactRegistry|Delete repository upstream') },
];

const VIEWER_PERMISSIONS = ['read_artifact', 'read_repository'];

const CONTRIBUTOR_PERMISSIONS = [...VIEWER_PERMISSIONS, 'create_artifact'];

const MANAGER_PERMISSIONS = [
  ...CONTRIBUTOR_PERMISSIONS,
  'delete_artifact',
  'update_repository',
  'create_repository_upstream',
  'update_repository_upstream',
  'delete_repository_upstream',
];

const ROLE_PERMISSIONS = {
  ARTIFACT_VIEWER: VIEWER_PERMISSIONS,
  ARTIFACT_CONTRIBUTOR: CONTRIBUTOR_PERMISSIONS,
  ARTIFACT_MANAGER: MANAGER_PERMISSIONS,
  ARTIFACT_ADMIN: PERMISSIONS.map(({ key }) => key),
};

export default {
  name: 'ArtifactRegistryRolePermissionComparison',
  components: {
    GlIcon,
    GlTableLite,
  },
  props: {
    directRole: {
      type: String,
      required: true,
    },
    inheritedRole: {
      type: String,
      required: true,
    },
  },
  computed: {
    fields() {
      return [
        { key: 'permission', label: s__('ArtifactRegistry|Permissions'), tdClass: CELL_CLASS },
        {
          key: 'direct',
          label: sprintf(s__('ArtifactRegistry|Direct: %{role}'), {
            role: ROLE_NAMES[this.directRole],
          }),
          tdClass: CELL_CLASS,
        },
        {
          key: 'inherited',
          label: sprintf(s__('ArtifactRegistry|Organization access: %{role}'), {
            role: ROLE_NAMES[this.inheritedRole],
          }),
          tdClass: CELL_CLASS,
        },
      ];
    },
    items() {
      const holds = (role, key) => (ROLE_PERMISSIONS[role] ?? []).includes(key);

      return PERMISSIONS.map(({ key, label }) => ({
        permission: label,
        direct: holds(this.directRole, key),
        inherited: holds(this.inheritedRole, key),
      }));
    },
  },
};
</script>

<template>
  <gl-table-lite
    :fields="fields"
    :items="items"
    class="gl-mb-0"
    data-testid="role-permission-comparison"
  >
    <template #cell(permission)="{ value }">{{ value }}</template>
    <template #cell()="{ field, value }">
      <span :data-testid="field.key">
        <gl-icon v-if="value" name="check" variant="subtle" />
        <span class="gl-sr-only">{{
          value ? s__('ArtifactRegistry|Allowed') : s__('ArtifactRegistry|Not allowed')
        }}</span>
      </span>
    </template>
  </gl-table-lite>
</template>
