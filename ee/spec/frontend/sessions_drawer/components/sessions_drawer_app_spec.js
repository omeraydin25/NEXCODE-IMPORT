import Vue, { nextTick } from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import { globalAccessorPlugin } from '~/pinia/plugins';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { stubComponent } from 'helpers/stub_component';
import SessionsDrawerApp from 'ee/sessions_drawer/components/sessions_drawer_app.vue';
import { createRouter } from 'ee/sessions_drawer/router';
import { useSessionsDrawer } from 'ee/sessions_drawer/stores/drawer';
import ExtendedDrawer from '~/vue_shared/components/extended_drawer.vue';
import AgentSessionInbox from 'ee/ai/duo_agents_platform/panel/agent_session_inbox.vue';
import DuoAgentsPlatformShow from 'ee/ai/duo_agents_platform/pages/show/duo_agents_platform_show.vue';
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  AGENTS_PLATFORM_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';

jest.mock('ee/ai/utils/chat_panel_config');

Vue.use(PiniaVuePlugin);

describe('SessionsDrawerApp', () => {
  let wrapper;
  let router;

  const createWrapper = () => {
    router = createRouter();
    wrapper = shallowMountExtended(SessionsDrawerApp, {
      global: {
        plugins: [createTestingPinia({ stubActions: false, plugins: [globalAccessorPlugin] })],
      },
      router,
      stubs: {
        ExtendedDrawer: stubComponent(ExtendedDrawer, {
          template: '<div><slot></slot><slot name="secondary"></slot></div>',
        }),
        AgentSessionInbox: stubComponent(AgentSessionInbox, {
          inject: { currentProjectId: { default: 'not provided' } },
          template: '<div :data-current-project-id="currentProjectId"></div>',
        }),
        DuoAgentsPlatformShow: stubComponent(DuoAgentsPlatformShow),
      },
    });
  };

  const findDrawer = () => wrapper.findComponent(ExtendedDrawer);
  const findInbox = () => wrapper.findComponent(AgentSessionInbox);
  const findSession = () => wrapper.findComponent(DuoAgentsPlatformShow);
  const selectSession = async (id) => {
    await router.push({ name: AGENTS_PLATFORM_SHOW_ROUTE, params: { id } });
    await nextTick();
  };

  beforeEach(() => {
    getChatPanelConfig.mockReturnValue({ defaultProps: { projectId: '7' } });
    createWrapper();
  });

  it('opens the drawer store on mount', () => {
    expect(useSessionsDrawer().open).toBe(true);
    expect(findDrawer().props('open')).toBe(true);
  });

  it('titles the drawer Sessions and keeps it below the topbar, above the page chrome', () => {
    expect(findDrawer().props()).toMatchObject({
      title: 'Sessions',
      headerHeight: 'var(--top-bar-height, 0px)',
      zIndex: 700,
      headerSticky: true,
    });
  });

  it('renders the Duo panel session inbox as the primary content', () => {
    expect(findInbox().exists()).toBe(true);
  });

  it("provides the page's project to the inbox, so its Project filter lists it first", () => {
    expect(findInbox().attributes('data-current-project-id')).toBe('7');
  });

  describe('when no session is selected', () => {
    let pushSpy;

    beforeEach(() => {
      pushSpy = jest.spyOn(router, 'push');
    });

    it('renders no session and hides the secondary area', () => {
      expect(findSession().exists()).toBe(false);
      expect(findDrawer().props('secondaryVisible')).toBe(false);
    });

    it('closes without touching the route', async () => {
      findDrawer().vm.$emit('close');
      await nextTick();

      expect(useSessionsDrawer().open).toBe(false);
      expect(pushSpy).not.toHaveBeenCalled();
    });
  });

  describe('when the inbox navigates to a session', () => {
    beforeEach(() => selectSession('33'));

    it('expands the drawer and shows the session in the secondary area', () => {
      expect(useSessionsDrawer().expanded).toBe(true);
      expect(findDrawer().props('expanded')).toBe(true);
      expect(findDrawer().props('secondaryVisible')).toBe(true);
      expect(findSession().exists()).toBe(true);
    });

    it('re-creates the session view for another session', async () => {
      const first = findSession().vm;

      await selectSession('34');

      expect(findSession().vm).not.toBe(first);
    });

    it('collapses and expands through the store', async () => {
      findDrawer().vm.$emit('collapse');
      await nextTick();

      expect(useSessionsDrawer().expanded).toBe(false);

      findDrawer().vm.$emit('expand');
      await nextTick();

      expect(useSessionsDrawer().expanded).toBe(true);
    });

    it('drops the selection on collapse, so the same row expands the drawer again', async () => {
      findDrawer().vm.$emit('collapse');
      await waitForPromises();

      expect(router.currentRoute.name).toBe(AGENTS_PLATFORM_INDEX_ROUTE);
      expect(findSession().exists()).toBe(false);

      await selectSession('33');

      expect(useSessionsDrawer().expanded).toBe(true);
      expect(findSession().exists()).toBe(true);
    });

    it('closes the drawer and drops the selection on close', async () => {
      findDrawer().vm.$emit('close');
      await waitForPromises();

      const store = useSessionsDrawer();
      expect(store.open).toBe(false);
      expect(store.expanded).toBe(false);
      expect(router.currentRoute.name).toBe(AGENTS_PLATFORM_INDEX_ROUTE);
      expect(findSession().exists()).toBe(false);
    });
  });
});
