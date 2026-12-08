import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import RouterViewWithSlot from '~/vue_shared/spa/components/router_view_with_slot';
import waitForPromises from 'helpers/wait_for_promises';
import DuoHomeChatSurface from 'ee/duo_home/components/duo_home_chat_surface.vue';
import { createDuoHomeChatRouter } from 'ee/duo_home/chat_router';
import { duoChatGlobalState, CHAT_MODES } from 'ee/ai/state';
import { AGENTIC_CHAT_NEW_ROUTE } from 'ee/ai/duo_agents_platform/router/constants';
import { setAgenticMode } from 'ee/ai/utils';

jest.mock('ee/ai/utils', () => ({
  ...jest.requireActual('ee/ai/utils'),
  setAgenticMode: jest.fn(),
}));

describe('DuoHomeChatSurface', () => {
  let router;
  let wrapper;

  const RoutedComponent = { name: 'RoutedComponent', template: '<div />' };

  const createComponent = ({ stubs = {} } = {}) => {
    const chatConfiguration = {
      agenticTitle: 'GitLab Duo Agentic Chat',
      defaultProps: { isAgenticAvailable: true },
    };
    router = createDuoHomeChatRouter(chatConfiguration);
    wrapper = shallowMountExtended(DuoHomeChatSurface, {
      router,
      stubs,
    });
  };

  afterEach(() => {
    duoChatGlobalState.chatMode = CHAT_MODES.CLASSIC;
  });

  it('starts a fresh agentic session on mount', async () => {
    createComponent();
    await waitForPromises();

    expect(router.currentRoute.name).toBe(AGENTIC_CHAT_NEW_ROUTE);
  });

  it('stays agentic whatever the stored panel chat mode says', async () => {
    duoChatGlobalState.chatMode = CHAT_MODES.CLASSIC;
    createComponent();
    await waitForPromises();

    expect(router.currentRoute.name).toBe(AGENTIC_CHAT_NEW_ROUTE);
  });

  it('ignores panel chat mode flips after mount: the embed is pinned agentic', async () => {
    duoChatGlobalState.chatMode = CHAT_MODES.AGENTIC;
    createComponent();
    await waitForPromises();

    duoChatGlobalState.chatMode = CHAT_MODES.CLASSIC;
    await nextTick();
    await waitForPromises();

    expect(router.currentRoute.name).toBe(AGENTIC_CHAT_NEW_ROUTE);
  });

  it('saves the chat mode the chat asks for', async () => {
    createComponent({
      stubs: {
        RouterViewWithSlot: stubComponent(RouterViewWithSlot, {
          data: () => ({ RoutedComponent }),
          template: '<div><slot :Component="RoutedComponent" /></div>',
        }),
      },
    });
    await waitForPromises();

    wrapper.findComponent(RoutedComponent).vm.$emit('change-agentic-mode', false);

    expect(setAgenticMode).toHaveBeenCalledWith({ agenticMode: false, saveCookie: true });
  });
});
