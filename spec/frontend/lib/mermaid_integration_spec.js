/**
 * Integration tests for mermaid module initialization
 * Verifies that the module properly integrates path initialization
 * with webpack public path via postMessage
 */
/* eslint-disable global-require */
import waitForPromises from 'helpers/wait_for_promises';

const mockMermaid = () => ({
  render: jest.fn().mockResolvedValue({ svg: '<svg></svg>' }),
  initialize: jest.fn(),
});

jest.mock('mermaid-v12', () => mockMermaid());

jest.mock('dompurify', () => ({
  sanitize: jest.fn(),
  addHook: jest.fn(),
}));

jest.mock('~/lib/logger');

[['mermaid_v12', 'mermaid-v12']].forEach(([entrypoint, mermaidModule]) => {
  describe(`${entrypoint} module - path validation integration`, () => {
    beforeEach(() => {
      jest.spyOn(window, 'addEventListener');
      jest.resetModules();

      const appDiv = document.createElement('div');
      appDiv.id = 'app';
      document.body.appendChild(appDiv);
    });

    afterEach(() => {
      document.getElementById('app')?.remove();
      window.addEventListener.mock.calls
        .filter(([type]) => ['message', 'resize'].includes(type))
        .forEach(([type, listener]) => window.removeEventListener(type, listener));
    });

    const loadMermaidAndPostMessage = () => {
      require(`~/lib/${entrypoint}`);

      window.dispatchEvent(
        new MessageEvent('message', {
          data: { source: 'graph TD' },
          origin: window.location.origin,
        }),
      );
    };

    it('initializes mermaid with the shared sandbox config', () => {
      const mermaid = require(mermaidModule);

      require(`~/lib/${entrypoint}`);

      expect(mermaid.initialize).toHaveBeenCalledWith(
        expect.objectContaining({
          theme: 'neutral',
          securityLevel: 'strict',
          flowchart: expect.objectContaining({ useMaxWidth: true, htmlLabels: true }),
        }),
      );
    });

    describe('when the parent posts a diagram source', () => {
      it("renders it through mermaid's render", async () => {
        const mermaid = require(mermaidModule);

        loadMermaidAndPostMessage();
        await waitForPromises();

        expect(mermaid.render).toHaveBeenCalledWith('mermaid', 'graph TD');
      });
    });

    describe('when the parent posts two diagram sources back to back', () => {
      let mermaid;
      let logError;
      let resolveFirstRender;
      let rejectFirstRender;

      const findAppSvg = () => document.querySelector('#app > svg');

      const postSource = (source) => {
        window.dispatchEvent(
          new MessageEvent('message', {
            data: { source, proxiedUrls: null },
            origin: window.location.origin,
          }),
        );
      };

      beforeEach(async () => {
        jest.spyOn(window.parent, 'postMessage').mockImplementation(() => {});
        mermaid = require(mermaidModule);
        logError = require('~/lib/logger').logError;
        mermaid.render.mockImplementationOnce(
          () =>
            new Promise((resolve, reject) => {
              resolveFirstRender = resolve;
              rejectFirstRender = reject;
            }),
        );

        require(`~/lib/${entrypoint}`);
        postSource('graph TD; First');
        postSource('graph TD; Second');
        await waitForPromises();
      });

      it('does not render the second while the first is pending', () => {
        expect(mermaid.render).toHaveBeenCalledTimes(1);
        expect(mermaid.render).toHaveBeenCalledWith('mermaid', 'graph TD; First');
      });

      describe('when the first render resolves', () => {
        let appSvgIdWhenSecondRenders;

        beforeEach(async () => {
          mermaid.render.mockImplementationOnce(() => {
            appSvgIdWhenSecondRenders = findAppSvg()?.id;
            return Promise.resolve({ svg: '<svg id="second"></svg>' });
          });

          resolveFirstRender({ svg: '<svg id="first"></svg>' });
          await waitForPromises();
        });

        it('inserts the first diagram before rendering the second', () => {
          expect(appSvgIdWhenSecondRenders).toBe('first');
        });

        it('renders and inserts the second diagram', () => {
          expect(mermaid.render).toHaveBeenLastCalledWith('mermaid', 'graph TD; Second');
          expect(findAppSvg().id).toBe('second');
        });
      });

      describe('when the first render fails', () => {
        const error = new Error('Parse error');

        beforeEach(async () => {
          mermaid.render.mockResolvedValueOnce({ svg: '<svg id="second"></svg>' });

          rejectFirstRender(error);
          await waitForPromises();
        });

        it('reports the failure', () => {
          expect(logError).toHaveBeenCalledWith(error);
        });

        it('renders and inserts the second diagram', () => {
          expect(mermaid.render).toHaveBeenLastCalledWith('mermaid', 'graph TD; Second');
          expect(findAppSvg().id).toBe('second');
        });
      });
    });

    describe('link click delegation', () => {
      let postMessageSpy;

      beforeEach(() => {
        postMessageSpy = jest.spyOn(window.parent, 'postMessage').mockImplementation(() => {});
      });

      const clickInApp = (html, { type = 'click', button = 0 } = {}) => {
        require(`~/lib/${entrypoint}`);

        const appDiv = document.getElementById('app');
        appDiv.innerHTML = html;

        const target = appDiv.querySelector('[data-testid="click-target"]') || appDiv;
        const event = new MouseEvent(type, { bubbles: true, cancelable: true, button });
        target.dispatchEvent(event);

        return event;
      };

      const href = 'https://docs.gitlab.com/user/markdown/';
      const anchorHtml = (attribute = 'href') =>
        `<svg><a ${attribute}="${href}"><text data-testid="click-target">link</text></a></svg>`;

      it.each`
        description                          | attribute       | options
        ${'a click on an href anchor'}       | ${'href'}       | ${{}}
        ${'a click on an xlink:href anchor'} | ${'xlink:href'} | ${{}}
        ${'a middle click on an anchor'}     | ${'href'}       | ${{ type: 'auxclick', button: 1 }}
      `(
        'delegates $description to the parent and prevents default navigation',
        ({ attribute, options }) => {
          const event = clickInApp(anchorHtml(attribute), options);

          expect(event.defaultPrevented).toBe(true);
          expect(postMessageSpy).toHaveBeenCalledWith({ href }, window.location.origin);
        },
      );

      it('does not delegate a right click on an anchor', () => {
        const event = clickInApp(anchorHtml(), { type: 'auxclick', button: 2 });

        expect(event.defaultPrevented).toBe(false);
        expect(postMessageSpy).not.toHaveBeenCalled();
      });

      it.each`
        description                    | html                                                                | defaultPrevented
        ${'a click outside an anchor'} | ${'<svg><text data-testid="click-target">no link</text></svg>'}     | ${false}
        ${'an anchor without an href'} | ${'<svg><a><text data-testid="click-target">link</text></a></svg>'} | ${true}
      `('does not post a message for $description', ({ html, defaultPrevented }) => {
        const event = clickInApp(html);

        expect(event.defaultPrevented).toBe(defaultPrevented);
        expect(postMessageSpy).not.toHaveBeenCalled();
      });
    });

    describe('rendered size message', () => {
      let postMessageSpy;

      beforeEach(() => {
        postMessageSpy = jest.spyOn(window.parent, 'postMessage').mockImplementation(() => {});
        jest.spyOn(document.documentElement, 'clientWidth', 'get').mockReturnValue(1000);
        jest.spyOn(document.getElementById('app'), 'clientWidth', 'get').mockReturnValue(984);
      });

      const renderDiagram = async (svg) => {
        const mermaid = require(mermaidModule);
        mermaid.render.mockResolvedValue({ svg });

        loadMermaidAndPostMessage(null);
        await waitForPromises();
      };

      it('sends the natural width plus the body margin for a diagram with a max-width', async () => {
        await renderDiagram('<svg style="max-width: 500px"></svg>');

        expect(postMessageSpy.mock.calls).toEqual([
          [{ h: 0, w: 0, nw: 516 }, window.location.origin],
        ]);
      });

      it('sends only the rendered size for a diagram without a max-width', async () => {
        await renderDiagram('<svg></svg>');

        expect(postMessageSpy.mock.calls).toEqual([[{ h: 0, w: 0 }, window.location.origin]]);
      });

      it('sends only the rendered size for a gantt chart, which takes its width from the iframe', async () => {
        await renderDiagram('<svg aria-roledescription="gantt" style="max-width: 500px"></svg>');

        expect(postMessageSpy.mock.calls).toEqual([[{ h: 0, w: 0 }, window.location.origin]]);
      });

      describe('when the iframe resizes', () => {
        beforeEach(async () => {
          await renderDiagram('<svg style="max-width: 500px"></svg>');
          postMessageSpy.mockClear();
        });

        it('sends the rendered size again when the width changed', () => {
          jest.spyOn(document.documentElement, 'clientWidth', 'get').mockReturnValue(1216);
          jest.spyOn(document.getElementById('app'), 'clientWidth', 'get').mockReturnValue(1200);
          window.dispatchEvent(new Event('resize'));

          expect(postMessageSpy.mock.calls).toEqual([
            [{ h: 0, w: 0, nw: 516 }, window.location.origin],
          ]);
        });

        it('does not send the size again when only the height changed', () => {
          window.dispatchEvent(new Event('resize'));

          expect(postMessageSpy).not.toHaveBeenCalled();
        });
      });
    });
  });
});

