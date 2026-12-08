<script>
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import AgentArtifactsFilteredSearch from 'ee/agent_artifacts/components/agent_artifacts_filtered_search.vue';
import AgentArtifactsTable from 'ee/agent_artifacts/components/agent_artifacts_table.vue';
import { isRevokeUserAccessAvailable } from 'ee/ai/governance/utils';
import RevokeUserAccessRowAction from '../revoke_access/revoke_user_access_row_action.vue';

export default {
  name: 'AuditEventsPanelView',
  components: {
    AgentArtifactsFilteredSearch,
    AgentArtifactsTable,
    RevokeUserAccessRowAction,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: {
    canRevokeUserAccess: { default: false },
  },
  props: {
    filters: {
      type: Object,
      required: true,
    },
    // The GA drawer: no filter bar, and the drawer's columns.
    drawerLayout: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['open-session'],
  data() {
    return {
      filter: {},
    };
  },
  computed: {
    revokeUserAccessAvailable() {
      return isRevokeUserAccessAvailable({
        glFeatures: this.glFeatures,
        canRevokeUserAccess: this.canRevokeUserAccess,
      });
    },
  },
};
</script>

<template>
  <div>
    <!-- Hidden rather than removed in the drawer, so it still seeds the table's filter. -->
    <agent-artifacts-filtered-search
      v-show="!drawerLayout"
      :initial-filters="filters"
      @filter="filter = $event"
    />

    <agent-artifacts-table
      :class="{ 'gl-mt-5': !drawerLayout }"
      :filter="filter"
      :drawer-layout="drawerLayout"
      @row-click="$emit('open-session', $event)"
    >
      <template v-if="revokeUserAccessAvailable" #row-actions="{ item }">
        <revoke-user-access-row-action :session="item" />
      </template>
    </agent-artifacts-table>
  </div>
</template>
