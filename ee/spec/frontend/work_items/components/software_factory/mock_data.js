export const WORK_ITEM_ID = 'gid://gitlab/WorkItem/1';

export const buildWorkItem = ({
  state = 'OPEN',
  status = { name: 'In dev' },
  labels = [],
  hasChildren = false,
  hasWorkplan = false,
} = {}) => ({
  id: WORK_ITEM_ID,
  state,
  features: {
    status: { status },
    labels: { labels: { nodes: labels } },
    hierarchy: { hasChildren },
    agentPlan: { hasContent: hasWorkplan },
  },
});

export const buildMergeRequest = ({
  iid,
  state = 'opened',
  pipelineStatus = 'SUCCESS',
  draft = false,
  reviewed = true,
  approved = true,
}) => ({
  __typename: 'MergeRequest',
  id: `gid://gitlab/MergeRequest/${iid}`,
  iid,
  reference: `!${iid}`,
  state,
  draft,
  webPath: `/group/project-${iid}/-/merge_requests/${iid}`,
  headPipeline: {
    __typename: 'Pipeline',
    id: `gid://gitlab/Ci::Pipeline/${iid}`,
    status: pipelineStatus,
  },
  reviewers: {
    __typename: 'MergeRequestReviewerConnection',
    nodes: reviewed ? [{ __typename: 'MergeRequestReviewer', id: 'gid://gitlab/User/1' }] : [],
  },
  approvedBy: {
    __typename: 'UserCoreConnection',
    nodes: approved ? [{ __typename: 'UserCore', id: 'gid://gitlab/User/2' }] : [],
  },
  project: {
    __typename: 'Project',
    id: `gid://gitlab/Project/${iid}`,
    fullPath: `group/project-${iid}`,
  },
});

export const openMergeRequest = buildMergeRequest({ iid: '11' });
export const mergedMergeRequest = buildMergeRequest({ iid: '12', state: 'merged' });
const closedMergeRequest = buildMergeRequest({
  iid: '13',
  state: 'closed',
  pipelineStatus: 'FAILED',
});
export const closingMergeRequests = [openMergeRequest, mergedMergeRequest, closedMergeRequest];

export const closingMergeRequestsResponse = (mergeRequests = closingMergeRequests) => ({
  data: {
    workItem: {
      __typename: 'WorkItem',
      id: WORK_ITEM_ID,
      features: {
        __typename: 'WorkItemFeatures',
        development: {
          __typename: 'WorkItemWidgetDevelopment',
          type: 'DEVELOPMENT',
          closingMergeRequests: {
            __typename: 'WorkItemClosingMergeRequestConnection',
            count: mergeRequests.length,
            nodes: mergeRequests.map((mergeRequest) => ({
              __typename: 'WorkItemClosingMergeRequest',
              id: `gid://gitlab/MergeRequestsClosingIssues/${mergeRequest.iid}`,
              mergeRequest,
            })),
          },
        },
      },
    },
  },
});

export const mergeRequestSessionsResponse = ({ iid }, nodes) => ({
  data: {
    project: {
      __typename: 'Project',
      id: 'gid://gitlab/Project/1',
      mergeRequest: {
        __typename: 'MergeRequest',
        id: `gid://gitlab/MergeRequest/${iid}`,
        duoWorkflows: { __typename: 'DuoWorkflowConnection', nodes },
      },
    },
  },
});
