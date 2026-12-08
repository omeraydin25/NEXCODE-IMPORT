<script>
import PersistedRadioGroup from '~/vue_shared/components/registry/persisted_radio_group.vue';

export default {
  name: 'InstallationMethod',
  components: {
    PersistedRadioGroup,
  },
  props: {
    packageType: {
      type: String,
      required: true,
    },
    options: {
      type: Array,
      required: true,
    },
  },
  emits: ['change'],
  computed: {
    storageKey() {
      return `package_${this.packageType}_installation_instructions`;
    },
  },
};
</script>

<template>
  <div class="gl-mb-5">
    <persisted-radio-group
      :storage-key="storageKey"
      :options="options"
      :label="s__('PackageRegistry|Installation Method')"
      @change="$emit('change', $event)"
    />
  </div>
</template>
