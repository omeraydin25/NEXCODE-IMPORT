import { CHAT_MESSAGE_TYPES } from 'ee/ai/constants';
import { markFinishedTodos } from 'ee/ai/duo_agentic_chat/plugins/todo_write/transformers/mark_finished_todos';

describe('markFinishedTodos', () => {
  const todoMessage = (id) => ({
    id,
    message_type: CHAT_MESSAGE_TYPES.tool,
    tool_info: { name: 'todo_write', args: { todos: [] } },
  });

  it('returns the original array when there are no todo_write messages', () => {
    const messages = [{ id: '1', role: 'user', content: 'hi' }];

    expect(markFinishedTodos(messages)).toBe(messages);
  });

  it('leaves a single todo_write message without todoFinished', () => {
    const first = todoMessage('1');
    const messages = [first, { id: '2', role: 'assistant', content: 'working' }];

    const result = markFinishedTodos(messages);

    expect(result[0]).toBe(first);
    expect(result[0].todoFinished).toBeUndefined();
  });

  it('marks earlier todo_write messages as todoFinished without mutating inputs', () => {
    const first = todoMessage('1');
    const middle = { id: '2', tool_info: { name: 'read_file' } };
    const latest = todoMessage('3');
    const messages = [first, middle, latest];

    const result = markFinishedTodos(messages);

    expect(result).toEqual([{ ...first, todoFinished: true }, middle, latest]);
    expect(first.todoFinished).toBeUndefined();
    expect(result[2]).toBe(latest);
  });
});
