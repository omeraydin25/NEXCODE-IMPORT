const TYPENAME_SECRET_PERMISSION_UPDATE_PAYLOAD = 'ProjectSecretsPermissionUpdatePayload';
const TYPENAME_SECRET_PERMISSION = 'ProjectSecretsPermission';

export const entitlementResponse = ({
  onDemandEnabled = true,
  state = 'PAID',
  blockedReason = null,
  betaProgramEnded = false,
  betaWindowEligible = false,
} = {}) => ({
  data: {
    group: {
      id: 'gid://gitlab/Group/1',
      secretsManagerEntitlement: {
        state,
        blockedReason,
        trialStartedAt: null,
        trialExpiresAt: null,
        creditsRemaining: 50,
        creditsTotal: 500,
        onDemandEnabled,
        betaProgramEnded,
        betaWindowEligible,
        __typename: 'SecretsManagerEntitlement',
      },
      __typename: 'Group',
    },
  },
});

export const openbaoHealthResponse = (healthy = true) => ({
  data: { openbaoHealth: healthy },
});

export const enrollmentStatusResponse = ({ enrolled = true } = {}) => ({
  data: {
    namespaceSecretsManagerEnrollment: !enrolled
      ? null
      : {
          namespace: {
            id: 'gid://gitlab/Group/101',
            __typename: 'Namespace',
          },
          __typename: 'SecretsManagerEnrollment',
        },
  },
});

export const enrollNamespaceResponse = ({ errors = [] } = {}) => ({
  data: {
    namespaceSecretsManagerEnroll: {
      enrollment: {
        namespace: {
          id: 'gid://gitlab/Group/101',
          __typename: 'Namespace',
        },
        __typename: 'SecretsManagerEnrollment',
      },
      errors,
      __typename: 'NamespaceSecretsManagerEnrollPayload',
    },
  },
});

export const unenrollNamespaceResponse = ({ errors = [] } = {}) => ({
  data: {
    namespaceSecretsManagerUnenroll: {
      enrollment: null,
      errors,
      __typename: 'NamespaceSecretsManagerUnenrollPayload',
    },
  },
});

export const secretManagerSettingsResponse = (status, errors = undefined) => {
  return {
    data: {
      secretsManager: {
        entity: {
          id: 'gid://gitlab/Project/96',
          archived: false,
          markedForDeletion: false,
        },
        readOnly: false,
        status,
        userPermissions: {
          readMetadata: true,
          createSecrets: true,
          updateSecrets: true,
          deleteSecrets: true,
          __typename: 'ProjectSecretsManagerPermissions',
        },
        writeDenialReason: null,
        __typename: 'ProjectSecretsManager',
      },
    },
    errors,
  };
};

export const groupSecretManagerSettingsResponse = (status, errors = undefined) => {
  return {
    data: {
      secretsManager: {
        entity: {
          id: 'gid://gitlab/Group/96',
          archived: false,
          markedForDeletion: false,
        },
        readOnly: false,
        status,
        userPermissions: {
          readMetadata: true,
          createSecrets: true,
          updateSecrets: true,
          deleteSecrets: true,
          __typename: 'GroupSecretsManagerPermissions',
        },
        writeDenialReason: null,
        __typename: 'GroupSecretsManager',
      },
    },
    errors,
  };
};

export const mockCreatePermissionResponse = {
  data: {
    secretsPermissionUpdate: {
      secretsPermission: {
        principal: {
          id: 1,
          type: 'Role',
          __typename: 'Principal',
        },
        actions: ['read', 'write'],
        __typename: TYPENAME_SECRET_PERMISSION,
      },
      errors: [],
      __typename: TYPENAME_SECRET_PERMISSION_UPDATE_PAYLOAD,
    },
  },
};

export const mockCreatePermissionErrorResponse = (errorMessage) => ({
  data: {
    secretsPermissionUpdate: {
      secretsPermission: null,
      errors: [errorMessage],
      __typename: TYPENAME_SECRET_PERMISSION_UPDATE_PAYLOAD,
    },
  },
});

export const mockDeletePermissionResponse = (errorMessage) => ({
  data: {
    secretsPermissionDelete: {
      errors: errorMessage ? [errorMessage] : [],
    },
  },
});

export const mockCreateGroupPermissionResponse = {
  data: {
    secretsPermissionUpdate: {
      secretsPermission: {
        principal: {
          id: 1,
          type: 'Role',
          __typename: 'Principal',
        },
        actions: ['read', 'write'],
        __typename: TYPENAME_SECRET_PERMISSION,
      },
      errors: [],
      __typename: TYPENAME_SECRET_PERMISSION_UPDATE_PAYLOAD,
    },
  },
};

export const mockCreateGroupPermissionErrorResponse = (errorMessage) => ({
  data: {
    secretsPermissionUpdate: {
      secretsPermission: null,
      errors: [errorMessage],
      __typename: TYPENAME_SECRET_PERMISSION_UPDATE_PAYLOAD,
    },
  },
});

export const mockDeleteGroupPermissionResponse = (errorMessage) => ({
  data: {
    secretsPermissionDelete: {
      errors: errorMessage ? [errorMessage] : [],
    },
  },
});

