<script>
import { GlTab, GlTabs } from '@gitlab/ui';
import { s__ } from '~/locale';
import { AI_CATALOG_VIEW_IN_SCOPE, AI_CATALOG_VIEW_DISCOVER } from '../../router/constants';

export default {
  name: 'AiCatalogNamespaceNavTabs',
  components: {
    GlTab,
    GlTabs,
  },
  inject: {
    isGroupNamespace: {
      default: false,
    },
  },
  computed: {
    tabs() {
      return [
        {
          text: this.isGroupNamespace
            ? s__('AICatalog|In this group')
            : s__('AICatalog|In this project'),
          view: AI_CATALOG_VIEW_IN_SCOPE,
          active: this.$route.query.view === AI_CATALOG_VIEW_IN_SCOPE,
        },
        {
          text: s__('AICatalog|Discover'),
          view: AI_CATALOG_VIEW_DISCOVER,
          active: this.$route.query.view === AI_CATALOG_VIEW_DISCOVER,
        },
      ];
    },
  },
  methods: {
    navigateTo(view) {
      if (this.$route.query.view !== view) {
        this.$router.push({ query: { ...this.$route.query, view } });
      }
    },
  },
};
</script>

<template>
  <gl-tabs content-class="gl-py-0">
    <gl-tab
      v-for="tab in tabs"
      :key="tab.view"
      :title="tab.text"
      :active="tab.active"
      @click="navigateTo(tab.view)"
    />
  </gl-tabs>
</template>
