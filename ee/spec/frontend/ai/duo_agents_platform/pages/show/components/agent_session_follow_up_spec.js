import { nextTick } from 'vue';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import AgentSessionFollowUp from 'ee/ai/duo_agents_platform/pages/show/components/agent_session_follow_up.vue';
import PromptComposer from 'ee/ai/duo_agentic_chat/components/prompt_composer/prompt_composer.vue';
import PromptQueue from 'ee/ai/duo_agentic_chat/components/prompt_queue.vue';
import QueuedPromptMessage from 'ee/ai/duo_agentic_chat/components/queued_prompt_message.vue';
import { createUserPrompt } from 'ee/ai/duo_agentic_chat/services/user_prompt';
import { resumeWorkflow } from 'ee/rest_api';
import * as Sentry from '~/sentry/sentry_browser_wrapper';

jest.mock('ee/rest_api');

describe('AgentSessionFollowUp', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(AgentSessionFollowUp, {
      propsData: {
        workflowId: '7',
        status: 'RUNNING',
        sessionUpdateCount: 1,
        storageKey: 'test.queuedPrompts',
        ...props,
      },
      stubs: { PromptQueue },
    });
  };

  const findComposer = () => wrapper.findComponent(PromptComposer);
  const findQueuedMessages = () => wrapper.findAllComponents(QueuedPromptMessage);
  const queuedTexts = () => findQueuedMessages().wrappers.map((w) => w.props('content'));
  const queuedStatuses = () => findQueuedMessages().wrappers.map((w) => w.props('status'));

  const type = async (text, event = 'queue-chat-prompt') => {
    findComposer().vm.$emit(event, createUserPrompt({ text }), { hadFocus: true });
    await waitForPromises();
  };

  // What the resume endpoint sends with a 409. The page shows its own words instead.
  const conflict = () =>
    Object.assign(new Error('Conflict'), {
      response: { status: 409, data: { message: 'The session is busy with a turn.' } },
    });
  const findBusyNotice = () => wrapper.findByTestId('follow-up-busy-notice');

  afterEach(() => {
    jest.useRealTimers();
  });

  beforeEach(() => {
    jest.useFakeTimers();
    sessionStorage.clear();
    window.gon.current_user_id = 3;
    resumeWorkflow.mockResolvedValue({ data: {} });
  });

  it('sends what the user types into the real Duo Chat input', async () => {
    wrapper = mountExtended(AgentSessionFollowUp, {
      propsData: {
        workflowId: '7',
        status: 'IDLE',
        sessionUpdateCount: 1,
        storageKey: 'test.queuedPrompts',
      },
    });

    await wrapper.find('textarea').setValue('Ship it');
    await wrapper.findByTestId('chat-prompt-form').trigger('submit');
    await waitForPromises();

    expect(resumeWorkflow).toHaveBeenCalledWith('7', {
      humanApproval: false,
      humanMessage: 'Ship it',
    });
  });

  describe('composer', () => {
    beforeEach(() => createComponent());

    it('keeps the queue under the storage key it is given', () => {
      expect(wrapper.findComponent(PromptQueue).props('storageKey')).toBe('test.queuedPrompts');
    });

    it('renders the Duo Chat input for this session', () => {
      expect(findComposer().props()).toMatchObject({
        userId: '3',
        threadId: '7',
        isLoading: false,
        shouldAutoFocusInput: false,
        chatPromptPlaceholder: 'Reply to keep going…',
      });
    });

    it('lets the composer send only while the session rests', async () => {
      expect(findComposer().props('canSendPrompt')).toBe(false);

      await wrapper.setProps({ status: 'IDLE' });

      expect(findComposer().props('canSendPrompt')).toBe(true);
    });
  });

  describe('while a turn runs', () => {
    beforeEach(async () => {
      createComponent();
      await type('first');
      await type('second');
    });

    it('queues the messages', () => {
      expect(queuedTexts()).toEqual(['first', 'second']);
      expect(queuedStatuses()).toEqual([null, null]);
      expect(resumeWorkflow).not.toHaveBeenCalled();
    });

    it('lets the user remove a queued message', async () => {
      findQueuedMessages().at(0).vm.$emit('remove');
      await nextTick();

      expect(queuedTexts()).toEqual(['second']);
    });

    describe('when the session rests', () => {
      beforeEach(async () => {
        await wrapper.setProps({ status: 'IDLE', sessionUpdateCount: 2 });
        await waitForPromises();
      });

      it('sends all queued messages as one follow-up', () => {
        expect(resumeWorkflow).toHaveBeenCalledTimes(1);
        expect(resumeWorkflow).toHaveBeenCalledWith('7', {
          humanApproval: false,
          humanMessage: 'first\n\nsecond',
        });
      });

      it('emits the sent text', () => {
        expect(wrapper.emitted('sent')).toEqual([['first\n\nsecond']]);
      });
    });
  });

  describe('while the session rests', () => {
    beforeEach(() => createComponent({ status: 'IDLE' }));

    it('sends a message right away', async () => {
      await type('hello', 'send-chat-prompt');

      expect(resumeWorkflow).toHaveBeenCalledWith('7', {
        humanApproval: false,
        humanMessage: 'hello',
      });
    });

    it('waits for the next session update before sending again', async () => {
      await type('first', 'send-chat-prompt');
      await type('second', 'send-chat-prompt');

      expect(resumeWorkflow).toHaveBeenCalledTimes(1);
      expect(queuedTexts()).toEqual(['second']);
    });

    describe('when the server says the session is busy', () => {
      beforeEach(async () => {
        resumeWorkflow.mockRejectedValueOnce(conflict());
        await type('hello', 'send-chat-prompt');
      });

      it('queues the message again, not failed', () => {
        expect(queuedTexts()).toEqual(['hello']);
        expect(queuedStatuses()).toEqual([null]);
      });

      it('says nothing about it yet', () => {
        expect(findBusyNotice().exists()).toBe(false);
      });

      it('does not try again until the session changes', async () => {
        await waitForPromises();

        expect(resumeWorkflow).toHaveBeenCalledTimes(1);
      });

      it('sends again on the next session update', async () => {
        await wrapper.setProps({ sessionUpdateCount: 2 });
        await waitForPromises();

        expect(resumeWorkflow).toHaveBeenCalledTimes(2);
        expect(wrapper.emitted('sent')).toEqual([['hello']]);
      });

      it('tries again after a poll interval when no update comes', async () => {
        jest.advanceTimersByTime(10000);
        await waitForPromises();

        expect(resumeWorkflow).toHaveBeenCalledTimes(2);
      });

      describe('while the server keeps answering that the session is busy', () => {
        const retryAfter = async (ms) => {
          jest.advanceTimersByTime(ms);
          await waitForPromises();
        };

        beforeEach(() => {
          resumeWorkflow.mockRejectedValue(conflict());
        });

        it('waits longer before each retry', async () => {
          await retryAfter(10000);
          expect(resumeWorkflow).toHaveBeenCalledTimes(2);

          await retryAfter(10000);
          expect(resumeWorkflow).toHaveBeenCalledTimes(2);

          await retryAfter(10000);
          expect(resumeWorkflow).toHaveBeenCalledTimes(3);
        });

        it('says the session is busy after about 30 seconds, in its own words', async () => {
          await retryAfter(10000);
          expect(findBusyNotice().exists()).toBe(false);

          await retryAfter(20000);
          expect(findBusyNotice().text()).toBe('Waiting to send. The session is busy.');
        });

        it('hides the reason once the user removes the message', async () => {
          await retryAfter(10000);
          await retryAfter(20000);
          findQueuedMessages().at(0).vm.$emit('remove');
          await waitForPromises();

          expect(findBusyNotice().exists()).toBe(false);
        });

        it('starts over once the message goes out', async () => {
          await retryAfter(10000);
          await retryAfter(20000);
          resumeWorkflow.mockResolvedValue({ data: {} });
          await retryAfter(40000);

          expect(findQueuedMessages()).toHaveLength(0);

          resumeWorkflow.mockRejectedValueOnce(conflict());
          await type('again', 'send-chat-prompt');
          await wrapper.setProps({ sessionUpdateCount: 9 });
          await waitForPromises();

          expect(findBusyNotice().exists()).toBe(false);
        });
      });

      it('clears its poll timer when destroyed', () => {
        expect(jest.getTimerCount()).toBe(1);

        wrapper.destroy();

        expect(jest.getTimerCount()).toBe(0);
      });

      it('does not send on the next update if the session no longer rests', async () => {
        await wrapper.setProps({ status: 'RUNNING', sessionUpdateCount: 2 });
        await waitForPromises();

        expect(resumeWorkflow).toHaveBeenCalledTimes(1);
      });
    });

    describe('when a batch of several messages is being sent', () => {
      beforeEach(async () => {
        resumeWorkflow.mockReturnValue(new Promise(() => {}));
        await wrapper.setProps({ status: 'RUNNING' });
        await type('first');
        await type('second');
        await wrapper.setProps({ status: 'IDLE', sessionUpdateCount: 2 });
        await waitForPromises();
      });

      it('shows the batch status once, on its last message', () => {
        expect(findQueuedMessages().wrappers.map((w) => w.props('showStatus'))).toEqual([
          false,
          true,
        ]);
      });
    });

    describe('when the server refuses the message for good', () => {
      beforeEach(async () => {
        jest.spyOn(Sentry, 'captureException');
        resumeWorkflow.mockRejectedValueOnce(
          Object.assign(new Error('Forbidden'), {
            response: { status: 403, data: { message: '403 Forbidden - This session ended.' } },
          }),
        );
        await type('hello', 'send-chat-prompt');
      });

      it('says so in its own words, without Retry', () => {
        expect(findQueuedMessages().at(0).props()).toMatchObject({
          status: 'failed',
          errorMessage: "Not sent. This session can't take messages.",
          retryable: false,
        });
      });

      it('does not report the expected refusal', () => {
        expect(Sentry.captureException).not.toHaveBeenCalled();
      });
    });

    describe('when sending fails', () => {
      const error = Object.assign(new Error('Server error'), {
        response: { status: 500, data: { message: '500 Internal Server Error' } },
      });

      beforeEach(async () => {
        jest.spyOn(Sentry, 'captureException');
        resumeWorkflow.mockRejectedValueOnce(error);
        await type('hello', 'send-chat-prompt');
      });

      it("marks the message as failed, without the server's text", () => {
        expect(findQueuedMessages().at(0).props()).toMatchObject({
          status: 'failed',
          errorMessage: '',
          retryable: true,
        });
      });

      it('reports the error', () => {
        expect(Sentry.captureException).toHaveBeenCalledWith(error);
      });

      it('sends it again on retry', async () => {
        findQueuedMessages().at(0).vm.$emit('retry');
        await waitForPromises();

        expect(resumeWorkflow).toHaveBeenCalledTimes(2);
        expect(findQueuedMessages()).toHaveLength(0);
      });
    });
  });
});
