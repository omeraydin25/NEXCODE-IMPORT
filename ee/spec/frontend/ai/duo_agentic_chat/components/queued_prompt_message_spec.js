import { GlAlert, GlButton, GlLoadingIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import QueuedPromptMessage from 'ee/ai/duo_agentic_chat/components/queued_prompt_message.vue';

describe('QueuedPromptMessage', () => {
  let wrapper;

  const createComponent = (propsData = {}) => {
    wrapper = shallowMountExtended(QueuedPromptMessage, {
      propsData: { content: 'queued prompt', ...propsData },
      stubs: { GlAlert },
    });
  };

  const findBubble = () => wrapper.findByTestId('queued-prompt-message');
  const findLabel = () => wrapper.findByTestId('queued-prompt-label');
  const findRemoveButton = () => wrapper.findComponentByTestId('queued-prompt-remove-button');
  const findContent = () => wrapper.findByTestId('queued-prompt-content');
  const findError = () => wrapper.findComponent(GlAlert);
  const findRetryButton = () => wrapper.findComponentByTestId('queued-prompt-retry-button');

  beforeEach(() => {
    createComponent();
  });

  it('renders the prompt content in an italic bubble', () => {
    expect(findBubble().text()).toContain('queued prompt');
    expect(wrapper.find('.gl-italic').text()).toContain('queued prompt');
  });

  it('renders a "Queued" label', () => {
    expect(findLabel().text()).toBe('Queued');
  });

  it('renders a tertiary, icon-only close button', () => {
    const button = findRemoveButton();

    expect(button.exists()).toBe(true);
    expect(button.props()).toMatchObject({ category: 'tertiary', icon: 'close' });
  });

  it('emits remove when the close button is clicked', () => {
    findRemoveButton().vm.$emit('click');

    expect(wrapper.emitted('remove')).toHaveLength(1);
  });

  it('exposes the remove action via an aria-label', () => {
    expect(findRemoveButton().attributes('aria-label')).toBe('Remove queued prompt');
  });

  it('shows a "Remove" tooltip on the close button', () => {
    expect(findRemoveButton().attributes('title')).toBe('Remove');
  });

  it('renders the button as a GlButton', () => {
    expect(wrapper.findComponent(GlButton).exists()).toBe(true);
  });

  describe('while the prompt is being sent', () => {
    beforeEach(() => {
      createComponent({ status: 'sending' });
    });

    it('dims the prompt', () => {
      expect(findContent().classes()).toContain('gl-opacity-5');
    });

    it('shows a spinner with a "Sending" label', () => {
      expect(findLabel().findComponent(GlLoadingIcon).exists()).toBe(true);
      expect(findLabel().text()).toBe('Sending');
    });

    it('cannot be removed', () => {
      expect(findRemoveButton().exists()).toBe(false);
    });

    it('shows no error', () => {
      expect(findError().exists()).toBe(false);
    });
  });

  describe('when sending failed', () => {
    beforeEach(() => {
      createComponent({ status: 'failed' });
    });

    it('shows the prompt at full opacity', () => {
      expect(findContent().classes()).not.toContain('gl-opacity-5');
    });

    it('shows an inline error instead of the label', () => {
      expect(findError().props('variant')).toBe('danger');
      expect(findError().text()).toContain('Not sent. Something went wrong.');
      expect(findLabel().exists()).toBe(false);
    });

    it('emits retry when Retry is clicked', () => {
      findRetryButton().vm.$emit('click');

      expect(wrapper.emitted('retry')).toHaveLength(1);
    });

    it('can still be removed', () => {
      expect(findRemoveButton().exists()).toBe(true);
    });
  });

  describe('when sending failed with a reason', () => {
    beforeEach(() => {
      createComponent({ status: 'failed', errorMessage: 'You cannot send messages here.' });
    });

    it('shows the reason', () => {
      expect(findError().text()).toContain('You cannot send messages here.');
      expect(findError().text()).not.toContain('Something went wrong');
    });
  });

  describe('when sending failed and a retry cannot succeed', () => {
    beforeEach(() => {
      createComponent({
        status: 'failed',
        errorMessage: 'This session ended.',
        retryable: false,
      });
    });

    it('shows the reason without Retry', () => {
      expect(findError().text()).toContain('This session ended.');
      expect(findRetryButton().exists()).toBe(false);
    });

    it('can still be removed', () => {
      expect(findRemoveButton().exists()).toBe(true);
    });
  });

  describe('when another prompt of the batch carries its status', () => {
    it('shows no label while sending, only the dimmed prompt', () => {
      createComponent({ status: 'sending', showStatus: false });

      expect(findLabel().exists()).toBe(false);
      expect(findContent().classes()).toContain('gl-opacity-5');
    });

    it('shows no alert when failed', () => {
      createComponent({ status: 'failed', showStatus: false });

      expect(findError().exists()).toBe(false);
      expect(findLabel().exists()).toBe(false);
      expect(findRemoveButton().exists()).toBe(true);
    });

    it('still shows "Queued" for a prompt nobody tried to send yet', () => {
      createComponent({ showStatus: false });

      expect(findLabel().text()).toBe('Queued');
    });
  });
});