describe('mermaid initialization config', () => {
  const initializeConfig = (entrypoint, mermaidModule) => {
    const mermaid = require(mermaidModule);

    require(`~/lib/${entrypoint}`);

    return mermaid.initialize.mock.calls[0][0];
  };

  beforeEach(() => {
    jest.resetModules();
  });

  describe('mermaid_v12', () => {
    let config;

    beforeEach(() => {
      config = initializeConfig('mermaid_v12', 'mermaid-v12');
    });

    it('does not set a global layout, so mindmap and swimlane keep their own defaults', () => {
      expect(config).not.toHaveProperty('layout');
    });

    it('restores the classic look', () => {
      expect(config.look).toBe('classic');
    });

    it.each(['flowchart', 'state', 'class', 'er', 'requirement'])(
      'restores the dagre layout for %s diagrams',
      (diagramType) => {
        expect(config[diagramType].layout).toBe('dagre');
      },
    );

    it.each(['flowchart', 'state'])('restores v11 node sizing for %s diagrams', (diagramType) => {
      expect(config[diagramType]).toMatchObject({ minNodeWidth: 0, wrappingWidth: 200 });
    });

    it('keeps the shared flowchart config alongside the overrides', () => {
      expect(config.flowchart).toMatchObject({ useMaxWidth: true, htmlLabels: true });
    });
  });
});

describe('mermaid DOMPurify instance', () => {
  it.each(['mermaid-v12'])(
    '%s resolves the same DOMPurify the sandbox registers its hooks on',
    (mermaidModule) => {
      const mermaidPackageJson = require.resolve(`${mermaidModule}/package.json`);

      expect(require.resolve('dompurify', { paths: [mermaidPackageJson] })).toBe(
        require.resolve('dompurify'),
      );
    },
  );
});
