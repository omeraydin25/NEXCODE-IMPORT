import {
  activeSessionHistoryErrorMessage,
  assertJson,
  busiestBuckets,
} from '~/admin/database_diagnostics/utils';

describe('database diagnostics utils', () => {
  describe('assertJson', () => {
    it('accepts a response with the boolean key', () => {
      expect(() => assertJson({ installed: false }, 'installed')).not.toThrow();
    });

    it.each`
      description            | data
      ${'an HTML page'}      | ${'<!DOCTYPE html><html></html>'}
      ${'no body'}           | ${undefined}
      ${'a non-boolean key'} | ${{ installed: 'true' }}
    `('rejects $description', ({ data }) => {
      expect(() => assertJson(data, 'installed')).toThrow();
    });
  });

  describe('activeSessionHistoryErrorMessage', () => {
    const fallback = 'Failed to load.';

    it('uses the message of a 401, which says admin mode is inactive', () => {
      const error = { response: { status: 401, data: { message: 'Admin mode is inactive.' } } };

      expect(activeSessionHistoryErrorMessage(error, fallback)).toBe('Admin mode is inactive.');
    });

    it.each`
      description                      | error
      ${'another status'}              | ${{ response: { status: 500, data: { message: 'Boom' } } }}
      ${'a 401 without a message'}     | ${{ response: { status: 401, data: {} } }}
      ${'an error without a response'} | ${new Error('not JSON')}
    `('falls back for $description', ({ error }) => {
      expect(activeSessionHistoryErrorMessage(error, fallback)).toBe(fallback);
    });
  });

  describe('busiestBuckets', () => {
    const timeline = (loads) =>
      loads.map((load, minute) => ({ bucket_start: `09:0${minute}`, avg_aas: load }));
    const starts = (buckets) => buckets.map(({ bucket_start: start }) => start);

    it.each`
      description                                                 | loads                       | expected
      ${'the consecutive buckets with the most load'}             | ${[1, 5, 5, 0, 9]}          | ${['09:01', '09:02']}
      ${'the later buckets when loads are equal to two decimals'} | ${[0.1, 0.2, 0, 0.3]}       | ${['09:02', '09:03']}
      ${'buckets with samples over rounded-down empty ones'}      | ${[0, 0, null, null, null]} | ${['09:00', '09:01']}
      ${'the last buckets when no bucket has samples'}            | ${[null, null, null, null]} | ${['09:02', '09:03']}
    `('returns $description', ({ loads, expected }) => {
      expect(starts(busiestBuckets(timeline(loads), 2))).toEqual(expected);
    });

    it('returns null when the timeline is shorter than asked for', () => {
      expect(busiestBuckets(timeline([1]), 2)).toBeNull();
    });
  });
});
