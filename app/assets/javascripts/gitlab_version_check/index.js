import * as Sentry from '~/sentry/sentry_browser_wrapper';

export default async () => {
  const securityPatchUpgradeAlertModal = document.getElementById(
    'js-security-patch-upgrade-alert-modal',
  );
  const versionCheckBadges = [...document.querySelectorAll('.js-gitlab-version-check-badge')];

  if (!securityPatchUpgradeAlertModal && !versionCheckBadges.length) {
    return [];
  }

  return import(/* webpackChunkName: 'gitlabVersionCheck' */ './mount_version_check_apps')
    .then(({ mountVersionCheckApps }) =>
      mountVersionCheckApps({ securityPatchUpgradeAlertModal, versionCheckBadges }),
    )
    .catch((error) => {
      Sentry.captureException(error);
      return [];
    });
};
