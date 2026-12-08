<script>
import { GlSprintf } from '@gitlab/ui';

import DetailsRow from '~/vue_shared/components/registry/details_row.vue';

export default {
  name: 'MetadataPypi',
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
    <details-row dashed icon="information-o" padding="gl-p-4" data-testid="pypi-required-python">
      <gl-sprintf :message="s__('PackageRegistry|Required Python: %{pythonVersion}')">
        <template #pythonVersion>
          <strong>{{ packageMetadata.requiredPython }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
    <details-row dashed icon="doc-text" padding="gl-p-4" data-testid="pypi-summary">
      <gl-sprintf :message="s__('PackageRegistry|Summary: %{summary}')">
        <template #summary>
          <strong>{{ packageMetadata.summary }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
    <details-row dashed icon="doc-text" padding="gl-p-4" data-testid="pypi-keywords">
      <gl-sprintf :message="s__('PackageRegistry|Keywords: %{keywords}')">
        <template #keywords>
          <strong>{{ packageMetadata.keywords }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
    <details-row dashed icon="mail" padding="gl-p-4" data-testid="pypi-author-email">
      <gl-sprintf :message="s__('PackageRegistry|Author email: %{authorEmail}')">
        <template #authorEmail>
          <strong>{{ packageMetadata.authorEmail }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
  </div>
</template>
