<script>
import { GlTable } from '@gitlab/ui';
import { s__ } from '~/locale';
import { formatNumber } from '../../../usage_billing/utils';

export default {
  name: 'ProductsList',
  components: {
    GlTable,
  },
  props: {
    products: {
      type: Array,
      required: true,
    },
    totalCredits: {
      type: Number,
      required: true,
    },
  },
  methods: {
    formatNumber,
    calculateShare(creditsUsedTotal) {
      if (!this.totalCredits) return 0;
      return Math.round((creditsUsedTotal / this.totalCredits) * 100);
    },
  },
  tableFields: [
    {
      key: 'title',
      label: s__('UsageBilling|Product'),
    },
    {
      key: 'share',
      label: s__('UsageBilling|Share'),
      thAlignRight: true,
      tdClass: 'gl-text-right',
    },
    {
      key: 'creditsUsedTotal',
      label: s__('UsageBilling|Credits used'),
      thAlignRight: true,
      tdClass: 'gl-text-right',
    },
  ],
};
</script>

<template>
  <div>
    <gl-table
      :items="products"
      :fields="$options.tableFields"
      show-empty
      stacked="md"
      class="gl-w-full"
      borderless
    >
      <template #cell(title)="{ item: product }">
        <span class="gl-font-weight-semibold">{{ product.title }}</span>
      </template>

      <template #head(share)="{ label }">
        <div class="gl-flex gl-justify-end">{{ label }}</div>
      </template>

      <template #head(creditsUsedTotal)="{ label }">
        <div class="gl-flex gl-justify-end">{{ label }}</div>
      </template>

      <template #cell(share)="{ item: product }">
        {{ calculateShare(product.creditsUsedTotal) }}%
      </template>

      <template #cell(creditsUsedTotal)="{ item: product }">
        {{ formatNumber(product.creditsUsedTotal) }}
      </template>

      <template #empty>
        <div class="gl-py-6 gl-text-center">
          <p class="gl-mb-0 gl-text-subtle">{{ s__('UsageBilling|No product data available') }}</p>
        </div>
      </template>
    </gl-table>
  </div>
</template>
