<script>
import { GlBadge, GlTableLite } from '@gitlab/ui';
import { s__ } from '~/locale';
import DiagnosticsSection from './diagnostics_section.vue';

export default {
  name: 'DbSchemasSection',
  components: { GlBadge, GlTableLite, DiagnosticsSection },
  props: {
    schemas: {
      type: Array,
      required: true,
    },
  },
  fields: [
    { key: 'name', label: s__('DatabaseDiagnostics|Schema') },
    { key: 'owner', label: s__('DatabaseDiagnostics|Owner') },
  ],
};
</script>

<template>
  <diagnostics-section
    :title="s__('DatabaseDiagnostics|Schemas')"
    :count="schemas.length"
    testid-prefix="schemas"
  >
    <gl-table-lite
      :items="schemas"
      :fields="$options.fields"
      stacked="md"
      data-testid="schemas-table"
    >
      <template #cell(name)="{ item }">
        {{ item.name }}
        <gl-badge v-if="item.current" variant="info" class="gl-ml-2">
          {{ s__('DatabaseDiagnostics|Current') }}
        </gl-badge>
      </template>
    </gl-table-lite>
  </diagnostics-section>
</template>