const ROOT_USER_DETAILS = {
  id: 'gid://gitlab/User/1',
  username: 'root',
  name: 'Administrator',
  avatarUrl:
    'https://www.gravatar.com/avatar/85366df1bc2e8979432dbdafee989bce82734d876698ec4c6cd847b9ae1fedf2?s=80&d=identicon',
  webPath: '/root',
};

export const mockProjectMembersQueryResponse = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      projectMembers: {
        nodes: [
          {
            id: 'gid://gitlab/ProjectMember/1',
            user: {
              ...ROOT_USER_DETAILS,
              __typename: 'UserCore',
            },
          },
          {
            id: 'gid://gitlab/ProjectMember/2',
            user: {
              id: 'gid://gitlab/User/2',
              name: 'John Doe',
              username: 'john.doe',
              avatarUrl: '/uploads/-/system/user/avatar/2/avatar.png',
              __typename: 'UserCore',
            },
          },
        ],
      },
    },
  },
};

export const mockGroupMembersQueryResponse = {
  data: {
    namespace: {
      id: 'gid://gitlab/Group/1',
      users: {
        pageInfo: {
          hasNextPage: false,
          endCursor: null,
          startCursor: null,
        },
        nodes: [
          {
            id: 'gid://gitlab/GroupMember/1',
            user: {
              ...ROOT_USER_DETAILS,
              webUrl: 'http://gdk.test:3000/root',
              __typename: 'UserCore',
              status: null,
            },
          },
          {
            id: 'gid://gitlab/GroupMember/2',
            user: {
              id: 'gid://gitlab/User/2',
              name: 'John Doe',
              username: 'john.doe',
              avatarUrl: '/uploads/-/system/user/avatar/2/avatar.png',
              webUrl: 'http://gdk.test:3000/john.doe',
              webPath: '/john.doe',
              __typename: 'UserCore',
              status: null,
            },
          },
        ],
      },
    },
  },
};

const OWNER_PRINCIPAL = {
  id: 50,
  type: 'ROLE',
  userRoleId: null,
  user: null,
};

const ROLE_PRINCIPAL = {
  id: 20,
  type: 'ROLE',
  userRoleId: null,
  user: null,
};

const USER_PRINCIPAL = {
  id: 49,
  type: 'USER',
  userRoleId: 40,
  user: {
    id: 'gid://gitlab/User/49',
    username: 'kristina.moen',
    name: 'Ginny McGlynn',
    avatarUrl:
      'https://www.gravatar.com/avatar/c491e205f3fc6673ee13fe84efdcad77301b884bdaa5274deb72dafd9c03108e?s=80&d=identicon',
    webPath: '/kristina.moen',
  },
};

export const OWNER_PERMISSION_NODE = {
  expiredAt: null,
  grantedBy: null,
  actions: ['WRITE', 'DELETE', 'READ'],
  principal: OWNER_PRINCIPAL,
  project: {
    id: 'gid://gitlab/Project/24',
  },
};

export const ROLE_PERMISSION_NODE = {
  expiredAt: '2035-01-01',
  grantedBy: ROOT_USER_DETAILS,
  actions: ['READ', 'WRITE'],
  principal: ROLE_PRINCIPAL,
  project: {
    id: 'gid://gitlab/Project/24',
  },
};

export const USER_PERMISSION_NODE = {
  expiredAt: null,
  grantedBy: ROOT_USER_DETAILS,
  // UPDATE is out of order and DESTROY is unknown, so the table spec covers sorting and filtering.
  actions: ['CREATE', 'READ', 'READ_VALUE', 'DELETE', 'UPDATE', 'DESTROY'],
  principal: USER_PRINCIPAL,
  project: {
    id: 'gid://gitlab/Project/24',
  },
};

export const GROUP_OWNER_PERMISSION_NODE = {
  expiredAt: null,
  grantedBy: null,
  actions: ['READ', 'WRITE', 'DELETE'],
  principal: OWNER_PRINCIPAL,
  group: {
    id: 'gid://gitlab/Group/24',
  },
};

export const GROUP_ROLE_PERMISSION_NODE = {
  expiredAt: '2035-01-01',
  grantedBy: ROOT_USER_DETAILS,
  actions: ['READ', 'WRITE'],
  principal: ROLE_PRINCIPAL,
  group: {
    id: 'gid://gitlab/Group/24',
  },
};

export const GROUP_USER_PERMISSION_NODE = {
  expiredAt: null,
  grantedBy: ROOT_USER_DETAILS,
  actions: ['READ', 'DELETE'],
  principal: USER_PRINCIPAL,
  group: {
    id: 'gid://gitlab/Group/24',
  },
};

export const mockPermissionsQueryResponse = (errors = undefined) => ({
  data: {
    errors,
    secretsPermissions: {
      nodes: [OWNER_PERMISSION_NODE, ROLE_PERMISSION_NODE, USER_PERMISSION_NODE],
    },
  },
});

export const mockGroupPermissionsQueryResponse = (errors = undefined) => ({
  data: {
    errors,
    secretsPermissions: {
      nodes: [GROUP_OWNER_PERMISSION_NODE, GROUP_ROLE_PERMISSION_NODE, GROUP_USER_PERMISSION_NODE],
    },
  },
});
