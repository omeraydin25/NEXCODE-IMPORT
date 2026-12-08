import {
  createDuoChatChannel,
  createDuoChatCommand,
  createDuoChatEvent,
  DUO_CHAT_COMMAND_INPUT_FOCUS,
  DUO_CHAT_COMMAND_PROMPT_SEND,
  DUO_CHAT_EVENT_SESSION_SHOW,
  DUO_CHAT_EVENT_TOOL_COMPLETED,
  DUO_CHAT_EVENT_TOOL_FAILED,
  DUO_CHAT_EVENT_TOOL_REQUESTED,
} from '@gitlab-mfe/context';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import DuoAgenticChatRouterBridge from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_router_bridge.vue';
import DuoAgenticChatStateManager from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager.vue';
import {
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';
import { CHAT_MODES, duoChatGlobalState } from 'ee/ai/state';

describe('DuoAgenticChatRouterBridge', () => {
  let wrapper;
  let mockRoute;
  let mockRouter;
  let duoChatChannel;
  let dispatch;

  const promptCommand = createDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'Hello' });
  const focusCommand = createDuoChatCommand(DUO_CHAT_COMMAND_INPUT_FOCUS);

  const findChat = () => wrapper.findComponent(DuoAgenticChatStateManager);

  const createComponent = ({
    routeName = AGENTIC_CHAT_SHOW_ROUTE,
    props = {},
    slots = {},
    provide = { duoChatChannel },
  } = {}) => {
    mockRoute = { name: routeName };
    mockRouter = { push: jest.fn().mockResolvedValue() };

    wrapper = shallowMountExtended(DuoAgenticChatRouterBridge, {
      propsData: { userId: 'gid://gitlab/User/1', ...props },
      slots,
      provide,
      mocks: { $route: mockRoute, $router: mockRouter },
      stubs: {
        DuoAgenticChatStateManager: stubComponent(DuoAgenticChatStateManager, {
          template: '<div><slot name="header"></slot></div>',
          methods: { dispatch },
        }),
      },
    });
  };

  beforeEach(() => {
    duoChatChannel = createDuoChatChannel({ onError: jest.fn() });
    dispatch = jest.fn();
  });

  it('passes its props through to the chat', () => {
    createComponent({ props: { projectId: '7', forceAgenticModeForCoreDuoUsers: false } });

    expect(findChat().props()).toMatchObject({
      userId: 'gid://gitlab/User/1',
      projectId: '7',
      forceAgenticModeForCoreDuoUsers: false,
    });
  });

  it.each`
    routeName                  | isNewChat
    ${AGENTIC_CHAT_NEW_ROUTE}  | ${true}
    ${AGENTIC_CHAT_SHOW_ROUTE} | ${false}
  `('sets isNewChat to $isNewChat on $routeName', ({ routeName, isNewChat }) => {
    createComponent({ routeName });

    expect(findChat().props('isNewChat')).toBe(isNewChat);
  });

  it.each(['change-title', 'change-subtitle', 'session-id-changed'])(
    're-emits %s from the chat',
    (event) => {
      createComponent();

      findChat().vm.$emit(event, 'value');

      expect(wrapper.emitted(event)).toEqual([['value']]);
    },
  );

  it('forwards the header slot', () => {
    createComponent({ slots: { header: '<span data-testid="header">Header</span>' } });

    expect(wrapper.findByTestId('header').exists()).toBe(true);
  });

  describe('when the chat emits show-chat', () => {
    it('pushes the chat route from the new-chat route', () => {
      createComponent({ routeName: AGENTIC_CHAT_NEW_ROUTE });

      findChat().vm.$emit('show-chat');

      expect(mockRouter.push).toHaveBeenCalledWith({ name: AGENTIC_CHAT_SHOW_ROUTE });
    });

    it('does not navigate when the chat route is already shown', () => {
      createComponent({ routeName: AGENTIC_CHAT_SHOW_ROUTE });

      findChat().vm.$emit('show-chat');

      expect(mockRouter.push).not.toHaveBeenCalled();
    });
  });

  it('pushes the history route when the chat emits show-history', () => {
    createComponent();

    findChat().vm.$emit('show-history');

    expect(mockRouter.push).toHaveBeenCalledWith({ name: AGENTIC_CHAT_HISTORY_ROUTE });
  });

  describe('chat mode', () => {
    afterEach(() => {
      duoChatGlobalState.chatMode = CHAT_MODES.CLASSIC;
    });

    it.each`
      chatMode              | isAgenticMode
      ${CHAT_MODES.AGENTIC} | ${true}
      ${CHAT_MODES.CLASSIC} | ${false}
    `('sets isAgenticMode to $isAgenticMode in $chatMode mode', ({ chatMode, isAgenticMode }) => {
      duoChatGlobalState.chatMode = chatMode;
      createComponent();

      expect(findChat().props('isAgenticMode')).toBe(isAgenticMode);
    });

    it('re-emits the chat mode the chat asks for', () => {
      createComponent();

      findChat().vm.$emit('change-agentic-mode', false);

      expect(wrapper.emitted('change-agentic-mode')).toEqual([[false]]);
    });
  });

  describe('commands', () => {
    it('forwards the commands sent before it mounted to the chat, in order', () => {
      duoChatChannel.dispatch(promptCommand);
      duoChatChannel.dispatch(focusCommand);

      createComponent();

      expect(dispatch.mock.calls).toEqual([[promptCommand], [focusCommand]]);
    });

    it('forwards commands sent while mounted', () => {
      createComponent();

      duoChatChannel.dispatch(promptCommand);

      expect(dispatch).toHaveBeenCalledWith(promptCommand);
    });

    it('leaves commands on the channel for the next chat once destroyed', () => {
      createComponent();
      wrapper.destroy();

      duoChatChannel.dispatch(promptCommand);

      expect(dispatch).not.toHaveBeenCalled();

      createComponent();

      expect(dispatch).toHaveBeenCalledWith(promptCommand);
    });

    it('mounts without a channel', () => {
      createComponent({ provide: {} });

      expect(findChat().exists()).toBe(true);
    });
  });

  describe('events', () => {
    const toolPayload = { messageId: 'msg-1', name: 'update_form' };

    it.each`
      chatEvent           | payload                                 | type                             | eventPayload
      ${'tool-requested'} | ${toolPayload}                          | ${DUO_CHAT_EVENT_TOOL_REQUESTED} | ${toolPayload}
      ${'tool-completed'} | ${{ ...toolPayload, args: { a: 1 } }}   | ${DUO_CHAT_EVENT_TOOL_COMPLETED} | ${{ ...toolPayload, args: { a: 1 } }}
      ${'tool-failed'}    | ${{ ...toolPayload, content: 'Error' }} | ${DUO_CHAT_EVENT_TOOL_FAILED}    | ${{ ...toolPayload, content: 'Error' }}
      ${'show-session'}   | ${326}                                  | ${DUO_CHAT_EVENT_SESSION_SHOW}   | ${{ id: 326 }}
    `(
      'emits $type on the channel when the chat emits $chatEvent',
      ({ chatEvent, payload, type, eventPayload }) => {
        const listener = jest.fn();
        duoChatChannel.on(type, listener);
        createComponent();

        findChat().vm.$emit(chatEvent, payload);

        expect(listener).toHaveBeenCalledWith(createDuoChatEvent(type, eventPayload));
      },
    );

    it('drops events without a channel', () => {
      createComponent({ provide: {} });

      expect(() => findChat().vm.$emit('show-session', 326)).not.toThrow();
    });
  });
});
