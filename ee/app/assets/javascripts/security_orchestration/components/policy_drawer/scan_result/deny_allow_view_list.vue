<script>
import { s__ } from '~/locale';
import AccordionTableList from './accordion_table_list.vue';

export default {
  name: 'DenyAllowViewList',
  components: { AccordionTableList },
  props: {
    isDenied: { type: Boolean, required: false, default: false },
    items: { type: Array, required: false, default: () => [] },
  },
  computed: {
    title() {
      return this.isDenied
        ? s__('SecurityOrchestration|Denylist details')
        : s__('SecurityOrchestration|Allowlist details');
    },
    fields() {
      return [
        {
          key: 'licenses',
          label: this.isDenied
            ? s__('SecurityOrchestration|Denied licenses')
            : s__('SecurityOrchestration|Allowed licenses'),
          thAttr: { 'data-testid': 'list-type-th' },
        },
        {
          key: 'exceptions',
          label: this.isDenied
            ? s__('ScanResultPolicy|Exceptions that do not require approval')
            : s__('ScanResultPolicy|Exceptions that require approval'),
          thAttr: { 'data-testid': 'exception-th' },
        },
      ];
    },
  },
  methods: {
    mapExceptionPackagesToString(exceptions = []) {
      if (exceptions.length === 0) return s__('SecurityOrchestration|No exceptions');
      return exceptions.join(' ') || '';
    },
  },
};
</script>

<template>
  <accordion-table-list :title="title" :fields="fields" :items="items">
    <template #cell(licenses)="{ item = {} }">
      {{ item?.license?.text || '' }}
    </template>
    <template #cell(exceptions)="{ item = {} }">
      {{ mapExceptionPackagesToString(item.exceptions) }}
    </template>
  </accordion-table-list>
</template>
