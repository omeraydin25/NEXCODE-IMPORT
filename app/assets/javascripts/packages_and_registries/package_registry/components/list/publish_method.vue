<script>
import { GlIcon, GlLink } from '@gitlab/ui';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';

export default {
  name: 'PublishMethod',
  components: {
    ClipboardButton,
    GlIcon,
    GlLink,
  },
  props: {
    pipeline: {
      type: Object,
      required: false,
      default: null,
    },
  },
  computed: {
    hasPipeline() {
      return Boolean(this.pipeline);
    },
    packageShaShort() {
      return this.pipeline?.sha?.substring(0, 8);
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-items-center">
    <template v-if="hasPipeline">
      <gl-icon name="merge-request" class="gl-mr-2" />
      <span data-testid="pipeline-ref" class="gl-mr-2">{{ pipeline.ref }}</span>

      <gl-icon name="commit" class="gl-mr-2" />
      <gl-link
        data-testid="pipeline-sha"
        :href="pipeline.commitPath"
        class="gl-mr-2 gl-underline"
        >{{ packageShaShort }}</gl-link
      >

      <clipboard-button
        :text="pipeline.sha"
        :title="__('Copy commit SHA')"
        category="tertiary"
        size="small"
      />
    </template>

    <template v-else>
      <span data-testid="manually-published">
        {{ s__('PackageRegistry|Manually published') }}
      </span>
    </template>
  </div>
</template>
