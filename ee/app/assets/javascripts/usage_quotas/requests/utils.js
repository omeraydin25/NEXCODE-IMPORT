import { nDaysBefore, toISODateFormat } from '~/lib/utils/datetime_utility';

export const PERIOD_DAYS = 14;

// The first and last UTC day the tab covers, as yyyy-mm-dd: today and the 13 days before it.
export const getPeriod = (now = new Date()) => ({
  start: toISODateFormat(nDaysBefore(now, PERIOD_DAYS - 1, { utc: true }), true),
  end: toISODateFormat(now, true),
});

// The day with the highest peak, and the current limit (the latest day's),
// so the figure shows whether the current limit would have blocked it.
export const getBusiest = (days) => {
  if (!days.length) return null;

  const peak = days.reduce((a, b) => (b.used > a.used ? b : a));
  const latest = days.reduce((a, b) => (b.startedAt > a.startedAt ? b : a));
  return { used: peak.used, startedAt: peak.startedAt, limit: latest.limit };
};
