import { CHAT_MESSAGE_TYPES } from 'ee/ai/constants';
import { todoWritePlugin } from 'ee/ai/duo_agentic_chat/plugins/todo_write';
import { markFinishedTodos } from 'ee/ai/duo_agentic_chat/plugins/todo_write/transformers/mark_finished_todos';
import MessageTodoChecklist from 'ee/ai/duo_agents_platform/components/common/message_todo_checklist.vue';
import { DuoChatPluginRegistry } from 'ee/ai/duo_agentic_chat/services/plugin_registry';

describe('todoWritePlugin', () => {
  const [{ matchMessage }] = todoWritePlugin.messageWidgets;

  // Guards the shipped plugin against its own contract: the registry drops anything
  // malformed, so a broken descriptor would otherwise only show up as a missing widget.
  it('satisfies the plugin contract', () => {
    const registry = new DuoChatPluginRegistry();

    registry.registerPlugin(todoWritePlugin);

    expect(registry.plugins).toEqual([todoWritePlugin]);
  });

  it('is named after its plugin directory', () => {
    expect(todoWritePlugin.name).toBe('todo_write');
  });

  it('renders todo_write messages with MessageTodoChecklist', () => {
    expect(todoWritePlugin.messageWidgets).toEqual([
      { matchMessage: expect.any(Function), component: MessageTodoChecklist, groupable: false },
    ]);
  });

  it('registers the markFinishedTodos message transformer', () => {
    expect(todoWritePlugin.messageTransformers).toEqual([{ transformMessages: markFinishedTodos }]);
  });

  describe('matchMessage', () => {
    it('returns true when tool_info is an object with name todo_write', () => {
      expect(
        matchMessage({
          message_type: CHAT_MESSAGE_TYPES.tool,
          tool_info: { name: 'todo_write', args: { todos: [] } },
        }),
      ).toBe(true);
    });

    it('returns true when tool_info is a JSON string with name todo_write', () => {
      expect(
        matchMessage({
          message_type: CHAT_MESSAGE_TYPES.tool,
          tool_info: JSON.stringify({ name: 'todo_write' }),
        }),
      ).toBe(true);
    });

    it('returns false when message_type is not tool', () => {
      expect(
        matchMessage({
          message_type: CHAT_MESSAGE_TYPES.request,
          tool_info: { name: 'todo_write', args: { todos: [] } },
        }),
      ).toBe(false);
    });

    it('returns false when tool_info name is not todo_write', () => {
      expect(
        matchMessage({
          message_type: CHAT_MESSAGE_TYPES.tool,
          tool_info: { name: 'read_file' },
        }),
      ).toBe(false);
    });

    it('returns false when tool_info is invalid JSON', () => {
      expect(
        matchMessage({
          message_type: CHAT_MESSAGE_TYPES.tool,
          tool_info: 'not json',
        }),
      ).toBe(false);
    });

    it('returns false when tool_info or message is absent', () => {
      expect(matchMessage({ message_type: CHAT_MESSAGE_TYPES.tool })).toBe(false);
      expect(matchMessage({ message_type: CHAT_MESSAGE_TYPES.tool, tool_info: null })).toBe(false);
      expect(matchMessage(undefined)).toBe(false);
    });
  });
});
