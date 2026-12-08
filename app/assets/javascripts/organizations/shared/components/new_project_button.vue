<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { s__ } from '~/locale';

export default {
  name: 'NewProjectButton',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  components: {
    GlButton,
  },
  inject: ['hasGroups', 'canCreateProject', 'newProjectPath'],
  computed: {
    showButton() {
      return this.canCreateProject && this.newProjectPath;
    },
    tooltip() {
      return this.hasGroups
        ? null
        : s__(
            'Organization|Projects are hosted/created in groups. Before creating a project, you must create a group.',
          );
    },
  },
};
</script>

<template>
  <span
    v-if="showButton"
    v-gl-tooltip
    :title="tooltip"
    data-testid="new-project-button-tooltip-container"
    ><gl-button
      :href="newProjectPath"
      :disabled="!hasGroups"
      category="primary"
      variant="confirm"
      >{{ __('New project') }}</gl-button
    ></span
  >
</template>
