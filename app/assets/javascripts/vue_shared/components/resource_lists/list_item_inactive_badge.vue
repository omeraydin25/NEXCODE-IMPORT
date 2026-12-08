<script>
import { GlBadge } from '@gitlab/ui';
import { __ } from '~/locale';

export default {
  name: 'ListItemInactiveBadge',
  components: {
    GlBadge,
  },
  props: {
    resource: {
      type: Object,
      required: true,
    },
  },
  computed: {
    isSelfDeletionInProgress() {
      return Boolean(this.resource.isSelfDeletionInProgress);
    },
    isPendingDeletion() {
      return Boolean(this.resource.markedForDeletion);
    },
    isArchived() {
      return this.resource.archived;
    },
    inactiveBadge() {
      if (this.isSelfDeletionInProgress) {
        return {
          variant: 'warning',
          text: __('Deletion in progress'),
        };
      }

      if (this.isPendingDeletion) {
        return {
          variant: 'warning',
          text: __('Pending deletion'),
        };
      }

      if (this.isArchived) {
        return {
          variant: 'info',
          text: __('Archived'),
        };
      }

      return null;
    },
  },
};
</script>

<template>
  <gl-badge v-if="inactiveBadge" :variant="inactiveBadge.variant">{{
    inactiveBadge.text
  }}</gl-badge>
</template>
