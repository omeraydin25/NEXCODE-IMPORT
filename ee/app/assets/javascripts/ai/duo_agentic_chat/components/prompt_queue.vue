<script>
import { v4 as uuidv4 } from 'uuid';
import {
  getSessionStorageValue,
  saveSessionStorageValue,
  removeSessionStorageValue,
} from '~/lib/utils/local_storage';
import { normalizeRender } from '~/lib/utils/vue3compat/normalize_render';
import { s__ } from '~/locale';
import { DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY } from 'ee/ai/constants';
import { QUEUED_PROMPT_STATUS_FAILED, QUEUED_PROMPT_STATUS_SENDING } from '../constants';

const isReload = () => window.performance?.getEntriesByType?.('navigation')?.[0]?.type === 'reload';

// Only the first queue of a page load discards a stale one, so re-opening the
// chat later in that same page keeps whatever the user has queued since. Tracked
// per storage key: each surface that queues prompts owns its own record.
const staleQueueDiscarded = new Set();

/**
 * A link navigation carries the queue over to the next page, but a reload is the
 * user deliberately resetting the chat, and prompts they queued before it should
 * not fire on their own afterwards. A queue also belongs to the thread it was
 * typed in: picking another thread from the history list mounts this component
 * afresh against a different workflow, and those prompts were never meant for it.
 */
const loadQueuedPrompts = (storageKey, workflowId) => {
  const discard = !staleQueueDiscarded.has(storageKey) && isReload();
  staleQueueDiscarded.add(storageKey);

  if (discard) {
    removeSessionStorageValue(storageKey);
    return [];
  }

  const { value } = getSessionStorageValue(storageKey);
  if (!value) return [];

  // The storage key is versioned, so anything read here was written by a bundle that
  // agrees on the shape. The guard is for a hand-edited or truncated value.
  const prompts = Array.isArray(value.prompts) ? value.prompts.filter((item) => item?.prompt) : [];

  // A record that exists but is not ours: drop it rather than leave it to be read
  // again by the next mount.
  if (!prompts.length || value.workflowId !== workflowId) {
    removeSessionStorageValue(storageKey);
    return [];
  }

  // A batch the previous page left mid-send may or may not have reached the server,
  // so it waits for the user to retry instead of going out again on its own.
  const unknownFate = {
    message: s__(
      'DuoAgenticChat|This might not have been sent. Check the conversation before you retry.',
    ),
    retryable: true,
  };

  return prompts.map((item) =>
    item.status === QUEUED_PROMPT_STATUS_SENDING
      ? { ...item, status: QUEUED_PROMPT_STATUS_FAILED, error: unknownFate }
      : item,
  );
};

/**
 * Renderless owner of the prompts a user submits while an agent turn is in
 * progress. Holds them in sessionStorage so a queue survives a page navigation
 * the same way the active workflow does, and releases them through `send`
 * whenever `canSend` says the surface could take a prompt: one at a time (chat),
 * or all together as one turn (`drainMode: 'all'`, where each turn costs a CI job).
 */
