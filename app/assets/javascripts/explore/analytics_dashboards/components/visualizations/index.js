import { defineAsyncComponent } from 'vue';
/**
 * Registers FOSS-resolvable visualizations.
 *
 * EE adds licensed visualizations via the matching `ee/...` file, which
 * spreads this registry into its own. Consumers should resolve this module
 * through the `ee_else_ce` webpack alias so the EE override is picked up
 * automatically in EE builds.
 */

export default {
  AreaChart: defineAsyncComponent(() => import('./area_chart.vue')),
  DataTable: defineAsyncComponent(() => import('./data_table/data_table.vue')),
  Glql: defineAsyncComponent(() => import('./glql.vue')),
  LineChart: defineAsyncComponent(() => import('./line_chart.vue')),
  SingleStat: defineAsyncComponent(() => import('./single_stat.vue')),
};
