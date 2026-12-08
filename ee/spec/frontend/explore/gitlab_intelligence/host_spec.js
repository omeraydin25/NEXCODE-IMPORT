import { createRouter, initHostIntegration } from 'ee/explore/gitlab_intelligence/host';
import {
  EDIT_DASHBOARD_ROUTE_NAME,
  HOME_ROUTE_NAME,
  NEW_DASHBOARD_ROUTE_NAME,
} from 'ee/explore/gitlab_intelligence/constants';

describe('GitLab Intelligence host integration', () => {
  const BASE = '/explore/gitlab-intelligence';
  let router;

  beforeEach(() => {
    router = createRouter(BASE);
  });

  it('opens the home page at the root', async () => {
    await router.push('/').catch(() => {});

    expect(router.currentRoute.name).toBe(HOME_ROUTE_NAME);
  });

  it('opens the new dashboard page', async () => {
    await router.push('/dashboards/new');

    expect(router.currentRoute.name).toBe(NEW_DASHBOARD_ROUTE_NAME);
  });

  it('opens the edit dashboard page with the dashboard id', async () => {
    await router.push('/dashboards/7/edit');

    expect(router.currentRoute.name).toBe(EDIT_DASHBOARD_ROUTE_NAME);
    expect(router.currentRoute.params).toEqual({ id: '7' });
  });

  it('redirects unknown paths to the home page', async () => {
    await router.push('/unknown');

    expect(router.currentRoute.name).toBe(HOME_ROUTE_NAME);
    expect(router.currentRoute.path).toBe('/');
  });

  // GlTabs writes a tab to the URL this way, and so can any code that calls `pushState` itself.
  describe('when a page adds history entries with an empty state', () => {
    const currentUrl = () => window.location.pathname + window.location.search;
    const goBack = () =>
      new Promise((resolve) => {
        window.addEventListener('popstate', () => setTimeout(resolve, 0), { once: true });
        window.history.back();
      });

    beforeEach(async () => {
      // jsdom goes back in the history on a real timer.
      jest.useRealTimers();

      await router.push('/dashboards/new');
      window.history.pushState({}, '', `${BASE}/dashboards/new?view=1`);
      window.history.pushState({}, '', `${BASE}/dashboards/new?view=2`);
      await goBack();
    });

    it('puts the path of the entry back in its state', () => {
      expect(currentUrl()).toBe(`${BASE}/dashboards/new?view=1`);
      expect(window.history.state).toEqual({ current: '/dashboards/new?view=1' });
    });

    it('returns to that entry from the next page', async () => {
      await router.push('/dashboards/7/edit');
      await goBack();

      expect(currentUrl()).toBe(`${BASE}/dashboards/new?view=1`);
    });
  });

  describe('initHostIntegration', () => {
    it('bases the router at the page path', () => {
      const host = initHostIntegration(BASE);

      expect(host.router.resolve({ name: NEW_DASHBOARD_ROUTE_NAME }).href).toBe(
        `${BASE}/dashboards/new`,
      );
    });

    it('stops listening to the browser history', () => {
      const host = initHostIntegration(BASE);
      jest.spyOn(window, 'removeEventListener');

      host.destroy();

      expect(window.removeEventListener).toHaveBeenCalledWith('popstate', expect.any(Function));
    });
  });
});
