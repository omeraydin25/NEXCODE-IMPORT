// Not in a `.stories.js` file, because Storybook turns every named export of one into a story.
/* eslint-disable @gitlab/require-i18n-strings, @gitlab/no-hardcoded-urls -- Mock data, not real strings or URLs */
import createMockApollo from 'helpers/mock_apollo_helper';
import getFrecentGroupsQuery from '../graphql/get_frecent_groups.query.graphql';
import getSubgroupProjectsQuery from '../graphql/get_subgroup_projects.query.graphql';
import getTopLevelGroupsQuery from '../graphql/get_top_level_groups.query.graphql';
import searchNamespacesGlobalQuery from '../graphql/search_namespaces_global.query.graphql';

const groupFullPath = 'gitlab-org';
export const REQUIRED_PERMISSION = 'readProAiAnalytics';

// The group fragment also selects `readEnterpriseAiAnalytics`; a mock without it makes Apollo warn
// about a missing field.
export const groupPermissions = (granted = true) => ({
  __typename: 'GroupPermissions',
  [REQUIRED_PERMISSION]: granted,
  readEnterpriseAiAnalytics: granted,
});
const projectPermissions = () => ({
  __typename: 'ProjectPermissions',
  [REQUIRED_PERMISSION]: true,
});

// Every connection the queries page asks for `pageInfo`, so the mocks answer with a last page.
export const lastPage = { __typename: 'PageInfo', hasNextPage: false, endCursor: null };

const mockProject = (id, name, path) => ({
  __typename: 'Project',
  id: `gid://gitlab/Project/${id}`,
  name,
  fullName: `GitLab.org / ${name}`,
  fullPath: `${groupFullPath}/${path}`,
  userPermissions: projectPermissions(),
});

const mockSubgroup = ({ id, name, path, projectsCount = 0, descendantGroupsCount = 0 }) => ({
  __typename: 'Group',
  id: `gid://gitlab/Group/${id}`,
  name,
  fullName: `GitLab.org / ${name}`,
  fullPath: `${groupFullPath}/${path}`,
  userPermissions: groupPermissions(),
  projectsCount,
  descendantGroupsCount,
});

const frontend = mockSubgroup({
  id: 10,
  name: 'Frontend',
  path: 'frontend',
  projectsCount: 1,
  descendantGroupsCount: 2,
});
export const mockTopLevelGroup = ({
  id,
  name,
  path,
  projectsCount = 0,
  descendantGroupsCount = 0,
}) => ({
  __typename: 'Group',
  id: `gid://gitlab/Group/${id}`,
  name,
  fullName: name,
  fullPath: path,
  userPermissions: groupPermissions(),
  projectsCount,
  descendantGroupsCount,
});

export const capsuleCorp = mockTopLevelGroup({
  id: 20,
  name: 'Capsule Corp',
  path: 'capsule-corp',
  projectsCount: 2,
  descendantGroupsCount: 1,
});
export const acme = mockTopLevelGroup({ id: 21, name: 'Acme Inc', path: 'acme', projectsCount: 1 });
// Nothing beneath it at all, so it gets no chevron.
export const empty = mockTopLevelGroup({ id: 22, name: 'Side Quests', path: 'side-quests' });

export const topLevelProject = ({ id, name, path, group, parent = group }) => ({
  __typename: 'Project',
  id: `gid://gitlab/Project/${id}`,
  name,
  fullName: `${group.name} / ${name}`,
  fullPath: `${group.fullPath}/${path}`,
  userPermissions: projectPermissions(),
  namespace: { __typename: 'Group', id: parent.id, name: parent.name, fullPath: parent.fullPath },
});

// A subgroup of Capsule Corp, which only ever shows up as a project's parent label.
const research = {
  __typename: 'Group',
  id: 'gid://gitlab/Group/23',
  name: 'Research',
  fullPath: `${capsuleCorp.fullPath}/research`,
};

