import { nextTick } from 'vue';
import { shallowMount } from '@vue/test-utils';
import waitForPromises from 'helpers/wait_for_promises';
import PromptQueue from 'ee/ai/duo_agentic_chat/components/prompt_queue.vue';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import { DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY } from 'ee/ai/constants';

const WORKFLOW_ID = 'gid://gitlab/Ai::DuoWorkflows::Workflow/1';
const OTHER_WORKFLOW_ID = 'gid://gitlab/Ai::DuoWorkflows::Workflow/2';

describe('PromptQueue', () => {
  let wrapper;

  const promptFor = (text) => createUserPrompt({ text });
  const queued = (text) => ({ id: expect.any(String), prompt: promptFor(text) });

  const stored = () => JSON.parse(sessionStorage.getItem(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY));
  const storeQueue = (prompts, workflowId = WORKFLOW_ID) =>
    sessionStorage.setItem(
      DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY,
      JSON.stringify({ workflowId, prompts }),
    );
  const lastChange = () => wrapper.emitted('change').at(-1)[0];
  const sentPrompts = () => (wrapper.emitted('send') ?? []).map(([prompt]) => prompt.text);

  const createComponent = ({ canSend = false, workflowId = WORKFLOW_ID, ...props } = {}) => {
    wrapper = shallowMount(PromptQueue, { propsData: { canSend, workflowId, ...props } });
  };

  // The queue only ever fills up while the chat cannot take a prompt, so that is
  // the state every seeding helper starts from.
  const enqueueAll = async (...texts) => {
    texts.forEach((text) => wrapper.vm.enqueue(promptFor(text)));
    await nextTick();
  };

  beforeEach(() => {
    sessionStorage.clear();
  });

  it('renders nothing', () => {
    createComponent();

    expect(wrapper.html()).toBe('');
  });

  describe('holding prompts', () => {
    beforeEach(() => {
      createComponent();
    });

    it('appends each prompt with a unique id, preserving order', async () => {
      await enqueueAll('first', 'second');

      expect(lastChange()).toEqual([queued('first'), queued('second')]);
      const [{ id: firstId }, { id: secondId }] = lastChange();
      expect(firstId).not.toBe(secondId);
    });

    it('removes only the prompt with the matching id', async () => {
      await enqueueAll('first', 'second');
      const [{ id }] = lastChange();

      wrapper.vm.remove(id);
      await nextTick();

      expect(lastChange()).toEqual([queued('second')]);
    });

    it('empties the queue on clear', async () => {
      await enqueueAll('first', 'second');

      wrapper.vm.clear();
      await nextTick();

      expect(lastChange()).toEqual([]);
    });
  });

  describe('persistence', () => {
    it('mirrors the queue to sessionStorage', async () => {
      createComponent();

      await enqueueAll('first');

      expect(stored()).toEqual({ workflowId: WORKFLOW_ID, prompts: [queued('first')] });
    });

    it('drops the stored queue once the last prompt leaves it', async () => {
      createComponent();
      await enqueueAll('first');

      wrapper.vm.clear();
      await nextTick();

      expect(sessionStorage.getItem(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY)).toBe(null);
    });

    it('restores a queue left behind by a previous page', () => {
      const restored = [{ id: 'q1', prompt: promptFor('from a previous page') }];
      storeQueue(restored);

      createComponent();

      expect(lastChange()).toEqual(restored);
    });

    it('discards a queue written by an older bundle rather than half-restoring it', () => {
      sessionStorage.setItem(
        DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY,
        JSON.stringify([{ id: 'q1', content: 'a bare string' }]),
      );

      createComponent();

      expect(wrapper.vm.prompts).toEqual([]);
    });

    it('starts empty, without announcing a change, when nothing was stored', () => {
      createComponent();

      expect(wrapper.emitted('change')).toBeUndefined();
    });
  });

  describe('discarding a queue left by the previous page', () => {
    const restored = [{ id: 'q1', prompt: promptFor('from a previous page') }];

    // jsdom implements no performance entries at all, so the method has to be
    // defined rather than spied on.
    const mockNavigation = (type) => {
      window.performance.getEntriesByType = jest.fn((entryType) =>
        entryType === 'navigation' ? [{ type }] : [],
      );
    };

    // The discard happens once per page load, which the module tracks, so each
    // case needs its own copy of it. Mounting the same copy again stands in for
    // re-opening the chat panel within that page load.
    let ReloadedPromptQueue;
    const startPageLoad = () => {
      jest.isolateModules(() => {
        // eslint-disable-next-line global-require
        ReloadedPromptQueue = require('ee/ai/duo_agentic_chat/components/prompt_queue.vue').default;
      });
    };
    const mountQueue = ({ canSend = false, ...props } = {}) => {
      wrapper = shallowMount(ReloadedPromptQueue, {
        propsData: { canSend, workflowId: WORKFLOW_ID, ...props },
      });
    };
    const mountFreshPageLoad = (options) => {
      startPageLoad();
      mountQueue(options);
    };

    beforeEach(() => {
      storeQueue(restored);
    });

    afterEach(() => {
      delete window.performance.getEntriesByType;
    });

    it('drops the stored queue when the page was reloaded', () => {
      mockNavigation('reload');

      mountFreshPageLoad();

      expect(wrapper.vm.prompts).toEqual([]);
      expect(sessionStorage.getItem(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY)).toBe(null);
    });

    it('never sends a prompt queued before the reload', async () => {
      mockNavigation('reload');
      mountFreshPageLoad();

      await wrapper.setProps({ canSend: true });
      await waitForPromises();

      expect(wrapper.emitted('send')).toBeUndefined();
    });

    it('keeps the stored queue when the page was navigated to', () => {
      mockNavigation('navigate');

      mountFreshPageLoad();

      expect(wrapper.vm.prompts).toEqual(restored);
    });

    it('discards the stale queue of each storage key once', () => {
      mockNavigation('reload');
      startPageLoad();
      mountQueue({ storageKey: 'duoAgentSession.queuedPrompts.v1' });

      mountQueue();

      expect(wrapper.vm.prompts).toEqual([]);
      expect(sessionStorage.getItem(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY)).toBe(null);
    });

    it('keeps a queue built after the reload when the chat is re-opened', async () => {
      mockNavigation('reload');
      mountFreshPageLoad();
      wrapper.vm.enqueue(promptFor('queued since the reload'));
      await nextTick();

      // Re-opening the chat panel remounts the queue within the same page load.
      mountQueue();

      expect(wrapper.vm.prompts).toEqual([queued('queued since the reload')]);
    });
  });

  // Switching threads from the history list remounts this component against a
  // different workflow, and a queue typed in the thread the user left must not
  // follow them into it.
  describe('thread ownership', () => {
    const restored = [{ id: 'q1', prompt: promptFor('typed in another thread') }];

    it('discards a queue stored against a different workflow', () => {
      storeQueue(restored, OTHER_WORKFLOW_ID);

      createComponent();

      expect(wrapper.emitted('change')).toBeUndefined();
      expect(sessionStorage.getItem(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY)).toBe(null);
    });

    it('never sends a prompt queued in a different thread', async () => {
      storeQueue(restored, OTHER_WORKFLOW_ID);
      createComponent();

      await wrapper.setProps({ canSend: true });
      await waitForPromises();

      expect(wrapper.emitted('send')).toBeUndefined();
    });

    // A null owner has to compare equal to a null workflowId, so a chat whose first
    // turn has not created a workflow yet still gets its own queue back.
    it('restores an unowned queue while the chat still has no workflow', () => {
      storeQueue(restored, null);

      createComponent({ workflowId: null });

      expect(lastChange()).toEqual(restored);
    });

    // The first prompt of a new chat is queued while createWorkflow is still in
    // flight, so it is stored with no owner and has to be adopted once the id
    // lands -- otherwise the next page would read it as another thread's queue.
    it('takes ownership of a queue stored before the chat had a workflow', async () => {
      createComponent({ workflowId: null });
      await enqueueAll('queued before the id arrived');

      await wrapper.setProps({ workflowId: WORKFLOW_ID });

      expect(stored()).toEqual({
        workflowId: WORKFLOW_ID,
        prompts: [queued('queued before the id arrived')],
      });
    });
  });

  describe('draining', () => {
    it('holds every prompt while the chat cannot take one', async () => {
      createComponent({ canSend: false });

      await enqueueAll('first', 'second');

      expect(wrapper.emitted('send')).toBeUndefined();
      expect(lastChange()).toHaveLength(2);
    });

    it('sends the first prompt as soon as the chat can take one', async () => {
      createComponent({ canSend: false });
      await enqueueAll('first', 'second');

      await wrapper.setProps({ canSend: true });
      await nextTick();

      expect(sentPrompts()[0]).toBe('first');
    });

    it('keeps draining while the chat stays ready, so a prompt that starts no turn does not stall the rest', async () => {
      createComponent({ canSend: false });
      await enqueueAll('first', 'second');

      await wrapper.setProps({ canSend: true });
      await waitForPromises();

      expect(sentPrompts()).toEqual(['first', 'second']);
      expect(lastChange()).toEqual([]);
    });

    it('drains a queue restored from sessionStorage once the chat is ready', async () => {
      storeQueue([{ id: 'q1', prompt: promptFor('from a previous page') }]);
      createComponent({ canSend: false });

      await wrapper.setProps({ canSend: true });
      await waitForPromises();

      expect(sentPrompts()).toEqual(['from a previous page']);
      expect(sessionStorage.getItem(DUO_CHAT_QUEUED_PROMPTS_STORAGE_KEY)).toBe(null);
    });

    it('does nothing when the chat becomes ready with an empty queue', async () => {
      createComponent({ canSend: false });

      await wrapper.setProps({ canSend: true });
      await waitForPromises();

      expect(wrapper.emitted('send')).toBeUndefined();
    });
  });

  describe('with its own storage key', () => {
    const STORAGE_KEY = 'duoAgentSession.queuedPrompts.v1';

    it('keeps the queue under that key, away from the chat queue', async () => {
      storeQueue([{ id: 'q1', prompt: promptFor('typed in the chat') }]);
      createComponent({ storageKey: STORAGE_KEY });

      await enqueueAll('typed on the session page');

      expect(JSON.parse(sessionStorage.getItem(STORAGE_KEY))).toEqual({
        workflowId: WORKFLOW_ID,
        prompts: [queued('typed on the session page')],
      });
      expect(stored().prompts).toEqual([{ id: 'q1', prompt: promptFor('typed in the chat') }]);
    });
  });

  describe("with drainMode 'all'", () => {
    const sentBatches = () =>
      (wrapper.emitted('send') ?? []).map(([prompts]) => prompts.map(({ text }) => text));
    const statuses = () => lastChange().map(({ status }) => status);

    const createDrainAll = (options = {}) => createComponent({ drainMode: 'all', ...options });

    const sendBatch = async (...texts) => {
      createDrainAll();
      await enqueueAll(...texts);
      await wrapper.setProps({ canSend: true });
      await waitForPromises();
    };

    it('sends every queued prompt as one batch', async () => {
      await sendBatch('first', 'second');

      expect(sentBatches()).toEqual([['first', 'second']]);
    });

    it('marks the prompts it sends together with one batch id', async () => {
      await sendBatch('first', 'second');

      const [first, second] = lastChange();
      expect(first.batchId).toEqual(expect.any(String));
      expect(second.batchId).toBe(first.batchId);
    });

    it('gives a batch sent again after it was turned down a new id, shared with the prompts queued since', async () => {
      await sendBatch('first');
      const [{ batchId }] = lastChange();
      await enqueueAll('second');
      wrapper.vm.requeue();
      await nextTick();

      wrapper.vm.drain();
      await waitForPromises();

      const [first, second] = lastChange();
      expect(first.batchId).not.toBe(batchId);
      expect(second.batchId).toBe(first.batchId);
    });

    it('keeps the batch in the queue, marked as sending', async () => {
      await sendBatch('first', 'second');

      expect(statuses()).toEqual(['sending', 'sending']);
    });

    it('sends nothing more while a batch is out', async () => {
      await sendBatch('first');
      await enqueueAll('second');

      wrapper.vm.drain();
      await waitForPromises();

      expect(sentBatches()).toEqual([['first']]);
    });

    it('does not remove a prompt that is being sent', async () => {
      await sendBatch('first');

      wrapper.vm.remove(lastChange()[0].id);
      await nextTick();

      expect(lastChange()).toHaveLength(1);
    });

    describe('when the batch was accepted', () => {
      beforeEach(async () => {
        await sendBatch('first');
        await enqueueAll('second');

        wrapper.vm.acknowledge();
        await nextTick();
      });

      it('removes only the sent prompts', () => {
        expect(lastChange()).toEqual([queued('second')]);
      });
    });

    describe('when the batch was turned down', () => {
      beforeEach(async () => {
        await sendBatch('first');
        await enqueueAll('second');

        wrapper.vm.requeue();
        await nextTick();
      });

      it('queues it again ahead of the prompts queued since', () => {
        expect(lastChange()).toEqual([queued('first'), queued('second')]);
      });

      it('lets the user remove a turned-down prompt', async () => {
        wrapper.vm.remove(lastChange()[0].id);
        await nextTick();

        expect(lastChange()).toEqual([queued('second')]);
      });

      it('sends everything on the next drain', async () => {
        wrapper.vm.drain();
        await waitForPromises();

        expect(sentBatches()).toEqual([['first'], ['first', 'second']]);
      });
    });

    it('fails retryably with no reason by default', async () => {
      await sendBatch('first');

      wrapper.vm.fail();
      await nextTick();

      expect(lastChange()[0].error).toEqual({ message: '', retryable: true });
    });

    describe('when sending the batch failed', () => {
      beforeEach(async () => {
        await sendBatch('first');
        await enqueueAll('second');

        wrapper.vm.fail({
          message: "Not sent. This session can't take messages.",
          retryable: false,
        });
        await nextTick();
      });

      it('marks the batch as failed, with the reason', () => {
        expect(lastChange()).toEqual([
          {
            ...queued('first'),
            status: 'failed',
            batchId: expect.any(String),
            error: { message: "Not sent. This session can't take messages.", retryable: false },
          },
          queued('second'),
        ]);
      });

      it('keeps the reason across a navigation', () => {
        expect(stored().prompts[0].error).toEqual({
          message: "Not sent. This session can't take messages.",
          retryable: false,
        });
      });

      it('holds back the batch and everything queued after it', async () => {
        await wrapper.setProps({ canSend: false });
        await wrapper.setProps({ canSend: true });
        await waitForPromises();

        expect(sentBatches()).toEqual([['first']]);
      });

      it('lets the user remove a failed prompt', async () => {
        wrapper.vm.remove(lastChange()[0].id);
        await nextTick();

        expect(lastChange()).toMatchObject([{ prompt: promptFor('second') }]);
      });

      it('sends what the removed batch held back', async () => {
        await wrapper.vm.remove(lastChange()[0].id);
        await waitForPromises();

        expect(sentBatches()).toEqual([['first'], ['second']]);
      });

      it('holds the rest until it can send, once the failed batch is removed', async () => {
        await wrapper.setProps({ canSend: false });
        await wrapper.vm.remove(lastChange()[0].id);
        await waitForPromises();

        expect(sentBatches()).toEqual([['first']]);
      });

      it('sends the failed batch together with the rest on retry', async () => {
        await wrapper.vm.retry();
        await waitForPromises();

        expect(sentBatches()).toEqual([['first'], ['first', 'second']]);
        expect(lastChange().map(({ error }) => error)).toEqual([undefined, undefined]);
      });
    });

    it('restores a batch the previous page left mid-send as failed, saying it might have gone out', () => {
      storeQueue([{ id: 'q1', prompt: promptFor('in flight'), status: 'sending' }]);

      createDrainAll();

      expect(lastChange()).toEqual([
        {
          id: 'q1',
          prompt: promptFor('in flight'),
          status: 'failed',
          error: {
            message: 'This might not have been sent. Check the conversation before you retry.',
            retryable: true,
          },
        },
      ]);
    });
  });
});
