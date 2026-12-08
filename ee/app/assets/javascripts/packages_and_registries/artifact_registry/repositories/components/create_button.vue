<script>
import { GlDisclosureDropdown } from '@gitlab/ui';
import { s__ } from '~/locale';
import {
  NAMESPACE_PERMISSION_CREATE_REPOSITORY,
  REPOSITORY_NEW_HOSTED_ROUTE_NAME,
  REPOSITORY_NEW_REMOTE_ROUTE_NAME,
  REPOSITORY_NEW_VIRTUAL_ROUTE_NAME,
} from '../../constants';
import { permissionAllows } from '../../graphql/utils/permissions';

export default {
  name: 'ArtifactRegistryCreateButton',
  components: {
    GlDisclosureDropdown,
  },
  inject: {
    isRegistryReadOnly: { default: false },
  },
  props: {
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
    placement: {
      type: String,
      required: false,
      default: 'bottom-start',
    },
  },
  computed: {
    canCreate() {
      return (
        !this.isRegistryReadOnly &&
        permissionAllows(this.permissions, NAMESPACE_PERMISSION_CREATE_REPOSITORY)
      );
    },
  },
  items: [
    {
      text: s__('ArtifactRegistry|Hosted repository'),
      to: { name: REPOSITORY_NEW_HOSTED_ROUTE_NAME },
    },
    {
      text: s__('ArtifactRegistry|Remote repository'),
      to: { name: REPOSITORY_NEW_REMOTE_ROUTE_NAME },
    },
    {
      text: s__('ArtifactRegistry|Virtual repository'),
      to: { name: REPOSITORY_NEW_VIRTUAL_ROUTE_NAME },
    },
  ],
};
</script>

<template>
  <gl-disclosure-dropdown
    v-if="canCreate"
    variant="confirm"
    :placement="placement"
    :toggle-text="s__('ArtifactRegistry|New repository')"
    :items="$options.items"
  />
</template>
