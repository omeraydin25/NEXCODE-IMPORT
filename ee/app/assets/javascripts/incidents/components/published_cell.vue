<script>
import { GlIcon } from '@gitlab/ui';

export default {
  name: 'PublishedCell',
  components: {
    GlIcon,
  },
  props: {
    statusPagePublishedIncident: {
      type: Boolean,
      required: false,
      default: null,
    },
    unPublished: {
      type: String,
      required: true,
    },
  },
};
</script>
<template>
  <div data-testid="published-cell">
    <gl-icon
      v-if="statusPagePublishedIncident"
      name="status_success"
      :aria-label="s__('IncidentManagement|Published to status page')"
      variant="success"
    />
    <div v-else>{{ unPublished }}</div>
  </div>
</template>
