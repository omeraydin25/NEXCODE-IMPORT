import { useFakeDate } from 'helpers/fake_date';
import {
  FILTER_QUERY_KEYS,
  isEmptyRange,
  parseFilterQuery,
  toFilterQuery,
  toFilterVariables,
} from 'ee/packages_and_registries/artifact_registry/repositories/versions/list_filters';

const NO_FILTERS = { moreThanDays: null, lessThanDays: null, search: null };

describe('Artifact Registry version list filters', () => {
  // 2026-11-27T12:00:00.000Z
  useFakeDate(2026, 10, 27, 12);

  describe('FILTER_QUERY_KEYS', () => {
    it('names every key the filters write to the route query', () => {
      expect(FILTER_QUERY_KEYS).toEqual(['published_more_than', 'published_less_than', 'search']);
    });
  });

  describe('parseFilterQuery', () => {
    it('reads the days and the search from the route query', () => {
      expect(
        parseFilterQuery(
          {
            published_more_than: '30',
            published_less_than: '90',
            search: '1.0',
            sort: 'VERSION_ASC',
          },
          { searchable: true },
        ),
      ).toEqual({ moreThanDays: 30, lessThanDays: 90, search: '1.0' });
    });

    it('reads no search for a list that takes none', () => {
      expect(parseFilterQuery({ published_more_than: '30', search: '1.0' })).toEqual({
        ...NO_FILTERS,
        moreThanDays: 30,
      });
    });

    it('reads no filter from a query that carries none', () => {
      expect(parseFilterQuery({ sort: 'VERSION_ASC', after: 'cursor' })).toEqual(NO_FILTERS);
    });

    it.each(['1', '36500'])('reads %s days, an end of the range', (days) => {
      expect(parseFilterQuery({ published_more_than: days }).moreThanDays).toBe(Number(days));
    });

    it.each([' 30 ', '030'])('reads %j as 30 days', (days) => {
      expect(parseFilterQuery({ published_more_than: days }).moreThanDays).toBe(30);
    });

    it.each([['0'], ['1.5'], ['36501'], ['-3'], ['1e3'], ['abc'], [''], [['30', '60']]])(
      'ignores %j days, which is not a whole number from 1 to 36,500',
      (days) => {
        expect(parseFilterQuery({ published_more_than: days, published_less_than: days })).toEqual(
          NO_FILTERS,
        );
      },
    );

    it('joins the words of the search with single spaces and trims it', () => {
      expect(parseFilterQuery({ search: '  1.0   beta ' }, { searchable: true }).search).toBe(
        '1.0 beta',
      );
    });

    it.each([
      ['whitespace alone', '   '],
      ['86 three-byte characters', '€'.repeat(86)],
      ['an ASCII control character', 'a\u0000b'],
      ['a lone surrogate', 'a\ud800b'],
      ['more than one value', ['1.0', '2.0']],
    ])('ignores a search holding %s', (_, search) => {
      expect(parseFilterQuery({ search }, { searchable: true }).search).toBeNull();
    });
  });

  describe('toFilterQuery', () => {
    it('writes the days as text beside the search', () => {
      expect(toFilterQuery({ moreThanDays: 30, lessThanDays: 90, search: '1.0 beta' })).toEqual({
        published_more_than: '30',
        published_less_than: '90',
        search: '1.0 beta',
      });
    });

    it('writes null for each filter not applied, so merging it clears the key', () => {
      expect(toFilterQuery({})).toEqual({
        published_more_than: null,
        published_less_than: null,
        search: null,
      });
    });

    it('writes a query the parser reads back unchanged', () => {
      const filters = { moreThanDays: 7, lessThanDays: 36500, search: 'rc' };

      expect(parseFilterQuery(toFilterQuery(filters), { searchable: true })).toEqual(filters);
    });
  });

  describe('isEmptyRange', () => {
    it.each`
      moreThanDays | lessThanDays | empty
      ${30}        | ${10}        | ${true}
      ${30}        | ${30}        | ${true}
      ${10}        | ${30}        | ${false}
      ${30}        | ${null}      | ${false}
      ${null}      | ${30}        | ${false}
      ${null}      | ${null}      | ${false}
    `(
      'is $empty for more than $moreThanDays and less than $lessThanDays days',
      ({ moreThanDays, lessThanDays, empty }) => {
        expect(isEmptyRange({ moreThanDays, lessThanDays, search: null })).toBe(empty);
      },
    );
  });

  describe('toFilterVariables', () => {
    it('turns more than N days into createdBefore at N days before now', () => {
      expect(toFilterVariables({ ...NO_FILTERS, moreThanDays: 30 }, Date.now())).toEqual({
        createdBefore: '2026-10-28T12:00:00.000Z',
      });
    });

    it('turns less than N days into createdAfter at N days before now', () => {
      expect(toFilterVariables({ ...NO_FILTERS, lessThanDays: 30 }, Date.now())).toEqual({
        createdAfter: '2026-10-28T12:00:00.000Z',
      });
    });

    it('sends both bounds and the search together', () => {
      expect(
        toFilterVariables({ moreThanDays: 10, lessThanDays: 90, search: '1.0' }, Date.now()),
      ).toEqual({
        createdBefore: '2026-11-17T12:00:00.000Z',
        createdAfter: '2026-08-29T12:00:00.000Z',
        search: '1.0',
      });
    });

    it('sends no variable for a filter not applied', () => {
      expect(toFilterVariables(NO_FILTERS, Date.now())).toEqual({});
    });

    it.each([
      [30, 10],
      [30, 30],
    ])('reads nothing for more than %i and less than %i days', (moreThanDays, lessThanDays) => {
      expect(
        toFilterVariables({ moreThanDays, lessThanDays, search: '1.0' }, Date.now()),
      ).toBeNull();
    });

    it('turns the route query on load into the one instant every read shares', () => {
      const variables = toFilterVariables(
        parseFilterQuery({ published_more_than: '1', published_less_than: '36500' }),
        Date.now(),
      );

      expect(variables).toEqual({
        createdBefore: '2026-11-26T12:00:00.000Z',
        createdAfter: '1926-12-22T12:00:00.000Z',
      });
    });

    it('measures the days from the instant it is given, not from the clock', () => {
      expect(
        toFilterVariables({ ...NO_FILTERS, moreThanDays: 30 }, Date.UTC(2026, 10, 29, 12)),
      ).toEqual({ createdBefore: '2026-10-30T12:00:00.000Z' });
    });
  });
});
