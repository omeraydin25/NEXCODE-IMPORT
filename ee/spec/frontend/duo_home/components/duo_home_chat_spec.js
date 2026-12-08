import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import DuoHomeChat from 'ee/duo_home/components/duo_home_chat.vue';
import { resetCachedChatPanelConfigForTesting } from 'ee/ai/utils/chat_panel_config';
import createStore from 'ee/ai/tanuki_bot/store';

jest.mock('ee/ai/tanuki_bot/store', () => ({
  __esModule: true,
  default: jest.fn(),
}));

jest.mock('ee/duo_home/components/duo_home_chat_surface.vue', () => ({
  name: 'DuoHomeChatSurface',
  render(h) {
    return h('div', { attrs: { 'data-testid': 'duo-home-chat-surface-stub' } });
  },
}));

const actualCreateStore = jest.requireActual('ee/ai/tanuki_bot/store').default;

describe('DuoHomeChat', () => {
  let wrapper;
  let store;
  let panelElement;

  const createPanelElement = (dataset = {}) => {
    panelElement = document.createElement('div');
    panelElement.id = 'duo-chat-panel';
    Object.assign(panelElement.dataset, {
      userId: 'gid://gitlab/User/1',
      namespaceId: 'gid://gitlab/Group/456',
      rootNamespaceId: 'gid://gitlab/Group/456',
      userModelSelectionEnabled: 'false',
      agenticAvailable: 'true',
      classicAvailable: 'false',
      chatTitle: 'GitLab Duo Chat',
      chatDisabledReason: '',
      defaultNamespaceSelected: 'true',
      ...dataset,
    });
    document.body.appendChild(panelElement);
  };

  const createComponent = () => {
    // Full mount: under Vue 3, shallow stubs would replace the mocked surface.
    wrapper = mountExtended(DuoHomeChat);
  };

  const findSurfaceStub = () => wrapper.findByTestId('duo-home-chat-surface-stub');

  beforeEach(() => {
    resetCachedChatPanelConfigForTesting();
    store = actualCreateStore();
    createStore.mockReturnValue(store);
  });

  afterEach(() => {
    resetCachedChatPanelConfigForTesting();
    panelElement?.remove();
    panelElement = null;
  });

  describe('when no #duo-chat-panel element is on the page', () => {
    it('emits chat-unavailable and mounts nothing', () => {
      createComponent();

      expect(wrapper.emitted('chat-unavailable')).toHaveLength(1);
      expect(createStore).not.toHaveBeenCalled();
      expect(findSurfaceStub().exists()).toBe(false);
    });
  });

  describe.each`
    description                          | dataset
    ${'the panel is in a blocked state'} | ${{ accessDenied: 'true' }}
    ${'chat is disabled'}                | ${{ chatDisabledReason: 'not_available' }}
    ${'agentic chat is not available'}   | ${{ agenticAvailable: 'false', classicAvailable: 'false' }}
    ${'the user is classic-only'}        | ${{ agenticAvailable: 'false', classicAvailable: 'true' }}
  `('when $description', ({ dataset }) => {
    it('emits chat-unavailable and mounts nothing', () => {
      createPanelElement(dataset);
      createComponent();

      expect(wrapper.emitted('chat-unavailable')).toHaveLength(1);
      expect(findSurfaceStub().exists()).toBe(false);
    });
  });

  describe('when chat is usable', () => {
    beforeEach(() => {
      createPanelElement();
      createComponent();
    });

    it('mounts the chat surface as a child app', () => {
      expect(wrapper.emitted('chat-unavailable')).toBeUndefined();
      expect(findSurfaceStub().exists()).toBe(true);
    });

    it('emits chat-started when the user sends a chat message', () => {
      store.dispatch('addDuoChatMessage', { content: 'How do I fork?', role: 'user' });

      expect(wrapper.emitted('chat-started')).toHaveLength(1);
    });

    it('emits chat-started for user messages without an explicit role', () => {
      store.dispatch('addDuoChatMessage', { content: 'How do I fork?', requestId: '1' });

      expect(wrapper.emitted('chat-started')).toHaveLength(1);
    });

    it.each`
      description            | message
      ${'assistant message'} | ${{ content: 'A fork is...', role: 'assistant' }}
      ${'error notice'}      | ${{ errors: ['request failed'] }}
    `('does not emit chat-started for an $description', ({ message }) => {
      store.dispatch('addDuoChatMessage', message);

      expect(wrapper.emitted('chat-started')).toBeUndefined();
    });

    it('does not emit chat-started for restored threads', () => {
      store.dispatch('setMessages', [
        { content: 'old question', role: 'user' },
        { content: 'old answer', role: 'assistant' },
      ]);

      expect(wrapper.emitted('chat-started')).toBeUndefined();
    });

    it('emits chat-cleared once New chat empties the thread', async () => {
      store.dispatch('addDuoChatMessage', { content: 'How do I fork?', role: 'user' });
      store.dispatch('setMessages', []);
      await waitForPromises();

      expect(wrapper.emitted('chat-cleared')).toHaveLength(1);
    });

    it('does not emit chat-cleared when a thread is replaced by another', async () => {
      store.dispatch('setMessages', [{ content: 'old question', role: 'user' }]);
      await waitForPromises();

      expect(wrapper.emitted('chat-cleared')).toBeUndefined();
    });

    it('tears the chat app and store subscription down on destroy', () => {
      expect(findSurfaceStub().exists()).toBe(true);

      wrapper.destroy();
      store.dispatch('addDuoChatMessage', { content: 'late message', role: 'user' });
      store.dispatch('setMessages', []);

      expect(wrapper.emitted('chat-started')).toBeUndefined();
      expect(wrapper.emitted('chat-cleared')).toBeUndefined();
    });
  });
});
