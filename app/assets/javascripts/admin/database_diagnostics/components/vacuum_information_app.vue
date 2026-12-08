<script>
import { GlCard, GlSprintf } from '@gitlab/ui';
import DbVacuumSection from './db_vacuum_section.vue';

export default {
  name: 'VacuumInformationApp',
  components: { GlCard, GlSprintf, DbVacuumSection },
  inject: ['databaseInformation'],
  computed: {
    databases() {
      return Object.entries(this.databaseInformation.databases).map(([name, payload]) => ({
        name,
        vacuums: payload.vacuums || [],
        activityAvailable: payload.vacuum_activity_available !== false,
      }));
    },
  },
};
</script>

<template>
  <section>
    <h2>{{ s__('DatabaseDiagnostics|Vacuum information') }}</h2>
    <p>
      {{ s__('DatabaseDiagnostics|In-progress vacuum operations for each database connection.') }}
    </p>

    <gl-card
      v-for="database in databases"
      :key="database.name"
      class="gl-mb-6 gl-w-full"
      :data-testid="`vacuum-${database.name}`"
    >
      <template #header>
        <h3 class="gl-heading-5 !gl-mb-0">
          <gl-sprintf :message="s__('DatabaseDiagnostics|Database: %{name}')">
            <template #name>{{ database.name }}</template>
          </gl-sprintf>
        </h3>
      </template>

      <db-vacuum-section
        class="gl-mt-5"
        :vacuums="database.vacuums"
        :activity-available="database.activityAvailable"
      />
    </gl-card>
  </section>
</template>
