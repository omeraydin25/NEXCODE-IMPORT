<script>
import onDemandScansQuery from '../../graphql/on_demand_scans.query.graphql';
import { BASE_TABS_TABLE_FIELDS } from '../../constants';
import BaseTab from './base_tab.vue';

export default {
  name: 'TabsAll',
  query: onDemandScansQuery,
  components: {
    BaseTab,
  },
  tableFields: BASE_TABS_TABLE_FIELDS,
};
</script>

<template>
  <base-tab
    v-bind="$attrs"
    :query="$options.query"
    :title="__('All')"
    :fields="$options.tableFields"
  />
</template>
