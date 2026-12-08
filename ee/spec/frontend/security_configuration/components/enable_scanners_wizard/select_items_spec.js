import Vue, { markRaw } from 'vue';
import VueApollo from 'vue-apollo';
import { GlFormCheckbox, GlKeysetPagination, GlTable } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import EnableScannersSelectItems from 'ee/security_configuration/components/enable_scanners_wizard/select_items.vue';
import FilteredSearchBar from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import CheckboxCell from 'ee/security_inventory/components/checkbox_cell.vue';
import InventoryDashboardFilteredSearchBar from 'ee/security_inventory/components/inventory_dashboard_filtered_search_bar.vue';
import getSecurityCategoriesAndAttributes from 'ee/security_configuration/graphql/group_security_categories_and_attributes.query.graphql';
import groupScannerDetailsProjectsQuery from 'ee/security_configuration/graphql/scan_profiles/group_scanner_details_projects.query.graphql';
import subgroupsSecurityDetailsQuery from 'ee/security_inventory/graphql/subgroups_security_details.query.graphql';

jest.mock('~/alert');

Vue.use(VueApollo);

describe('EnableScannersSelectItems', () => {
  let wrapper;
  let wizard;

  const pageInfo = ({ hasNextPage = false, hasPreviousPage = false } = {}) => ({
    __typename: 'PageInfo',
    hasNextPage,
    hasPreviousPage,
    startCursor: hasPreviousPage ? 'start' : null,
    endCursor: hasNextPage ? 'end' : null,
  });

  const mockSubgroup = (id) => ({
    __typename: 'Group',
    id: `gid://gitlab/Group/${id}`,
    name: `Subgroup ${id}`,
    path: `subgroup-${id}`,
    fullPath: `group/subgroup-${id}`,
    avatarUrl: null,
    webPath: `/group/subgroup-${id}`,
    updatedAt: null,
    descendantGroupsCount: 0,
    projectsCount: 1,
    analyzerStatuses: [],
    vulnerabilityNamespaceStatistic: null,
  });

  const mockProject = (id) => ({
    id: `gid://gitlab/Project/${id}`,
    avatarUrl: null,
    name: `Project ${id}`,
    fullPath: `group/project-${id}`,
    webPath: `/group/project-${id}`,
    group: { id: 'gid://gitlab/Group/1', name: 'Group', webPath: '/group' },
    securityConfigurationPath: `/group/project-${id}/-/security/configuration`,
    securityScanProfiles: [],
    analyzerStatuses: [],
    scanProfileStatuses: [],
    securityAttributes: { nodes: [] },
    __typename: 'Project',
  });

  const subgroups = [mockSubgroup(1), mockSubgroup(2)];
  const projects = [mockProject(1), mockProject(2)];

  const projectsResponse = ({ nodes = projects, projectsPageInfo = pageInfo() } = {}) => ({
    data: {
      namespaceSecurityProjects: {
        __typename: 'NamespaceSecurityProjectConnection',
        pageInfo: projectsPageInfo,
        nodes,
      },
    },
  });

  const subgroupsResponse = ({ nodes = subgroups, groupsPageInfo = pageInfo() } = {}) => ({
    data: {
      group: {
        __typename: 'Group',
        id: 'gid://gitlab/Group/1',
        descendantGroups: {
          __typename: 'GroupConnection',
          pageInfo: groupsPageInfo,
          nodes,
        },
      },
    },
  });

  const categoriesResponse = {
    data: { group: { __typename: 'Group', id: 'gid://gitlab/Group/1', securityCategories: [] } },
  };

  const createComponent = ({
    canReadAttributes = true,
    selectedItems = [],
    toggleItem = jest.fn(),
    toggleVisibleItems = jest.fn(),
    subgroupsHandler = jest.fn().mockResolvedValue(subgroupsResponse()),
    projectsHandler = jest.fn().mockResolvedValue(projectsResponse()),
    coverageColumns,
  } = {}) => {
    wizard = { selectedItems, toggleItem, toggleVisibleItems };

    wrapper = mountExtended(EnableScannersSelectItems, {
      apolloProvider: createMockApollo([
        [subgroupsSecurityDetailsQuery, subgroupsHandler],
        [groupScannerDetailsProjectsQuery, projectsHandler],
        [getSecurityCategoriesAndAttributes, jest.fn().mockResolvedValue(categoriesResponse)],
      ]),
      propsData: { coverageColumns },
      provide: {
        groupFullPath: 'group/path',
        groupId: 1,
        canReadAttributes,
        wizard,
      },
      stubs: {
        GlTable: stubComponent(GlTable, {
          props: ['items', 'fields', 'busy'],
          template: `
            <div>
              <slot name="head(checkbox)" />
              <div v-for="(item, index) in items" :key="index">
                <slot name="cell(checkbox)" :item="item" />
                <slot name="cell(extraCoverage)" :item="item" />
              </div>
            </div>
          `,
        }),
        GlDisclosureDropdown: true,
        GlDisclosureDropdownItem: true,
        NameCell: true,
        ToolCoverageCell: true,
        AttributesCell: true,
      },
    });
  };

  const findSearchBar = () => wrapper.findComponent(InventoryDashboardFilteredSearchBar);
  const findSelectAllCheckbox = () => wrapper.findComponent(GlFormCheckbox);
  const findItemCheckboxes = () => wrapper.findAllComponents(CheckboxCell);
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);
  const findTable = () => wrapper.findComponent(GlTable);
  const findWarningIcon = () => wrapper.findByTestId('warning-icon');

  describe('browsing', () => {
    it('renders subgroups before projects', async () => {
      createComponent();
      await waitForPromises();

      const checkboxIds = findItemCheckboxes().wrappers.map(
        (checkbox) => checkbox.props('item').id,
      );

      expect(checkboxIds).toEqual([...subgroups, ...projects].map((item) => item.id));
    });

    it('fetches direct projects without subgroups', async () => {
      const projectsHandler = jest.fn().mockResolvedValue(projectsResponse());
      createComponent({ projectsHandler });
      await waitForPromises();

      expect(projectsHandler).toHaveBeenCalledWith(
        expect.objectContaining({ includeSubgroups: false }),
      );
    });

    it('fetches subgroups', async () => {
      const subgroupsHandler = jest.fn().mockResolvedValue(subgroupsResponse());
      createComponent({ subgroupsHandler });
      await waitForPromises();

      expect(subgroupsHandler).toHaveBeenCalled();
    });

    it('fetches no capabilities without coverage columns', async () => {
      const subgroupsHandler = jest.fn().mockResolvedValue(subgroupsResponse());
      const projectsHandler = jest.fn().mockResolvedValue(projectsResponse());
      createComponent({ subgroupsHandler, projectsHandler });
      await waitForPromises();

      expect(subgroupsHandler).toHaveBeenCalledWith(
        expect.objectContaining({ showCapabilities: false }),
      );
      expect(projectsHandler).toHaveBeenCalledWith(
        expect.objectContaining({ showCapabilities: false }),
      );
    });
  });

  describe('coverage columns', () => {
    const ExtraCoverageCell = {
      name: 'ExtraCoverageCell',
      props: ['item', 'compact'],
      render: (h) => h('span'),
    };
    const coverageColumns = [
      {
        key: 'extraCoverage',
        label: 'Extra coverage',
        component: markRaw(ExtraCoverageCell),
        props: { compact: true },
      },
    ];
    const triageAndRemediationCoverage = {
      __typename: 'TriageAndRemediationCoverage',
      capabilities: [
        {
          __typename: 'TriageAndRemediationCapability',
          triggerType: 'SAST_FALSE_POSITIVE',
          enabled: true,
          runMode: 'MANUAL',
          flowStatus: 'AVAILABLE',
        },
      ],
    };
    let subgroupsHandler;
    let projectsHandler;

    beforeEach(async () => {
      subgroupsHandler = jest.fn().mockResolvedValue(
        subgroupsResponse({
          nodes: subgroups.map((subgroup) => ({
            ...subgroup,
            triageAndRemediationCoverageCounters: null,
          })),
        }),
      );
      projectsHandler = jest.fn().mockResolvedValue(
        projectsResponse({
          nodes: projects.map((project) => ({
            ...project,
            duoFeaturesEnabled: false,
            triageAndRemediationCoverage,
          })),
        }),
      );
      createComponent({ subgroupsHandler, projectsHandler, coverageColumns });
      await waitForPromises();
    });

    it('adds each column after Scanner coverage', () => {
      expect(
        findTable()
          .props('fields')
          .map(({ key }) => key),
      ).toEqual([
        'checkbox',
        'name',
        'toolCoverage',
        'extraCoverage',
        'securityAttributes',
        'actions',
      ]);
    });

    it("renders each column's component in its cells", () => {
      expect(wrapper.findAllComponents(ExtraCoverageCell)).toHaveLength(
        subgroups.length + projects.length,
      );
    });

    it("passes each row's item to its column component", () => {
      const cellIds = wrapper
        .findAllComponents(ExtraCoverageCell)
        .wrappers.map((cell) => cell.props('item').id);

      expect(cellIds).toEqual([...subgroups, ...projects].map((item) => item.id));
    });

    it('fetches capabilities for subgroups and projects', () => {
      expect(subgroupsHandler).toHaveBeenCalledWith(
        expect.objectContaining({ showCapabilities: true }),
      );
      expect(projectsHandler).toHaveBeenCalledWith(
        expect.objectContaining({ showCapabilities: true }),
      );
    });

    it("passes each column's props to its component", () => {
      expect(
        wrapper.findAllComponents(ExtraCoverageCell).wrappers.map((cell) => cell.props('compact')),
      ).toEqual([...subgroups, ...projects].map(() => true));
    });

    it("passes each project's capabilities to its cell", () => {
      const coverages = wrapper
        .findAllComponents(ExtraCoverageCell)
        .wrappers.slice(subgroups.length)
        .map((cell) => cell.props('item').triageAndRemediationCoverage);

      expect(coverages).toEqual(projects.map(() => triageAndRemediationCoverage));
    });

    it('passes whether GitLab Duo is on for each project to its cell', () => {
      const duoFeaturesEnabled = wrapper
        .findAllComponents(ExtraCoverageCell)
        .wrappers.slice(subgroups.length)
        .map((cell) => cell.props('item').duoFeaturesEnabled);

      expect(duoFeaturesEnabled).toEqual(projects.map(() => false));
    });
  });

  describe('search bar', () => {
    it('renders the filtered search', async () => {
      createComponent();
      await waitForPromises();

      expect(findSearchBar().findComponent(FilteredSearchBar).exists()).toBe(true);
    });
  });

  describe('filtering', () => {
    const filters = {
      search: 'my term',
      securityAnalyzerFilters: [{ analyzerType: 'SAST' }],
      vulnerabilityCountFilters: [{ severity: 'HIGH' }],
      attributeFilters: [{ id: 'gid://gitlab/Attribute/1' }],
    };

    it('passes the active search and filter values as query variables', async () => {
      const projectsHandler = jest.fn().mockResolvedValue(projectsResponse());
      createComponent({ projectsHandler });
      await waitForPromises();

      findSearchBar().vm.$emit('filter-subgroups-and-projects', filters);
      await waitForPromises();

      expect(projectsHandler).toHaveBeenLastCalledWith(expect.objectContaining(filters));
    });

    it('skips subgroups and searches all descendants when a filter is active', async () => {
      const subgroupsHandler = jest.fn().mockResolvedValue(subgroupsResponse());
      const projectsHandler = jest.fn().mockResolvedValue(projectsResponse());
      createComponent({ subgroupsHandler, projectsHandler });
      await waitForPromises();

      subgroupsHandler.mockClear();
      findSearchBar().vm.$emit('filter-subgroups-and-projects', filters);
      await waitForPromises();

      expect(subgroupsHandler).not.toHaveBeenCalled();
      expect(projectsHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ includeSubgroups: true }),
      );
    });
  });

  describe('pagination', () => {
    it('is hidden when there are no further pages', async () => {
      createComponent();
      await waitForPromises();

      expect(findPagination().exists()).toBe(false);
    });

    it('is shown when a resource has a next page', async () => {
      const projectsHandler = jest
        .fn()
        .mockResolvedValue(projectsResponse({ projectsPageInfo: pageInfo({ hasNextPage: true }) }));
      createComponent({ projectsHandler });
      await waitForPromises();

      expect(findPagination().props('hasNextPage')).toBe(true);
    });

    it('fetches the next page on next', async () => {
      const projectsHandler = jest
        .fn()
        .mockResolvedValue(projectsResponse({ projectsPageInfo: pageInfo({ hasNextPage: true }) }));
      createComponent({ projectsHandler });
      await waitForPromises();

      projectsHandler.mockClear();
      findPagination().vm.$emit('next');
      await waitForPromises();

      expect(projectsHandler).toHaveBeenCalled();
    });
  });

  describe('error handling', () => {
    it('shows an alert when fetching fails', async () => {
      const subgroupsHandler = jest.fn().mockRejectedValue(new Error('nope'));
      createComponent({ subgroupsHandler });
      await waitForPromises();

      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({
          message: 'An error occurred while fetching subgroups and projects. Please try again.',
        }),
      );
    });
  });

  describe('selection summary', () => {
    it('shows a count of selected items', () => {
      createComponent({ selectedItems: [projects[0], projects[1]] });

      expect(wrapper.text()).toContain('2 items selected');
      expect(findWarningIcon().exists()).toBe(false);
    });

    it('shows a warning icon when the selection limit is reached', () => {
      const selectedItems = Array.from({ length: 100 }, (_, i) => mockProject(i));
      createComponent({ selectedItems });

      expect(findWarningIcon().exists()).toBe(true);
    });
  });

  describe('select-all checkbox', () => {
    it('calls toggleVisibleItems with the visible items on change', async () => {
      const toggleVisibleItems = jest.fn();

      createComponent({ toggleVisibleItems });
      await waitForPromises();

      findSelectAllCheckbox().vm.$emit('change', true);

      expect(toggleVisibleItems).toHaveBeenCalledWith(true, [...subgroups, ...projects]);
    });
  });

  describe('item checkbox', () => {
    it('calls toggleItem on change', async () => {
      const toggleItem = jest.fn();

      createComponent({ toggleItem });
      await waitForPromises();

      const checkbox = findItemCheckboxes().at(0);
      const item = checkbox.props('item');

      checkbox.vm.$emit('select-item', item, true);

      expect(toggleItem).toHaveBeenCalledWith(item, true);
    });

    it('is checked when the item is in selectedItems', async () => {
      createComponent({ selectedItems: [{ id: subgroups[0].id }] });
      await waitForPromises();

      expect(findItemCheckboxes().at(0).props('isSelected')).toBe(true);
    });

    it('is disabled when the selection limit is reached', async () => {
      const selectedItems = Array.from({ length: 100 }, (_, i) => mockProject(i));
      createComponent({ selectedItems });
      await waitForPromises();

      expect(findItemCheckboxes().at(0).props('isSelectedLimitReached')).toBe(true);
    });
  });
});
