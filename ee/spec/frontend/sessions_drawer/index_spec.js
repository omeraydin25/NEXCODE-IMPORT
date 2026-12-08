import { nextTick } from 'vue';
import { pinia } from '~/pinia/instance';
import { useSessionsDrawer } from 'ee/sessions_drawer/stores/drawer';
import launchSessionsDrawer from 'ee/sessions_drawer';

jest.mock('ee/sessions_drawer/components/sessions_drawer_app.vue', () => ({
  name: 'SessionsDrawerApp',
  render(h) {
    return h('div', { attrs: { 'data-testid': 'sessions-drawer-app' } });
  },
}));

const findApps = () => document.querySelectorAll('[data-testid="sessions-drawer-app"]');

describe('launchSessionsDrawer', () => {
  it('mounts one drawer app on the body and reopens it on later calls', async () => {
    const store = useSessionsDrawer(pinia);

    launchSessionsDrawer();
    await nextTick();

    expect(findApps()).toHaveLength(1);
    expect(findApps()[0].parentElement).toBe(document.body);

    store.closeDrawer();
    launchSessionsDrawer();
    await nextTick();

    expect(findApps()).toHaveLength(1);
    expect(store.open).toBe(true);
  });
});
