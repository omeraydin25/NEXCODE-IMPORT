import { HTTP_STATUS_UNAUTHORIZED } from '~/lib/utils/http_status';
import { formatNumber, s__ } from '~/locale';

// Severity strings come from Gitlab::Database::Diagnostics::Findings.
const SEVERITY_VARIANTS = {
  error: 'danger',
  warning: 'warning',
};

const SEVERITY_ICONS = {
  error: { name: 'error', variant: 'danger' },
  warning: { name: 'warning', variant: 'warning' },
};

// An unknown severity renders as a warning, so a severity added to the backend
// stays visible here.
export const severityVariant = (severity) => SEVERITY_VARIANTS[severity] || 'warning';

// No severity means the check found nothing, so the icon reports success. An
// unknown one falls back to a warning, as severityVariant does.
export const severityIcon = (severity) => {
  if (!severity) return { name: 'check-circle-filled', variant: 'success' };

  return SEVERITY_ICONS[severity] || SEVERITY_ICONS.warning;
};

// The cache holds the previous result until the run's job replaces it, so a poll takes only
// that job's result. A run merged into a queued job has no job ID, so it takes any result but
// the one cached when it started (previousJobId). A result with no job ID predates job IDs.
export const isResultOfJob = (data, jobId, previousJobId = null) => {
  const resultJobId = data?.metadata?.job_id;

  if (!resultJobId) return true;
  if (jobId) return resultJobId === jobId;

  return resultJobId !== previousJobId;
};

// pg_ash leaves values empty when it reads a source coarser than a minute.
const formatOrNotAvailable = (value, options) =>
  value === null ? s__('DatabaseDiagnostics|Not available') : formatNumber(value, options);

export const formatActiveSessions = (value) =>
  formatOrNotAvailable(value, { minimumFractionDigits: 2, maximumFractionDigits: 2 });

export const formatShareOfLoad = (pct) =>
  formatOrNotAvailable(pct === null ? null : pct / 100, {
    style: 'percent',
    minimumFractionDigits: 1,
    maximumFractionDigits: 1,
  });

// Anything but these endpoints' JSON, such as a sign-in page, is an error.
export const assertJson = (data, key) => {
  if (typeof data?.[key] !== 'boolean') throw new Error();
};

// While admin mode is inactive, the endpoints answer 401 with a message that says so,
// which Retry cannot fix until the admin re-authenticates.
export const activeSessionHistoryErrorMessage = (error, fallback) =>
  (error?.response?.status === HTTP_STATUS_UNAUTHORIZED && error.response.data?.message) ||
  fallback;

// The consecutive buckets with the most load. Of equally busy runs, the latest
// one with the most sampled minutes wins.
export const busiestBuckets = (timeline, count) => {
  let busiest = null;

  for (let start = 0; start + count <= timeline.length; start += 1) {
    const buckets = timeline.slice(start, start + count);
    // In hundredths, as pg_ash rounds to two decimals, so equal loads compare equal.
    const load = buckets.reduce((sum, { avg_aas: avg }) => sum + Math.round((avg ?? 0) * 100), 0);
    const sampled = buckets.filter(({ avg_aas: avg }) => avg !== null).length;

    if (!busiest || load > busiest.load || (load === busiest.load && sampled >= busiest.sampled)) {
      busiest = { start, load, sampled };
    }
  }

  return busiest && timeline.slice(busiest.start, busiest.start + count);
};

// Both active session history tables set these widths on their columns, so their
// number columns line up.
export const activeSessionHistoryNumberFields = () =>
  [
    { key: 'pct', label: s__('DatabaseDiagnostics|Share of load'), width: '@md/panel:gl-w-1/8' },
    {
      key: 'avg_aas',
      label: s__('DatabaseDiagnostics|Average active sessions'),
      width: '@md/panel:gl-w-1/6',
    },
    {
      key: 'peak_aas',
      label: s__('DatabaseDiagnostics|Peak active sessions'),
      width: '@md/panel:gl-w-1/6',
    },
  ].map(({ width, ...field }) => ({
    ...field,
    columnClass: width,
    thClass: 'gl-text-right',
    tdClass: 'gl-text-right',
  }));
