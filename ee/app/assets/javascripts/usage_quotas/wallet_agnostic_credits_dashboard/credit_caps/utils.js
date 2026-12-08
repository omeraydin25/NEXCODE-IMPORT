import Papa from 'papaparse';
import { s__, sprintf } from '~/locale';

const CSV_HEADER = ['username', 'cap', 'enabled'];
const CSV_HEADER_WITH_DAILY = [...CSV_HEADER, 'daily_cap', 'daily_enabled'];

/**
 * Returns a cap amount as a number, or null when the input is empty.
 *
 * @param {number|string|null|undefined} value - A `v-model.number` value, which is '' when empty.
 * @returns {number|null}
 */
export function normalizeCapAmount(value) {
  if (value === '' || value === null || value === undefined) return null;
  return Number(value);
}

/**
 * Returns true when fields matches the optional header row (case-insensitive).
 *
 * @param {string[]} fields
 * @param {{ allowDaily: boolean }} options
 * @returns {boolean}
 */
function isOverridesCsvHeaderRow(fields, { allowDaily }) {
  const headers = allowDaily ? [CSV_HEADER, CSV_HEADER_WITH_DAILY] : [CSV_HEADER];

  return headers.some(
    (header) =>
      fields.length === header.length && fields.every((f, i) => f.toLowerCase() === header[i]),
  );
}

function parseCsvAmount(raw, lineNumber, { invalidMessage, negativeMessage }) {
  const amount = Number(raw);
  if (!Number.isFinite(amount)) return { error: sprintf(invalidMessage, { lineNumber }) };
  if (amount < 0) return { error: sprintf(negativeMessage, { lineNumber }) };

  return { amount };
}

function parseCsvBoolean(raw, lineNumber, invalidMessage) {
  // eslint-disable-next-line @gitlab/require-i18n-strings
  if (!['true', 'True', 'TRUE', 'false', 'False', 'FALSE'].includes(raw)) {
    return { error: sprintf(invalidMessage, { lineNumber }) };
  }

  return { value: raw.toLowerCase() === 'true' };
}

function validateCsvUsername(username, lineNumber) {
  if (!username) {
    return sprintf(s__('UsageBilling|Line %{lineNumber}: username is required.'), { lineNumber });
  }

  if (username.includes('@')) {
    return sprintf(s__('UsageBilling|Line %{lineNumber}: username must not contain "@".'), {
      lineNumber,
    });
  }

  return null;
}

function parseCsvMonthlyCap(capRaw, enabledRaw, lineNumber) {
  const { amount, error } = parseCsvAmount(capRaw, lineNumber, {
    invalidMessage: s__('UsageBilling|Line %{lineNumber}: cap must be a valid number.'),
    negativeMessage: s__('UsageBilling|Line %{lineNumber}: cap must not be negative.'),
  });
  if (error) return { error };

  const enabled = parseCsvBoolean(
    enabledRaw,
    lineNumber,
    s__('UsageBilling|Line %{lineNumber}: enabled must be "true" or "false".'),
  );
  if (enabled.error) return { error: enabled.error };

  return { cap: amount, enabled: enabled.value };
}

function parseCsvDailyCap(dailyCapRaw, dailyEnabledRaw, lineNumber) {
  const { amount, error } = parseCsvAmount(dailyCapRaw, lineNumber, {
    invalidMessage: s__('UsageBilling|Line %{lineNumber}: daily_cap must be a valid number.'),
    negativeMessage: s__('UsageBilling|Line %{lineNumber}: daily_cap must not be negative.'),
  });
  if (error) return { error };

  const dailyEnabled = parseCsvBoolean(
    dailyEnabledRaw,
    lineNumber,
    s__('UsageBilling|Line %{lineNumber}: daily_enabled must be "true" or "false".'),
  );
  if (dailyEnabled.error) return { error: dailyEnabled.error };

  return { dailyCap: amount, dailyEnabled: dailyEnabled.value };
}

/**
 * Parses a row that also carries the daily cap columns. Either cap can be left empty, together
 * with its enabled value, to leave that cap unchanged.
 *
 * @param {string[]} fields
 * @param {number} lineNumber
 */
