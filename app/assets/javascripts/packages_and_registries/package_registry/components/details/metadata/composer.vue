<script>
import { GlSprintf } from '@gitlab/ui';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import DetailsRow from '~/vue_shared/components/registry/details_row.vue';

export default {
  name: 'MetadataComposer',
  components: {
    DetailsRow,
    GlSprintf,
    ClipboardButton,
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
    <details-row icon="information-o" padding="gl-p-4" dashed data-testid="composer-target-sha">
      <gl-sprintf :message="s__('PackageRegistry|Target SHA: %{sha}')">
        <template #sha>
          <strong>{{ packageMetadata.targetSha }}</strong>
          <clipboard-button
            :title="s__('PackageRegistry|Copy target SHA')"
            :text="packageMetadata.targetSha"
            category="tertiary"
            css-class="!gl-p-0"
          />
        </template>
      </gl-sprintf>
    </details-row>
    <details-row icon="information-o" padding="gl-p-4" data-testid="composer-json">
      <gl-sprintf
        :message="
          s__('PackageRegistry|Composer.json with license: %{license} and version: %{version}')
        "
      >
        <template #license>
          <strong>{{ packageMetadata.composerJson.license }}</strong>
        </template>
        <template #version>
          <strong>{{ packageMetadata.composerJson.version }}</strong>
        </template>
      </gl-sprintf>
    </details-row>
  </div>
</template>
