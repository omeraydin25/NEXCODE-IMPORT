<script>
import { s__ } from '~/locale';
import PageHeading from '~/vue_shared/components/page_heading.vue';

// Creates a dashboard, or edits the one with the given `id`.
export default {
  name: 'GitlabIntelligenceDashboardBuilder',
  components: {
    PageHeading,
  },
  props: {
    id: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    heading() {
      return this.id
        ? s__('GitLabIntelligence|Edit dashboard')
        : s__('GitLabIntelligence|New dashboard');
    },
  },
};
</script>

<template>
  <page-heading :heading="heading" />
</template>
