import waitForPromises from 'helpers/wait_for_promises';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';

const mockInitSamlReloadModal = jest.fn();
const mockImportSamlReloadModal = jest.fn();

jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('ee/ee_trial_banner', () => jest.fn());
jest.mock('ee/saml_sso/reload', () => {
  mockImportSamlReloadModal();
  return { initSamlReloadModal: mockInitSamlReloadModal };
});

describe('main_ee', () => {
  let Sentry;

  const loadMainEE = async () => {
    // eslint-disable-next-line global-require
    require('ee/main_ee');
    await waitForPromises();
  };

  beforeEach(() => {
    jest.resetModules();
    // eslint-disable-next-line global-require
    Sentry = require('~/sentry/sentry_browser_wrapper');
  });

  afterEach(() => {
    mockInitSamlReloadModal.mockReset();
    mockImportSamlReloadModal.mockReset();
    resetHTMLFixture();
  });

  it.each`
    fixture                              | loadsSamlReloadModal
    ${'<div id="js-saml-reload"></div>'} | ${true}
    ${'<div></div>'}                     | ${false}
  `(
    'loads the SAML reload modal: $loadsSamlReloadModal with $fixture',
    async ({ fixture, loadsSamlReloadModal }) => {
      setHTMLFixture(fixture);

      await loadMainEE();

      expect(mockImportSamlReloadModal).toHaveBeenCalledTimes(loadsSamlReloadModal ? 1 : 0);
      expect(mockInitSamlReloadModal).toHaveBeenCalledTimes(loadsSamlReloadModal ? 1 : 0);
      expect(Sentry.captureException).not.toHaveBeenCalled();
    },
  );

  it('reports to Sentry when the SAML reload modal fails to mount', async () => {
    const error = new Error('mount failed');
    mockInitSamlReloadModal.mockImplementation(() => {
      throw error;
    });
    setHTMLFixture('<div id="js-saml-reload"></div>');

    await loadMainEE();

    expect(Sentry.captureException).toHaveBeenCalledWith(error);
  });

  it('reports to Sentry when the SAML reload modal import fails', async () => {
    const error = new Error('chunk load failed');
    mockImportSamlReloadModal.mockImplementationOnce(() => {
      throw error;
    });
    setHTMLFixture('<div id="js-saml-reload"></div>');

    await loadMainEE();

    expect(Sentry.captureException).toHaveBeenCalledWith(error);
    expect(mockInitSamlReloadModal).not.toHaveBeenCalled();
  });
});
