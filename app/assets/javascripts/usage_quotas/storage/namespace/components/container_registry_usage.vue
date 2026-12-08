<script>
import UsageBanner from '~/vue_shared/components/usage_quotas/usage_banner.vue';
import NumberToHumanSize from '~/vue_shared/components/number_to_human_size/number_to_human_size.vue';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';
import StorageTypeWarning from '../../components/storage_type_warning.vue';

export default {
  name: 'ContainerRegistryUsage',
  components: {
    NumberToHumanSize,
    StorageTypeWarning,
    UsageBanner,
    HelpPageLink,
  },
  props: {
    containerRegistrySize: {
      type: Number,
      required: true,
    },
    containerRegistrySizeIsEstimated: {
      type: Boolean,
      required: true,
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
};
</script>
<template>
  <usage-banner :loading="loading">
    <template #left-primary-text>
      {{ s__('UsageQuota|Container registry') }}
    </template>
    <template #left-secondary-text>
      <span>
        {{
          s__('UsageQuota|Gitlab-integrated Docker container registry for storing Docker Images.')
        }}
        <help-page-link href="user/packages/container_registry/_index">
          {{ __('More information') }}
        </help-page-link>
      </span>
    </template>
    <template #right-primary-text>
      {{ s__('UsageQuota|Storage used') }}
    </template>
    <template #right-secondary-text>
      <number-to-human-size :value="containerRegistrySize" data-testid="container-registry-size" />
      <storage-type-warning v-if="containerRegistrySizeIsEstimated">
        {{
          s__(
            'UsageQuota|Precise calculation of container registry storage size is delayed because it is too large for synchronous estimation. Precise evaluation will be scheduled within 24 hours.',
          )
        }}
        <help-page-link
          href="user/packages/container_registry/reduce_container_registry_storage"
          anchor="delayed-refresh"
        >
          {{ __('Learn more.') }}
        </help-page-link>
      </storage-type-warning>
    </template>
  </usage-banner>
</template>
