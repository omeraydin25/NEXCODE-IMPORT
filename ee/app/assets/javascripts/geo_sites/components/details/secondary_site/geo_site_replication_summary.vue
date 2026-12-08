<script>
import { GlCard } from '@gitlab/ui';
import GeoSiteDatabaseConnectionType from './geo_site_database_connection_type.vue';
import GeoSiteReplicationCounts from './geo_site_replication_counts.vue';
import GeoSiteReplicationStatus from './geo_site_replication_status.vue';
import GeoSiteSyncSettings from './geo_site_sync_settings.vue';

export default {
  name: 'GeoSiteReplicationSummary',
  components: {
    GlCard,
    GeoSiteDatabaseConnectionType,
    GeoSiteReplicationStatus,
    GeoSiteSyncSettings,
    GeoSiteReplicationCounts,
  },
  props: {
    site: {
      type: Object,
      required: true,
    },
  },
};
</script>

<template>
  <gl-card>
    <template #header>
      <h5 class="gl-my-0">{{ s__('Geo|Replication summary') }}</h5>
    </template>
    <div class="gl-mb-5 gl-flex gl-flex-col">
      <span>{{ s__('Geo|Database Replication status') }}</span>
      <geo-site-replication-status class="gl-mt-3" :site="site" />
    </div>
    <div class="gl-mb-5 gl-flex gl-flex-col">
      <span>{{ s__('Geo|Database Connection Type') }}</span>
      <geo-site-database-connection-type class="gl-mt-3" :site="site" />
    </div>
    <div class="gl-mb-5 gl-flex gl-flex-col">
      <span>{{ s__('Geo|Synchronization settings') }}</span>
      <geo-site-sync-settings class="gl-mt-2" :site="site" />
    </div>
    <geo-site-replication-counts :site-id="site.id" class="gl-mb-5" />
  </gl-card>
</template>
