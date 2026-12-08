<script>
import { GlEmptyState } from '@gitlab/ui';
import EMPTY_SUBGROUP_SVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-projects-md.svg?url';

export default {
  name: 'EmptyStateEE',
  components: {
    GlEmptyState,
  },
  inject: ['newProjectPath'],
  EMPTY_SUBGROUP_SVG,
};
</script>

<template>
  <gl-empty-state
    :title="s__('SecurityInventory|No projects found')"
    :description="
      s__('SecurityInventory|Add projects to this group to start tracking their security posture.')
    "
    :svg-path="$options.EMPTY_SUBGROUP_SVG"
    :svg-height="150"
    :primary-button-text="__('New Project')"
    :primary-button-link="newProjectPath"
  />
</template>
