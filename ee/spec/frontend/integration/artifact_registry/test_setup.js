import setWindowLocation from 'helpers/set_window_location_helper';
import { initArtifactRegistryRepositories } from 'ee/packages_and_registries/artifact_registry/repositories';
import { registerBootstrappedApp } from 'ee_jest/integration/helpers/test_helpers';
import { resetArtifactRegistryState } from './handlers';

export const ARTIFACT_ID = '01937b2e-0000-7000-8000-000000000001';
const BASE_PATH = '/o/default/-/artifact_central/resolved-handle/repositories';

export const mountArtifactRegistryApp = (route) => {
  resetArtifactRegistryState();
  setWindowLocation(`${BASE_PATH}${route}`);
  window.gon.subscriptions_url = 'https://customers.example.test';

  const el = document.createElement('div');
  el.id = 'js-artifact-registry-repositories';
  el.dataset.appData = JSON.stringify({
    organization_gid: 'gid://gitlab/Organizations::Organization/1',
    slug: 'resolved-handle',
    base_path: BASE_PATH,
    client_base_url: 'https://artifact-registry.example.test',
    organization_access_path: '/o/default/-/settings/artifact_central',
    support_url: 'https://support.example.test',
  });
  document.body.appendChild(el);

  return registerBootstrappedApp(initArtifactRegistryRepositories());
};
