import active from 'test_fixtures/environments/integration/rest_environments_active.json';
import activeReporter from 'test_fixtures/environments/integration/rest_environments_active_reporter.json';
import alert from 'test_fixtures/environments/integration/rest_environments_alert.json';
import empty from 'test_fixtures/environments/integration/rest_environments_empty.json';
import emptyReporter from 'test_fixtures/environments/integration/rest_environments_empty_reporter.json';
import emptyTab from 'test_fixtures/environments/integration/rest_environments_empty_tab.json';
import protectedDeployer from 'test_fixtures/environments/integration/rest_environments_protected_deployer.json';
import protectedRestricted from 'test_fixtures/environments/integration/rest_environments_protected_restricted.json';
import stopped from 'test_fixtures/environments/integration/rest_environments_stopped.json';
import terminalDeveloper from 'test_fixtures/environments/integration/rest_environments_terminal_developer.json';
import terminalMaintainer from 'test_fixtures/environments/integration/rest_environments_terminal_maintainer.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'restEnvironments',
  variants: {
    BASE: active,
    ACTIVE_REPORTER: activeReporter,
    ALERT: alert,
    EMPTY: empty,
    EMPTY_REPORTER: emptyReporter,
    EMPTY_TAB: emptyTab,
    PROTECTED_DEPLOYER: protectedDeployer,
    PROTECTED_RESTRICTED: protectedRestricted,
    STOPPED: stopped,
    TERMINAL_DEVELOPER: terminalDeveloper,
    TERMINAL_MAINTAINER: terminalMaintainer,
  },
});
