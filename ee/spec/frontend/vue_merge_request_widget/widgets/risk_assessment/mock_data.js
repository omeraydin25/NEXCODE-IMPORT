export const makeArea = (overrides = {}) => ({
  __typename: 'MergeRequestRiskAreaResult',
  name: 'db',
  status: 'ASSESSED',
  ...overrides,
});

export const makeRiskAssessment = (overrides = {}) => ({
  __typename: 'MergeRequestRiskAssessment',
  id: 'gid://gitlab/MergeRequests::RiskAssessment/1',
  status: 'COMPLETED',
  riskLevel: 'HIGH',
  changedFilesCount: 3,
  assessedFilesCount: 3,
  areaResults: [makeArea(), makeArea({ name: 'docs' })],
  ...overrides,
});

export const riskAssessmentResponse = (
  riskAssessment = makeRiskAssessment(),
  { canRefresh = false, remoteFlowsEnabled = canRefresh } = {},
) => ({
  data: {
    project: {
      __typename: 'Project',
      id: 'gid://gitlab/Project/1',
      duoWorkflowStatusCheck: {
        __typename: 'DuoWorkflowEnablement',
        createDuoWorkflowForCiAllowed: canRefresh,
        remoteFlowsEnabled,
      },
      mergeRequest: {
        __typename: 'MergeRequest',
        id: 'gid://gitlab/MergeRequest/1',
        sourceBranch: 'feature',
        webPath: '/gitlab-org/gitlab/-/merge_requests/1',
        riskAssessment,
      },
    },
  },
});

export const configuredFlowsResponse = (
  nodes = [{ __typename: 'AiCatalogItemConsumer', id: 'gid://gitlab/Ai::Catalog::ItemConsumer/7' }],
) => ({
  data: { aiCatalogConfiguredItems: { __typename: 'AiCatalogItemConsumerConnection', nodes } },
});
