<script>
import { GlSprintf } from '@gitlab/ui';

import DetailsRow from '~/vue_shared/components/registry/details_row.vue';

export default {
  name: 'MetadataMaven',
  components: {
    DetailsRow,
    GlSprintf,
  },
  props: {
    packageMetadata: {
      type: Object,
      required: true,
    },
  },
};
</script>

<template>
  <div>
    <details-row icon="information-o" padding="gl-p-4" dashed data-testid="maven-app">
      <gl-sprintf :message="s__('PackageRegistry|App name: %{name}')">
        <template #name>
          <strong>{{ packageMetadata.appName }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
    <details-row icon="information-o" padding="gl-p-4" data-testid="maven-group">
      <gl-sprintf :message="s__('PackageRegistry|App group: %{group}')">
        <template #group>
          <strong>{{ packageMetadata.appGroup }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
  </div>
</template>
