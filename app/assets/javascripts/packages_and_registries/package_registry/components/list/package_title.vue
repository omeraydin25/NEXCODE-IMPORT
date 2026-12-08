<script>
import { n__ } from '~/locale';
import MetadataItem from '~/vue_shared/components/registry/metadata_item.vue';
import TitleArea from '~/vue_shared/components/registry/title_area.vue';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';

export default {
  name: 'PackageTitle',
  components: {
    MetadataItem,
    TitleArea,
  },
  mixins: [glSlotsMixin],
  props: {
    count: {
      type: Number,
      required: false,
      default: null,
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    showPackageCount() {
      return Number.isInteger(this.count);
    },
    packageCountText() {
      return n__('PackageRegistry|%d package', 'PackageRegistry|%d packages', this.count);
    },
  },
};
</script>

<template>
  <title-area :title="s__('PackageRegistry|Package registry')" :metadata-loading="isLoading">
    <template #metadata-amount>
      <metadata-item v-if="showPackageCount" icon="package" :text="packageCountText" />
    </template>
    <template v-if="glSlots()['settings-link']" #right-actions>
      <slot name="settings-link"></slot>
    </template>
  </title-area>
</template>
