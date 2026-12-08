import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlFilteredSearch } from '@gitlab/ui';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentFlowFilteredSearch from 'ee/ai/duo_agents_platform/components/common/agent_flow_filtered_search.vue';
import FilteredSearchBar from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import RecentSearchesStorageKeys from 'ee/filtered_search/recent_searches_storage_keys';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import getFlowTypesQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_flow_types.query.graphql';
import getSessionProjectsQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_session_projects.query.graphql';

Vue.use(VueApollo);

const mockFlowTypesNodes = [
  { id: '1', name: 'Code review', foundationalFlowReference: 'code_review/v1' },
  { id: '2', name: 'Convert to gitlab ci', foundationalFlowReference: 'convert_to_gitlab_ci' },
  { id: '3', name: 'Developer', foundationalFlowReference: 'developer/v1' },
  { id: '4', name: 'Fix pipeline', foundationalFlowReference: 'fix_pipeline/v1' },
  { id: '5', name: 'Issue to merge request', foundationalFlowReference: 'issue_to_merge_request' },
  { id: '6', name: 'Software development', foundationalFlowReference: 'software_development' },
];

const mockFlowTypesResponse = {
  data: {
    aiCatalogItems: {
      nodes: mockFlowTypesNodes,
    },
  },
};

const mockFlowTypesQueryHandler = jest.fn().mockResolvedValue(mockFlowTypesResponse);

const mockEmptyFlowTypesHandler = jest.fn().mockResolvedValue({
  data: { aiCatalogItems: { nodes: [] } },
});

const mockFlowTypesErrorHandler = jest
  .fn()
  .mockRejectedValue(new Error('Failed to fetch flow types'));

// In session-recency order, as the API returns them. Neither the names nor the
// ids run in that order, so an expectation below can only be met by keeping the
// API's order -- not by sorting on either field.
const mockSessionProjects = [
  { id: 'gid://gitlab/Project/8', nameWithNamespace: 'Group / Gamma' },
  { id: 'gid://gitlab/Project/41', nameWithNamespace: 'Group / Alpha' },
  { id: 'gid://gitlab/Project/15', nameWithNamespace: 'Group / Beta' },
];

const mockSessionProjectsHandler = jest.fn().mockResolvedValue({
  data: { duoWorkflowRecentSessionProjects: mockSessionProjects },
});

const mockEmptySessionProjectsHandler = jest.fn().mockResolvedValue({
  data: { duoWorkflowRecentSessionProjects: [] },
});

