import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { createMockClient } from 'helpers/mock_apollo_helper';
import { initVueApp, unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import {
  initGitlabIntelligence,
  mountGitlabIntelligence,
  unmountGitlabIntelligence,
} from 'ee/explore/gitlab_intelligence';
import GitlabIntelligenceApp from 'ee/explore/gitlab_intelligence/components/app.vue';
import { NEW_DASHBOARD_ROUTE_NAME } from 'ee/explore/gitlab_intelligence/constants';
import { initHostIntegration } from 'ee/explore/gitlab_intelligence/host';

jest.mock('~/lib/utils/vue3compat/init_vue_app', () => ({
  initVueApp: jest.fn(() => ({ mockApp: true })),
  unmountVueApp: jest.fn(),
}));
jest.mock('ee/explore/gitlab_intelligence/host', () => {
  const actual = jest.requireActual('ee/explore/gitlab_intelligence/host');

  return {
    ...actual,
    initHostIntegration: jest.fn((basePath) => ({
      ...actual.initHostIntegration(basePath),
      destroy: jest.fn(),
    })),
  };
});

describe('GitLab Intelligence index', () => {
  const MOUNT_HTML =
    '<div id="js-explore-gitlab-intelligence" data-base-path="/explore/gitlab-intelligence"></div>';

  const findMountElement = () => document.getElementById('js-explore-gitlab-intelligence');
  const hostIntegration = (call = 0) => initHostIntegration.mock.results[call].value;

  afterEach(() => {
    resetHTMLFixture();
  });

  describe('initGitlabIntelligence', () => {
    it('does not mount without its element', () => {
      expect(initGitlabIntelligence()).toBe(false);
      expect(initVueApp).not.toHaveBeenCalled();
    });

    it('mounts the app inside its element', () => {
      setHTMLFixture(MOUNT_HTML);

      expect(initGitlabIntelligence()).toEqual({ mockApp: true });
      expect(initVueApp.mock.calls[0][0].el.parentElement).toBe(findMountElement());
    });

    it('passes on the Apollo client it is given', () => {
      setHTMLFixture(MOUNT_HTML);
      const apolloClient = createMockClient();

      initGitlabIntelligence({ apolloClient });

      expect(initVueApp.mock.calls[0][0].apolloProvider.defaultClient).toBe(apolloClient);
    });
  });

  describe('mountGitlabIntelligence', () => {
    let el;

    beforeEach(() => {
      setHTMLFixture(MOUNT_HTML);
      el = findMountElement();
    });

    it('mounts the app with Apollo and a router based at the page path', () => {
      expect(mountGitlabIntelligence(el)).toEqual({ mockApp: true });

      const { component, router, apolloProvider } = initVueApp.mock.calls[0][0];

      expect(component).toBe(GitlabIntelligenceApp);
      expect(apolloProvider.defaultClient).toBeDefined();
      expect(router).toBe(hostIntegration().router);
      expect(router.resolve({ name: NEW_DASHBOARD_ROUTE_NAME }).href).toBe(
        '/explore/gitlab-intelligence/dashboards/new',
      );
    });

    it('builds its own Apollo client once, for every mount without one', () => {
      mountGitlabIntelligence(el);
      unmountGitlabIntelligence(el);
      mountGitlabIntelligence(el);

      const [first, second] = initVueApp.mock.calls.map(
        ([{ apolloProvider }]) => apolloProvider.defaultClient,
      );

      expect(second).toBe(first);
    });

    it('takes down the app already on the element first', () => {
      mountGitlabIntelligence(el);
      mountGitlabIntelligence(el);

      expect(unmountVueApp).toHaveBeenCalledTimes(1);
      expect(hostIntegration(0).destroy).toHaveBeenCalledTimes(1);
      expect(hostIntegration(1).destroy).not.toHaveBeenCalled();
    });
  });

  describe('unmountGitlabIntelligence', () => {
    let el;

    beforeEach(() => {
      setHTMLFixture(MOUNT_HTML);
      el = findMountElement();
    });

    it('unmounts the app and takes down the host integration', () => {
      mountGitlabIntelligence(el);

      unmountGitlabIntelligence(el);

      expect(unmountVueApp).toHaveBeenCalledWith({ mockApp: true });
      expect(hostIntegration().destroy).toHaveBeenCalledTimes(1);
    });

    it('takes the app down only once', () => {
      mountGitlabIntelligence(el);

      unmountGitlabIntelligence(el);
      unmountGitlabIntelligence(el);

      expect(unmountVueApp).toHaveBeenCalledTimes(1);
    });

    it('does nothing for an element without the app', () => {
      unmountGitlabIntelligence(el);

      expect(unmountVueApp).not.toHaveBeenCalled();
    });
  });
});
