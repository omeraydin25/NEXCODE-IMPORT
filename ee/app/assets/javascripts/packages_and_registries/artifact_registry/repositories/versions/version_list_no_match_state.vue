<script>
import emptySearchSvgPath from '@gitlab/svgs/dist/illustrations/empty-state/empty-search-md.svg';
import { GlButton, GlEmptyState } from '@gitlab/ui';
import { s__ } from '~/locale';
import { isContainerFormat } from '../../utils';

export default {
  name: 'ArtifactRegistryVersionListNoMatchState',
  components: {
    GlButton,
    GlEmptyState,
  },
  props: {
    format: {
      type: String,
      required: true,
    },
  },
  emits: ['clear-filters'],
  computed: {
    description() {
      return isContainerFormat(this.format)
        ? s__('ArtifactRegistry|Edit or clear your filters to see more manifests.')
        : s__('ArtifactRegistry|Edit or clear your filters to see more versions.');
    },
  },
  emptySearchSvgPath,
};
</script>

<template>
  <gl-empty-state
    :svg-path="$options.emptySearchSvgPath"
    :title="__('No results found')"
    :description="description"
    data-testid="version-list-no-match-state"
  >
    <template #actions>
      <gl-button data-testid="clear-filters" @click="$emit('clear-filters')">
        {{ __('Clear filters') }}
      </gl-button>
    </template>
  </gl-empty-state>
</template>
