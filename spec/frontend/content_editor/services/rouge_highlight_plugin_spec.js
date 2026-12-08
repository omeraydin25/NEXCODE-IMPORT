import { builders } from 'prosemirror-test-builder';
import CodeBlockHighlight from '~/content_editor/extensions/code_block_highlight';
import Diagram from '~/content_editor/extensions/diagram';
import Frontmatter from '~/content_editor/extensions/frontmatter';
import {
  CACHE_LIMIT,
  REQUEST_INTERVAL_MS,
  buildMarkdown,
  cacheRenderedCodeBlocks,
  parseRenderedBlocks,
} from '~/content_editor/services/rouge_highlight_plugin';
import waitForPromises from 'helpers/wait_for_promises';
import { createTestEditor } from '../test_utils';

jest.mock('~/content_editor/services/code_block_language_loader');
jest.mock('lodash-es', () => jest.requireActual('lodash-es'));

const renderedCodeBlock = (lang, lineHtml) =>
  `<div class="gl-relative markdown-code-block js-markdown-code"><pre data-canonical-lang="${lang}" class="code highlight js-syntax-highlight language-${lang}"><code><span id="LC1" class="line" lang="${lang}">${lineHtml}</span></code></pre><copy-code></copy-code></div>`;

const JS_LINE_HTML =
  '<span class="kd">const</span> <span class="nx">a</span> <span class="o">=</span> <span class="mi">1</span>';

