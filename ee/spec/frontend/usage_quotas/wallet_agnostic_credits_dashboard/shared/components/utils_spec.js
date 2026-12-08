import timezoneMock from 'timezone-mock';
import { useFakeDate } from 'helpers/fake_date';
import setWindowLocation from 'helpers/set_window_location_helper';
import { TEST_HOST } from 'helpers/test_constants';
import { updateHistory } from '~/lib/utils/url_utility';
import {
  availableDateRangeOptions,
  dateRangeToUrlParams,
  elapsedDaysInRange,
  readDateRangeFromUrlParams,
  syncDateRangeToUrl,
  getTodayLocal,
  initialDateRangeOption,
  isDefaultDateRange,
} from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/shared/components/utils';
import * as presets from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/shared/components/constants';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  updateHistory: jest.fn(),
}));

const option = (value, startDate, endDate) => ({ value, startDate, endDate });

const THIS_MONTH = option('this_month', '2026-04-01', '2026-04-30');
const LAST_MONTH = option('last_month', '2026-03-01', '2026-03-31');
const LAST_7_DAYS = option('last_7_days', '2026-03-25', '2026-04-01');
const CUSTOM = { value: 'custom' };

const OPTIONS = [THIS_MONTH, LAST_MONTH, LAST_7_DAYS, CUSTOM];

useFakeDate(2026, 3, 1, 23, 30);

describe('availableDateRangeOptions', () => {
  describe('when there is no subscription start date', () => {
    it('returns the options unchanged', () => {
      expect(availableDateRangeOptions(OPTIONS, null)).toBe(OPTIONS);
    });
  });

  describe('when the subscription started before every option', () => {
    it('returns the options unchanged', () => {
      expect(availableDateRangeOptions(OPTIONS, '2026-01-01')).toEqual(OPTIONS);
    });
  });

  describe('when the subscription started mid-range', () => {
    const result = () => availableDateRangeOptions(OPTIONS, '2026-04-01');

    it('clamps the start date of ranges that begin earlier', () => {
      expect(result()).toContainEqual(option('last_7_days', '2026-04-01', '2026-04-01'));
    });

    it('drops ranges that end before the subscription started', () => {
      expect(result().map(({ value }) => value)).not.toContain('last_month');
    });

    it('keeps ranges that start after the subscription started', () => {
      expect(result()).toContainEqual(THIS_MONTH);
    });

    it('keeps the custom option, which has no fixed dates', () => {
      expect(result()).toContainEqual(CUSTOM);
    });
  });

  describe('when the subscription started on an option boundary', () => {
    it('keeps a range ending exactly on the subscription start date', () => {
      const result = availableDateRangeOptions([LAST_MONTH], '2026-03-31');

      expect(result).toEqual([option('last_month', '2026-03-31', '2026-03-31')]);
    });

    it('does not clamp a range starting exactly on the subscription start date', () => {
      expect(availableDateRangeOptions([THIS_MONTH], '2026-04-01')).toEqual([THIS_MONTH]);
    });
  });

  describe('when the subscription starts after every option', () => {
    it('returns only options without fixed dates', () => {
      expect(availableDateRangeOptions(OPTIONS, '2027-01-01')).toEqual([CUSTOM]);
    });
  });

  it('does not mutate the given options', () => {
    availableDateRangeOptions(OPTIONS, '2026-04-01');

    expect(LAST_7_DAYS.startDate).toBe('2026-03-25');
  });
});

describe('initialDateRangeOption', () => {
  it('returns the option unchanged when there is no subscription start date', () => {
    expect(initialDateRangeOption(THIS_MONTH, null)).toEqual(THIS_MONTH);
  });

  it('clamps the start date to the subscription start date', () => {
    expect(initialDateRangeOption(LAST_7_DAYS, '2026-03-28')).toEqual(
      option('last_7_days', '2026-03-28', '2026-04-01'),
    );
  });

  it('falls back to the option when the subscription starts after it ends', () => {
    expect(initialDateRangeOption(THIS_MONTH, '2027-01-01')).toEqual(THIS_MONTH);
  });
});

describe('getTodayLocal', () => {
  it('returns the start of the current local day', () => {
    expect(getTodayLocal()).toEqual(new Date(2026, 3, 1));
  });
});

// Below, the real presets keep the tests in sync with constants.js.
const PRESET_OPTIONS = [
  presets.THIS_MONTH,
  presets.LAST_MONTH,
  presets.LAST_7_DAYS,
  presets.CUSTOM,
];

describe('elapsedDaysInRange', () => {
  // The test clock is 2020-07-06 UTC.
  it('counts every day of a range that has fully elapsed, including both ends', () => {
    expect(elapsedDaysInRange('2020-06-01', '2020-06-30')).toBe(30);
  });

  it('counts a single-day range as one day', () => {
    expect(elapsedDaysInRange('2020-07-01', '2020-07-01')).toBe(1);
  });

  it('stops at today for a range ending in the future', () => {
    expect(elapsedDaysInRange('2020-07-01', '2020-07-31')).toBe(6);
  });

  it('includes today for a range ending today', () => {
    expect(elapsedDaysInRange('2020-07-01', '2020-07-06')).toBe(6);
  });

  it('is zero for a range that has not started yet', () => {
    expect(elapsedDaysInRange('2021-01-01', '2021-01-31')).toBe(0);
  });

  it.each([
    [null, '2020-07-31'],
    ['2020-07-01', null],
    [undefined, undefined],
  ])('is zero when a bound is missing (%s, %s)', (startDate, endDate) => {
    expect(elapsedDaysInRange(startDate, endDate)).toBe(0);
  });
});

