import timezoneMock from 'timezone-mock';
import { getBusiest, getPeriod } from 'ee/usage_quotas/requests/utils';

describe('getPeriod', () => {
  afterEach(() => {
    timezoneMock.unregister();
  });

  it('returns today and the day 13 days before it', () => {
    expect(getPeriod(new Date('2026-12-02T12:00:00Z'))).toEqual({
      start: '2026-11-19',
      end: '2026-12-02',
    });
  });

  it('uses the UTC day when the local day is still the day before', () => {
    timezoneMock.register('US/Eastern');

    expect(getPeriod(new Date('2026-12-02T23:30:00-05:00'))).toEqual({
      start: '2026-11-20',
      end: '2026-12-03',
    });
  });
});

describe('getBusiest', () => {
  const day = (date, used, limit) => ({ startedAt: `${date}T14:17:23Z`, used, limit });

  it('returns the day with the highest peak, and the limit of the latest day', () => {
    expect(
      getBusiest([
        day('2026-11-30', 12000, 5000),
        day('2026-12-02', 9300, 10000),
        day('2026-12-01', 10600, 10000),
      ]),
    ).toEqual({ used: 12000, startedAt: '2026-11-30T14:17:23Z', limit: 10000 });
  });

  it('returns no limit while it is not confirmed yet', () => {
    expect(getBusiest([day('2026-12-02', 238000, null)])).toEqual({
      used: 238000,
      startedAt: '2026-12-02T14:17:23Z',
      limit: null,
    });
  });

  it('returns null without days', () => {
    expect(getBusiest([])).toBeNull();
  });
});
