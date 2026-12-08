import { join } from 'node:path';
import { HttpResponse } from 'msw';
import { loadFixturesMap, matchFixture } from 'ee_jest/integration/core/fixture_utils';
import restEnvironmentsVariants from './fixture_variants/rest_environments';

export const ENVIRONMENTS_PATH = /\/-\/environments\.json$/;

// Every recorded list fits on one page. `X-Total` is the base list's length, so it only
// matches for that list, which the page does not show when everything fits on one page.
const ONE_PAGE_HEADERS = {
  'X-Page': '1',
  'X-Per-Page': '20',
  'X-Total': String(restEnvironmentsVariants.BASE.environments.length),
  'X-Total-Pages': '1',
  'X-Next-Page': '',
  'X-Prev-Page': '',
};

export const environmentsRestEndpoints = [
  {
    name: 'restEnvironments',
    method: 'get',
    path: ENVIRONMENTS_PATH,
    variants: restEnvironmentsVariants,
    headers: ONE_PAGE_HEADERS,
  },
];

const fixtures = loadFixturesMap(
  join('tmp/tests/frontend/fixtures-ee/graphql/environments/integration/'),
);

const ENVIRONMENT_NAMES = ['production', 'retired', 'protected'];

// Each environment has its own recording, named after it.
const byEnvironmentName = (operationName) =>
  ENVIRONMENT_NAMES.map((name) => ({
    matches: ({ environmentName }) => environmentName === name,
    fixture: () => fixtures[`${operationName}${name[0].toUpperCase()}${name.slice(1)}`],
  }));

const serveByEnvironmentName = (operationName) => {
  const table = byEnvironmentName(operationName);

  return ({ variables }) => matchFixture(variables, table, operationName).fixture();
};

const ALERT_FIXTURE_TABLE = [
  {
    matches: ({ environmentName }) => environmentName === 'monitored',
    fixture: () => fixtures.environment,
  },
];

const OPERATION_HANDLERS = {
  getEnvironmentDetails: serveByEnvironmentName('getEnvironmentDetails'),
  getEnvironmentClusterAgent: serveByEnvironmentName('getEnvironmentClusterAgent'),
  getEnvironmentFreezes: serveByEnvironmentName('getEnvironmentFreezes'),
  environment: ({ variables }) =>
    matchFixture(variables, ALERT_FIXTURE_TABLE, 'environment').fixture(),
};

export function handleEnvironmentsOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  if (!handler) {
    return null;
  }

  return HttpResponse.json(handler({ variables }));
}
