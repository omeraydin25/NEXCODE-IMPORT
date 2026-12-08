import { isNil, omitBy } from 'lodash-es';
import { nDaysBefore } from '~/lib/utils/datetime/date_calculation_utility';

export const PUBLISHED_MORE_THAN_QUERY_KEY = 'published_more_than';

export const PUBLISHED_LESS_THAN_QUERY_KEY = 'published_less_than';

export const SEARCH_QUERY_KEY = 'search';

export const FILTER_QUERY_KEYS = [
  PUBLISHED_MORE_THAN_QUERY_KEY,
  PUBLISHED_LESS_THAN_QUERY_KEY,
  SEARCH_QUERY_KEY,
];

export const PUBLISHED_DAYS_MIN = 1;

export const PUBLISHED_DAYS_MAX = 36500;

export const SEARCH_MAX_BYTES = 255;

const LONE_SURROGATE = /\p{Cs}/u;

// A route query value can also be an array.
export const toPublishedDays = (value) => {
  if (typeof value !== 'string' || !/^\d+$/.test(value.trim())) return null;

  const days = Number(value);

  return days >= PUBLISHED_DAYS_MIN && days <= PUBLISHED_DAYS_MAX ? days : null;
};

// A tab or a newline separates words as a space does, so it is not refused as a control character.
export const normalizeSearch = (text) => text.split(/\s+/).filter(Boolean).join(' ');

// The service takes 1 to 255 bytes of valid UTF-8 with no ASCII control character. A lone
// surrogate has no UTF-8 form, and the encoder silently swaps it for U+FFFD, so the byte
// check alone would pass it.
export const isValidSearch = (search) =>
  search.length > 0 &&
  !LONE_SURROGATE.test(search) &&
  !Array.from(search).some((character) => {
    const code = character.charCodeAt(0);
    return code <= 0x1f || code === 0x7f;
  }) &&
  new TextEncoder().encode(search).length <= SEARCH_MAX_BYTES;

const toSearch = (value) => {
  if (typeof value !== 'string') return null;

  const search = normalizeSearch(value);

  return isValidSearch(search) ? search : null;
};

// An invalid value reads as no filter, so a hand-edited or stale URL renders the list
// without it rather than an error.
export const parseFilterQuery = (query, { searchable = false } = {}) => ({
  moreThanDays: toPublishedDays(query[PUBLISHED_MORE_THAN_QUERY_KEY]),
  lessThanDays: toPublishedDays(query[PUBLISHED_LESS_THAN_QUERY_KEY]),
  search: searchable ? toSearch(query[SEARCH_QUERY_KEY]) : null,
});

// Null for each filter not applied, so the caller's merge-then-omitBy(isNil) drops its key.
export const toFilterQuery = ({ moreThanDays, lessThanDays, search } = {}) => ({
  [PUBLISHED_MORE_THAN_QUERY_KEY]: isNil(moreThanDays) ? null : String(moreThanDays),
  [PUBLISHED_LESS_THAN_QUERY_KEY]: isNil(lessThanDays) ? null : String(lessThanDays),
  [SEARCH_QUERY_KEY]: search || null,
});

// The service answers a single instant with the rows stamped at it, so an equal pair is empty too.
export const isEmptyRange = ({ moreThanDays, lessThanDays }) =>
  !isNil(moreThanDays) && !isNil(lessThanDays) && lessThanDays <= moreThanDays;

const daysBefore = (now, days) => nDaysBefore(new Date(now), days, { utc: true }).toISOString();

// Takes now, so one instant can be reused on every read of the filtered view and they all agree
// on the boundary. Null for an empty range: no read.
export const toFilterVariables = (filters, now) => {
  if (isEmptyRange(filters)) return null;

  const { moreThanDays, lessThanDays, search } = filters;

  return omitBy(
    {
      createdBefore: isNil(moreThanDays) ? null : daysBefore(now, moreThanDays),
      createdAfter: isNil(lessThanDays) ? null : daysBefore(now, lessThanDays),
      search: search || null,
    },
    isNil,
  );
};