describe('AgentFlowFilteredSearch', () => {
  let wrapper;

  const defaultProps = {
    hasInitialWorkflows: true,
    initialSort: 'UPDATED_DESC',
  };

  const findFilteredSearchBar = () => wrapper.findComponent(FilteredSearchBar);
  const findTimeRangeDropdown = () => wrapper.findComponentByTestId('time-range-filter');

  const expectSearchVariablesUpdatedEvent = (expectedPayload) => {
    const emittedEvents = wrapper.emitted('search-variables-updated');
    expect(emittedEvents).toHaveLength(1);
    expect(emittedEvents[0]).toEqual([expectedPayload]);
  };

  const createWrapper = ({
    props = {},
    provide = {},
    apolloHandlers = [
      [getFlowTypesQuery, mockFlowTypesQueryHandler],
      [getSessionProjectsQuery, mockSessionProjectsHandler],
    ],
    mountFn = shallowMountExtended,
  } = {}) => {
    const apolloProvider = createMockApollo([...apolloHandlers]);

    wrapper = mountFn(AgentFlowFilteredSearch, {
      apolloProvider,
      propsData: { ...defaultProps, ...props },
      provide,
    });

    return waitForPromises();
  };

  afterEach(() => {
    jest.clearAllMocks();
  });

  describe('when component is mounted', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    it('renders the filtered search bar with correct props', () => {
      expect(findFilteredSearchBar().exists()).toBe(true);
      expect(findFilteredSearchBar().props()).toMatchObject({
        namespace: 'duo-agents-platform',
        searchInputPlaceholder: 'Search for a session',
        syncFilterAndSort: true,
        termsAsTokens: true,
        initialSortBy: 'UPDATED_DESC',
        initialFilterValue: [],
      });
    });

    it('uses a registered recent searches storage key', () => {
      const key = findFilteredSearchBar().props('recentSearchesStorageKey');

      expect(RecentSearchesStorageKeys[key]).toBeDefined();
    });

    it('renders the time range filter', () => {
      expect(findTimeRangeDropdown().exists()).toBe(true);
    });

    it('selects the default time range', () => {
      expect(findTimeRangeDropdown().props('selected')).toBe('all');
    });

    it('renders the filtered search bar with sort options', () => {
      expect(findFilteredSearchBar().props('sortOptions')).toEqual([
        {
          id: 1,
          title: 'Created date',
          sortDirection: {
            descending: 'CREATED_DESC',
            ascending: 'CREATED_ASC',
          },
        },
        {
          id: 2,
          title: 'Updated date',
          sortDirection: {
            descending: 'UPDATED_DESC',
            ascending: 'UPDATED_ASC',
          },
        },
      ]);
    });
  });

  describe('when flow types are available', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    it('renders the filtered search bar with filter tokens', () => {
      const tokens = findFilteredSearchBar().props('tokens');

      expect(tokens).toHaveLength(2);

      expect(tokens[0]).toMatchObject({
        type: 'flow-name',
        title: 'Flow',
        icon: 'flow-ai',
        unique: true,
      });
      expect(tokens[0].options).toEqual(
        mockFlowTypesNodes.map((node) => ({
          value: node.foundationalFlowReference,
          title: node.name,
        })),
      );

      expect(tokens[1]).toMatchObject({
        type: 'flow-status-group',
        title: 'Status',
        icon: 'status',
        unique: true,
      });
      expect(tokens[1].options).toEqual([
        { value: 'ACTIVE', title: 'Active' },
        { value: 'PAUSED', title: 'Paused' },
        { value: 'AWAITING_INPUT', title: 'Awaiting input' },
        { value: 'COMPLETED', title: 'Finished' },
        { value: 'FAILED', title: 'Failed' },
        { value: 'CANCELED', title: 'Canceled' },
      ]);
    });
  });

  describe('when showProjectFilter is false', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    it('does not query session projects', () => {
      expect(mockSessionProjectsHandler).not.toHaveBeenCalled();
    });

    it('does not render the project token', () => {
      const types = findFilteredSearchBar()
        .props('tokens')
        .map(({ type }) => type);

      expect(types).not.toContain('flow-project');
    });
  });

  describe('when showProjectFilter is true', () => {
    const findProjectToken = () =>
      findFilteredSearchBar()
        .props('tokens')
        .find(({ type }) => type === 'flow-project');

    describe('and the user has sessions in several projects', () => {
      beforeEach(async () => {
        await createWrapper({ props: { showProjectFilter: true } });
      });

      it('renders the project token with one option per session project', () => {
        expect(findProjectToken()).toMatchObject({
          type: 'flow-project',
          title: 'Project',
          icon: 'project',
          unique: true,
          options: [
            { value: 'gid://gitlab/Project/8', title: 'Group / Gamma' },
            { value: 'gid://gitlab/Project/41', title: 'Group / Alpha' },
            { value: 'gid://gitlab/Project/15', title: 'Group / Beta' },
          ],
        });
      });
    });

    describe('and one of those projects is the one being viewed', () => {
      beforeEach(async () => {
        await createWrapper({
          props: { showProjectFilter: true },
          provide: { currentProjectId: 'gid://gitlab/Project/41' },
        });
      });

      it('sorts the current project first, keeping the order of the rest', () => {
        expect(findProjectToken().options).toEqual([
          { value: 'gid://gitlab/Project/41', title: 'Group / Alpha' },
          { value: 'gid://gitlab/Project/8', title: 'Group / Gamma' },
          { value: 'gid://gitlab/Project/15', title: 'Group / Beta' },
        ]);
      });
    });

    describe('and the user has no session projects', () => {
      beforeEach(async () => {
        await createWrapper({
          props: { showProjectFilter: true },
          apolloHandlers: [
            [getFlowTypesQuery, mockFlowTypesQueryHandler],
            [getSessionProjectsQuery, mockEmptySessionProjectsHandler],
          ],
        });
      });

      it('does not render the project token', () => {
        expect(findProjectToken()).toBeUndefined();
      });
    });
  });

  describe.each`
    description                  | apolloHandlers
    ${'no flow types available'} | ${[[getFlowTypesQuery, mockEmptyFlowTypesHandler]]}
    ${'flow types query fails'}  | ${[[getFlowTypesQuery, mockFlowTypesErrorHandler]]}
  `('when there are $description', ({ apolloHandlers }) => {
    beforeEach(async () => {
      await createWrapper({ apolloHandlers });
    });

    it('does not render the flow token', () => {
      const tokens = findFilteredSearchBar().props('tokens');

      expect(tokens).toHaveLength(1);
      expect(tokens[0]).toMatchObject({
        type: 'flow-status-group',
        title: 'Status',
        icon: 'status',
        unique: true,
      });
    });
  });

  describe('when hasInitialWorkflows is false', () => {
    beforeEach(async () => {
      await createWrapper({ props: { hasInitialWorkflows: false } });
    });

    it('does not render the filtered search bar', () => {
      expect(findFilteredSearchBar().exists()).toBe(false);
    });
  });

  describe('when showTimeRangeFilter is false', () => {
    beforeEach(async () => {
      await createWrapper({ props: { showTimeRangeFilter: false } });
    });

    it('does not render the time range filter', () => {
      expect(findTimeRangeDropdown().exists()).toBe(false);
    });

    describe('and initialFilters has an updatedAfter value', () => {
      beforeEach(async () => {
        await createWrapper({
          props: {
            showTimeRangeFilter: false,
            initialFilters: { updatedAfter: '2020-01-01T00:00:00.000Z' },
          },
        });
        findFilteredSearchBar().vm.$emit('on-sort', 'UPDATED_DESC');
      });

      it('emits search-variables-updated with a non-null updatedAfter', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: {},
          updatedAfter: '2020-06-06T00:00:00.000Z',
        });
      });
    });
  });

  describe('when on-sort is triggered', () => {
    beforeEach(async () => {
      await createWrapper();
      findFilteredSearchBar().vm.$emit('on-sort', 'UPDATED_DESC');
    });

    it('emits search-variables-updated event', () => {
      expectSearchVariablesUpdatedEvent({
        sort: 'UPDATED_DESC',
        filters: {},
        updatedAfter: null,
      });
    });
  });

  describe('when filtering', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    describe('with valid flow-name token', () => {
      beforeEach(() => {
        findFilteredSearchBar().vm.$emit('on-filter', [
          { type: 'flow-name', value: { data: 'convert_to_gitlab_ci' } },
        ]);
      });

      it('emits search-variables-updated event with processed filter parameters', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: { type: 'convert_to_gitlab_ci' },
          updatedAfter: null,
        });
      });
    });

    describe('with valid flow-project token', () => {
      beforeEach(() => {
        findFilteredSearchBar().vm.$emit('on-filter', [
          { type: 'flow-project', value: { data: 'gid://gitlab/Project/41' } },
        ]);
      });

      it('emits search-variables-updated event with processed filter parameters', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: { projectId: 'gid://gitlab/Project/41' },
          updatedAfter: null,
        });
      });
    });

    describe('with valid flow-status-group token', () => {
      beforeEach(() => {
        findFilteredSearchBar().vm.$emit('on-filter', [
          { type: 'flow-status-group', value: { data: 'PAUSED' } },
        ]);
      });

      it('emits search-variables-updated event with processed filter parameters', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: { statusGroup: 'PAUSED' },
          updatedAfter: null,
        });
      });
    });

    describe('with free text search term', () => {
      beforeEach(() => {
        findFilteredSearchBar().vm.$emit('on-filter', [
          { type: 'filtered-search-term', value: { data: 'software dev' } },
        ]);
      });

      it('emits search-variables-updated event with processed filter parameters', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: { search: 'software dev' },
          updatedAfter: null,
        });
      });
    });

    describe('when filters are cleared', () => {
      beforeEach(() => {
        findFilteredSearchBar().vm.$emit('on-filter', []);
      });

      it('emits search-variables-updated event with empty filters', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: {},
          updatedAfter: null,
        });
      });
    });
  });

  describe('search window notice', () => {
    const findSearchWindowNotice = () => wrapper.findByTestId('search-window-notice');
    const searchTerm = { type: 'filtered-search-term', value: { data: 'soft devel' } };
    const projectToken = { type: 'flow-project', value: { data: 'gid://gitlab/Project/41' } };
    const filter = async (tokens) => {
      findFilteredSearchBar().vm.$emit('on-filter', tokens);
      await nextTick();
    };

    describe('when filtering from the search bar', () => {
      beforeEach(async () => {
        await createWrapper({ props: { showProjectFilter: true } });
      });

      describe('with a project filter and a search term', () => {
        beforeEach(async () => {
          await filter([projectToken, searchTerm]);
        });

        it('tells the user search only covers the last 30 days', () => {
          expect(findSearchWindowNotice().text()).toBe(
            'Search only finds sessions created in the last 30 days.',
          );
        });

        describe('when the search term is cleared', () => {
          beforeEach(async () => {
            await filter([projectToken]);
          });

          it('hides the notice', () => {
            expect(findSearchWindowNotice().exists()).toBe(false);
          });
        });
      });

      describe('with only a search term', () => {
        beforeEach(async () => {
          await filter([searchTerm]);
        });

        it('hides the notice', () => {
          expect(findSearchWindowNotice().exists()).toBe(false);
        });
      });

      describe('with only a project filter', () => {
        beforeEach(async () => {
          await filter([projectToken]);
        });

        it('hides the notice', () => {
          expect(findSearchWindowNotice().exists()).toBe(false);
        });
      });
    });

    describe('when filters are restored from a previous visit', () => {
      beforeEach(async () => {
        await createWrapper({
          props: {
            showProjectFilter: true,
            initialFilters: { projectId: 'gid://gitlab/Project/41', search: 'soft devel' },
          },
        });
      });

      it('shows the notice', () => {
        expect(findSearchWindowNotice().exists()).toBe(true);
      });
    });
  });

  describe('when filters are restored from a previous visit', () => {
    const savedFilters = {
      type: 'convert_to_gitlab_ci',
      projectId: 'gid://gitlab/Project/41',
      statusGroup: 'PAUSED',
      search: 'software dev',
    };

    beforeEach(async () => {
      await createWrapper({
        props: {
          initialFilters: { ...savedFilters, updatedAfter: '2020-01-01T00:00:00.000Z' },
        },
      });
    });

    it('seeds the search bar with a token for each saved filter', () => {
      expect(findFilteredSearchBar().props('initialFilterValue')).toEqual([
        { type: 'flow-name', value: { data: 'convert_to_gitlab_ci', operator: '=' } },
        { type: 'flow-project', value: { data: 'gid://gitlab/Project/41', operator: '=' } },
        { type: 'flow-status-group', value: { data: 'PAUSED', operator: '=' } },
        { type: 'filtered-search-term', value: { data: 'software dev' } },
      ]);
    });

    it('selects the time range implied by the saved filters', () => {
      expect(findTimeRangeDropdown().props('selected')).toBe('available');
    });

    describe('and then only the sort is changed', () => {
      beforeEach(() => {
        findFilteredSearchBar().vm.$emit('on-sort', 'CREATED_ASC');
      });

      it('keeps the restored filters and recomputes updatedAfter', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'CREATED_ASC',
          filters: savedFilters,
          updatedAfter: '2020-06-06T00:00:00.000Z',
        });
      });
    });
  });

  describe('time range filter', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    describe('when time range is set to "all"', () => {
      beforeEach(() => {
        findTimeRangeDropdown().vm.$emit('select', 'all');
      });

      it('emits search-variables-updated event with updatedAfter as null', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: {},
          updatedAfter: null,
        });
      });
    });

    describe('when time range is set to "available"', () => {
      beforeEach(() => {
        findTimeRangeDropdown().vm.$emit('select', 'available');
      });

      it('emits search-variables-updated event with updatedAfter set to 30 days ago', () => {
        expectSearchVariablesUpdatedEvent({
          sort: 'UPDATED_DESC',
          filters: {},
          updatedAfter: '2020-06-06T00:00:00.000Z',
        });
      });
    });
  });

  describe('when the side panel saves a project filter to recent searches', () => {
    const findGlFilteredSearch = () => wrapper.findComponent(GlFilteredSearch);

    beforeEach(async () => {
      await createWrapper({ props: { showProjectFilter: true }, mountFn: mountExtended });
      findGlFilteredSearch().vm.$emit('input', [
        { type: 'flow-project', value: { data: 'gid://gitlab/Project/41', operator: '=' } },
      ]);
      findGlFilteredSearch().vm.$emit('submit');
      await waitForPromises();
      wrapper.destroy();
    });

    afterEach(() => {
      localStorage.clear();
    });

    describe('and a search bar without the project filter is mounted', () => {
      beforeEach(async () => {
        await createWrapper({ props: { showProjectFilter: false }, mountFn: mountExtended });
      });

      it('does not show the project filter in recent searches', () => {
        const historyTokenTypes = findGlFilteredSearch()
          .props('historyItems')
          .flat()
          .map(({ type }) => type);

        expect(historyTokenTypes).not.toContain('flow-project');
      });
    });
  });
});
