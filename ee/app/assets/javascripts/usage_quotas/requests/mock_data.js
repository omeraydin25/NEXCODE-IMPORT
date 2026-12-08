import { nDaysBefore, nSecondsBefore, toISODateFormat } from '~/lib/utils/datetime_utility';
import { PERIOD_DAYS } from './utils';

// Stands in for the ingestion watermark: data written up to 5 minutes ago.
const SECONDS_SINCE_UPDATE = 5 * 60;

// Busiest minute and busiest hour of each of the 14 days, oldest first.
const BUSIEST_MINUTES = [
  8200, 9100, 7600, 10600, 8800, 6900, 7200, 9400, 8100, 10200, 7700, 6500, 8900, 9300,
];
const BUSIEST_HOURS = [
  181000, 204000, 166000, 238000, 197000, 142000, 151000, 213000, 189000, 226000, 172000, 139000,
  201000, 208000,
];

// The UTC day `index` days into the period, oldest first, as yyyy-mm-dd.
const periodDay = (now, index) =>
  toISODateFormat(nDaysBefore(now, PERIOD_DAYS - 1 - index, { utc: true }), true);

// Limiter windows start with the first request, so they don't sit on the full minute or hour.
const busiestPerDay = (now, { peaks, limit, time }) =>
  peaks.map((used, index) => ({
    __typename: 'RequestsUsageBusiestPeriod',
    startedAt: `${periodDay(now, index)}T${time}Z`,
    used,
    limit,
  }));

// An Ultimate group measured before enforcement: some requests would be blocked by the
// per-minute limit. Ultimate's hourly group limit is not confirmed yet, so it is null.
export const getMockRequestsUsage = (now = new Date()) => ({
  __typename: 'RequestsUsage',
  updatedAt: nSecondsBefore(now, SECONDS_SINCE_UPDATE).toISOString(),
  // eslint-disable-next-line @gitlab/require-i18n-strings -- mock data only, stands in for the plan name the API returns
  planName: 'Ultimate',
  requestCount: 39700000,
  wouldBlockCount: 389000,
  busiestMinutes: busiestPerDay(now, { peaks: BUSIEST_MINUTES, limit: 10000, time: '14:32:10' }),
  busiestHours: busiestPerDay(now, { peaks: BUSIEST_HOURS, limit: null, time: '14:17:23' }),
});
