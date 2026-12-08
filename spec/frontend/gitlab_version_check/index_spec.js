import { createWrapper } from '@vue/test-utils';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import initGitlabVersionCheck from '~/gitlab_version_check';
import {
  VERSION_CHECK_BADGE_NO_PROP_FIXTURE,
  VERSION_CHECK_BADGE_NO_SEVERITY_FIXTURE,
  VERSION_CHECK_BADGE_FIXTURE,
  VERSION_CHECK_BADGE_FINDER,
  VERSION_BADGE_TEXT,
  SECURITY_MODAL_FIXTURE,
  SECURITY_MODAL_FINDER,
  SECURITY_MODAL_TEXT,
} from './mock_data';

describe('initGitlabVersionCheck', () => {
  let wrapper;

  const createApp = async (fixture) => {
    setHTMLFixture(fixture);
    await initGitlabVersionCheck();
    wrapper = createWrapper(document.body);
  };

  afterEach(() => {
    resetHTMLFixture();
  });

  describe.each`
    description                                           | fixture                                                      | finders                                                | componentTexts
    ${'with no version check elements'}                   | ${'<div></div>'}                                             | ${[]}                                                  | ${[]}
    ${'with version check badge el but no prop data'}     | ${VERSION_CHECK_BADGE_NO_PROP_FIXTURE}                       | ${[VERSION_CHECK_BADGE_FINDER]}                        | ${['']}
    ${'with version check badge el but no severity data'} | ${VERSION_CHECK_BADGE_NO_SEVERITY_FIXTURE}                   | ${[VERSION_CHECK_BADGE_FINDER]}                        | ${['']}
    ${'with version check badge el and version data'}     | ${VERSION_CHECK_BADGE_FIXTURE}                               | ${[VERSION_CHECK_BADGE_FINDER]}                        | ${[VERSION_BADGE_TEXT]}
    ${'with security modal el'}                           | ${SECURITY_MODAL_FIXTURE}                                    | ${[SECURITY_MODAL_FINDER]}                             | ${[SECURITY_MODAL_TEXT]}
    ${'with security modal and version badge els'}        | ${`${SECURITY_MODAL_FIXTURE}${VERSION_CHECK_BADGE_FIXTURE}`} | ${[SECURITY_MODAL_FINDER, VERSION_CHECK_BADGE_FINDER]} | ${[SECURITY_MODAL_TEXT, VERSION_BADGE_TEXT]}
  `('$description', ({ fixture, finders, componentTexts }) => {
    beforeEach(async () => {
      await createApp(fixture);
    });

    it(`correctly renders the Version Check Components`, () => {
      // eslint-disable-next-line unicorn/no-array-callback-reference -- Vue Test Utils expects a selector.
      const renderedComponentTexts = finders.map((f) => wrapper.find(f)?.element?.innerText.trim());

      expect(renderedComponentTexts).toStrictEqual(componentTexts);
    });
  });

  describe('lazy loading', () => {
    const mockMountVersionCheckApps = jest.fn().mockReturnValue([]);

    beforeEach(() => {
      jest.resetModules();
      jest.doMock('~/gitlab_version_check/mount_version_check_apps', () => ({
        mountVersionCheckApps: mockMountVersionCheckApps,
      }));
    });

    afterEach(() => {
      jest.dontMock('~/gitlab_version_check/mount_version_check_apps');
      mockMountVersionCheckApps.mockClear();
    });

    const init = async (fixture) => {
      setHTMLFixture(fixture);
      const { default: lazyInit } = await import('~/gitlab_version_check');
      return lazyInit();
    };

    it('does not load the version check apps when the page has no version check elements', async () => {
      await expect(init('<div></div>')).resolves.toEqual([]);

      expect(mockMountVersionCheckApps).not.toHaveBeenCalled();
    });

    it('loads the version check apps with the elements it found', async () => {
      await init(`${SECURITY_MODAL_FIXTURE}${VERSION_CHECK_BADGE_FIXTURE}`);

      expect(mockMountVersionCheckApps).toHaveBeenCalledWith({
        securityPatchUpgradeAlertModal: document.getElementById(
          'js-security-patch-upgrade-alert-modal',
        ),
        versionCheckBadges: [document.querySelector('.js-gitlab-version-check-badge')],
      });
    });

    describe('when the version check apps fail to load', () => {
      const error = new Error('Loading chunk gitlabVersionCheck failed');
      const mockCaptureException = jest.fn();

      beforeEach(() => {
        jest.doMock('~/gitlab_version_check/mount_version_check_apps', () => {
          throw error;
        });
        jest.doMock('~/sentry/sentry_browser_wrapper', () => ({
          captureException: mockCaptureException,
        }));
      });

      afterEach(() => {
        jest.dontMock('~/sentry/sentry_browser_wrapper');
        mockCaptureException.mockClear();
      });

      it('reports the error to Sentry and resolves with no apps', async () => {
        await expect(init(SECURITY_MODAL_FIXTURE)).resolves.toEqual([]);

        expect(mockCaptureException).toHaveBeenCalledWith(error);
        expect(mockMountVersionCheckApps).not.toHaveBeenCalled();
      });
    });
  });
});
