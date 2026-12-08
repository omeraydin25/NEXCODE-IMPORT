import { visitUrlWithAlerts } from '@gitlab/frontend-utils';

import {
  getText,
  setInputValue,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  ALREADY_SAVED_ERROR,
  NOT_SAVED_ERROR,
  REJECTED_KEY,
  REJECTED_KEY_ERROR,
  getAiIntegration,
  getSavedKeys,
  resetAiIntegrationsState,
  setAiIntegration,
} from './handlers';
import {
  INTEGRATIONS_PATH,
  findHeading,
  findKeyError,
  findKeyInput,
  findSavedKeyNote,
  findSubmitButton,
  mountLoadedKeyPage,
} from './test_setup';

jest.mock('@gitlab/frontend-utils', () => ({
  ...jest.requireActual('@gitlab/frontend-utils'),
  visitUrlWithAlerts: jest.fn(),
}));

const SET_UP_HEADING = 'Set up the Claude Compliance API';
const EDIT_HEADING = 'Edit Compliance API key';

const submitKey = async (apiKey) => {
  setInputValue(await waitForElement(findKeyInput), apiKey);
  findSubmitButton().click();
};

const expectReturnToIntegrations = () =>
  waitForAssertion(() => {
    expect(visitUrlWithAlerts).toHaveBeenCalledWith(INTEGRATIONS_PATH, [
      expect.objectContaining({ message: 'Compliance Access Key saved.', variant: 'success' }),
    ]);
  });

describe('Compliance API key page', () => {
  beforeEach(() => {
    resetAiIntegrationsState();
    visitUrlWithAlerts.mockClear();
  });

  describe('when no key is saved', () => {
    setupBeforeEach(async () => {
      await mountLoadedKeyPage();
    });

    it('sets up the integration', () => {
      expect(getText(findHeading())).toBe(SET_UP_HEADING);
      expect(getText(findSubmitButton())).toBe('Enable Compliance API');
      expect(findSavedKeyNote()).toBeNull();
    });

    it('saves the key and returns to the integrations page', async () => {
      await submitKey('sk-ant-new');

      await expectReturnToIntegrations();
      expect(getSavedKeys()).toEqual(['sk-ant-new']);
      expect(getAiIntegration()).not.toBeNull();
    });

    it('stays on the page with the error when Anthropic rejects the key', async () => {
      await submitKey(REJECTED_KEY);

      await waitForElement(findKeyError);
      expect(getText(findKeyError())).toBe(REJECTED_KEY_ERROR);
      expect(visitUrlWithAlerts).not.toHaveBeenCalled();
      expect(getSavedKeys()).toEqual([]);
    });

    it('switches to editing when an owner saved a key in another tab, so the retry works', async () => {
      setAiIntegration({});

      await submitKey('sk-ant-new');

      await waitForAssertion(() => {
        expect(getText(findHeading())).toBe(EDIT_HEADING);
      });
      expect(getText(findKeyError())).toBe(ALREADY_SAVED_ERROR);

      await submitKey('sk-ant-new');

      await expectReturnToIntegrations();
      expect(getSavedKeys()).toEqual(['sk-ant-new']);
    });
  });

  describe('when a key is saved', () => {
    setupBeforeEach(async () => {
      setAiIntegration({ enabled: false });
      await mountLoadedKeyPage();
    });

    it('edits the key, and says the saved key stays until a new one is saved', () => {
      expect(getText(findHeading())).toBe(EDIT_HEADING);
      expect(getText(findSubmitButton())).toBe('Save changes');
      expect(getText(findSavedKeyNote())).toBe(
        'GitLab keeps the saved key until you save a new one.',
      );
    });

    it('replaces the key without changing whether syncing is on', async () => {
      await submitKey('sk-ant-replacement');

      await expectReturnToIntegrations();
      expect(getSavedKeys()).toEqual(['sk-ant-replacement']);
      expect(getAiIntegration().enabled).toBe(false);
    });

    it('switches to setting up when an owner removed the key in another tab, so the retry works', async () => {
      setAiIntegration(null);

      await submitKey('sk-ant-new');

      await waitForAssertion(() => {
        expect(getText(findHeading())).toBe(SET_UP_HEADING);
      });
      expect(getText(findKeyError())).toBe(NOT_SAVED_ERROR);

      await submitKey('sk-ant-new');

      await expectReturnToIntegrations();
      expect(getSavedKeys()).toEqual(['sk-ant-new']);
    });
  });
});
