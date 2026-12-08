<script>
import { GlSprintf } from '@gitlab/ui';

import DetailsRow from '~/vue_shared/components/registry/details_row.vue';

export default {
  name: 'MetadataConan',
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
    <details-row icon="information-o" padding="gl-p-4" data-testid="conan-recipe">
      <gl-sprintf :message="s__('PackageRegistry|Recipe: %{recipe}')">
        <template #recipe>{{ packageMetadata.recipe }}</template>
      </gl-sprintf>
    </details-row>
  </div>
</template>
