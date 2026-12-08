import {
  DATE_ONLY_REGEX,
  getDayDifference,
  getStartOfDay,
  isValidDate,
  newDate,
  nMonthsBefore,
} from '~/lib/utils/datetime/date_calculation_utility';
import { toISODateFormat } from '~/lib/utils/datetime/date_format_utility';
import { getParameterByName, mergeUrlParams, updateHistory } from '~/lib/utils/url_utility';
import { CUSTOM, THIS_MONTH, TODAY } from './constants';

// Local-time start-of-day so the picker's max date matches the user's calendar,
// not UTC (which can be a day ahead/behind for non-UTC timezones).
export const getTodayLocal = () => getStartOfDay(new Date());

// Usage is bucketed by UTC day, so the last day that can hold usage is the
// current UTC calendar date.
const TODAY_ISO = toISODateFormat(TODAY, true);

// This month is the default range on the credits pages, so it is kept out of URLs.
export const isDefaultDateRange = (dateRange) => dateRange?.value === THIS_MONTH.value;

const isIsoDate = (value) => Boolean(value) && DATE_ONLY_REGEX.test(value);

/**
 * Reads the date range from the start_date and end_date URL params. Prefers a
 * preset whose dates match, so the dropdown shows its name instead of Custom.
 *
 * Invalid calendar dates (e.g. 2026-02-31) are rejected. Ranges wider than
 * 1 calendar year are clamped by moving start forward to nMonthsBefore(end, 12),
 * mirroring the backend's 1.year limit. Future end dates are left as-is — the
 * resolver caps them server-side, and clamping locally would break preset
 * matching for users east of UTC. Start dates before the subscription period
 * are clamped to subscriptionStartDate.
 *
 * @param {Array<Object>} options Date range options shown in the dropdown
 * @param {?string} subscriptionStartDate ISO date, or null when unknown
 * @returns {?Object} The matching option, a custom range, or null when the params are missing or invalid
 */
export const readDateRangeFromUrlParams = (options, subscriptionStartDate = null) => {
  const startDateParam = getParameterByName('start_date');
  const endDateParam = getParameterByName('end_date');

  if (!isIsoDate(startDateParam) || !isIsoDate(endDateParam)) return null;

  const startDate = newDate(startDateParam);
  const endDate = newDate(endDateParam);

  // Reject calendar-impossible dates like 2026-02-31 (JS rolls them over silently).
  if (
    !isValidDate(startDate) ||
    !isValidDate(endDate) ||
    toISODateFormat(startDate) !== startDateParam ||
    toISODateFormat(endDate) !== endDateParam
  ) {
    return null;
  }

  // Unrecoverable: start is after end.
  if (getDayDifference(startDate, endDate) < 0) return null;

  // Mirror the backend's `end_date > start_date + 1.year` check: clamp start
  // to the same calendar date one year before end (leap-year aware).
  const oneYearBeforeEnd = nMonthsBefore(endDate, 12);
  let clampedStart = startDate < oneYearBeforeEnd ? oneYearBeforeEnd : startDate;

  if (subscriptionStartDate && toISODateFormat(clampedStart) < subscriptionStartDate) {
    clampedStart = newDate(subscriptionStartDate);
    // Unrecoverable: the entire URL range falls before the subscription start.
    if (clampedStart > endDate) return null;
  }

  const clampedStartStr = toISODateFormat(clampedStart);
  const clampedEndStr = toISODateFormat(endDate);

  const preset = options.find(
    (option) => option.startDate === clampedStartStr && option.endDate === clampedEndStr,
  );
  return preset ?? { ...CUSTOM, startDate: clampedStartStr, endDate: clampedEndStr };
};

/**
 * Builds the start_date and end_date URL params for a date range. They are null,
 * which removes them from the URL, for the default range or a range without dates.
 *
 * @param {?Object} dateRange
 * @returns {{ start_date: ?string, end_date: ?string }}
 */
export const dateRangeToUrlParams = (dateRange) => {
  const { startDate, endDate } = dateRange ?? {};

  if (isDefaultDateRange(dateRange) || !startDate || !endDate) {
    return { start_date: null, end_date: null };
  }

  return { start_date: startDate, end_date: endDate };
};

/**
 * Reflects the selected date range in the URL, replacing the current history
 * entry. No-ops when the URL would not change (e.g. the range matches what is
 * already in the URL).
 *
 * @param {?Object} dateRange
 */
export const syncDateRangeToUrl = (dateRange) => {
  const url = mergeUrlParams(dateRangeToUrlParams(dateRange), window.location.href);
  if (url !== window.location.href) {
    updateHistory({ url, replace: true });
  }
};

/**
 * Restricts date range options to the subscription period, mirroring the
 * clamping the backend applies in
 * ee/app/graphql/resolvers/gitlab_subscriptions/subscription_usage_resolver.rb.
 *
 * Options ending before the subscription started are dropped; options merely
 * starting before it are clamped. Both sides are `YYYY-MM-DD`, so string
 * comparison is chronological.
 *
 * @param {Array<Object>} options
 * @param {?string} subscriptionStartDate ISO date, or null when unknown
 * @returns {Array<Object>}
 */
export const availableDateRangeOptions = (options, subscriptionStartDate) => {
  if (!subscriptionStartDate) return options;

  return options
    .filter((option) => !option.endDate || option.endDate >= subscriptionStartDate)
    .map((option) =>
      option.startDate && option.startDate < subscriptionStartDate
        ? { ...option, startDate: subscriptionStartDate }
        : option,
    );
};

/**
 * Picks the initially selected range: the preferred option clamped to the
 * subscription period, or the option itself when the subscription has not
 * started yet (nothing to show, but the picker still needs a valid selection).
 *
 * @param {Object} option
 * @param {?string} subscriptionStartDate ISO date, or null when unknown
 * @returns {Object}
 */
export const initialDateRangeOption = (option, subscriptionStartDate) =>
  availableDateRangeOptions([option], subscriptionStartDate)[0] ?? option;

/**
 * Counts the days of a range that have already happened, so a daily average
 * over a range ending in the future is not diluted by days with no usage yet.
 * Both dates are `YYYY-MM-DD`, so string comparison is chronological.
 *
 * @param {?string} startDate ISO date
 * @param {?string} endDate ISO date
 * @returns {number} inclusive day count, 0 when the range has not started
 */
export const elapsedDaysInRange = (startDate, endDate) => {
  if (!startDate || !endDate) return 0;

  const lastElapsedDay = endDate < TODAY_ISO ? endDate : TODAY_ISO;

  // `getDayDifference` excludes the end date, so an inclusive count needs the +1.
  return Math.max(getDayDifference(newDate(startDate), newDate(lastElapsedDay)) + 1, 0);
};
