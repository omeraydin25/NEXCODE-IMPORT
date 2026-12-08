import { DUO_CHAT_EVENT_TOOL_COMPLETED } from '@gitlab-mfe/context';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { openDuoChatWithAgent } from 'ee/ai/utils';
import { onDuoChatEvent } from 'ee/ai/duo_chat_host';
import OpenAgenticChatButton from 'ee/ai/shared/widgets/open_agentic_chat_button.vue';
import duoChatAvailableQuery from 'ee/ai/graphql/duo_chat_available.query.graphql';

jest.mock('ee/ai/utils', () => ({
  openDuoChatWithAgent: jest.fn(),
}));

jest.mock('ee/ai/duo_chat_host', () => ({
  onDuoChatEvent: jest.fn().mockReturnValue(jest.fn()),
}));

Vue.use(VueApollo);

describe('OpenAgenticChatButton', () => {
  let wrapper;
  let duoChatAvailableHandler;

  const defaultProps = {
    buttonText: 'Set permissions with Duo',
    resourceId: 'gid://gitlab/User/1',
    agent: { name: 'Permissions Assistant' },
  };

  const duoChatAvailableResponse = (available = true) => ({
    data: {
      currentUser: {
        id: 'gid://gitlab/User/1',
        duoChatAvailable: available,
      },
    },
  });

  const createComponent = async (props = {}) => {
    wrapper = shallowMountExtended(OpenAgenticChatButton, {
      apolloProvider: createMockApollo([[duoChatAvailableQuery, duoChatAvailableHandler]]),
      propsData: { ...defaultProps, ...props },
    });

    await waitForPromises();
  };

  const findButton = () => wrapper.findComponent(GlButton);

  beforeEach(() => {
    duoChatAvailableHandler = jest.fn().mockResolvedValue(duoChatAvailableResponse(true));
  });

  describe('permissions', () => {
    it('renders the button when duoChatAvailable is true', async () => {
      await createComponent();

      expect(findButton().exists()).toBe(true);
    });

    it('does not render the button when duoChatAvailable is false', async () => {
      duoChatAvailableHandler = jest.fn().mockResolvedValue(duoChatAvailableResponse(false));
      await createComponent();

      expect(findButton().exists()).toBe(false);
    });

    it('does not render the button when the query errors', async () => {
      duoChatAvailableHandler = jest.fn().mockRejectedValue(new Error('network error'));
      await createComponent();

      expect(findButton().exists()).toBe(false);
    });
  });

  describe('rendering', () => {
    beforeEach(async () => {
      await createComponent();
    });

    it('renders the buttonText', () => {
      expect(findButton().text()).toBe('Set permissions with Duo');
    });

    it('renders the tanuki-ai icon by default', () => {
      expect(findButton().props('icon')).toBe('tanuki-ai');
    });

    it('renders a custom icon when given', async () => {
      await createComponent({ icon: 'duo-chat' });

      expect(findButton().props('icon')).toBe('duo-chat');
    });
  });

  describe('on click', () => {
    beforeEach(async () => {
      await createComponent({
        welcomeMessage: 'Welcome!',
        predefinedPrompts: ['Prompt one', 'Prompt two'],
      });
    });

    it('calls openDuoChatWithAgent with the correct arguments', async () => {
      await findButton().vm.$emit('click');

      expect(openDuoChatWithAgent).toHaveBeenCalledWith({
        agent: { name: 'Permissions Assistant' },
        resourceId: 'gid://gitlab/User/1',
        welcomeMessage: 'Welcome!',
        predefinedPrompts: ['Prompt one', 'Prompt two'],
        predefinedPromptTrackingLabels: null,
        additionalContext: null,
      });
    });

    it('emits click so callers can instrument the action', async () => {
      await findButton().vm.$emit('click');

      expect(wrapper.emitted('click')).toHaveLength(1);
    });

    it('forwards additionalContext to openDuoChatWithAgent', async () => {
      const additionalContext = [
        { category: 'form_context', content: '{"form_id":"my-form"}', metadata: '{}' },
      ];
      await createComponent({
        welcomeMessage: 'Welcome!',
        predefinedPrompts: ['Prompt one', 'Prompt two'],
        additionalContext,
      });

      await findButton().vm.$emit('click');

      expect(openDuoChatWithAgent).toHaveBeenCalledWith(
        expect.objectContaining({ additionalContext }),
      );
    });

    it('does not auto-send a message', async () => {
      await findButton().vm.$emit('click');

      expect(openDuoChatWithAgent).not.toHaveBeenCalledWith(
        expect.objectContaining({ question: expect.anything() }),
      );
    });
  });

  describe('tool-completed event', () => {
    it('listens to the chat tool.completed event on mount', async () => {
      await createComponent();

      expect(onDuoChatEvent).toHaveBeenCalledWith(
        DUO_CHAT_EVENT_TOOL_COMPLETED,
        expect.any(Function),
      );
    });

    it('stops listening on destroy', async () => {
      await createComponent();
      const dispose = onDuoChatEvent.mock.results[0].value;
      wrapper.destroy();

      expect(dispose).toHaveBeenCalled();
    });

    it('emits tool-completed when the chat completes a tool', async () => {
      await createComponent();

      const payload = { name: 'some_tool', args: { key: 'value' } };
      const handler = onDuoChatEvent.mock.calls.find(
        ([type]) => type === DUO_CHAT_EVENT_TOOL_COMPLETED,
      )[1];
      handler(payload);

      expect(wrapper.emitted('tool-completed')).toEqual([[payload]]);
    });
  });
});
