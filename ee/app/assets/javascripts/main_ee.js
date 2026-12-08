import initEETrialBanner from 'ee/ee_trial_banner';
import * as Sentry from '~/sentry/sentry_browser_wrapper';

// EE specific calls
initEETrialBanner();

if (document.getElementById('js-saml-reload')) {
  import(/* webpackChunkName: 'samlReloadModal' */ 'ee/saml_sso/reload')
    .then(({ initSamlReloadModal }) => initSamlReloadModal())
    .catch((error) => Sentry.captureException(error));
}

const gitlabAppsEl = document.getElementById('js-gitlab-apps');
if (gitlabAppsEl) {
  try {
    const appsByMountPoint = JSON.parse(gitlabAppsEl.dataset.apps);
    import(/* webpackChunkName: 'gitlabApps' */ 'ee/gitlab_apps')
      .then(({ initGitLabApps }) => initGitLabApps(appsByMountPoint))
      .catch((error) => Sentry.captureException(error));
  } catch (error) {
    Sentry.captureException(error);
  }
}
