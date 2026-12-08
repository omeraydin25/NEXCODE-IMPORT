// Yarn constraints. They run explicitly via `yarn constraints` (the `static-analysis` CI job and the `pre-push` hook).
// `enableConstraintsChecks` stays off in .yarnrc.yml because install-time checks run before `semver` is installed.
// https://yarnpkg.com/features/constraints
const semver = require('semver');

module.exports = {
  async constraints({ Yarn }) {
    // @vue/compat runs the code that vue/compiler-sfc compiles. Its peer range pins `vue` exactly, and Yarn only warns.
    const vue = Yarn.dependency({ ident: 'vue' });
    const compat = Yarn.dependency({ ident: '@vue/compat' });
    if (compat.range !== vue.range) {
      compat.error(
        `@vue/compat@${compat.range} must match vue@${vue.range}. Update them together.`,
      );
    }

    // @gitlab/duo-ui uses the @gitlab/ui installed for the app, so it must satisfy its peer range.
    for (const duoUi of Yarn.dependencies({ ident: '@gitlab/duo-ui' })) {
      const requiredUiVersion = duoUi.resolution?.peerDependencies.get('@gitlab/ui');
      const installedUiVersion = duoUi.resolution?.dependencies.get('@gitlab/ui')?.version;

      if (!requiredUiVersion) {
        duoUi.error('@gitlab/duo-ui does not specify a @gitlab/ui peer dependency');
      } else if (!installedUiVersion) {
        duoUi.error('@gitlab/ui is not installed');
      } else if (!semver.satisfies(installedUiVersion, requiredUiVersion)) {
        duoUi.error(
          `@gitlab/duo-ui requires @gitlab/ui@${requiredUiVersion} but ${installedUiVersion} is installed`,
        );
      }
    }
  },
};
