<script>
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import DetailsRow from '~/vue_shared/components/registry/details_row.vue';

export default {
  name: 'ArtifactRegistryChecksumRows',
  components: {
    ClipboardButton,
    DetailsRow,
  },
  props: {
    checksums: {
      type: Array,
      required: true,
    },
    copyTitle: {
      type: Function,
      required: true,
    },
    testIdPrefix: {
      type: String,
      required: true,
    },
  },
};
</script>

<template>
  <details-row
    v-for="(checksum, index) in checksums"
    :key="checksum.key"
    :dashed="index < checksums.length - 1"
    :data-testid="`${testIdPrefix}-${checksum.key}`"
  >
    <div class="gl-flex gl-items-start gl-gap-3 gl-px-4">
      <span class="gl-shrink-0 gl-text-subtle" data-testid="checksum-label">
        {{ checksum.label }}:
      </span>
      <span class="gl-font-monospace gl-wrap-anywhere" data-testid="checksum-value">
        {{ checksum.value }}
      </span>
      <clipboard-button
        :text="checksum.value"
        :title="copyTitle(checksum.label)"
        category="tertiary"
        size="small"
        class="gl-shrink-0"
      />
    </div>
  </details-row>
</template>