describe('content_editor/services/rouge_highlight_plugin', () => {
  beforeEach(() => {
    window.gon.features = { richTextEditorRougeHighlighting: true };
  });

  describe('buildMarkdown', () => {
    it('separates each block with a marker paragraph', () => {
      expect(
        buildMarkdown([
          { language: 'ruby', text: 'puts 1' },
          { language: 'javascript', text: 'const a = 1' },
        ]),
      ).toBe(
        'gl-rouge-block-0\n\n```ruby\nputs 1\n```\n\ngl-rouge-block-1\n\n```javascript\nconst a = 1\n```',
      );
    });

    it('uses a fence longer than any backtick run in the code', () => {
      expect(buildMarkdown([{ language: 'markdown', text: '````\ncode\n````' }])).toBe(
        'gl-rouge-block-0\n\n`````markdown\n````\ncode\n````\n`````',
      );
    });
  });

  describe('parseRenderedBlocks', () => {
    it('returns the text and Rouge tokens of each block, skipping line wrappers', () => {
      const html = `<p>gl-rouge-block-0</p>${renderedCodeBlock('javascript', JS_LINE_HTML)}`;

      expect(parseRenderedBlocks(html, 1)).toEqual([
        {
          text: 'const a = 1',
          tokens: [
            { from: 0, to: 5, className: 'kd' },
            { from: 6, to: 7, className: 'nx' },
            { from: 8, to: 9, className: 'o' },
            { from: 10, to: 11, className: 'mi' },
          ],
        },
      ]);
    });

    it('returns null for blocks that do not render as highlighted code', () => {
      const html = `<p>gl-rouge-block-0</p><pre class="js-render-mermaid">graph TD</pre><p>gl-rouge-block-1</p>${renderedCodeBlock('javascript', JS_LINE_HTML)}`;

      expect(parseRenderedBlocks(html, 2)).toEqual([
        null,
        expect.objectContaining({ text: 'const a = 1' }),
      ]);
    });
  });

  describe('cacheRenderedCodeBlocks', () => {
    it('caches the Rouge tokens of each highlighted block by language and text', () => {
      const cache = new Map();

      cacheRenderedCodeBlocks(
        cache,
        `${renderedCodeBlock('javascript', JS_LINE_HTML)}<pre class="code highlight"><code>plain</code></pre>`,
      );

      expect([...cache]).toEqual([
        [
          'javascript\nconst a = 1',
          [
            { from: 0, to: 5, className: 'kd' },
            { from: 6, to: 7, className: 'nx' },
            { from: 8, to: 9, className: 'o' },
            { from: 10, to: 11, className: 'mi' },
          ],
        ],
      ]);
    });
  });

  describe('when used by the code block extension', () => {
    let tiptapEditor;
    let renderMarkdown;
    let doc;
    let codeBlock;

    const rougeDecorations = () => {
      const plugin = tiptapEditor.state.plugins.find((p) => p.key.startsWith('rougeHighlight'));
      return plugin
        .getState(tiptapEditor.state)
        .find()
        .map(({ from, to, type }) => ({ from, to, className: type.attrs.class }));
    };

    const setCodeBlocks = async (...blocks) => {
      tiptapEditor.commands.setContent(
        doc(...blocks.map(([language, text]) => codeBlock({ language }, text))).toJSON(),
      );
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS);
      await waitForPromises();
    };

    const jsResponse = () => ({
      body: `<p>gl-rouge-block-0</p>${renderedCodeBlock('javascript', JS_LINE_HTML)}`,
    });

    const holdNextResponse = () => {
      let release;
      renderMarkdown.mockReturnValueOnce(
        new Promise((resolve) => {
          release = () => resolve(jsResponse());
        }),
      );
      return () => release();
    };

    const createEditor = (options = {}) => {
      tiptapEditor = createTestEditor({
        extensions: [CodeBlockHighlight.configure({ renderMarkdown, ...options })],
      });
      ({ doc, codeBlock } = builders(tiptapEditor.schema));
    };

    beforeEach(() => {
      jest.useFakeTimers({ legacyFakeTimers: false });
      renderMarkdown = jest.fn().mockResolvedValue(jsResponse());
      createEditor();
    });

    afterEach(() => {
      tiptapEditor.destroy();
    });

    it('waits for the request interval before requesting tokens', () => {
      tiptapEditor.commands.setContent(doc(codeBlock({ language: 'javascript' }, 'a')).toJSON());
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS - 1);

      expect(renderMarkdown).not.toHaveBeenCalled();

      jest.advanceTimersByTime(1);

      expect(renderMarkdown).toHaveBeenCalledTimes(1);
    });

    it('requests tokens at most once per interval while a block is edited', async () => {
      await setCodeBlocks(['javascript', 'a']);

      tiptapEditor.commands.insertContentAt(2, 'b');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS / 2);
      tiptapEditor.commands.insertContentAt(3, 'c');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS / 2 - 1);

      expect(renderMarkdown).toHaveBeenCalledTimes(1);

      jest.advanceTimersByTime(1);

      expect(renderMarkdown).toHaveBeenCalledTimes(2);
      expect(renderMarkdown).toHaveBeenLastCalledWith(
        'gl-rouge-block-0\n\n```javascript\nabc\n```',
      );

      tiptapEditor.commands.insertContentAt(4, 'd');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS - 1);

      expect(renderMarkdown).toHaveBeenCalledTimes(2);
    });

    it('uses the tokens cached from the rendered document without a request', async () => {
      const rougeHighlightCache = new Map();
      cacheRenderedCodeBlocks(rougeHighlightCache, renderedCodeBlock('javascript', JS_LINE_HTML));
      tiptapEditor.destroy();
      createEditor({ rougeHighlightCache });

      await setCodeBlocks(['javascript', 'const a = 1']);

      expect(renderMarkdown).not.toHaveBeenCalled();
      expect(rougeDecorations()).toHaveLength(4);
    });

    it('batches all changed blocks into one request', async () => {
      await setCodeBlocks(['javascript', 'const a = 1'], ['ruby', 'puts 1']);

      expect(renderMarkdown).toHaveBeenCalledTimes(1);
      expect(renderMarkdown).toHaveBeenCalledWith(
        'gl-rouge-block-0\n\n```javascript\nconst a = 1\n```\n\ngl-rouge-block-1\n\n```ruby\nputs 1\n```',
      );
    });

    it('does not request a block again while its request is in flight', async () => {
      const release = holdNextResponse();
      tiptapEditor.commands.setContent(
        doc(codeBlock({ language: 'javascript' }, 'const a = 1')).toJSON(),
      );
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS);

      tiptapEditor.commands.insertContentAt(0, '<p>Intro</p>');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS);

      expect(renderMarkdown).toHaveBeenCalledTimes(1);

      release();
      await waitForPromises();

      expect(rougeDecorations()).toHaveLength(4);
    });

    it('keeps the existing colors on an edited block until its new tokens arrive', async () => {
      await setCodeBlocks(['javascript', 'const a = 1']);
      holdNextResponse();

      tiptapEditor.commands.insertContentAt(12, '2');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS);

      expect(renderMarkdown).toHaveBeenCalledTimes(2);
      expect(rougeDecorations()).toEqual([
        { from: 1, to: 6, className: 'kd' },
        { from: 7, to: 8, className: 'nx' },
        { from: 9, to: 10, className: 'o' },
        { from: 11, to: 12, className: 'mi' },
      ]);
    });

    it('decorates a block whose non-ASCII spaces the server renders as plain spaces', async () => {
      await setCodeBlocks(['javascript', 'const\u00A0a = 1']);

      expect(rougeDecorations()).toHaveLength(4);
    });

    it('replaces the lowlight plugin', () => {
      expect(tiptapEditor.state.plugins).not.toContainEqual(
        expect.objectContaining({ key: expect.stringContaining('lowlight') }),
      );
    });

    it('decorates the code block with the tokens Rouge renders', async () => {
      await setCodeBlocks(['javascript', 'const a = 1']);

      expect(renderMarkdown).toHaveBeenCalledTimes(1);
      expect(renderMarkdown).toHaveBeenCalledWith(
        'gl-rouge-block-0\n\n```javascript\nconst a = 1\n```',
      );
      expect(rougeDecorations()).toEqual([
        { from: 1, to: 6, className: 'kd' },
        { from: 7, to: 8, className: 'nx' },
        { from: 9, to: 10, className: 'o' },
        { from: 11, to: 12, className: 'mi' },
      ]);
    });

    it('requests identical blocks only once', async () => {
      await setCodeBlocks(['javascript', 'const a = 1'], ['javascript', 'const a = 1']);

      expect(renderMarkdown).toHaveBeenCalledTimes(1);
      expect(rougeDecorations()).toHaveLength(8);
    });

    it.each([null, 'plaintext'])(
      'does not request blocks with the %s language',
      async (language) => {
        await setCodeBlocks([language, 'plain text']);

        expect(renderMarkdown).not.toHaveBeenCalled();
      },
    );

    it('evicts cached blocks that left the document once the cache is full', async () => {
      const blocks = Array.from({ length: CACHE_LIMIT }, (_, index) => ['javascript', `${index}`]);

      await setCodeBlocks(...blocks);
      await setCodeBlocks(['javascript', 'new']);
      await setCodeBlocks(['javascript', '0'], ['javascript', '1']);

      expect(renderMarkdown).toHaveBeenCalledTimes(3);
      expect(renderMarkdown).toHaveBeenLastCalledWith('gl-rouge-block-0\n\n```javascript\n0\n```');
    });

    it('does not evict cached blocks that are still in the document', async () => {
      const blocks = Array.from({ length: CACHE_LIMIT + 1 }, (_, index) => [
        'javascript',
        `${index}`,
      ]);

      await setCodeBlocks(...blocks);
      tiptapEditor.commands.insertContentAt(0, '<p>Intro</p>');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS);
      await waitForPromises();

      expect(renderMarkdown).toHaveBeenCalledTimes(1);
    });

    it('does not decorate a block when the rendered text differs', async () => {
      await setCodeBlocks(['javascript', 'const b = 2']);

      expect(rougeDecorations()).toEqual([]);
    });

    it('does not decorate a block when rendering fails, and retries on the next edit', async () => {
      renderMarkdown.mockRejectedValueOnce(new Error());

      await setCodeBlocks(['javascript', 'const a = 1']);

      expect(rougeDecorations()).toEqual([]);

      tiptapEditor.commands.insertContentAt(0, '<p>Intro</p>');
      jest.advanceTimersByTime(REQUEST_INTERVAL_MS);
      await waitForPromises();

      expect(renderMarkdown).toHaveBeenCalledTimes(2);
      expect(rougeDecorations()).toHaveLength(4);
    });

    it('removes the decorations when the language is removed', async () => {
      await setCodeBlocks(['javascript', 'const a = 1']);
      tiptapEditor.commands.setContent(doc(codeBlock({ language: null }, 'const a = 1')).toJSON());

      expect(rougeDecorations()).toEqual([]);
    });
  });

  describe.each`
    extension             | name             | usesRouge
    ${CodeBlockHighlight} | ${'code block'}  | ${true}
    ${Frontmatter}        | ${'frontmatter'} | ${true}
    ${Diagram}            | ${'diagram'}     | ${false}
  `('for the $name extension', ({ extension, usesRouge }) => {
    it(`${usesRouge ? 'uses Rouge' : 'keeps lowlight'} when renderMarkdown is available`, () => {
      const editor = createTestEditor({
        extensions: [extension.configure({ renderMarkdown: jest.fn() })],
      });
      const keys = editor.state.plugins.map(({ key }) => key);

      expect(keys.some((key) => key.startsWith('rougeHighlight'))).toBe(usesRouge);
      expect(keys.some((key) => key.startsWith('lowlight'))).toBe(!usesRouge);

      editor.destroy();
    });
  });

  it('keeps lowlight when the feature flag is disabled', () => {
    window.gon.features = { richTextEditorRougeHighlighting: false };
    const editor = createTestEditor({
      extensions: [CodeBlockHighlight.configure({ renderMarkdown: jest.fn() })],
    });
    const keys = editor.state.plugins.map(({ key }) => key);

    expect(keys.some((key) => key.startsWith('rougeHighlight'))).toBe(false);
    expect(keys.some((key) => key.startsWith('lowlight'))).toBe(true);

    editor.destroy();
  });
});