function parseOverridesCsvRowWithDaily(fields, lineNumber) {
  const [username, capRaw, enabledRaw, dailyCapRaw, dailyEnabledRaw] = fields;

  const usernameError = validateCsvUsername(username, lineNumber);
  if (usernameError) return { error: usernameError };

  if (!capRaw && !dailyCapRaw) {
    return {
      error: sprintf(s__('UsageBilling|Line %{lineNumber}: cap or daily_cap is required.'), {
        lineNumber,
      }),
    };
  }

  if (!capRaw && enabledRaw) {
    return {
      error: sprintf(
        s__('UsageBilling|Line %{lineNumber}: enabled must be empty when cap is empty.'),
        {
          lineNumber,
        },
      ),
    };
  }

  if (!dailyCapRaw && dailyEnabledRaw) {
    return {
      error: sprintf(
        s__(
          'UsageBilling|Line %{lineNumber}: daily_enabled must be empty when daily_cap is empty.',
        ),
        { lineNumber },
      ),
    };
  }

  const monthly = capRaw ? parseCsvMonthlyCap(capRaw, enabledRaw, lineNumber) : {};
  if (monthly.error) return { error: monthly.error };

  const daily = dailyCapRaw ? parseCsvDailyCap(dailyCapRaw, dailyEnabledRaw, lineNumber) : {};
  if (daily.error) return { error: daily.error };

  return { override: { username, ...monthly, ...daily } };
}

/**
 * Parses a row of an override config
 *
 * @param {string[]} fields
 * @param {number} lineNumber
 * @param {{ allowDaily: boolean }} options
 */
function parseOverridesCsvValuesRow(fields, lineNumber, { allowDaily }) {
  if (allowDaily && fields.length === CSV_HEADER_WITH_DAILY.length) {
    return parseOverridesCsvRowWithDaily(fields, lineNumber);
  }

  if (fields.length !== CSV_HEADER.length) {
    const message = allowDaily
      ? s__(
          'UsageBilling|Line %{lineNumber}: expected 3 or 5 comma-separated values (username, cap, enabled, daily_cap, daily_enabled).',
        )
      : s__(
          'UsageBilling|Line %{lineNumber}: expected 3 comma-separated values (username, cap, enabled).',
        );

    return { error: sprintf(message, { lineNumber }) };
  }

  const [username, capRaw, enabledRaw] = fields;

  const usernameError = validateCsvUsername(username, lineNumber);
  if (usernameError) return { error: usernameError };

  if (!capRaw) {
    return {
      error: sprintf(s__('UsageBilling|Line %{lineNumber}: cap value is required.'), {
        lineNumber,
      }),
    };
  }

  const monthly = parseCsvMonthlyCap(capRaw, enabledRaw, lineNumber);
  if (monthly.error) return { error: monthly.error };

  return { override: { username, ...monthly } };
}

/**
 * Parses CSV text into a list of overrides or parse errors.
 *
 * Example input:
 * ```
 * alice,0,false
 * bob,999.99,true
 * carol,0,true
 * dave,1,false
 * ```
 *
 * With `allowDaily`, a row can also carry `daily_cap,daily_enabled` after the first three values.
 *
 * @param {string} csvText - Raw CSV input (newline-separated rows of username,cap,enabled).
 * @param {{ allowDaily?: boolean }} [options]
 * @return {{ overrides: Array, errors: Array<string> }}
 */
export function parseOverridesCsv(csvText, { allowDaily = false } = {}) {
  const parseResults = Papa.parse(csvText, { delimiter: ',' });

  if (parseResults.errors.length) {
    return {
      overrides: [],
      errors: [s__('UsageBilling|The CSV input could not be parsed. Please check the format.')],
    };
  }

  const errors = [];
  const overrides = [];

  parseResults.data.forEach((fields, index) => {
    const lineNumber = index + 1;
    const trimmedFields = fields.map((f) => f.trim());

    // papaparse emits [''] for empty lines
    if (trimmedFields.length === 1 && !trimmedFields[0]) return;

    if (isOverridesCsvHeaderRow(trimmedFields, { allowDaily })) {
      if (lineNumber !== 1)
        errors.push(
          sprintf(
            s__(
              'UsageBilling|Line %{lineNumber}: the CSV header should be placed on the first line.',
            ),
            { lineNumber },
          ),
        );

      return;
    }

    const { error, override } = parseOverridesCsvValuesRow(trimmedFields, lineNumber, {
      allowDaily,
    });

    if (error) {
      errors.push(error);
    } else {
      overrides.push(override);
    }
  });

  if (errors.length) return { overrides: [], errors };
  return { overrides, errors: [] };
}
