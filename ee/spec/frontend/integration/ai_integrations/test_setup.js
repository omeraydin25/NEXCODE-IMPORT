import { initAiIntegrationsApp, initAnthropicComplianceKeyApp } from 'ee/ai/integrations/index';
import {
  getText,
  registerBootstrappedApp,
  screen,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { getQueryCount } from './handlers';

export const GROUP_PATH = 'my-group';
export const INTEGRATIONS_PATH = `/groups/${GROUP_PATH}/-/automate/integrations`;
export const KEY_PAGE_PATH = `${INTEGRATIONS_PATH}/anthropic-compliance`;
export const AUDIT_EVENTS_PATH = `/groups/${GROUP_PATH}/-/automate/governance?tab=agent-artifacts`;

const mountApp = ({ id, dataset, init }) => {
  const el = document.createElement('div');
  el.id = id;
  Object.assign(el.dataset, dataset);
  document.body.appendChild(el);

  return registerBootstrappedApp(init());
};

export const mountIntegrationsPage = ({
  canManage = true,
  auditEventsPath = AUDIT_EVENTS_PATH,
} = {}) =>
  mountApp({
    id: 'js-ai-integrations',
    dataset: {
      groupFullPath: GROUP_PATH,
      auditEventsPath,
      keyPagePath: KEY_PAGE_PATH,
      canManage: String(canManage),
    },
    init: initAiIntegrationsApp,
  });

export const mountKeyPage = () =>
  mountApp({
    id: 'js-anthropic-compliance-key',
    dataset: { groupFullPath: GROUP_PATH, integrationsPath: INTEGRATIONS_PATH },
    init: initAnthropicComplianceKeyApp,
  });

export const findCard = () => screen.queryByTestId('anthropic-compliance-integration');
export const findStateBadge = () => screen.queryByTestId('anthropic-compliance-state');
export const findEnableButton = () => screen.queryByTestId('anthropic-compliance-enable');
export const findAuditEventsLink = () =>
  screen.queryByTestId('anthropic-compliance-audit-events-link');
export const findActions = () => screen.queryByTestId('anthropic-compliance-actions');
export const findDisabledReason = () =>
  screen.queryByTestId('anthropic-compliance-disabled-reason');
export const findDisabledReasonAction = () =>
  screen.queryByTestId('anthropic-compliance-disabled-reason-action');

// The card shows a spinner until the integration query has answered.
export const waitForCardToLoad = () =>
  waitForAssertion(() => {
    expect(getQueryCount()).toBeGreaterThan(0);
    expect(findCard()).not.toBeNull();
    expect(findCard().querySelector('.gl-spinner-container')).toBeNull();
  });

// Mounting is setup: call it from `setupBeforeEach`.
export const mountLoadedIntegrationsPage = async (options) => {
  mountIntegrationsPage(options);
  await waitForCardToLoad();
};

export const openActions = async () => {
  const toggle = findActions().querySelector('button');

  toggle.click();

  await waitForAssertion(() => {
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
  });
};

const ACTION_ITEM = '[data-testid="disclosure-dropdown-item"]';

export const clickAction = (text) => {
  const item = [...findActions().querySelectorAll(ACTION_ITEM)].find((el) => getText(el) === text);

  (item.querySelector('button, a') ?? item).click();
};

// Our GlModal has no `confirm-ok-button` test id, so `waitForModalConfirm` cannot find it.
// The `show` class marks the modal as clickable.
export const confirmRemoval = () =>
  waitAndClick(() => document.querySelector('.modal.show .js-modal-action-primary'));

export const findHeading = () => screen.queryByTestId('page-heading');
export const findKeyInput = () => screen.queryByLabelText('API key');
export const findSubmitButton = () => screen.queryByTestId('anthropic-compliance-key-submit');
export const findKeyError = () => screen.queryByTestId('anthropic-compliance-key-error');
export const findSavedKeyNote = () => screen.queryByTestId('anthropic-compliance-key-saved');

// Mounting is setup: call it from `setupBeforeEach`.
export const mountLoadedKeyPage = async () => {
  mountKeyPage();
  await waitForElement(findKeyInput);
};
