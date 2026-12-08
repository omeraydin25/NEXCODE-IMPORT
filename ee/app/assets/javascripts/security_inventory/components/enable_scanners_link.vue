<script>
import { GlLink } from '@gitlab/ui';
import { groupSecurityConfigurationPath } from 'ee/lib/utils/path_helpers/group';
import { ENABLE_SCANNERS_ROUTE } from '../constants';

export default {
  name: 'EnableScannersLink',
  components: {
    GlLink,
  },
  props: {
    fullPath: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    enableScannersPath() {
      if (!this.fullPath) return null;
      return `${groupSecurityConfigurationPath(this.fullPath)}${ENABLE_SCANNERS_ROUTE}`;
    },
  },
};
</script>

<template>
  <gl-link v-if="enableScannersPath" :href="enableScannersPath" data-testid="enable-scanners-link">
    {{ s__('SecurityInventory|Enable scanners') }}
  </gl-link>
</template>
