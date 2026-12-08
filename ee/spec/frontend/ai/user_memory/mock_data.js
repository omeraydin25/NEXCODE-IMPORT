export const acme = {
  id: 'gid://gitlab/Group/1',
  name: 'Acme Corp',
  fullPath: 'acme-corp',
  avatarUrl: null,
  __typename: 'Group',
};

export const beta = {
  id: 'gid://gitlab/Group/2',
  name: 'Beta',
  fullPath: 'beta',
  avatarUrl: '/b.png',
  __typename: 'Group',
};

export const groupsResponse = (nodes) => ({
  data: { groups: { count: nodes.length, nodes, __typename: 'GroupConnection' } },
});
