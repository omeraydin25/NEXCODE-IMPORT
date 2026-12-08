import MessageTodoChecklist from 'ee/ai/duo_agents_platform/components/common/message_todo_checklist.vue';
import { isTodoWriteMessage, markFinishedTodos } from './transformers/mark_finished_todos';

/** @type {import('../../services/plugin_registry').DuoChatPlugin} */
export const todoWritePlugin = {
  name: 'todo_write',
  messageWidgets: [
    {
      matchMessage: isTodoWriteMessage,
      component: MessageTodoChecklist,
      // Keep the checklist visible outside the tool group that collapses after each turn.
      groupable: false,
    },
  ],
  messageTransformers: [{ transformMessages: markFinishedTodos }],
};
