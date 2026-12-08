<script>
import { GlTableLite } from '@gitlab/ui';
import { s__ } from '~/locale';
import {
  activeSessionHistoryNumberFields,
  formatActiveSessions,
  formatShareOfLoad,
} from '../utils';
import ActiveSessionHistoryQuery from './active_session_history_query.vue';

export default {
  name: 'ActiveSessionHistoryQueries',
  components: { ActiveSessionHistoryQuery, GlTableLite },
  props: {
    queries: {
      type: Array,
      required: true,
    },
    // A list instead of a table, for narrow containers such as a drawer.
    list: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    // Load that pg_ash could not tie to a query is a remainder, so it goes last
    // whatever its size.
    sortedQueries() {
      return [
        ...this.queries.filter(({ query_id: queryId }) => queryId !== null),
        ...this.queries.filter(({ query_id: queryId }) => queryId === null),
      ];
    },
  },
  methods: {
    formatLoad(key, query) {
      return key === 'pct' ? formatShareOfLoad(query.pct) : formatActiveSessions(query[key]);
    },
    queryKey({ query_id: queryId }) {
      return queryId ?? 'unattributed';
    },
  },
  fields: [
    { key: 'query', label: s__('DatabaseDiagnostics|Query') },
    ...activeSessionHistoryNumberFields(),
  ],
  numberFields: activeSessionHistoryNumberFields(),
};
</script>

<template>
  <ul v-if="list" class="gl-mb-0 gl-list-none gl-p-0">
    <li
      v-for="query in sortedQueries"
      :key="queryKey(query)"
      class="gl-border-b gl-py-4 first:gl-pt-0"
      data-testid="query-list-item"
    >
      <active-session-history-query :query="query" />
      <dl
        class="gl-mb-0 gl-mt-2 gl-flex gl-flex-wrap gl-gap-x-5 gl-text-sm"
        data-testid="query-load"
      >
        <div v-for="field in $options.numberFields" :key="field.key" class="gl-flex gl-gap-2">
          <dt class="gl-font-normal gl-text-subtle">{{ field.label }}</dt>
          <dd class="gl-mb-0">{{ formatLoad(field.key, query) }}</dd>
        </div>
      </dl>
    </li>
  </ul>
  <gl-table-lite v-else :items="sortedQueries" :fields="$options.fields" fixed stacked="md">
    <template #table-colgroup="{ fields: columns }">
      <col v-for="column in columns" :key="column.key" :class="column.columnClass" />
    </template>

    <template #cell(query)="{ item }">
      <active-session-history-query :query="item" />
    </template>

    <template #cell(pct)="{ item }">{{ formatLoad('pct', item) }}</template>
    <template #cell(avg_aas)="{ item }">{{ formatLoad('avg_aas', item) }}</template>
    <template #cell(peak_aas)="{ item }">{{ formatLoad('peak_aas', item) }}</template>
  </gl-table-lite>
</template>
