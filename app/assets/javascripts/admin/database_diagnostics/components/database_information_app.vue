<script>
import DbInformationCard from './db_information_card.vue';

export default {
  name: 'DatabaseInformationApp',
  components: { DbInformationCard },
  inject: ['databaseInformation'],
  computed: {
    databases() {
      return Object.entries(this.databaseInformation.databases).map(([name, payload]) => ({
        name,
        payload,
      }));
    },
  },
};
</script>

<template>
  <section>
    <h2 data-testid="title">{{ s__('DatabaseDiagnostics|Database information') }}</h2>
    <p>
      {{
        s__(
          'DatabaseDiagnostics|PostgreSQL configuration and metadata for each database connection.',
        )
      }}
    </p>

    <db-information-card
      v-for="database in databases"
      :key="database.name"
      :db-name="database.name"
      :payload="database.payload"
    />
  </section>
</template>
