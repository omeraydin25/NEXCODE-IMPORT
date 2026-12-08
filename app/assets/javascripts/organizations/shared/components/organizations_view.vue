<script>
import { GlLoadingIcon, GlEmptyState } from '@gitlab/ui';
import organizationsEmptyStateSvgPath from '@gitlab/svgs/dist/illustrations/empty-state/empty-organizations-md.svg?url';
import { s__ } from '~/locale';
import OrganizationsList from './list/organizations_list.vue';

export default {
  name: 'OrganizationsView',
  components: {
    GlLoadingIcon,
    OrganizationsList,
    GlEmptyState,
  },
  inject: ['newOrganizationUrl', 'canCreateOrganization'],
  props: {
    organizations: {
      type: Object,
      required: false,
      default: () => {},
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['next', 'prev'],
  computed: {
    nodes() {
      return this.organizations.nodes || [];
    },
    emptyStateProps() {
      const baseProps = {
        svgHeight: 144,
        svgPath: organizationsEmptyStateSvgPath,
        title: s__('Organization|Get started with organizations'),
        description: s__(
          'Organization|Create an organization to contain all of your groups and projects.',
        ),
      };

      if (this.canCreateOrganization) {
        return {
          ...baseProps,
          primaryButtonLink: this.newOrganizationUrl,
          primaryButtonText: s__('Organization|New organization'),
        };
      }

      return baseProps;
    },
  },
};
</script>

<template>
  <gl-loading-icon v-if="loading" class="gl-mt-5" size="md" />
  <organizations-list
    v-else-if="nodes.length"
    :organizations="organizations"
    class="gl-border-t"
    @prev="$emit('prev', $event)"
    @next="$emit('next', $event)"
  />
  <gl-empty-state v-else v-bind="emptyStateProps" />
</template>
