export const WorkflowUtils = {
  parseWorkflowData(response) {
    const [workflow] = response.duoWorkflowWorkflows.nodes ?? [];
    return workflow?.latestCheckpoint ?? null;
  },

  parseWorkflowStatus(response) {
    const [workflow] = response?.duoWorkflowWorkflows?.nodes ?? [];
    return workflow?.status ?? null;
  },

  /**
   * Find the parent_ts of a message, which is the checkpoint a run resumes from to
   * regenerate that message. Returns null when the session stores no incremental
   * checkpoints, in which case the run continues from the latest checkpoint instead.
   */
  findParentTs(messages, messageId) {
    if (!messageId) return null;

    return messages.find((msg) => msg.message_id === messageId)?.parent_ts ?? null;
  },

  /**
   * The reloaded checkpoint is authoritative unless the pending snapshot continues it:
   * the checkpoint's last message also appears in the snapshot, followed by a freshly
   * streamed tail the checkpoint has not persisted yet. Only then keep that tail, so
   * returning to a thread right after a response does not drop that response.
   *
   * Anchoring on the checkpoint's last message (instead of requiring the snapshot to
   * repeat the whole checkpoint) matters because the snapshot is a bounded window of
   * the newest messages: on long threads it starts mid-conversation.
   */
  reconcileLoadedMessages(loaded, pending = []) {
    if (!loaded.length) {
      return pending.length ? [...pending] : loaded;
    }

    const anchorId = loaded.at(-1).message_id;
    if (!anchorId) return loaded;

    const anchorIndex = pending.findIndex((msg) => msg.message_id === anchorId);
    if (anchorIndex === -1) return loaded;

    const tail = pending.slice(anchorIndex + 1);
    return tail.length ? [...loaded, ...tail] : loaded;
  },
};