export default normalizeRender({
  name: 'PromptQueue',
  props: {
    /**
     * Whether a queued prompt may go out on its own right now. The queue drains the
     * moment this turns true, so it covers both every reason a prompt would be
     * dropped and the states only the user should act in.
     */
    canSend: {
      type: Boolean,
      required: true,
    },
    /**
     * The workflow these prompts were typed against, so a later mount can tell
     * whether they still belong to the thread it shows. Null until the first turn.
     */
    workflowId: {
      type: String,
      required: false,
      default: null,
    },
    /**
     * Where the queue is kept, so two surfaces open in one tab keep separate queues.
     */
    storageKey: {
      type: String,
      required: false,
      default: DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY,
    },
    /**
     * 'one': each drain sends the oldest prompt, and `send` gets that prompt.
     * 'all': a drain sends every queued prompt as one batch, and `send` gets the list.
     * The batch stays in the queue, marked as sending, until the parent calls
     * `acknowledge`, `requeue` (queued again: the next drain sends it) or `fail`. A
     * failed batch goes out again only through `retry`, and holds back everything
     * queued after it.
     */
    drainMode: {
      type: String,
      required: false,
      default: 'one',
      validator: (value) => ['one', 'all'].includes(value),
    },
  },
  emits: ['change', 'send'],
  data() {
    return {
      prompts: loadQueuedPrompts(this.storageKey, this.workflowId),
    };
  },
  watch: {
    prompts(prompts) {
      this.persist();
      this.$emit('change', prompts);
    },
    // A prompt queued before createWorkflow answers lands with no owner, so re-stamp
    // it once the id arrives. Abandoning a thread in place is the caller's to handle;
    // only it knows a base command is meant to carry the queue over.
    workflowId: 'persist',
    canSend: 'drain',
  },
  created() {
    if (this.prompts.length) {
      this.$emit('change', this.prompts);
    }
  },
  methods: {
    // enqueue, remove and clear are the imperative surface the state manager
    // drives through its ref.
    enqueue(prompt) {
      this.prompts = [...this.prompts, { id: uuidv4(), prompt }];
    },
    // A prompt already handed over can't be taken back.
    async remove(id) {
      this.prompts = this.prompts.filter(
        (prompt) => prompt.id !== id || prompt.status === QUEUED_PROMPT_STATUS_SENDING,
      );

      // A failed batch holds back what was queued after it, and canSend won't flip again.
      if (this.drainMode === 'all') {
        await this.$nextTick();
        this.drain();
      }
    },
    clear() {
      this.prompts = [];
    },
    acknowledge() {
      this.prompts = this.prompts.filter(
        (prompt) => prompt.status !== QUEUED_PROMPT_STATUS_SENDING,
      );
    },
    // The server turned the batch down without taking it, so it goes out again on
    // the next drain, still ahead of anything queued since.
    requeue() {
      this.setStatus(QUEUED_PROMPT_STATUS_SENDING, undefined);
    },
    /**
     * @param {Object} [error]
     * @param {string} [error.message] - What to tell the user, translated. Shown instead of a generic
     *   notice.
     * @param {boolean} [error.retryable] - False when sending again can't succeed, such as an
     *   ended session.
     */
    fail({ message = '', retryable = true } = {}) {
      this.setStatus(QUEUED_PROMPT_STATUS_SENDING, QUEUED_PROMPT_STATUS_FAILED, {
        error: { message, retryable },
      });
    },
    async retry() {
      this.setStatus(QUEUED_PROMPT_STATUS_FAILED, undefined);
      await this.$nextTick();
      this.drain();
    },
    setStatus(from, to, extra = {}) {
      this.prompts = this.prompts.map((prompt) => {
        if (prompt.status !== from) return prompt;

        const { status, error, ...rest } = prompt;
        if (to) return { ...rest, ...extra, status: to };

        // Back in the queue: the next drain gives it a new batch.
        const { batchId, ...queued } = rest;
        return queued;
      });
    },
    persist() {
      if (this.prompts.length) {
        saveSessionStorageValue(this.storageKey, {
          workflowId: this.workflowId,
          prompts: this.prompts,
        });
      } else {
        removeSessionStorageValue(this.storageKey);
      }
    },
    async drain() {
      if (!this.canSend || !this.prompts.length) return;

      if (this.drainMode === 'all') {
        const heldBack = [QUEUED_PROMPT_STATUS_SENDING, QUEUED_PROMPT_STATUS_FAILED];
        if (this.prompts.some(({ status }) => heldBack.includes(status))) return;

        // Marks what goes out together, so a surface can show the batch as one unit.
        const batch = { batchId: uuidv4() };
        this.setStatus(undefined, QUEUED_PROMPT_STATUS_SENDING, batch);
        this.$emit(
          'send',
          this.prompts.map(({ prompt }) => prompt),
        );
        return;
      }

      const [next] = this.prompts;
      this.remove(next.id);
      this.$emit('send', next.prompt);

      // Base commands (/reset, /clear, /new) and easter eggs are handled without
      // starting a turn, so canSend never flips and this watcher won't run again.
      // Re-check once the parent has re-rendered so later prompts don't stall.
      await this.$nextTick();
      this.drain();
    },
  },
  render: () => null,
});
</script>
