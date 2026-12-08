<script>
import { GlCollapse, GlIcon } from '@gitlab/ui';
import ReportItem, { GRAPHQL_TYPENAMES } from './report_item_graphql.vue';

export default {
  name: 'GenericReportSectionGraphql',
  components: {
    GlCollapse,
    GlIcon,
    ReportItem,
  },
  props: {
    reportItems: {
      type: Array,
      required: true,
    },
  },
  data() {
    return {
      showSection: true,
    };
  },
  computed: {
    itemsToRender() {
      return this.reportItems.filter(({ type }) => GRAPHQL_TYPENAMES.includes(type));
    },
  },
  methods: {
    toggleShowSection() {
      this.showSection = !this.showSection;
    },
  },
};
</script>
<template>
  <section v-if="itemsToRender.length > 0">
    <header class="gl-inline-flex gl-cursor-pointer gl-items-center" @click="toggleShowSection">
      <gl-icon name="chevron-lg-right" class="gl-mr-2" :class="{ 'gl-rotate-90': showSection }" />
      <h3 class="!gl-my-0 gl-text-lg">
        {{ s__('Vulnerability|Evidence') }}
      </h3>
    </header>
    <gl-collapse :visible="showSection">
      <div class="generic-report-container" data-testid="reports">
        <div
          v-for="(item, index) in itemsToRender"
          :key="index"
          class="generic-report-row"
          :data-testid="`report-row-${item.type}`"
        >
          <strong class="generic-report-column">{{ item.name || item.type }}</strong>
          <div class="generic-report-column" data-testid="reportContent">
            <report-item :item="item" :data-testid="`report-item-${item.type}`" />
          </div>
        </div>
      </div>
    </gl-collapse>
  </section>
</template>
