<script>
import { MountingPortal } from 'portal-vue';
import { uniqueId } from 'lodash-es';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';

// The page declares the sidebar with `panel_sidebar` in HAML, so the panel renders it on the
// server. This only fills it.
export default {
  name: 'PanelSidebarPortal',
  components: {
    MountingPortal,
  },
  mixins: [glSlotsMixin],
  data() {
    return {
      bodySelector: null,
      actionsSelector: null,
    };
  },
  mounted() {
    const panelView = this.$el.closest(this.$options.panelSelector);
    this.bodySelector = this.getTargetSelector(panelView, this.$options.bodySelector);
    this.actionsSelector = this.getTargetSelector(panelView, this.$options.actionsSelector);
  },
  methods: {
    getTargetSelector(panelView, selector) {
      const target = panelView?.querySelector(selector);
      if (!target) return null;

      if (!target.id) target.id = uniqueId('panel-sidebar-portal-target-');
      return `#${target.id}`;
    },
  },
  panelSelector: '.js-paneled-view',
  bodySelector: '.js-panel-sidebar-body',
  actionsSelector: '.js-panel-sidebar-actions-portal-target',
};
</script>

<template>
  <div hidden>
    <mounting-portal v-if="bodySelector && glSlots().default" :mount-to="bodySelector" append>
      <template v-if="glSlots().default" #default><slot /></template>
    </mounting-portal>
    <mounting-portal v-if="actionsSelector && glSlots().actions" :mount-to="actionsSelector" append>
      <template v-if="glSlots().actions" #default><slot name="actions" /></template>
    </mounting-portal>
  </div>
</template>
