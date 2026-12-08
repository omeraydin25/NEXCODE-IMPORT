import { CHAT_MESSAGE_TYPES } from 'ee/ai/constants';
import { parseToolInfo } from 'ee/ai/duo_agents_platform/icon_utils';

export const isTodoWriteMessage = (message) =>
  message?.message_type === CHAT_MESSAGE_TYPES.tool &&
  parseToolInfo(message?.tool_info)?.name === 'todo_write';

/**
 * Marks superseded todo_write messages with `todoFinished: true` so only the latest
 * plan can display an active spinner.
 *
 * @param {Object[]} messages
 * @returns {Object[]}
 */
export const markFinishedTodos = (messages) => {
  const lastTodoIndex = messages.findLastIndex((message) => isTodoWriteMessage(message));
  if (lastTodoIndex === -1) return messages;

  return messages.map((message, index) =>
    isTodoWriteMessage(message) && index !== lastTodoIndex
      ? { ...message, todoFinished: true }
      : message,
  );
};