export const projectsByTopLevelGroup = {
  [capsuleCorp.fullPath]: [
    topLevelProject({ id: 30, name: 'Time Machine', path: 'time-machine', group: capsuleCorp }),
    topLevelProject({
      id: 31,
      name: 'Gravity Chamber',
      path: 'research/gravity-chamber',
      group: capsuleCorp,
      parent: research,
    }),
    topLevelProject({ id: 32, name: 'Dragon Radar', path: 'dragon-radar', group: capsuleCorp }),
  ],
  [acme.fullPath]: [topLevelProject({ id: 33, name: 'Anvil', path: 'anvil', group: acme })],
};

// Search reaches every depth, so its results come from places the browse view cannot show.
const designSystem = {
  __typename: 'Group',
  id: 'gid://gitlab/Group/40',
  name: 'Design system',
  fullName: 'GitLab.org / Frontend / Design system',
  fullPath: `${groupFullPath}/frontend/design-system`,
  userPermissions: groupPermissions(),
  namespace: {
    __typename: 'Group',
    id: frontend.id,
    name: frontend.name,
    fullPath: frontend.fullPath,
  },
};

const searchProjects = [
  {
    ...mockProject(41, 'Pajamas', 'frontend/design-system/pajamas'),
    namespace: {
      __typename: 'Group',
      id: designSystem.id,
      name: designSystem.name,
      fullPath: designSystem.fullPath,
    },
  },
  {
    ...mockProject(42, 'Design tools', 'frontend/tooling/design'),
    namespace: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/13',
      name: 'Tooling',
      fullPath: `${groupFullPath}/frontend/tooling`,
    },
  },
];

const mockOrganization = {
  __typename: 'Organization',
  id: 'gid://gitlab/Organizations::Organization/1',
  name: 'Business Org Inc',
};

const respondWithGlobalSearch = () => () =>
  Promise.resolve({
    data: {
      organization: {
        ...mockOrganization,
        groups: { __typename: 'GroupConnection', nodes: [designSystem], pageInfo: lastPage },
        projects: { __typename: 'ProjectConnection', nodes: searchProjects, pageInfo: lastPage },
      },
    },
  });

// No frecent group, so the picker opens with nothing selected rather than a derived default.
const respondWithFrecentGroups = () => () => Promise.resolve({ data: { frecentGroups: [] } });

export const respondWithTopLevelGroups = (groups) => () =>
  Promise.resolve({
    data: {
      organization: {
        ...mockOrganization,
        groups: { __typename: 'GroupConnection', nodes: groups, pageInfo: lastPage },
      },
    },
  });

export const respondWithSubgroupProjects =
  (projects = projectsByTopLevelGroup) =>
  ({ fullPath }) =>
    Promise.resolve({
      data: {
        group: {
          __typename: 'Group',
          id: `gid://gitlab/Group/${fullPath}`,
          projects: {
            __typename: 'ProjectConnection',
            nodes: projects[fullPath] ?? [],
            pageInfo: lastPage,
          },
        },
      },
    });

export const defaultScopePickerHandlers = {
  subgroupRequestHandler: respondWithSubgroupProjects(),
  topLevelGroupsRequestHandler: respondWithTopLevelGroups([capsuleCorp, acme, empty]),
  globalSearchRequestHandler: respondWithGlobalSearch(),
  frecentGroupsRequestHandler: respondWithFrecentGroups(),
};

export const createScopePickerApollo = ({
  frecentGroupsRequestHandler,
  subgroupRequestHandler,
  topLevelGroupsRequestHandler,
  globalSearchRequestHandler,
}) =>
  createMockApollo([
    [getFrecentGroupsQuery, frecentGroupsRequestHandler],
    [getSubgroupProjectsQuery, subgroupRequestHandler],
    [getTopLevelGroupsQuery, topLevelGroupsRequestHandler],
    [searchNamespacesGlobalQuery, globalSearchRequestHandler],
  ]);
