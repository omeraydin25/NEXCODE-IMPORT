import { nextTick } from 'vue';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import waitForPromises from 'helpers/wait_for_promises';
import Clusters from '~/clusters/clusters_bundle';
import ClustersStore from '~/clusters/stores/clusters_store';

describe('Clusters environments tab', () => {
  let bundle;

  const environment = {
    name: 'production',
    project: { name: 'Frontend', path_with_namespace: 'group/frontend' },
    environment_path: '/group/frontend/-/environments/1',
    rollout_status: null,
  };

  const findLoadingIcon = () => document.querySelector('.gl-spinner');
  const text = () => document.body.textContent;

  beforeEach(async () => {
    setHTMLFixture('<div id="js-cluster-environments"></div>');

    bundle = Object.create(Clusters.prototype);
    bundle.store = new ClustersStore();
    bundle.initEnvironments();
    await waitForPromises();
  });

  afterEach(() => {
    bundle.environments.$destroy();
    resetHTMLFixture();
  });

  it('shows the loading icon while the store fetches environments', async () => {
    bundle.store.toggleFetchEnvironments(true);
    await nextTick();

    expect(findLoadingIcon()).not.toBeNull();
  });

  it('renders the environments the store receives', async () => {
    bundle.store.updateEnvironments([environment]);
    await nextTick();

    expect(text()).toContain('production');
    expect(text()).not.toContain('No deployments found');
  });
});
