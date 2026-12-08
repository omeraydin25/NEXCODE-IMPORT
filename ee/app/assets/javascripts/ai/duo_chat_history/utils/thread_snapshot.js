// Must match the key the chat writes in ee/ai/duo_agentic_chat/utils/chat_thread_snapshot.js.
const threadSnapshotKey = (threadId) => `chat/${threadId}`;

export const clearThreadSnapshot = (threadId) => {
  try {
    sessionStorage.removeItem(threadSnapshotKey(threadId));
  } catch {
    /* ignore errors */
  }
};
