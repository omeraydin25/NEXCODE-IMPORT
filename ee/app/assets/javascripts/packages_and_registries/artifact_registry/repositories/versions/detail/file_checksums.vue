<script>
import { fileChecksums } from 'ee/packages_and_registries/artifact_registry/utils';
import { s__, sprintf } from '~/locale';
import ChecksumRows from './checksum_rows.vue';

export default {
  name: 'ArtifactRegistryFileChecksums',
  components: {
    ChecksumRows,
  },
  props: {
    file: {
      type: Object,
      required: true,
    },
    format: {
      type: String,
      required: true,
    },
  },
  computed: {
    checksums() {
      return fileChecksums(this.file, this.format);
    },
  },
  methods: {
    copyTitle(label) {
      return sprintf(
        s__('ArtifactRegistry|Copy %{checksum} for %{name}'),
        { checksum: label, name: this.file.fileName },
        false,
      );
    },
  },
};
</script>

<template>
  <div
    v-if="checksums.length"
    class="gl-flex gl-grow gl-flex-col gl-rounded-base gl-bg-subtle gl-shadow-inner-1-gray-100"
  >
    <checksum-rows :checksums="checksums" :copy-title="copyTitle" test-id-prefix="file-checksum" />
  </div>
</template>
