import { handleWorkItemOperation, workItemRestEndpoints } from './work_items/handlers';
import {
  handleBoardsOperation,
  handleBoardSidebarOperation,
  handleBoardSidebarAssigneeOperation,
  handleBoardsDrawerOperation,
  handleNewEpicDrawerOperation,
  boardsRestEndpoints,
} from './boards/handlers';
import { handleBoardFiltersOperation, boardFiltersRestEndpoints } from './boards/filters/handlers';
import { handleAiCatalogOperation, aiCatalogRestEndpoints } from './ai_catalog/handlers';
import { handleCdEnvironmentOperation, cdEnvironmentRestEndpoints } from './cd/handlers';
import { handleCommitListOperation } from './commits/handlers';
import {
  handleSecurityPolicyOperation,
  securityPolicyRestEndpoints,
} from './security_policies/handlers';
import { handlePipelineEditorOperation, pipelineEditorRestEndpoints } from './ci/handlers';
import { handleCiCatalogOperation, ciCatalogRestEndpoints } from './ci/catalog/handlers';
import { handleRepositoryOperation, repositoryRestEndpoints } from './repository/handlers';
import {
  handlePipelineSecurityOperation,
  pipelineSecurityRestEndpoints,
} from './ci/pipelines/handlers';
import {
  handleVulnerabilityManagementOperation,
  vulnerabilityManagementRestEndpoints,
} from './vulnerability_management/handlers';
import {
  handleAnalyticsDashboardOperation,
  analyticsDashboardRestEndpoints,
} from './analytics_dashboards/handlers';
import { handleProjectAnalyticsDashboardOperation } from './analytics_dashboards/project_handlers';
import { handleAdminJobsOperation, adminJobsRestEndpoints } from './ci/admin_jobs/handlers';
import { handlePipelineListOperation } from './ci/pipelines/list/handlers';
import { handleJobDetailsOperation, jobDetailsRestEndpoints } from './ci/job_details/handlers';
import { handleUsageQuotasOperation, usageQuotasRestEndpoints } from './usage_quotas/handlers';
import { handleHomePanelOperation, homePanelRestEndpoints } from './home_panel/handlers';
import {
  handlePipelineSubscriptionsOperation,
  pipelineSubscriptionsRestEndpoints,
} from './ci/pipeline_subscriptions/handlers';
import {
  handlePipelineTriggersOperation,
  pipelineTriggersRestEndpoints,
} from './ci/pipeline_triggers/handlers';
import {
  handlePackageRegistryOperation,
  packageRegistryRestEndpoints,
} from './package_registry/handlers';
import {
  handleContainerRegistryOperation,
  containerRegistryRestEndpoints,
} from './container_registry/handlers';
import { handleArtifactRegistryOperation } from './artifact_registry/handlers';
import { handleOrbitOperation, orbitRestEndpoints } from './orbit/handlers';
import { handleOrganizationAccessOperation } from './organization_access/handlers';
import { handleAiIntegrationsOperation } from './ai_integrations/handlers';
import { richTextEditorRestEndpoints } from './rich_text_editor/rest_endpoints';
import { refSelectorRestEndpoints } from './ref_selector/rest_endpoints';
import { mergeRequestNotesRestEndpoints } from './merge_request_notes/rest_endpoints';
import { commitDiscussionsRestEndpoints } from './commit_discussions/rest_endpoints';
import { handleWikiOperation, wikiRestEndpoints } from './wikis/handlers';
import { handlePipelinesListOperation } from './ci/pipelines_list/handlers';
import { handleMergeRequestPipelinesOperation } from './ci/merge_request_pipelines/handlers';
import { handleEnvironmentsOperation, environmentsRestEndpoints } from './environments/handlers';
import {
  handleMergeRequestWidgetOperation,
  mergeRequestWidgetRestEndpoints,
} from './merge_request_widget/handlers';
import {
  handleValueStreamAnalyticsOperation,
  valueStreamAnalyticsRestEndpoints,
} from './value_stream_analytics/handlers';

// Keyed on the GraphQL operation name alone, so the first handler to claim an operation wins
// and a domain missing its own fixture silently gets an earlier domain's payload.
export const featureHandlers = [
  // Answers the work item drawer only while its board is active, so it runs first.
  handleBoardSidebarOperation,
  // Scoped to one board page; it answers drawer operations the work items domain also claims.
  handleBoardSidebarAssigneeOperation,
  // Answers the drawer's work item operations for the drawer board only.
  handleBoardsDrawerOperation,
  // Answers the epic drawer's work item operations for its own group only.
  handleNewEpicDrawerOperation,
  // Answers only for its own board paths, so it runs before work items, which answers shared
  // search operations (for example `searchMilestones`) for every path.
  handleBoardFiltersOperation,
  handleWorkItemOperation,
  handleBoardsOperation,
  handleAiCatalogOperation,
  handleCdEnvironmentOperation,
  handleCommitListOperation,
  handleSecurityPolicyOperation,
  handlePipelineEditorOperation,
  handleCiCatalogOperation,
  handleRepositoryOperation,
  handlePipelineSecurityOperation,
  handleVulnerabilityManagementOperation,
  handleAnalyticsDashboardOperation,
  handleProjectAnalyticsDashboardOperation,
  handleAdminJobsOperation,
  handlePipelineListOperation,
  handleJobDetailsOperation,
  handleUsageQuotasOperation,
  handleHomePanelOperation,
  handlePipelineSubscriptionsOperation,
  handlePipelineTriggersOperation,
  handlePackageRegistryOperation,
  handleContainerRegistryOperation,
  handleArtifactRegistryOperation,
  handleOrbitOperation,
  handleWikiOperation,
  handlePipelinesListOperation,
  handleMergeRequestPipelinesOperation,
  handleOrganizationAccessOperation,
  handleAiIntegrationsOperation,
  handleEnvironmentsOperation,
  handleValueStreamAnalyticsOperation,
  handleMergeRequestWidgetOperation,
];
export const restEndpoints = [
  ...boardFiltersRestEndpoints,
  ...workItemRestEndpoints,
  ...boardsRestEndpoints,
  ...aiCatalogRestEndpoints,
  ...cdEnvironmentRestEndpoints,
  ...securityPolicyRestEndpoints,
  ...pipelineEditorRestEndpoints,
  ...ciCatalogRestEndpoints,
  ...repositoryRestEndpoints,
  ...pipelineSecurityRestEndpoints,
  ...vulnerabilityManagementRestEndpoints,
  ...analyticsDashboardRestEndpoints,
  ...adminJobsRestEndpoints,
  ...jobDetailsRestEndpoints,
  ...usageQuotasRestEndpoints,
  ...homePanelRestEndpoints,
  ...pipelineSubscriptionsRestEndpoints,
  ...pipelineTriggersRestEndpoints,
  ...packageRegistryRestEndpoints,
  ...containerRegistryRestEndpoints,
  ...orbitRestEndpoints,
  ...richTextEditorRestEndpoints,
  ...refSelectorRestEndpoints,
  ...mergeRequestNotesRestEndpoints,
  ...commitDiscussionsRestEndpoints,
  ...wikiRestEndpoints,
  ...environmentsRestEndpoints,
  ...valueStreamAnalyticsRestEndpoints,
  ...mergeRequestWidgetRestEndpoints,
];
