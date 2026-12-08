import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { setupIntegrationTests } from '@gitlab/frontend-tests/integration/setup';
import { featureHandlers, restEndpoints } from './handlers';
import { analyticsDashboardGlqlHandlers } from './analytics_dashboards/handlers';

// Registers the MSW server lifecycle and the resets between tests. Imported by test_setup.js.
export const server = setupIntegrationTests(
  { featureHandlers, restEndpoints },
  {
    handlers: analyticsDashboardGlqlHandlers,
    // helpers/console_watcher already fails tests on console calls, with per-file ignores.
    failOnConsoleError: false,
    setupBudget: {
      slowWaitAllowlist: readFileSync(join(__dirname, 'helpers/slow_wait_allowlist.txt'), 'utf8')
        .split('\n')
        .filter((line) => !line.startsWith('#')),
    },
  },
);
