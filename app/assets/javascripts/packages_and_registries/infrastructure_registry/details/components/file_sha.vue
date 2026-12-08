<script>
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import DetailsRow from '~/vue_shared/components/registry/details_row.vue';

export default {
  name: 'FileSha',
  components: {
    DetailsRow,
    ClipboardButton,
  },
  props: {
    sha: {
      type: String,
      required: true,
    },
    title: {
      type: String,
      required: true,
    },
  },
};
</script>

<template>
  <details-row dashed>
    <div class="gl-px-4">
      {{ title }}:
      {{ sha }}
      <clipboard-button
        :text="sha"
        :title="s__('PackageRegistry|Copy SHA')"
        category="tertiary"
        size="small"
      />
    </div>
  </details-row>
</template>
