import { nextTick } from 'vue';
import { shallowMount } from '@vue/test-utils';
import SandboxedMermaid from '~/behaviors/components/sandboxed_mermaid.vue';
import { visitUrl } from '~/lib/utils/url_utility';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

describe('SandboxedMermaid', () => {
  let wrapper;

  const href = 'https://docs.gitlab.com/user/markdown/';

  const findIframe = () => wrapper.find('iframe[src*="/-/sandbox/mermaid"]');

  const createComponent = () => {
    wrapper = shallowMount(SandboxedMermaid, {
      propsData: { source: 'graph LR' },
      attachTo: document.body,
    });
  };

  const receiveMessage = async (data, { origin = 'null', source } = {}) => {
    window.dispatchEvent(
      new MessageEvent('message', {
        data,
        origin,
        source: source !== undefined ? source : findIframe().element.contentWindow,
      }),
    );
    await nextTick();
  };

  beforeEach(() => {
    createComponent();
  });

  it('sets the iframe height from a valid message', async () => {
    expect(findIframe().attributes('height')).toBe('10');

    await receiveMessage({ h: 500, w: 800 });

    expect(findIframe().attributes('height')).toBe('510');
  });

  // Exhaustive natural width cases live in render_sandboxed_mermaid_spec.js; this just checks the wiring.
  describe('when the diagram reports a natural width', () => {
    const findNaturalWidth = () =>
      findIframe().element.style.getPropertyValue('--mermaid-natural-width');

    beforeEach(async () => {
      await receiveMessage({ h: 50, w: 500, nw: 1216 });
    });

    it('sets the natural diagram width on the iframe', () => {
      expect(findNaturalWidth()).toBe('1216px');
      expect(findIframe().attributes('height')).toBe('60');
    });

    describe('when a later render reports no natural width', () => {
      beforeEach(async () => {
        await receiveMessage({ h: 50, w: 500 });
      });

      it('clears the natural width', () => {
        expect(findNaturalWidth()).toBe('');
      });
    });
  });

  // Exhaustive height payload cases live in render_sandboxed_mermaid_spec.js; this just checks the wiring.
  it('ignores a message with an invalid height payload', async () => {
    expect(findIframe().attributes('height')).toBe('10');

    await receiveMessage({ h: 500, w: 800 });
    await receiveMessage({
      command: 'registerAsChildFrameAck',
      remoteFrameId: '4547d9da50e1d06103b42b3e2a64ee86',
    });

    expect(findIframe().attributes('height')).toBe('510');
  });

  describe('diagram source delivery', () => {
    let postMessageSpy;

    const postedSources = () => postMessageSpy.mock.calls.map(([{ source }]) => source);

    beforeEach(() => {
      postMessageSpy = jest.spyOn(findIframe().element.contentWindow, 'postMessage');
    });

    describe('when the iframe loads', () => {
      beforeEach(async () => {
        await findIframe().trigger('load');
      });

      it('posts the current source to the iframe', () => {
        expect(postMessageSpy).toHaveBeenCalledWith({ source: 'graph LR', proxiedUrls: null }, '*');
      });
    });

    describe('when the source changes', () => {
      beforeEach(async () => {
        await wrapper.setProps({ source: 'graph TD' });
      });

      it('posts the new source to the iframe', () => {
        expect(postedSources()).toEqual(['graph TD']);
      });

      describe('and changes again before the iframe loads', () => {
        beforeEach(async () => {
          await wrapper.setProps({ source: 'graph RL' });
          await findIframe().trigger('load');
        });

        it('posts the current source once for the load', () => {
          expect(postedSources()).toEqual(['graph TD', 'graph RL', 'graph RL']);
        });
      });
    });
  });

  describe('link click messages from the sandboxed iframe', () => {
    it('opens an http(s) link in a new tab', async () => {
      await receiveMessage({ href });

      expect(visitUrl).toHaveBeenCalledWith(href, true);
    });

    // Exhaustive URL validation cases live in render_sandboxed_mermaid_spec.js; this just checks the wiring.
    it('does not open an unsafe URL', async () => {
      // eslint-disable-next-line no-script-url
      await receiveMessage({ href: 'javascript:alert(1)' });

      expect(visitUrl).not.toHaveBeenCalled();
    });
  });

  describe('sandbox message protocol', () => {
    it('treats a message with both link and height payloads as a link click', async () => {
      await receiveMessage({ href, h: 500 });

      expect(visitUrl).toHaveBeenCalledWith(href, true);
      expect(findIframe().attributes('height')).toBe('10');
    });

    it.each`
      description                      | overrides
      ${'an unexpected origin'}        | ${{ origin: 'https://evil.example.com' }}
      ${'an unexpected source window'} | ${{ source: window }}
    `('ignores messages from $description', async ({ overrides }) => {
      await receiveMessage({ href }, overrides);
      await receiveMessage({ h: 500, w: 800 }, overrides);

      expect(visitUrl).not.toHaveBeenCalled();
      expect(findIframe().attributes('height')).toBe('10');
    });
  });
});
