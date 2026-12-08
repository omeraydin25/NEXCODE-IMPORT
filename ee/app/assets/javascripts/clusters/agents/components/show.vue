<script>
import { GlTab } from '@gitlab/ui';
import glLicensedFeaturesMixin from '~/vue_shared/mixins/gl_licensed_features_mixin';
import AgentShowPage from '~/clusters/agents/components/show.vue';
import AgentVulnerabilityReport from 'ee/vulnerability_report/components/agent/agent_vulnerability_report.vue';
import AgentWorkspacesList from 'ee/workspaces/agent/components/agent_workspaces_list.vue';

export default {
  name: 'AgentsShowEE',
  components: {
    AgentShowPage,
    GlTab,
    AgentVulnerabilityReport,
    AgentWorkspacesList,
  },
  mixins: [glLicensedFeaturesMixin()],
  computed: {
    showSecurityTab() {
      return this.glLicensedFeatures.kubernetesClusterVulnerabilities;
    },
    showAgentWorkspacesTab() {
      return this.glLicensedFeatures.remoteDevelopment;
    },
  },
};
</script>

<template>
  <agent-show-page>
    <template v-if="showSecurityTab" #ee-security-tab="{ clusterAgentId }">
      <gl-tab :title="s__('ClusterAgents|Security')" query-param-value="security">
        <agent-vulnerability-report :cluster-agent-id="clusterAgentId" />
      </gl-tab>
    </template>
    <template v-if="showAgentWorkspacesTab" #ee-workspaces-tab="{ agentName, projectPath }">
      <gl-tab :title="s__('RemoteDevelopment|Workspaces')" query-param-value="workspaces">
        <agent-workspaces-list :agent-name="agentName" :project-path="projectPath" />
      </gl-tab>
    </template>
  </agent-show-page>
</template>
