import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton, GlDisclosureDropdownItem } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import ViewSessionButton from 'ee/ai/shared/widgets/view_session_button.vue';
import { eventHub, SHOW_SESSION, TOGGLE_SESSION } from 'ee/ai/events/panel';
import { duoChatGlobalState } from 'ee/ai/state';
import duoChatAvailableQuery from 'ee/ai/graphql/duo_chat_available.query.graphql';

Vue.use(VueApollo);

describe('ViewSessionButton', () => {
  let wrapper;
  let duoChatAvailableHandler;

  const duoChatAvailableResponse = (available = true) => ({
    data: {
      currentUser: {
        id: 'gid://gitlab/User/1',
        duoChatAvailable: available,
      },
    },
  });

  const createComponent = async (props = {}) => {
    wrapper = shallowMount(ViewSessionButton, {
      apolloProvider: createMockApollo([[duoChatAvailableQuery, duoChatAvailableHandler]]),
      propsData: {
        sessionId: 42,
        ...props,
      },
      stubs: { GlDisclosureDropdownItem },
    });

    await waitForPromises();
  };

  const findButton = () => wrapper.findComponent(GlButton);
  const findDropdownItem = () => wrapper.findComponent(GlDisclosureDropdownItem);

  beforeEach(() => {
    duoChatAvailableHandler = jest.fn().mockResolvedValue(duoChatAvailableResponse(true));
  });

  afterEach(() => {
    duoChatGlobalState.openSessionId = null;
  });

  it('renders the label', async () => {
    await createComponent();

    expect(wrapper.text()).toBe('View session');
  });

  describe('size', () => {
    it('defaults to medium', async () => {
      await createComponent();

      expect(findButton().props('size')).toBe('medium');
    });

    it('forwards the requested size to the button', async () => {
      await createComponent({ size: 'small' });

      expect(findButton().props('size')).toBe('small');
    });
  });

  describe('when clicked', () => {
    beforeEach(async () => {
      jest.spyOn(eventHub, '$emit');
      await createComponent();

      findButton().vm.$emit('click');
    });

    it('emits SHOW_SESSION with the session id so the panel opens', () => {
      expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
    });

    it('is not a toggle', () => {
      expect(findButton().attributes('aria-pressed')).toBeUndefined();
    });
  });

  describe('when it toggles the session', () => {
    beforeEach(async () => {
      jest.spyOn(eventHub, '$emit');
      await createComponent({ toggle: true });
    });

    describe('when the panel does not show the session', () => {
      it('is not pressed', () => {
        expect(findButton().attributes('aria-pressed')).toBe('false');
      });
    });

    describe('when the panel shows the session', () => {
      beforeEach(() => {
        duoChatGlobalState.openSessionId = 42;
      });

      it('is pressed', () => {
        expect(findButton().attributes('aria-pressed')).toBe('true');
      });
    });

    describe('when the panel shows another session', () => {
      beforeEach(() => {
        duoChatGlobalState.openSessionId = 7;
      });

      it('is not pressed', () => {
        expect(findButton().attributes('aria-pressed')).toBe('false');
      });
    });

    describe('when clicked', () => {
      beforeEach(() => {
        findButton().vm.$emit('click');
      });

      it('emits TOGGLE_SESSION with the session id, so the panel opens or closes it', () => {
        expect(eventHub.$emit).toHaveBeenCalledWith(TOGGLE_SESSION, { id: 42 });
        expect(eventHub.$emit).not.toHaveBeenCalledWith(SHOW_SESSION, expect.anything());
      });
    });
  });

  describe('when rendered with its label', () => {
    beforeEach(async () => {
      await createComponent();
    });

    it('does not set a tooltip or an accessible name over the visible label', () => {
      expect(findButton().attributes('title')).toBeUndefined();
      expect(findButton().attributes('aria-label')).toBeUndefined();
    });

    it('uses the subtle text color', () => {
      expect(findButton().classes()).toContain('!gl-text-subtle');
    });
  });

  describe('when rendered as an icon only', () => {
    beforeEach(async () => {
      jest.spyOn(eventHub, '$emit');
      await createComponent({ iconOnly: true });
    });

    it('renders no visible label', () => {
      expect(wrapper.text()).toBe('');
    });

    it('uses the label as its tooltip and accessible name', () => {
      expect(findButton().attributes('title')).toBe('View session');
      expect(findButton().attributes('aria-label')).toBe('View session');
    });

    describe('when clicked', () => {
      beforeEach(() => {
        findButton().vm.$emit('click');
      });

      it('emits SHOW_SESSION with the session id', () => {
        expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
      });
    });
  });

  describe('when rendered as a dropdown item', () => {
    beforeEach(async () => {
      jest.spyOn(eventHub, '$emit');
      await createComponent({ asDropdownItem: true });
    });

    it('renders a dropdown item instead of a button', () => {
      expect(findDropdownItem().exists()).toBe(true);
      expect(findButton().exists()).toBe(false);
    });

    it('renders the label', () => {
      expect(findDropdownItem().text()).toBe('View session');
    });

    it('emits SHOW_SESSION with the session id when the item is actioned', () => {
      findDropdownItem().vm.$emit('action');

      expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
    });

    describe('when the user cannot use Duo', () => {
      beforeEach(async () => {
        duoChatAvailableHandler = jest.fn().mockResolvedValue(duoChatAvailableResponse(false));

        await createComponent({ asDropdownItem: true });
      });

      it('renders no dropdown item', () => {
        expect(findDropdownItem().exists()).toBe(false);
      });
    });
  });

  describe('when the user cannot use Duo', () => {
    beforeEach(async () => {
      duoChatAvailableHandler = jest.fn().mockResolvedValue(duoChatAvailableResponse(false));

      await createComponent();
    });

    it('renders no button, because the session cannot be opened', () => {
      expect(findButton().exists()).toBe(false);
    });
  });

  describe('when the availability query fails', () => {
    beforeEach(async () => {
      duoChatAvailableHandler = jest.fn().mockRejectedValue(new Error('nope'));

      await createComponent();
    });

    it('renders no button', () => {
      expect(findButton().exists()).toBe(false);
    });
  });
});
