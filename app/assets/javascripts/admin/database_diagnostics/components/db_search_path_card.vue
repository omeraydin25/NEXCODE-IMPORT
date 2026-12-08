<script>
import { GlAlert, GlCard, GlSprintf } from '@gitlab/ui';
import DbSchemasSection from './db_schemas_section.vue';
import DiagnosticsSection from './diagnostics_section.vue';

export default {
  name: 'DbSearchPathCard',
  components: {
    GlAlert,
    GlCard,
    GlSprintf,
    DbSchemasSection,
    DiagnosticsSection,
  },
  props: {
    dbName: {
      type: String,
      required: true,
    },
    payload: {
      type: Object,
      required: true,
    },
  },
  computed: {
    findings() {
      return this.payload.findings || [];
    },
  },
};
</script>

<template>
  <div class="gl-mb-6" :data-testid="`database-${dbName}`">
    <gl-card class="gl-w-full">
      <template #header>
        <h3 class="gl-heading-5 !gl-mb-0">
          <gl-sprintf :message="s__('DatabaseDiagnostics|Database: %{name}')">
            <template #name>{{ dbName }}</template>
          </gl-sprintf>
        </h3>
      </template>

      <gl-alert v-if="payload.error" variant="warning" :dismissible="false">
        {{ payload.error }}
      </gl-alert>

      <template v-else>
        <diagnostics-section
          :title="s__('DatabaseDiagnostics|Search path')"
          :severity="payload.severity"
          :findings="findings"
          testid-prefix="search-path"
        >
          <p class="gl-text-sm gl-text-subtle">
            <span data-testid="current-user">
              <strong>{{ s__('DatabaseDiagnostics|Current user:') }}</strong>
              <code>{{ payload.current_user }}</code>
            </span>
            <span class="gl-ml-3" data-testid="search-path">
              <strong>{{ s__('DatabaseDiagnostics|Search path:') }}</strong>
              <code>{{ payload.search_path }}</code>
            </span>
          </p>
        </diagnostics-section>

        <db-schemas-section :schemas="payload.schemas" class="gl-mt-5" />
      </template>
    </gl-card>
  </div>
</template>
