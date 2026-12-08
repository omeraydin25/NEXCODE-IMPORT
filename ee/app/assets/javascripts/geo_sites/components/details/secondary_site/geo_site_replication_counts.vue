<script>
// eslint-disable-next-line no-restricted-imports
import { mapGetters } from 'vuex';
import GeoSiteReplicationSyncPercentage from './geo_site_replication_sync_percentage.vue';

export default {
  name: 'GeoSiteReplicationCounts',
  components: {
    GeoSiteReplicationSyncPercentage,
  },
  props: {
    siteId: {
      type: Number,
      required: true,
    },
  },
  computed: {
    ...mapGetters(['replicationCountsByDataTypeForSite']),
    replicationOverview() {
      return this.replicationCountsByDataTypeForSite(this.siteId);
    },
  },
};
</script>

<template>
  <div>
    <div class="geo-site-replication-counts-grid gl-mb-3 gl-grid gl-items-center">
      <span>{{ s__('Geo|Data type') }}</span>
      <span class="gl-text-right">{{ s__('Geo|Synchronization') }}</span>
      <span class="gl-text-right">{{ s__('Geo|Verification') }}</span>
    </div>
    <div
      v-for="type in replicationOverview"
      :key="type.dataType"
      class="geo-site-replication-counts-grid gl-mb-3 gl-grid gl-items-center"
      data-testid="replication-type"
    >
      <span>{{ type.dataTypeTitle }}</span>
      <geo-site-replication-sync-percentage :values="type.sync" />
      <geo-site-replication-sync-percentage :values="type.verification" />
    </div>
  </div>
</template>
