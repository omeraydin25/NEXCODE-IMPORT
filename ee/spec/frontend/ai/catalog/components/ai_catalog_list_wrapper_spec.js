import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import FilteredSearchBar from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import AiCatalogListWrapper from 'ee/ai/catalog/components/ai_catalog_list_wrapper.vue';
import AiCatalogList from 'ee/ai/catalog/components/ai_catalog_list.vue';
import { SORT_OPTIONS } from 'ee/ai/catalog/constants';
import { mockAgents, mockPageInfo } from '../mock_data';

describe('AiCatalogListWrapper', () => {
  let wrapper;

  const mockItems = mockAgents;
  const mockEmptyStateTitle = 'Get started with AI';
  const mockEmptyStateDescription = 'Build agents and flows';
  const mockEmptyStateButtonHref = '/explore/ai-catalog';
  const mockEmptyStateButtonText = 'Explore AI Catalog';

  const createComponent = ({ props = {}, provide = {} } = {}) => {
    wrapper = shallowMountExtended(AiCatalogListWrapper, {
      provide: {
        isGroupNamespace: false,
        ...provide,
      },
      propsData: {
        items: mockItems,
        isLoading: false,
        pageInfo: mockPageInfo,
        emptyStateTitle: mockEmptyStateTitle,
        emptyStateDescription: mockEmptyStateDescription,
        emptyStateButtonHref: mockEmptyStateButtonHref,
        emptyStateButtonText: mockEmptyStateButtonText,
        initialSortBy: '',
        ...props,
      },
    });
  };

  const findFilteredSearchBar = () => wrapper.findComponent(FilteredSearchBar);
  const findAiCatalogList = () => wrapper.findComponent(AiCatalogList);

  describe('component rendering', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders FilteredSearchBar component when items are present', () => {
      expect(findFilteredSearchBar().exists()).toBe(true);
    });

    it('hides FilteredSearchBar when there are no items and no search term', () => {
      createComponent({ props: { items: [], searchTerm: '' } });

      expect(findFilteredSearchBar().exists()).toBe(false);
    });

    it('shows FilteredSearchBar when there are no items but a search term is active', () => {
      createComponent({ props: { items: [], searchTerm: 'foo' } });

      expect(findFilteredSearchBar().exists()).toBe(true);
    });

    it('shows FilteredSearchBar while loading even with no items', () => {
      createComponent({ props: { items: [], isLoading: true } });

      expect(findFilteredSearchBar().exists()).toBe(true);
    });

    it('renders AiCatalogList component', () => {
      expect(findAiCatalogList().exists()).toBe(true);
    });

    it('passes correct props to AiCatalogList', () => {
      const catalogList = findAiCatalogList();

      expect(catalogList.props()).toMatchObject({
        items: mockItems,
        isLoading: false,
        emptyStateTitle: mockEmptyStateTitle,
        emptyStateDescription: mockEmptyStateDescription,
        emptyStateButtonHref: mockEmptyStateButtonHref,
        emptyStateButtonText: mockEmptyStateButtonText,
      });
    });

    it('initializes with empty search term', () => {
      expect(findAiCatalogList().props('search')).toBe('');
    });
  });

  describe('search and filter functionality', () => {
    beforeEach(() => {
      createComponent();
    });

    it('emits filter event when FilteredSearchBar emits on-filter', () => {
      findFilteredSearchBar().vm.$emit('on-filter', []);

      expect(wrapper.emitted('filter')).toHaveLength(1);
    });

    it('passes the search scope placeholder to FilteredSearchBar', () => {
      expect(findFilteredSearchBar().props('searchInputPlaceholder')).toBe(
        'Search by name or description',
      );
    });

    it('does not pass the enablement token outside a group', () => {
      expect(findFilteredSearchBar().props('tokens')).toEqual([]);
    });
  });

  describe('recent searches storage key', () => {
    it.each`
      context             | provide                                                   | expectedKey
      ${'the AI Catalog'} | ${{ isGroupNamespace: false, isProjectNamespace: false }} | ${'ai-catalog'}
      ${'a group'}        | ${{ isGroupNamespace: true, isProjectNamespace: false }}  | ${'ai-catalog-group'}
      ${'a project'}      | ${{ isGroupNamespace: false, isProjectNamespace: true }}  | ${'ai-catalog-project'}
    `('uses $expectedKey in $context', ({ provide, expectedKey }) => {
      createComponent({ provide });

      expect(findFilteredSearchBar().props('recentSearchesStorageKey')).toBe(expectedKey);
    });
  });

  describe('enablement filter in a group', () => {
    beforeEach(() => {
      createComponent({ provide: { isGroupNamespace: true } });
    });

    it('passes the enablement token to FilteredSearchBar', () => {
      expect(findFilteredSearchBar().props('tokens')).toEqual([
        expect.objectContaining({
          type: 'enabled-by',
          operators: [
            { value: '=', description: 'is' },
            { value: '||', description: 'is one of' },
          ],
          multiSelect: true,
        }),
      ]);
    });

    it('emits the selected enablement values with the filter event', () => {
      findFilteredSearchBar().vm.$emit('on-filter', [
        { type: 'enabled-by', value: { data: 'INHERITANCE', operator: '=' } },
        'foo',
      ]);

      expect(wrapper.emitted('filter')).toEqual([
        [{ 'enabled-by': ['INHERITANCE'], search: 'foo' }],
      ]);
    });

    it('emits all values selected with the OR operator', () => {
      findFilteredSearchBar().vm.$emit('on-filter', [
        { type: 'enabled-by', value: { data: ['INHERITANCE', 'NONE'], operator: '||' } },
      ]);

      expect(wrapper.emitted('filter')).toEqual([[{ 'enabled-by': ['INHERITANCE', 'NONE'] }]]);
    });

    it.each`
      operator | data
      ${'='}   | ${'PROJECT_DIRECT'}
      ${'||'}  | ${['NONE']}
      ${'||'}  | ${['INHERITANCE', 'NONE']}
    `(
      'restores the submitted enablement token with operator $operator',
      async ({ operator, data }) => {
        const token = { type: 'enabled-by', value: { data, operator } };
        findFilteredSearchBar().vm.$emit('on-filter', [token]);
        await wrapper.setProps({ enabledBy: [data].flat(), searchTerm: 'foo' });

        expect(findFilteredSearchBar().props('initialFilterValue')).toEqual([
          token,
          { type: 'filtered-search-term', value: { data: 'foo' } },
        ]);
      },
    );

    it('shows FilteredSearchBar when there are no items but an enablement filter is active', () => {
      createComponent({
        provide: { isGroupNamespace: true },
        props: { items: [], enabledBy: ['INHERITANCE'] },
      });

      expect(findFilteredSearchBar().exists()).toBe(true);
    });

    it('marks the list as filtered when an enablement filter is active', () => {
      createComponent({
        provide: { isGroupNamespace: true },
        props: { items: [], enabledBy: ['INHERITANCE'] },
      });

      expect(findAiCatalogList().props('hasFilters')).toBe(true);
    });

    it('does not mark the list as filtered without an enablement filter', () => {
      createComponent({
        provide: { isGroupNamespace: true },
        props: { items: [], enabledBy: [] },
      });

      expect(findAiCatalogList().props('hasFilters')).toBe(false);
    });
  });

  describe('sort functionality', () => {
    beforeEach(() => {
      createComponent();
    });

    it('emits sort event when FilteredSearchBar emits on-sort', () => {
      findFilteredSearchBar().vm.$emit('on-sort', 'STAR_COUNT_DESC');

      expect(wrapper.emitted('sort')).toHaveLength(1);
      expect(wrapper.emitted('sort')[0]).toEqual(['STAR_COUNT_DESC']);
    });

    it('passes sortOptions prop to FilteredSearchBar', () => {
      expect(findFilteredSearchBar().props('sortOptions')).toEqual(SORT_OPTIONS);
    });

    it('passes empty initialSortBy for directionless default sort', () => {
      createComponent({ props: { initialSortBy: '' } });

      expect(findFilteredSearchBar().props('initialSortBy')).toBe('');
    });

    it('passes sortDirectionToggleClass to suppress direction button for default sort', () => {
      createComponent({ props: { initialSortBy: '' } });

      expect(findFilteredSearchBar().props('sortDirectionToggleClass')).toBe(
        'gl-pointer-events-none gl-opacity-50',
      );
    });

    it('does not suppress direction button for directional sorts', () => {
      createComponent({ props: { initialSortBy: 'STAR_COUNT_DESC' } });

      expect(findFilteredSearchBar().props('sortDirectionToggleClass')).toBe('');
    });
  });

  describe('pagination', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('passes pageInfo to AiCatalogList', () => {
      expect(findAiCatalogList().props('pageInfo')).toMatchObject(mockPageInfo);
    });

    it('emits next-page event when AiCatalogList emits next-page', () => {
      findAiCatalogList().vm.$emit('next-page');

      expect(wrapper.emitted('next-page')).toHaveLength(1);
    });

    it('emits prev-page event when AiCatalogList emits prev-page', () => {
      findAiCatalogList().vm.$emit('prev-page');

      expect(wrapper.emitted('prev-page')).toHaveLength(1);
    });
  });

  describe('loading state', () => {
    it('passes loading state to AiCatalogList', () => {
      createComponent({ props: { isLoading: true } });

      expect(findAiCatalogList().props('isLoading')).toBe(true);
    });

    it('passes false loading state to AiCatalogList', () => {
      createComponent({ props: { isLoading: false } });

      expect(findAiCatalogList().props('isLoading')).toBe(false);
    });
  });

  describe('empty state props', () => {
    it('passes all empty state props to AiCatalogList', () => {
      createComponent();
      const catalogList = findAiCatalogList();

      expect(catalogList.props()).toMatchObject({
        emptyStateTitle: mockEmptyStateTitle,
        emptyStateDescription: mockEmptyStateDescription,
        emptyStateButtonHref: mockEmptyStateButtonHref,
        emptyStateButtonText: mockEmptyStateButtonText,
      });
    });

    it('uses fallback text when no empty state props are passed', () => {
      createComponent({
        props: {
          emptyStateTitle: undefined,
          emptyStateDescription: undefined,
          emptyStateButtonHref: undefined,
          emptyStateButtonText: undefined,
        },
      });
      const catalogList = findAiCatalogList();

      expect(catalogList.props()).toMatchObject({
        emptyStateTitle: 'Get started with the AI Catalog',
        emptyStateDescription:
          'Build agents and flows to automate tasks and solve complex problems.',
        emptyStateButtonHref: null,
        emptyStateButtonText: null,
      });
    });
  });
});
