import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import DuoHomeApp from 'ee/duo_home/components/duo_home_app.vue';
import BaseLayout from '~/vue_shared/components/base_layout.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';

// A surface the spec leaves unstubbed fails to load, as a chunk can in production.
jest.mock('ee/duo_home/components/duo_home_chat.vue', () => {
  throw new Error('Loading chunk failed');
});
jest.mock('ee/duo_home/components/duo_home_sessions.vue', () => {
  throw new Error('Loading chunk failed');
});

// Stand-ins for the two surfaces: the real ones mount the chat app and query sessions.
const DuoHomeChat = {
  name: 'DuoHomeChat',
  render(h) {
    // Carries the composer's class: the page measures it to play back the travel.
    return h('div', { attrs: { 'data-testid': 'duo-home-chat-stub' } }, [
      h('div', { class: 'duo-chat-history' }),
      h('div', { class: 'agentic-chat-input' }),
    ]);
  },
};

const DuoHomeSessions = {
  name: 'DuoHomeSessions',
  render(h) {
    return h('div', { attrs: { 'data-testid': 'duo-home-sessions-stub' } });
  },
};

describe('DuoHomeApp', () => {
  let wrapper;

  const createComponent = ({ stubs = { DuoHomeChat, DuoHomeSessions } } = {}) => {
    wrapper = mountExtended(DuoHomeApp, { stubs });
  };

  const findBaseLayout = () => wrapper.findComponent(BaseLayout);
  const findColumn = () => wrapper.findByTestId('duo-home-column');
  const findEmbeddedChat = () => wrapper.findComponent(DuoHomeChat);
  const findPrompt = () => wrapper.findByTestId('duo-home-embedded-chat');
  const findChatPlaceholder = () => wrapper.findByTestId('duo-home-chat-placeholder');
  const findSessionsPane = () => wrapper.findByTestId('duo-home-sessions');
  const findEmbeddedSessions = () => wrapper.findComponent(DuoHomeSessions);
  const findLoadFailureFallback = () =>
    wrapper.findComponent({ name: 'DuoHomeLoadFailureFallback' });

  it('renders a static screen-reader-only page heading', () => {
    createComponent();

    expect(findBaseLayout().props('heading')).toBe('GitLab Duo home');
    expect(findBaseLayout().props('pageHeadingSrOnly')).toBe(true);
    expect(wrapper.findComponent(PageHeading).classes()).toContain('gl-sr-only');
    expect(wrapper.find('h1').text()).toBe('GitLab Duo home');
  });

  it('lays the page out as one column with the prompt above the sessions feed', () => {
    createComponent();

    const sections = findColumn().findAll('section');

    expect(sections).toHaveLength(2);
    expect(sections.at(0).attributes('data-testid')).toBe('duo-home-embedded-chat');
    expect(sections.at(1).attributes('data-testid')).toBe('duo-home-sessions');
  });

  describe('when a surface fails to load', () => {
    it('shows the placeholder in place of the chat', async () => {
      createComponent({ stubs: { DuoHomeSessions } });
      await waitForPromises();

      expect(findChatPlaceholder().exists()).toBe(true);
      expect(findPrompt().exists()).toBe(false);
    });

    it('reports the feed unavailable and keeps the prompt centred', async () => {
      createComponent({ stubs: { DuoHomeChat } });
      await waitForPromises();

      expect(findLoadFailureFallback().emitted('sessions-unavailable')).toHaveLength(1);
      expect(findSessionsPane().isVisible()).toBe(false);
      expect(wrapper.classes()).toContain('is-centred');
    });
  });

  describe('rendering', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    const endTransition = (target, propertyName, type = 'transitionend') => {
      const event = new Event(type, { bubbles: true });
      Object.defineProperty(event, 'propertyName', { value: propertyName });
      target.dispatchEvent(event);
    };

    // What the disable_animations stylesheet leaves on the element.
    const switchOffTransitionsOn = (target) => {
      const { getComputedStyle } = window;
      jest
        .spyOn(window, 'getComputedStyle')
        .mockImplementation((element) =>
          element === target ? { transitionDuration: '0s' } : getComputedStyle(element),
        );
    };

    it('renders the embedded chat instead of the placeholder', () => {
      expect(findPrompt().exists()).toBe(true);
      expect(findEmbeddedChat().exists()).toBe(true);
      expect(findChatPlaceholder().exists()).toBe(false);
    });

    it('keeps the idle prompt content-sized at the top of the column', () => {
      expect(findPrompt().classes()).not.toContain('gl-grow');
      expect(findEmbeddedChat().classes()).not.toContain('gl-grow');
      expect(wrapper.classes()).not.toContain('is-chatting');
    });

    it('grows the chat to fill the column once a chat starts', async () => {
      findEmbeddedChat().vm.$emit('chat-started');
      await nextTick();

      expect(findPrompt().classes()).toContain('gl-grow');
      expect(findEmbeddedChat().classes()).toContain('gl-grow');
      expect(wrapper.classes()).toContain('is-chatting');
    });

    describe("the composer's travel", () => {
      const composer = () => wrapper.find('.agentic-chat-input').element;

      // The page as it stood when the inverted position was committed.
      let inverted;

      const startChatTravelling = async () => {
        const tops = [200, 600];
        inverted = null;
        jest.spyOn(composer(), 'getBoundingClientRect').mockImplementation(() => {
          // Two reads measure the travel; the third commits the inverted position.
          if (!tops.length) {
            inverted = {
              classes: wrapper.classes(),
              offset: wrapper.element.style.getPropertyValue('--duo-home-travel-offset'),
            };
          }
          return { top: tops.shift() ?? 600 };
        });

        findEmbeddedChat().vm.$emit('chat-started');
        await waitForPromises();
      };

      it('does not travel again on later messages', async () => {
        await startChatTravelling();
        endTransition(composer(), 'transform');
        await nextTick();

        // The chat emits chat-started for every user message, so a second send
        // must not move the page a second time.
        findEmbeddedChat().vm.$emit('chat-started');
        await waitForPromises();

        expect(wrapper.classes()).not.toContain('is-travelling');
        expect(wrapper.classes()).not.toContain('is-travel-inverted');
      });

      it('marks the column as travelling so the inverted transcript is clipped', async () => {
        await startChatTravelling();

        expect(wrapper.classes()).toContain('is-travelling');
      });

      it('draws the travel back by the measured distance before releasing it', async () => {
        await startChatTravelling();

        // The composer was 400px higher before the layout changed.
        expect(inverted).toEqual({
          classes: expect.arrayContaining(['is-travelling', 'is-travel-inverted']),
          offset: '-400px',
        });
        expect(wrapper.classes()).not.toContain('is-travel-inverted');
        expect(wrapper.element.style.getPropertyValue('--duo-home-travel-offset')).toBe('');
      });

      it('releases the column once the composer lands', async () => {
        await startChatTravelling();

        endTransition(composer(), 'transform');
        await nextTick();

        expect(wrapper.classes()).not.toContain('is-travelling');
      });

      it('releases the column when the travel is interrupted', async () => {
        await startChatTravelling();

        endTransition(composer(), 'transform', 'transitioncancel');
        await nextTick();

        expect(wrapper.classes()).not.toContain('is-travelling');
      });

      it('releases the column at once when transitions are switched off', async () => {
        switchOffTransitionsOn(composer());

        await startChatTravelling();

        expect(wrapper.classes()).not.toContain('is-travelling');
      });

      it('keeps travelling when a control inside the composer ends its own transition', async () => {
        await startChatTravelling();

        // transitionend bubbles, so an inner control finishing a focus or colour
        // transition must not be mistaken for the composer arriving.
        const inner = document.createElement('button');
        composer().appendChild(inner);
        endTransition(inner, 'border-color');
        await nextTick();

        expect(wrapper.classes()).toContain('is-travelling');
      });

      it('never withholds the transcript when motion is reduced', async () => {
        jest.spyOn(window, 'matchMedia').mockReturnValue({ matches: true });
        createComponent();
        await waitForPromises();

        findEmbeddedChat().vm.$emit('chat-started');
        await nextTick();

        expect(wrapper.classes()).toContain('is-chatting');
        expect(wrapper.classes()).not.toContain('is-travelling');
      });
    });

    it('falls back to the placeholder when the chat reports itself unavailable', async () => {
      findEmbeddedChat().vm.$emit('chat-unavailable');
      await nextTick();

      expect(findChatPlaceholder().exists()).toBe(true);
      expect(findPrompt().exists()).toBe(false);
    });

    it('renders the sessions feed in a labelled region below the prompt', () => {
      expect(findSessionsPane().attributes('aria-label')).toBe('Sessions');
      expect(findEmbeddedSessions().exists()).toBe(true);
    });

    describe('when no session needs the user', () => {
      it('hides the feed and centres the prompt', async () => {
        findEmbeddedSessions().vm.$emit('sessions-count', 0);
        await nextTick();

        expect(findSessionsPane().isVisible()).toBe(false);
        expect(wrapper.classes()).toContain('is-centred');
      });

      it('does the same when the feed reports itself unavailable', async () => {
        findEmbeddedSessions().vm.$emit('sessions-count', 2);
        findEmbeddedSessions().vm.$emit('sessions-unavailable');
        await nextTick();

        expect(findSessionsPane().isVisible()).toBe(false);
        expect(wrapper.classes()).toContain('is-centred');
      });
    });

    describe('when sessions need the user', () => {
      beforeEach(async () => {
        findEmbeddedSessions().vm.$emit('sessions-count', 2);
        await nextTick();
      });

      it('shows the feed under the prompt', () => {
        expect(findSessionsPane().isVisible()).toBe(true);
        expect(wrapper.classes()).not.toContain('is-centred');
      });

      it('recovers the feed when the adapter reports it available again', async () => {
        findEmbeddedSessions().vm.$emit('sessions-unavailable');
        await nextTick();
        findEmbeddedSessions().vm.$emit('sessions-available');
        await nextTick();

        expect(findSessionsPane().isVisible()).toBe(true);
      });
    });

    describe("the prompt's glide when sessions land", () => {
      // The page as it stood when the inverted position was committed.
      let inverted;

      const landSessions = async (count, tops) => {
        inverted = null;
        jest.spyOn(findPrompt().element, 'getBoundingClientRect').mockImplementation(() => {
          // Two reads measure the glide; the third commits the inverted position.
          if (!tops.length) {
            inverted = {
              classes: wrapper.classes(),
              offset: wrapper.element.style.getPropertyValue('--duo-home-settle-offset'),
            };
          }
          return { top: tops.shift() ?? 0 };
        });

        findEmbeddedSessions().vm.$emit('sessions-count', count);
        await waitForPromises();
      };

      it('draws the prompt back to the centre before releasing it to the top', async () => {
        await landSessions(2, [400, 100]);

        expect(inverted).toEqual({
          classes: expect.arrayContaining(['is-settling', 'is-settle-inverted']),
          offset: '300px',
        });
        expect(wrapper.classes()).not.toContain('is-settle-inverted');
        expect(wrapper.element.style.getPropertyValue('--duo-home-settle-offset')).toBe('');
      });

      it('glides back to the centre when the last session clears', async () => {
        await landSessions(2, [400, 100]);
        endTransition(findPrompt().element, 'transform');

        await landSessions(0, [100, 400]);

        expect(inverted.offset).toBe('-300px');
      });

      it.each(['transitionend', 'transitioncancel'])(
        "releases the page on the prompt's own %s",
        async (type) => {
          await landSessions(2, [400, 100]);

          endTransition(findPrompt().element, 'transform', type);
          await nextTick();

          expect(wrapper.classes()).not.toContain('is-settling');
        },
      );

      it('keeps settling when a control inside the prompt ends its own transition', async () => {
        await landSessions(2, [400, 100]);

        endTransition(findEmbeddedChat().element, 'opacity');
        await nextTick();

        expect(wrapper.classes()).toContain('is-settling');
      });

      it('releases the page at once when transitions are switched off', async () => {
        switchOffTransitionsOn(findPrompt().element);

        await landSessions(2, [400, 100]);

        expect(wrapper.classes()).not.toContain('is-settling');
      });

      it('stays put when the count does not change the layout', async () => {
        await landSessions(2, [400, 100]);
        endTransition(findPrompt().element, 'transform');

        await landSessions(3, [100, 100]);

        expect(wrapper.classes()).not.toContain('is-settling');
        expect(inverted).toBeNull();
      });

      it('moves straight to the top when motion is reduced', async () => {
        jest.spyOn(window, 'matchMedia').mockReturnValue({ matches: true });
        createComponent();
        await waitForPromises();

        await landSessions(2, [400, 100]);

        expect(wrapper.classes()).not.toContain('is-centred');
        expect(wrapper.classes()).not.toContain('is-settling');
      });
    });

    describe('distraction-free mode once a chat starts', () => {
      beforeEach(async () => {
        findEmbeddedChat().vm.$emit('chat-started');
        await nextTick();
      });

      it('clears the sessions feed', () => {
        expect(findSessionsPane().exists()).toBe(false);
        expect(findEmbeddedSessions().exists()).toBe(false);
        expect(wrapper.classes()).not.toContain('is-centred');
      });

      it('keeps the chat as the only column content with the sr-only page heading', () => {
        expect(findEmbeddedChat().exists()).toBe(true);
        expect(findColumn().findAll('section')).toHaveLength(1);
        expect(findBaseLayout().props('heading')).toBe('GitLab Duo home');
      });

      it('returns to the landing page when the thread is emptied', async () => {
        findEmbeddedChat().vm.$emit('chat-cleared');
        await nextTick();

        expect(wrapper.classes()).not.toContain('is-chatting');
        expect(findSessionsPane().exists()).toBe(true);
      });
    });

    it('ignores a cleared thread before any chat starts', async () => {
      findEmbeddedChat().vm.$emit('chat-cleared');
      await nextTick();

      expect(wrapper.classes()).not.toContain('is-chatting');
      expect(findSessionsPane().exists()).toBe(true);
    });
  });

  it('carries the page class on the root element', () => {
    createComponent();

    expect(wrapper.classes()).toContain('duo-home-app');
  });
});
