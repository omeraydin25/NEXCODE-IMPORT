<script>
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import glAbilitiesMixin from '~/vue_shared/mixins/gl_abilities_mixin';
import ErrorsAlert from '~/vue_shared/components/errors_alert.vue';
import AiCatalogListHeader from 'ee/ai/catalog/components/ai_catalog_list_header.vue';
import { getRegistryItem, itemTypeValidator } from 'ee/ai/catalog/item_type_registry';
import { canCreateAiCatalogAgent, canCreateAiCatalogFlow } from 'ee/ai/catalog/permissions';
import AiCatalogNamespaceNavTabs from '../components/catalog/ai_catalog_namespace_nav_tabs.vue';
import StateNavTabs from '../components/catalog/state_nav_tabs.vue';

export default {
  name: 'AiItemsIndex',
  components: {
    ErrorsAlert,
    AiCatalogListHeader,
    AiCatalogNamespaceNavTabs,
    StateNavTabs,
  },
  mixins: [glFeatureFlagsMixin(), glAbilitiesMixin()],
  props: {
    // Not set on the unified AI Catalog routes, which list every item type.
    itemType: {
      type: String,
      required: false,
      default: null,
      validator: itemTypeValidator,
    },
  },
  data() {
    return {
      errors: [],
      errorTitle: null,
    };
  },
  computed: {
    showUnifiedViews() {
      return Boolean(this.glFeatures.aiCatalogUnifiedViews);
    },
    itemRegistry() {
      return this.itemType ? getRegistryItem(this.itemType) : null;
    },
    canAdmin() {
      return Boolean(this.glAbilities.adminAiCatalogItem);
    },
    canCreate() {
      const options = { glAbilities: this.glAbilities };
      if (this.itemRegistry) {
        return this.itemRegistry.canCreateFn?.(options) ?? false;
      }
      return canCreateAiCatalogAgent(options) || canCreateAiCatalogFlow(options);
    },
  },
  methods: {
    handleError({ title = null, errors }) {
      this.errorTitle = title;
      this.errors = errors;
    },
    dismissErrors() {
      this.errors = [];
      this.errorTitle = null;
    },
  },
};
</script>

<template>
  <div>
    <ai-catalog-list-header
      :heading="itemRegistry && itemRegistry.pageTitle"
      :can-admin="canAdmin"
      :can-create="canCreate"
      new-button-variant="default"
    />
    <errors-alert class="gl-mt-5" :title="errorTitle" :errors="errors" @dismiss="dismissErrors" />

    <ai-catalog-namespace-nav-tabs v-if="showUnifiedViews" />
    <state-nav-tabs v-else :item-type="itemType" @error="handleError" />
  </div>
</template>
