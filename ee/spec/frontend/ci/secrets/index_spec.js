import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { injectVueAppBreadcrumbs } from '~/lib/utils/breadcrumbs';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import setWindowLocation from 'helpers/set_window_location_helper';
import { TEST_HOST } from 'helpers/test_constants';
import { initGroupSecretsApp, initProjectSecretsApp } from 'ee/ci/secrets/index';
import SecretsBreadcrumbs from 'ee/ci/secrets/components/secrets_breadcrumbs.vue';

jest.mock('~/lib/utils/breadcrumbs');
jest.mock('~/lib/utils/vue3compat/init_vue_app');
jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn().mockName('visitUrlMock'),
}));

Vue.use(VueApollo);

const findProvide = () => initVueApp.mock.calls[0][0].provide;

describe('initProjectSecretsApp', () => {
  let appRoot;

  const createAppRoot = (dataset = {}) => {
    appRoot = document.createElement('div');
    appRoot.setAttribute('id', 'js-project-secrets-manager');
    appRoot.dataset.projectPath = '/path/to/project';
    appRoot.dataset.projectSecretsSettingsPath = '/path/to/project/-/settings/ci_cd';
    appRoot.dataset.projectId = 7;
    appRoot.dataset.basePath = '/-/secrets';
    appRoot.dataset.secretsManagerActive = 'false';
    appRoot.dataset.enrollmentSettingsPath = '/group/-/edit';
    appRoot.dataset.managePermissionsPath = '/path/to/project/edit#js-shared-permissions';
    Object.assign(appRoot.dataset, dataset);
    document.body.appendChild(appRoot);
  };

  afterEach(() => {
    appRoot.remove();
    appRoot = null;
  });

  describe('on /-/secrets', () => {
    beforeEach(() => {
      setWindowLocation(`${TEST_HOST}/path/to/project/-/secrets`);
      createAppRoot();
      initProjectSecretsApp();
    });

    it('injects breadcrumbs', () => {
      expect(injectVueAppBreadcrumbs).toHaveBeenCalledWith(expect.any(Object), SecretsBreadcrumbs);
    });

    it('provides the manage permissions path', () => {
      expect(findProvide()).toMatchObject({
        managePermissionsPath: '/path/to/project/edit#js-shared-permissions',
      });
    });
  });

  describe.each`
    showSettingsEntryPoint | expected
    ${'true'}              | ${true}
    ${'false'}             | ${false}
    ${undefined}           | ${false}
  `(
    'when showSettingsEntryPoint dataset is $showSettingsEntryPoint',
    ({ showSettingsEntryPoint, expected }) => {
      beforeEach(() => {
        setWindowLocation(`${TEST_HOST}/path/to/project/-/secrets`);
        createAppRoot(showSettingsEntryPoint === undefined ? {} : { showSettingsEntryPoint });
        initProjectSecretsApp();
      });

      it(`provides showSettingsEntryPoint as ${expected}`, () => {
        expect(findProvide().showSettingsEntryPoint).toBe(expected);
      });
    },
  );
});

describe('initGroupSecretsApp', () => {
  let appRoot;

  beforeEach(() => {
    setWindowLocation(`${TEST_HOST}/groups/my-group/-/secrets`);
    appRoot = document.createElement('div');
    appRoot.setAttribute('id', 'js-group-secrets-manager');
    appRoot.dataset.groupPath = 'my-group';
    appRoot.dataset.basePath = '/groups/my-group/-/secrets';
    appRoot.dataset.managePermissionsPath =
      '/groups/my-group/-/settings/secure#js-secrets-manager-settings';
    appRoot.dataset.showSettingsEntryPoint = 'true';
    document.body.appendChild(appRoot);
    initGroupSecretsApp();
  });

  afterEach(() => {
    appRoot.remove();
    appRoot = null;
  });

  it('provides the settings entry point data', () => {
    expect(findProvide()).toMatchObject({
      fullPath: 'my-group',
      managePermissionsPath: '/groups/my-group/-/settings/secure#js-secrets-manager-settings',
      showSettingsEntryPoint: true,
    });
  });
});
