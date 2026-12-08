import {
  createDuoChatCommand,
  DUO_CHAT_COMMAND_CONTEXT_SET,
  DUO_CHAT_COMMAND_INPUT_FOCUS,
  DUO_CHAT_COMMAND_PROMPT_SEND,
  createDuoChatEvent,
  DUO_CHAT_EVENT_SESSION_SHOW,
  DUO_CHAT_EVENT_TOOL_COMPLETED,
} from '@gitlab-mfe/context';

jest.mock('~/sentry/sentry_browser_wrapper');

const SENTRY_TAGS = { feature_category: 'chat_engine' };

const toolCompleted = createDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, {
  messageId: 'msg-1',
  name: 'set_form_permissions',
  args: { select: ['read_api'] },
});
const promptCommand = (prompt) => createDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt });
const focusCommand = createDuoChatCommand(DUO_CHAT_COMMAND_INPUT_FOCUS);
const contextCommand = (category, content) =>
  createDuoChatCommand(DUO_CHAT_COMMAND_CONTEXT_SET, { category, content });

describe('Duo Chat host facade', () => {
  // The facade keeps module state, so every test loads a fresh copy.
  let host;
  let createDuoChatChannel;
  let captureException;
  let eventHub;
  let SHOW_SESSION;
  let channel;
  let commandHandler;
  let disconnect;

  const connect = () => {
    channel = createDuoChatChannel({ onError: jest.fn() });
    commandHandler = jest.fn();
    channel.onCommand(commandHandler);
    disconnect = host.connectDuoChat(channel);
  };

  beforeEach(async () => {
    jest.resetModules();
    host = await import('ee/ai/duo_chat_host');
    ({ createDuoChatChannel } = await import('@gitlab-mfe/context'));
    ({ captureException } = await import('~/sentry/sentry_browser_wrapper'));
    ({ eventHub, SHOW_SESSION } = await import('ee/ai/events/panel'));
  });

  describe('before a chat connects', () => {
    it('buffers commands and sends them in order once a chat connects', () => {
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'first' });
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'second' });

      connect();

      expect(commandHandler.mock.calls).toEqual([
        [promptCommand('first')],
        [promptCommand('second')],
      ]);
    });

    it('sends only the latest context per category, before the buffered commands', () => {
      host.setDuoChatContext('form_context', { a: 1 });
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_INPUT_FOCUS);
      host.setDuoChatContext('form_context', { a: 2 });

      connect();

      expect(commandHandler.mock.calls).toEqual([
        [contextCommand('form_context', { a: 2 })],
        [focusCommand],
      ]);
    });

    it('keeps a context.set dispatched as a command as state, so a later value wins', () => {
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_CONTEXT_SET, {
        category: 'form_context',
        content: { a: 1 },
      });
      host.setDuoChatContext('form_context', { a: 2 });

      connect();

      expect(commandHandler.mock.calls).toEqual([[contextCommand('form_context', { a: 2 })]]);
    });

    it('does not send a category that was removed', () => {
      host.setDuoChatContext('form_context', { a: 1 });
      host.setDuoChatContext('form_context', null);

      connect();

      expect(commandHandler).not.toHaveBeenCalled();
    });

    it('rejects and reports an invalid command', () => {
      expect(host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: '' })).toBe(false);
      expect(captureException).toHaveBeenCalledWith(expect.any(Error), {
        tags: SENTRY_TAGS,
        extra: { command: promptCommand('') },
      });

      connect();

      expect(commandHandler).not.toHaveBeenCalled();
    });
  });

  describe('when a chat is connected', () => {
    beforeEach(() => {
      connect();
    });

    afterEach(() => {
      disconnect();
    });

    it('sends a valid command', () => {
      expect(host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_INPUT_FOCUS)).toBe(true);
      expect(commandHandler).toHaveBeenCalledWith(focusCommand);
    });

    it('keeps dispatch order when a handler dispatches while buffered commands are sent', () => {
      disconnect();
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'first' });
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'second' });
      commandHandler.mockImplementation((command) => {
        if (command.payload.prompt === 'first') {
          host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_PROMPT_SEND, { prompt: 'third' });
        }
      });

      disconnect = host.connectDuoChat(channel);

      expect(commandHandler.mock.calls.map(([command]) => command.payload.prompt)).toEqual([
        'first',
        'second',
        'third',
      ]);
    });

    describe('setDuoChatContext', () => {
      it('sends a context.set command', () => {
        expect(host.setDuoChatContext('form_context', { scopes: ['read_api'] })).toBe(true);
        host.setDuoChatContext('form_context', null);

        expect(commandHandler.mock.calls).toEqual([
          [contextCommand('form_context', { scopes: ['read_api'] })],
          [contextCommand('form_context', null)],
        ]);
      });

      it('normalizes content as JSON, dropping undefined values', () => {
        host.setDuoChatContext('dashboard_context', {
          panels: [{ title: 'Pipelines', description: undefined }],
          at: new Date('2026-01-01T00:00:00Z'),
        });

        expect(commandHandler).toHaveBeenCalledWith(
          contextCommand('dashboard_context', {
            panels: [{ title: 'Pipelines' }],
            at: '2026-01-01T00:00:00.000Z',
          }),
        );
      });

      it('treats undefined content as a removal', () => {
        host.setDuoChatContext('form_context', undefined);

        expect(commandHandler).toHaveBeenCalledWith(contextCommand('form_context', null));
      });

      it.each`
        description     | content
        ${'a function'} | ${() => {}}
        ${'a circular value'} | ${(() => {
          const value = {};
          value.self = value;
          return value;
        })()}
      `('rejects and reports $description', ({ content }) => {
        expect(host.setDuoChatContext('form_context', content)).toBe(false);
        expect(commandHandler).not.toHaveBeenCalled();
        expect(captureException).toHaveBeenCalled();
      });

      it('sends context dispatched as a command to a newly connected channel', () => {
        host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_CONTEXT_SET, {
          category: 'form_context',
          content: { a: 1 },
        });

        connect();

        expect(commandHandler.mock.calls).toEqual([[contextCommand('form_context', { a: 1 })]]);
      });

      it('sends the latest context to a newly connected channel', () => {
        host.setDuoChatContext('form_context', { a: 1 });

        connect();

        expect(commandHandler.mock.calls).toEqual([[contextCommand('form_context', { a: 1 })]]);
      });
    });

    describe('onDuoChatEvent', () => {
      it('calls the listener with the event payload', () => {
        const listener = jest.fn();
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, listener);

        channel.emit(toolCompleted);

        expect(listener).toHaveBeenCalledWith(toolCompleted.payload);
      });

      it('keeps listeners registered across reconnects', () => {
        const listener = jest.fn();
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, listener);
        disconnect();
        connect();

        channel.emit(toolCompleted);

        expect(listener).toHaveBeenCalledTimes(1);
      });

      it('stops calling a disposed listener', () => {
        const listener = jest.fn();
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, listener)();

        channel.emit(toolCompleted);

        expect(listener).not.toHaveBeenCalled();
      });

      it('disposes only its own registration when a listener is registered twice', () => {
        const listener = jest.fn();
        const disposeFirst = host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, listener);
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, listener);

        disposeFirst();
        channel.emit(toolCompleted);

        expect(listener).toHaveBeenCalledTimes(1);
      });

      it('does not call a listener added while the event is being delivered', () => {
        const late = jest.fn();
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, () =>
          host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, late),
        );

        channel.emit(toolCompleted);

        expect(late).not.toHaveBeenCalled();
      });

      it('reports a throwing listener and still calls the others', () => {
        const error = new Error('listener failed');
        const next = jest.fn();
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, () => {
          throw error;
        });
        host.onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, next);

        channel.emit(toolCompleted);

        expect(next).toHaveBeenCalled();
        expect(captureException).toHaveBeenCalledWith(error, { tags: SENTRY_TAGS });
      });

      it('throws for an unknown event type', () => {
        expect(() => host.onDuoChatEvent('chat.exploded', jest.fn())).toThrow(
          'Unknown Duo Chat event type: chat.exploded',
        );
      });
    });

    describe('session.show', () => {
      let showSession;

      beforeEach(() => {
        showSession = jest.fn();
        eventHub.$on(SHOW_SESSION, showSession);
      });

      afterEach(() => {
        eventHub.$off(SHOW_SESSION, showSession);
      });

      it('forwards it to the panel as SHOW_SESSION', () => {
        channel.emit(createDuoChatEvent(DUO_CHAT_EVENT_SESSION_SHOW, { id: 42 }));

        expect(showSession).toHaveBeenCalledWith({ id: 42 });
      });

      it('stops forwarding once disconnected', () => {
        disconnect();

        channel.emit(createDuoChatEvent(DUO_CHAT_EVENT_SESSION_SHOW, { id: 42 }));

        expect(showSession).not.toHaveBeenCalled();
      });
    });

    it('ignores the disconnect of a channel that has been replaced', () => {
      const disconnectFirst = disconnect;
      connect();

      disconnectFirst();
      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_INPUT_FOCUS);

      expect(commandHandler).toHaveBeenCalledWith(focusCommand);
    });

    it('buffers again after the chat disconnects', () => {
      const connectedHandler = commandHandler;
      disconnect();

      host.dispatchDuoChatCommand(DUO_CHAT_COMMAND_INPUT_FOCUS);

      expect(connectedHandler).not.toHaveBeenCalled();

      connect();

      expect(commandHandler).toHaveBeenCalledWith(focusCommand);
    });
  });
});
