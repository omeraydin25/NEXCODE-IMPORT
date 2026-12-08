<script>
import { GlAlert, GlSkeletonLoader } from '@gitlab/ui';
import ArtifactsEmptyState from './artifacts_empty_state.vue';
import ArtifactsTable from './artifacts_table.vue';

export default {
  name: 'ArtifactRegistryArtifactsSection',
  components: {
    ArtifactsEmptyState,
    ArtifactsTable,
    GlAlert,
    GlSkeletonLoader,
  },
  props: {
    name: {
      type: String,
      required: true,
    },
    format: {
      type: String,
      required: true,
    },
    kind: {
      type: String,
      required: true,
    },
    artifacts: {
      type: Array,
      required: false,
      default: () => [],
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    hasError: {
      type: Boolean,
      required: false,
      default: false,
    },
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
  },
  computed: {
    hasEmptyState() {
      return !this.artifacts.length;
    },
  },
};
</script>

<template>
  <gl-skeleton-loader v-if="loading" :lines="3" data-testid="artifacts-skeleton" />

  <gl-alert
    v-else-if="hasError"
    variant="danger"
    :dismissible="false"
    data-testid="artifacts-error"
  >
    {{ s__('ArtifactRegistry|Failed to load artifacts.') }}
  </gl-alert>

  <artifacts-empty-state v-else-if="hasEmptyState" :name="name" :format="format" :kind="kind" />

  <artifacts-table
    v-else
    :artifacts="artifacts"
    :format="format"
    :kind="kind"
    :name="name"
    :permissions="permissions"
  />
</template>
