// The checkbox label cap that lets long names truncate lives in the page bundle.
import '../../../../stylesheets/page_bundles/explore_analytics_dashboards.scss';
import ScopePicker from './scope_picker.vue';
import {
  REQUIRED_PERMISSION,
  acme,
  capsuleCorp,
  createScopePickerApollo,
  defaultScopePickerHandlers,
  empty,
  groupPermissions,
  lastPage,
  mockTopLevelGroup,
  projectsByTopLevelGroup,
  respondWithSubgroupProjects,
  respondWithTopLevelGroups,
  topLevelProject,
} from './scope_picker_mock_data';

export default {
  component: ScopePicker,
  title: 'explore/analytics_dashboards/components/scope_picker',
};

const Template = (args, { argTypes }) => ({
  components: { ScopePicker },
  apolloProvider: createScopePickerApollo(args),
  props: Object.keys(argTypes),
  template: `
    <div style="height:500px;" class="gl-py-3">
      <scope-picker
        ref="picker"
        :require-permissions="requirePermissions"
        :show-organization="showOrganization"
        :multi-select="multiSelect"
        @change="onChange"
      />
    </div>`,
  mounted() {
    // Expand up front, so stories that are about an expanded top-level group open on that state.
    if (args.expandedPath) this.$refs.picker.toggleExpanded(args.expandedPath);
    // Same for search: set the term directly, so the results view is what the story opens on.
    // The listbox owns the search input's own value, so the box itself still reads as empty.
    if (args.searchTerm) this.$refs.picker.setSearchTerm(args.searchTerm);
  },
  methods: {
    onChange(namespace) {
      // eslint-disable-next-line no-console
      console.log('change', namespace);
    },
  },
});

// The user's own top-level groups, flat, expanding to every project beneath a group however deep
// it sits -- Gravity Chamber comes from a subgroup, which is what draws its parent label. Side
// Quests holds nothing, so it gets no chevron. One row opens up front, so a single story covers
// both the collapsed and the expanded state.
export const Default = Template.bind({});
Default.args = {
  ...defaultScopePickerHandlers,
  expandedPath: capsuleCorp.fullPath,
};

// Several picks at once. They are pinned in a Selected section above the list and counted in the
// footer against the 20 slots, and they only reach the page once the listbox closes.
export const MultiSelect = Template.bind({});
MultiSelect.args = {
  ...Default.args,
  multiSelect: true,
};

// Show Organization at the root of the list, with the top-level groups beneath it, and a load that
// names no scope starts on it. Selecting it covers everything, so every group below shows ticked.
export const ShowOrganization = Template.bind({});
ShowOrganization.args = {
  ...Default.args,
  showOrganization: true,
  multiSelect: true,
};

// A group can look expandable on its direct counts and still turn up empty -- archived projects
// are counted but excluded, and a subgroup may hold nothing. Acme stands in for that here.
export const EmptyGroup = Template.bind({});
EmptyGroup.args = {
  ...Default.args,
  subgroupRequestHandler: () =>
    Promise.resolve({
      data: {
        group: {
          __typename: 'Group',
          id: acme.id,
          projects: { __typename: 'ProjectConnection', nodes: [], pageInfo: lastPage },
        },
      },
    }),
  expandedPath: acme.fullPath,
};

// Search replaces the browse view entirely. Results are flat, and every row names its parent,
// since a match can come from any depth. The term is set on mount, so the results view is what
// the story opens on.
export const SearchResults = Template.bind({});
SearchResults.args = {
  ...Default.args,
  searchTerm: 'design',
  expandedPath: undefined,
};

const restrictGroup = (group) => ({
  ...group,
  userPermissions: groupPermissions(false),
});

const restrictProject = (project) => ({
  ...project,
  userPermissions: { __typename: 'ProjectPermissions', [REQUIRED_PERMISSION]: false },
});

// Rows the user lacks the required permission on carry a Restricted badge and cannot be picked.
// Acme is restricted outright; inside Capsule Corp, Dragon Radar is restricted, and so is Gravity
// Chamber, whose badge takes the place of its parent label.
export const RestrictedNamespaces = Template.bind({});
RestrictedNamespaces.args = {
  ...Default.args,
  requirePermissions: [REQUIRED_PERMISSION],
  topLevelGroupsRequestHandler: respondWithTopLevelGroups([
    capsuleCorp,
    restrictGroup(acme),
    empty,
  ]),
  subgroupRequestHandler: respondWithSubgroupProjects({
    [capsuleCorp.fullPath]: projectsByTopLevelGroup[capsuleCorp.fullPath].map((project) =>
      ['Dragon Radar', 'Gravity Chamber'].includes(project.name)
        ? restrictProject(project)
        : project,
    ),
  }),
};

const longNamesGroup = mockTopLevelGroup({
  id: 50,
  name: 'Scope picker test group with a long name to check truncation',
  path: 'long-names',
  projectsCount: 4,
  descendantGroupsCount: 1,
});

const longNamesSubgroup = {
  __typename: 'Group',
  id: 'gid://gitlab/Group/51',
  name: 'Platform engineering and developer productivity tooling',
  fullPath: `${longNamesGroup.fullPath}/platform`,
};

// Long names truncate with a tooltip, while the parent label and Restricted badge keep up to 3/8 of
// the row. The short name is there to show that names which fit are left alone.
export const LongNames = Template.bind({});
LongNames.args = {
  ...Default.args,
  requirePermissions: [REQUIRED_PERMISSION],
  topLevelGroupsRequestHandler: respondWithTopLevelGroups([longNamesGroup, acme]),
  subgroupRequestHandler: respondWithSubgroupProjects({
    [longNamesGroup.fullPath]: [
      topLevelProject({
        id: 52,
        name: 'Top Project 33 with an exceptionally long name to test truncation in the scope picker xxxxxxxxxxxxxx',
        path: 'top-project-33',
        group: longNamesGroup,
      }),
      topLevelProject({
        id: 53,
        name: 'Nested project with a long name that sits in a subgroup with an equally long name',
        path: 'platform/nested-project',
        group: longNamesGroup,
        parent: longNamesSubgroup,
      }),
      restrictProject(
        topLevelProject({
          id: 54,
          name: 'Restricted project with a long name that must never push its badge out of view',
          path: 'restricted-project',
          group: longNamesGroup,
        }),
      ),
      topLevelProject({ id: 55, name: 'Short name', path: 'short-name', group: longNamesGroup }),
    ],
  }),
  expandedPath: longNamesGroup.fullPath,
};