describe('isDefaultDateRange', () => {
  it.each`
    description      | dateRange              | expected
    ${'this month'}  | ${presets.THIS_MONTH}  | ${true}
    ${'last month'}  | ${presets.LAST_MONTH}  | ${false}
    ${'last 7 days'} | ${presets.LAST_7_DAYS} | ${false}
    ${'custom'}      | ${presets.CUSTOM}      | ${false}
    ${'no range'}    | ${null}                | ${false}
  `('returns $expected for $description', ({ dateRange, expected }) => {
    expect(isDefaultDateRange(dateRange)).toBe(expected);
  });
});

describe('readDateRangeFromUrlParams', () => {
  describe.each(['Australia/Adelaide', 'Europe/London', 'US/Pacific'])(
    '%s timezone',
    (timezone) => {
      beforeAll(() => {
        timezoneMock.register(timezone);
      });

      afterAll(() => {
        timezoneMock.unregister();
      });

      it.each([presets.LAST_MONTH, presets.LAST_7_DAYS])(
        'returns the $text preset when the URL params match its dates',
        (preset) => {
          setWindowLocation(`?start_date=${preset.startDate}&end_date=${preset.endDate}`);

          expect(readDateRangeFromUrlParams(PRESET_OPTIONS)).toBe(preset);
        },
      );

      it('returns a custom range when no preset matches', () => {
        setWindowLocation('?start_date=2020-02-03&end_date=2020-02-10');

        expect(readDateRangeFromUrlParams(PRESET_OPTIONS)).toEqual({
          ...presets.CUSTOM,
          startDate: '2020-02-03',
          endDate: '2020-02-10',
        });
      });

      it.each`
        description                | search
        ${'no params'}             | ${'?'}
        ${'a missing date'}        | ${'?start_date=2020-02-03'}
        ${'malformed dates'}       | ${'?start_date=not-a-date&end_date=2020-02-10'}
        ${'invalid calendar date'} | ${'?start_date=2026-02-31&end_date=2026-04-01'}
        ${'end before start'}      | ${'?start_date=2026-04-01&end_date=2026-03-01'}
      `('returns null for $description', ({ search }) => {
        setWindowLocation(search);

        expect(readDateRangeFromUrlParams(PRESET_OPTIONS)).toBeNull();
      });

      it('clamps start forward when the range exceeds 1 calendar year', () => {
        setWindowLocation('?start_date=2024-01-01&end_date=2026-04-01');

        expect(readDateRangeFromUrlParams(PRESET_OPTIONS)).toEqual({
          ...presets.CUSTOM,
          startDate: '2025-04-01',
          endDate: '2026-04-01',
        });
      });

      it('clamps start to subscriptionStartDate when it falls before the subscription period', () => {
        setWindowLocation('?start_date=2026-01-01&end_date=2026-03-31');

        expect(readDateRangeFromUrlParams(PRESET_OPTIONS, '2026-02-01')).toEqual({
          ...presets.CUSTOM,
          startDate: '2026-02-01',
          endDate: '2026-03-31',
        });
      });

      it('returns null when the entire URL range falls before the subscription start', () => {
        setWindowLocation('?start_date=2026-01-01&end_date=2026-01-15');

        expect(readDateRangeFromUrlParams(PRESET_OPTIONS, '2026-02-01')).toBeNull();
      });

      describe('when UTC clock is one day behind the preset end date', () => {
        useFakeDate(2026, 2, 31); // 2026-03-31 UTC

        it('preserves the end date instead of clamping it to local today', () => {
          setWindowLocation('?start_date=2026-03-25&end_date=2026-04-01');

          expect(readDateRangeFromUrlParams(PRESET_OPTIONS)).toEqual({
            ...presets.CUSTOM,
            startDate: '2026-03-25',
            endDate: '2026-04-01',
          });
        });
      });
    },
  );
});

describe('dateRangeToUrlParams', () => {
  it('returns the dates for a non-default range', () => {
    expect(dateRangeToUrlParams(presets.LAST_MONTH)).toEqual({
      start_date: presets.LAST_MONTH.startDate,
      end_date: presets.LAST_MONTH.endDate,
    });
  });

  it.each`
    description     | dateRange
    ${'this month'} | ${presets.THIS_MONTH}
    ${'no dates'}   | ${presets.CUSTOM}
    ${'no range'}   | ${null}
  `('returns null params for $description', ({ dateRange }) => {
    expect(dateRangeToUrlParams(dateRange)).toEqual({ start_date: null, end_date: null });
  });
});

describe('syncDateRangeToUrl', () => {
  it('updates the URL when the range differs from the current params', () => {
    syncDateRangeToUrl(presets.LAST_MONTH);

    expect(updateHistory).toHaveBeenCalledWith({
      url: `${TEST_HOST}/?start_date=${presets.LAST_MONTH.startDate}&end_date=${presets.LAST_MONTH.endDate}`,
      replace: true,
    });
  });

  it('does not update the URL when the params already match', () => {
    setWindowLocation(
      `?start_date=${presets.LAST_MONTH.startDate}&end_date=${presets.LAST_MONTH.endDate}`,
    );

    syncDateRangeToUrl(presets.LAST_MONTH);

    expect(updateHistory).not.toHaveBeenCalled();
  });
});
