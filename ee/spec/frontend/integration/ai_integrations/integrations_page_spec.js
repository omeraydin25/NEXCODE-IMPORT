import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { getAiIntegration, resetAiIntegrationsState, setAiIntegration } from './handlers';
import {
  AUDIT_EVENTS_PATH,
  KEY_PAGE_PATH,
  clickAction,
  confirmRemoval,
  findActions,
  findAuditEventsLink,
  findDisabledReason,
  findDisabledReasonAction,
  findEnableButton,
  findStateBadge,
  mountLoadedIntegrationsPage,
  openActions,
} from './test_setup';

describe('AI Integrations page', () => {
  beforeEach(() => {
    resetAiIntegrationsState();
  });

  describe('for an Owner', () => {
    describe('when no key is saved', () => {
      setupBeforeEach(async () => {
        await mountLoadedIntegrationsPage();
      });

      it('offers to enable the Compliance API on the key page', () => {
        expect(findEnableButton().getAttribute('href')).toBe(KEY_PAGE_PATH);
        expect(findStateBadge()).toBeNull();
        expect(findAuditEventsLink()).toBeNull();
        expect(findActions()).toBeNull();
      });
    });

    describe('when the Compliance API is active', () => {
      setupBeforeEach(async () => {
        setAiIntegration({});
        await mountLoadedIntegrationsPage();
      });

      it('shows it as active, with the audit log and the actions menu', () => {
        expect(getText(findStateBadge())).toBe('Active');
        expect(findAuditEventsLink().getAttribute('href')).toBe(AUDIT_EVENTS_PATH);
        expect(findActions()).not.toBeNull();
        expect(findEnableButton()).toBeNull();
      });

      it('turns syncing off from the actions menu, keeping the key', async () => {
        await openActions();
        clickAction('Disable Compliance API');

        await waitForAssertion(() => {
          expect(getText(findStateBadge())).toBe('Inactive');
        });
        await waitForElement(findEnableButton);
        expect(getAiIntegration().enabled).toBe(false);
      });

      it('removes the integration after confirmation', async () => {
        await openActions();
        clickAction('Remove Compliance API');
        await confirmRemoval();

        await waitForAssertion(() => {
          expect(getAiIntegration()).toBeNull();
        });
        await waitForElement(findEnableButton);
        expect(findStateBadge()).toBeNull();
      });
    });

    describe('when the owner turned it off', () => {
      setupBeforeEach(async () => {
        setAiIntegration({ enabled: false });
        await mountLoadedIntegrationsPage();
      });

      it('turns it back on with Enable, and keeps keyboard focus on the page', async () => {
        expect(getText(findStateBadge())).toBe('Inactive');

        await waitAndClick(findEnableButton);

        await waitForAssertion(() => {
          expect(getText(findStateBadge())).toBe('Active');
        });
        expect(findEnableButton()).toBeNull();
        await waitForAssertion(() => {
          expect(findActions().contains(document.activeElement)).toBe(true);
        });
      });
    });

    describe('when GitLab turned syncing off after repeated failures', () => {
      setupBeforeEach(async () => {
        setAiIntegration({ enabled: false, disabledReason: 'REPEATED_FAILURES' });
        await mountLoadedIntegrationsPage();
      });

      it('explains why, and turns syncing on again', async () => {
        expect(getText(findDisabledReason())).toBe(
          'GitLab stopped syncing after repeated failures',
        );

        await waitAndClick(findDisabledReasonAction);

        await waitForAssertion(() => {
          expect(getText(findStateBadge())).toBe('Active');
        });
        expect(findDisabledReason()).toBeNull();
      });
    });

    describe('when the user cannot read the audit log', () => {
      setupBeforeEach(async () => {
        setAiIntegration({});
        await mountLoadedIntegrationsPage({ auditEventsPath: '' });
      });

      it('shows no View log link', () => {
        expect(getText(findStateBadge())).toBe('Active');
        expect(findAuditEventsLink()).toBeNull();
      });
    });
  });

  describe('for an Auditor, who can read but not manage', () => {
    describe('when the Compliance API is active', () => {
      setupBeforeEach(async () => {
        setAiIntegration({});
        await mountLoadedIntegrationsPage({ canManage: false });
      });

      it('shows the state and the audit log, but no way to change it', () => {
        expect(getText(findStateBadge())).toBe('Active');
        expect(findAuditEventsLink().getAttribute('href')).toBe(AUDIT_EVENTS_PATH);
        expect(findActions()).toBeNull();
        expect(findEnableButton()).toBeNull();
      });
    });

    describe('when no key is saved', () => {
      setupBeforeEach(async () => {
        await mountLoadedIntegrationsPage({ canManage: false });
      });

      it('does not offer to enable the Compliance API', () => {
        expect(findEnableButton()).toBeNull();
        expect(findStateBadge()).toBeNull();
        expect(findActions()).toBeNull();
      });
    });

    describe('when GitLab turned syncing off because the key was rejected', () => {
      setupBeforeEach(async () => {
        setAiIntegration({ enabled: false, disabledReason: 'INVALID_KEY' });
        await mountLoadedIntegrationsPage({ canManage: false });
      });

      it('explains why, without the action to fix it', () => {
        expect(getText(findDisabledReason())).toBe('Anthropic rejected the Compliance Access Key');
        expect(findDisabledReasonAction()).toBeNull();
      });
    });
  });
});
