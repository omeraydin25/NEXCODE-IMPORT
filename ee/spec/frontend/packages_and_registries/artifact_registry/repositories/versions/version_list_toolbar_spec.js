import { nextTick } from 'vue';
import { useFakeDate } from 'helpers/fake_date';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { FILTERED_SEARCH_TERM } from '~/vue_shared/components/filtered_search_bar/constants';
import FilteredSearchBarRoot from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import PublishedToken from 'ee/packages_and_registries/artifact_registry/repositories/versions/published_token.vue';
import VersionListToolbar from 'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_toolbar.vue';
import { ORGANIZATION_GID } from '../../mock_data';

const NO_FILTERS = { moreThanDays: null, lessThanDays: null, search: null };
const NO_FILTER_QUERY = { published_more_than: null, published_less_than: null, search: null };

describe('ArtifactRegistryVersionListToolbar', () => {
  // 2026-11-27T12:00:00.000Z
  useFakeDate(2026, 10, 27, 12);

  let wrapper;

  const findFilteredSearch = () => wrapper.findComponent(FilteredSearchBarRoot);
  const findError = () => wrapper.findByRole('alert');

  const moreThan = (data) => ({ type: 'published', value: { data, operator: '>' } });
  const lessThan = (data) => ({ type: 'published', value: { data, operator: '<' } });
  const searchTerm = (data) => ({ type: FILTERED_SEARCH_TERM, value: { data } });

  const submitFilter = async (tokens) => {
    findFilteredSearch().vm.$emit('on-filter', tokens);
    await nextTick();
  };
  const appliedFilters = () => wrapper.emitted('apply-filters');

  const createComponent = ({
    filters = NO_FILTERS,
    searchable,
    mountFn = shallowMountExtended,
  } = {}) => {
    wrapper = mountFn(VersionListToolbar, {
      propsData: { filters, searchable },
      provide: { organizationGid: ORGANIZATION_GID },
    });
  };

  describe('the filtered search bar', () => {
    beforeEach(() => {
      createComponent();
    });

    it('offers the Published token with its two operators', () => {
      expect(findFilteredSearch().props('tokens')).toMatchObject([
        {
          type: 'published',
          title: 'Published',
          token: PublishedToken,
          operators: [
            { value: '>', description: 'more than' },
            { value: '<', description: 'less than' },
          ],
        },
      ]);
    });

    it('shows each operator by name rather than by symbol', () => {
      expect(findFilteredSearch().props('showFriendlyText')).toBe(true);
    });

    it('re-syncs its tokens when the filters change outside the bar', () => {
      expect(findFilteredSearch().props()).toMatchObject({
        termsAsTokens: true,
        syncFilterAndSort: true,
      });
    });

    it('scopes its storage to the organization', () => {
      expect(findFilteredSearch().props('namespace')).toBe(ORGANIZATION_GID);
    });

    it('renders no error', () => {
      expect(findError().exists()).toBe(false);
    });
  });

  describe('when the version search is not asked for', () => {
    beforeEach(() => {
      createComponent();
    });

    it('asks for the published date alone', () => {
      expect(findFilteredSearch().props()).toMatchObject({
        searchInputPlaceholder: 'Filter by published date',
        searchTextOptionLabel: 'Raw text search not supported',
      });
    });

    it('applies no search from free text', async () => {
      await submitFilter([searchTerm('1.0'), moreThan('30')]);

      expect(appliedFilters()).toEqual([
        [
          {
            query: { ...NO_FILTER_QUERY, published_more_than: '30' },
            variables: { createdBefore: '2026-10-28T12:00:00.000Z' },
          },
        ],
      ]);
    });
  });

  describe('when the version search is asked for', () => {
    beforeEach(() => {
      createComponent({ searchable: true });
    });

    it('asks for a search or a filter', () => {
      expect(findFilteredSearch().props()).toMatchObject({
        searchInputPlaceholder: 'Search or filter versions',
        searchTextOptionLabel: 'Search for this text',
      });
    });

    it('still offers the Published token alone', () => {
      expect(
        findFilteredSearch()
          .props('tokens')
          .map(({ type }) => type),
      ).toEqual(['published']);
    });
  });

  describe('the seeded tokens', () => {
    it('renders the filters a shared URL carries', () => {
      createComponent({
        filters: { moreThanDays: 30, lessThanDays: 90, search: '1.0 beta' },
        searchable: true,
      });

      expect(findFilteredSearch().props('initialFilterValue')).toEqual([
        moreThan('30'),
        lessThan('90'),
        searchTerm('1.0 beta'),
      ]);
    });

    describe('when fully mounted', () => {
      beforeEach(async () => {
        createComponent({
          filters: { moreThanDays: 30, lessThanDays: 1, search: null },
          mountFn: mountExtended,
        });
        await waitForPromises();
      });

      it('reads each Published token as days ago, with the operator by name', () => {
        expect(wrapper.text().replace(/\s+/g, ' ')).toContain(
          'Published more than 30 days ago Published less than 1 day ago',
        );
      });
    });

    it('renders no free text without the version search', () => {
      createComponent({ filters: { moreThanDays: 30, lessThanDays: null, search: '1.0' } });

      expect(findFilteredSearch().props('initialFilterValue')).toEqual([moreThan('30')]);
    });

    it('renders no token for no filter', () => {
      createComponent({ searchable: true });

      expect(findFilteredSearch().props('initialFilterValue')).toEqual([]);
    });
  });

  describe('when a Published filter is applied', () => {
    beforeEach(() => {
      createComponent();
    });

    it.each`
      token                | key                      | days       | variables
      ${moreThan('30')}    | ${'published_more_than'} | ${'30'}    | ${{ createdBefore: '2026-10-28T12:00:00.000Z' }}
      ${lessThan('30')}    | ${'published_less_than'} | ${'30'}    | ${{ createdAfter: '2026-10-28T12:00:00.000Z' }}
      ${moreThan('1')}     | ${'published_more_than'} | ${'1'}     | ${{ createdBefore: '2026-11-26T12:00:00.000Z' }}
      ${lessThan('1')}     | ${'published_less_than'} | ${'1'}     | ${{ createdAfter: '2026-11-26T12:00:00.000Z' }}
      ${moreThan('36500')} | ${'published_more_than'} | ${'36500'} | ${{ createdBefore: '1926-12-22T12:00:00.000Z' }}
      ${lessThan('36500')} | ${'published_less_than'} | ${'36500'} | ${{ createdAfter: '1926-12-22T12:00:00.000Z' }}
    `(
      'sends $variables for $token.value.operator $days days',
      async ({ token, key, days, variables }) => {
        await submitFilter([token]);

        expect(appliedFilters()).toEqual([
          [{ query: { ...NO_FILTER_QUERY, [key]: days }, variables }],
        ]);
      },
    );

    it('combines more than and less than with AND', async () => {
      await submitFilter([moreThan('10'), lessThan('90')]);

      expect(appliedFilters()).toEqual([
        [
          {
            query: { ...NO_FILTER_QUERY, published_more_than: '10', published_less_than: '90' },
            variables: {
              createdBefore: '2026-11-17T12:00:00.000Z',
              createdAfter: '2026-08-29T12:00:00.000Z',
            },
          },
        ],
      ]);
    });

    it('clears every filter when the bar is cleared', async () => {
      await submitFilter([]);

      expect(appliedFilters()).toEqual([[{ query: NO_FILTER_QUERY, variables: {} }]]);
    });
  });

  describe.each([
    ['0', [moreThan('0')]],
    ['a fraction', [lessThan('1.5')]],
    ['36,501', [moreThan('36501')]],
    ['text', [lessThan('abc')]],
    ['no value', [moreThan('')]],
    ['0 beside a valid filter', [moreThan('10'), lessThan('0')]],
    ['30 under an unknown operator', [{ type: 'published', value: { data: '30', operator: '=' } }]],
  ])('when a Published filter of %s days is applied', (_, tokens) => {
    beforeEach(async () => {
      createComponent();
      await submitFilter(tokens);
    });

    it('applies nothing', () => {
      expect(appliedFilters()).toBeUndefined();
    });

    it('says what the token takes', () => {
      expect(findError().text()).toBe('Published takes a whole number of days from 1 to 36,500.');
    });
  });

  describe('when an operator is applied twice', () => {
    beforeEach(async () => {
      createComponent();
      await submitFilter([moreThan('10'), moreThan('20')]);
    });

    it('applies nothing', () => {
      expect(appliedFilters()).toBeUndefined();
    });

    it('says each operator applies once', () => {
      expect(findError().text()).toBe('Use each Published operator only once.');
    });
  });

  describe.each([
    ['fewer days than', '10', '30'],
    ['the same days as', '30', '30'],
  ])('when less than takes %s more than', (_, lessThanDays, moreThanDays) => {
    beforeEach(async () => {
      createComponent({ searchable: true });
      await submitFilter([moreThan(moreThanDays), lessThan(lessThanDays), searchTerm('1.0')]);
    });

    it('applies the filters to the route query and sends no read', () => {
      expect(appliedFilters()).toEqual([
        [
          {
            query: {
              published_more_than: moreThanDays,
              published_less_than: lessThanDays,
              search: '1.0',
            },
            variables: null,
          },
        ],
      ]);
    });
  });

  describe('the instant a filter applies', () => {
    const LATER = Date.UTC(2026, 10, 28, 12);
    const LATER_STILL = Date.UTC(2026, 10, 29, 12);

    // `useFakeDate` sets one date per describe, and these examples move time inside one.
    const passTime = (now) => jest.spyOn(Date, 'now').mockReturnValue(now);

    beforeEach(async () => {
      createComponent();
      passTime(LATER);
      await submitFilter([moreThan('30')]);
      passTime(LATER_STILL);
      await nextTick();
    });

    it('is measured when the filter is applied, not when the toolbar mounted', () => {
      expect(appliedFilters()[0][0].variables).toEqual({
        createdBefore: '2026-10-29T12:00:00.000Z',
      });
    });

    it('moves only when the filter is applied again', async () => {
      await submitFilter([moreThan('30')]);

      expect(appliedFilters()[1][0].variables).toEqual({
        createdBefore: '2026-10-30T12:00:00.000Z',
      });
    });
  });

  describe('when a search is applied', () => {
    beforeEach(() => {
      createComponent({ searchable: true });
    });

    it.each([
      ['words joined with single spaces and trimmed', [searchTerm('  1.0   beta  ')], '1.0 beta'],
      ['the words of every term', [searchTerm('1.0'), searchTerm('beta')], '1.0 beta'],
      ['one character', [searchTerm('1')], '1'],
      ['a tab or a newline between words', [searchTerm('1.0\tbeta\nrc')], '1.0 beta rc'],
      ['exactly 255 bytes', [searchTerm('€'.repeat(85))], '€'.repeat(85)],
      ['a surrogate pair', [searchTerm('1.0-😀')], '1.0-😀'],
    ])('sends %s', async (_, tokens, search) => {
      await submitFilter(tokens);

      expect(appliedFilters()).toEqual([
        [{ query: { ...NO_FILTER_QUERY, search }, variables: { search } }],
      ]);
    });

    it('sends the search beside a Published filter', async () => {
      await submitFilter([searchTerm('1.0'), lessThan('7')]);

      expect(appliedFilters()).toEqual([
        [
          {
            query: { ...NO_FILTER_QUERY, published_less_than: '7', search: '1.0' },
            variables: { createdAfter: '2026-11-20T12:00:00.000Z', search: '1.0' },
          },
        ],
      ]);
    });

    it('applies no search for whitespace alone', async () => {
      await submitFilter([searchTerm('   ')]);

      expect(appliedFilters()).toEqual([[{ query: NO_FILTER_QUERY, variables: {} }]]);
    });
  });

  describe.each([
    ['over 255 bytes', '€'.repeat(86)],
    ['a NUL character', 'a\u0000b'],
    ['a unit separator', 'a\u001fb'],
    ['a DEL character', 'a\u007fb'],
    ['a lone high surrogate', 'a\ud800b'],
    ['a lone low surrogate', 'a\udc00b'],
  ])('when a search holding %s is applied', (_, search) => {
    beforeEach(async () => {
      createComponent({ searchable: true });
      await submitFilter([searchTerm(search), moreThan('30')]);
    });

    it('applies nothing', () => {
      expect(appliedFilters()).toBeUndefined();
    });

    it('says what the search takes', () => {
      expect(findError().text()).toBe(
        'Search must be 255 bytes or fewer, with no control or invalid characters.',
      );
    });
  });

  describe('when a Published filter and a search are both refused', () => {
    beforeEach(async () => {
      createComponent({ searchable: true });
      await submitFilter([moreThan('0'), searchTerm('a\u0000b')]);
    });

    it('applies nothing', () => {
      expect(appliedFilters()).toBeUndefined();
    });

    it('says what each takes', () => {
      expect(
        findError()
          .findAll('p')
          .wrappers.map((error) => error.text()),
      ).toEqual([
        'Published takes a whole number of days from 1 to 36,500.',
        'Search must be 255 bytes or fewer, with no control or invalid characters.',
      ]);
    });
  });

  describe('after an invalid filter', () => {
    beforeEach(async () => {
      createComponent();
      await submitFilter([moreThan('0')]);
    });

    it('clears the error once a valid filter is applied', async () => {
      await submitFilter([moreThan('30')]);

      expect(findError().exists()).toBe(false);
    });

    describe('when the filters change outside the bar', () => {
      beforeEach(async () => {
        await wrapper.setProps({ filters: { ...NO_FILTERS, moreThanDays: 60 } });
      });

      it('clears the error', () => {
        expect(findError().exists()).toBe(false);
      });
    });

    describe('when the page passes the same filters again', () => {
      beforeEach(async () => {
        await wrapper.setProps({ filters: { ...NO_FILTERS } });
      });

      it('keeps the error', () => {
        expect(findError().exists()).toBe(true);
      });
    });
  });
});
