export const mockGroupPath = 'gitlab-org';
export const mockProjectPath = `${mockGroupPath}/some-project`;

const mockIssueId = 'gid://gitlab/Issue/1';

export const mockIssue = {
  projectPath: mockProjectPath,
  iid: '1',
  groupPath: mockGroupPath,
  id: mockIssueId,
};

const mockCadence1 = {
  id: 'gid://gitlab/Iterations::Cadence/1',
  title: 'Plan cadence',
};

const mockCadence2 = {
  id: 'gid://gitlab/Iterations::Cadence/2',
  title: 'Automatic cadence',
};

export const mockIteration1 = {
  __typename: 'Iteration',
  id: 'gid://gitlab/Iteration/1',
  title: null,
  webUrl: 'http://gdk.test:3000/groups/gitlab-org/-/iterations/1',
  webPath: '/groups/gitlab-org/-/iterations/1',
  state: 'opened',
  startDate: '2021-10-05',
  dueDate: '2021-10-10',
  iterationCadence: mockCadence1,
};

export const mockIteration2 = {
  __typename: 'Iteration',
  id: 'gid://gitlab/Iteration/2',
  title: 'Awesome Iteration',
  webUrl: 'http://gdk.test:3000/groups/gitlab-org/-/iterations/2',
  webPath: '/groups/gitlab-org/-/iterations/2',
  state: 'opened',
  startDate: '2021-10-12',
  dueDate: '2021-10-17',
  iterationCadence: mockCadence2,
};

export const mockGroupIterationsResponse = {
  data: {
    namespace: {
      id: '1',
      attributes: {
        nodes: [mockIteration1, mockIteration2],
      },
      __typename: 'IterationConnection',
    },
    __typename: 'Group',
  },
};

export const mockCurrentIterationResponse1 = {
  data: {
    errors: [],
    namespace: {
      id: '1',
      issuable: {
        id: mockIssueId,
        attribute: mockIteration1,
        __typename: 'Issue',
      },
      __typename: 'Project',
    },
  },
};

export const mockCurrentIterationResponse2 = {
  data: {
    errors: [],
    namespace: {
      id: '1',
      issuable: {
        id: mockIssueId,
        attribute: mockIteration2,
        __typename: 'Issue',
      },
      __typename: 'Project',
    },
  },
};

export const noParentUpdatedResponse = {
  data: {
    workItem: {
      id: 'gid://gitlab/Issue/1',
      features: { hierarchy: { parent: null } },
      __typename: 'Project',
    },
  },
};

export const issueNoWeightResponse = () => ({
  data: {
    namespace: {
      id: '1',
      issuable: { id: mockIssueId, weight: null, __typename: 'Issue' },
      __typename: 'Project',
    },
  },
});

export const issueWeightResponse = (weight = 0) => ({
  data: {
    namespace: {
      id: '1',
      issuable: { id: mockIssueId, weight, __typename: 'Issue' },
      __typename: 'Project',
    },
  },
});

export const setWeightResponse = (weight = 2) => ({
  data: {
    issuableSetWeight: {
      issuable: { id: mockIssueId, weight, __typename: 'Issue' },
      errors: [],
      __typename: 'Project',
    },
  },
});

export const removeWeightResponse = () => ({
  data: {
    issuableSetWeight: {
      issuable: { id: mockIssueId, weight: null, __typename: 'Issue' },
      errors: [],
      __typename: 'Project',
    },
  },
});

export const issueWeightSubscriptionResponse = () => ({
  data: {
    issuableWeightUpdated: {
      issue: {
        id: 'gid://gitlab/Issue/4',
        weight: 1,
      },
    },
  },
});

export const getHealthStatusMutationResponse = ({ healthStatus = null }) => {
  return {
    data: {
      updateIssue: {
        issuable: { id: 'gid://gitlab/Issue/1', healthStatus, __typename: 'Issue' },
        errors: [],
        __typename: 'UpdateIssuePayload',
      },
    },
  };
};

export const getHealthStatusQueryResponse = ({ state = 'opened', healthStatus = null }) => {
  return {
    data: {
      namespace: {
        id: '1',
        issuable: { id: 'gid://gitlab/Issue/1', state, healthStatus, __typename: 'Issue' },
        __typename: 'Project',
      },
    },
  };
};

export const mockGetMergeRequestReviewers = {
  data: {
    namespace: {
      id: 'gid://gitlab/Project/1',
      duoCodeReviewDefaultLevel: null,
      issuable: {
        id: 'gid://gitlab/MergeRequest/1',
        reviewers: {
          nodes: [
            {
              id: 'gid://gitlab/User/1',
              avatarUrl: 'image',
              name: 'User',
              username: 'username',
              webUrl: 'https://example.com/username',
              webPath: '/username',
              status: null,
              type: 'human',
              mergeRequestInteraction: {
                canMerge: true,
                canUpdate: true,
                approved: true,
                reviewState: 'APPROVED',
                applicableApprovalRules: [{ id: 'gid://gitlab/ApprovalMergeRequestRule/1' }],
                duoCodeReviewLastLevel: null,
              },
            },
          ],
        },
        userPermissions: { adminMergeRequest: true, updateMergeRequest: true },
      },
    },
  },
};
