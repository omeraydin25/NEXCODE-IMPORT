import { throttle, uniqBy } from 'lodash-es';
import { Plugin, PluginKey } from '@tiptap/pm/state';
import { Decoration, DecorationSet } from '@tiptap/pm/view';

export const REQUEST_INTERVAL_MS = 1000;
export const CACHE_LIMIT = 200;
const MARKER_PREFIX = 'gl-rouge-block-';
const MARKER_REGEX = new RegExp(`^${MARKER_PREFIX}(\\d+)$`);

// Keep in sync with Gitlab::Unicode::NON_ASCII_SPACE_REGEXP:
// Rouge::Formatters::HTMLGitlab replaces these characters with spaces.
const NON_ASCII_SPACES = /[\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]/g;

const cacheKey = ({ language, text }) => `${language}\n${text}`;

export const isRougeHighlightEnabled = () =>
  Boolean(window.gon?.features?.richTextEditorRougeHighlighting);

export const extractLanguage = (element) =>
  element.dataset.canonicalLang ?? element.getAttribute('lang');

const normalizeText = (text) => text.replace(/\n$/, '').replace(NON_ASCII_SPACES, ' ');

const fenceFor = (text) => {
  const longestRun = Math.max(0, ...(text.match(/`+/g) || []).map((run) => run.length));
  return '`'.repeat(Math.max(3, longestRun + 1));
};

export const buildMarkdown = (blocks) =>
  blocks
    .map(({ language, text }, index) => {
      const fence = fenceFor(text);
      return `${MARKER_PREFIX}${index}\n\n${fence}${language}\n${text}\n${fence}`;
    })
    .join('\n\n');

const tokensFromCode = (code) => {
  const tokens = [];
  const walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT);
  let offset = 0;

  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const { length } = node.textContent;
    let element = node.parentElement;
    while (element !== code && element.classList.contains('line')) element = element.parentElement;

    if (element !== code && element.className) {
      tokens.push({ from: offset, to: offset + length, className: element.className });
    }
    offset += length;
  }

  return { text: code.textContent, tokens };
};

export const parseRenderedBlocks = (html, count) => {
  const { body } = new DOMParser().parseFromString(html, 'text/html');
  const results = new Array(count).fill(null);
  let current = null;

  body.querySelectorAll('p, pre').forEach((element) => {
    if (element.tagName === 'P') {
      const match = element.textContent.trim().match(MARKER_REGEX);
      current = match ? Number(match[1]) : null;
      return;
    }

    const code = element.querySelector('code');
    if (current !== null && current < count && element.classList.contains('highlight') && code) {
      results[current] = tokensFromCode(code);
    }
    current = null;
  });

  return results;
};

export const cacheRenderedCodeBlocks = (cache, html) => {
  const { body } = new DOMParser().parseFromString(html, 'text/html');

  body.querySelectorAll('pre.code.highlight').forEach((pre) => {
    const code = pre.querySelector('code');
    const language = extractLanguage(pre);
    if (!code || !language) return;

    const { text, tokens } = tokensFromCode(code);
    cache.set(cacheKey({ language, text }), tokens);
  });
};

const findCodeBlocks = (doc, typeName) => {
  const blocks = [];
  doc.descendants((node, pos) => {
    if (node.type.name !== typeName) return true;
    blocks.push({ node, pos, language: node.attrs.language, text: node.textContent });
    return false;
  });
  return blocks;
};

const touchesCodeBlock = (tr, typeName) => {
  const { doc } = tr;
  const ranges = [];

  tr.steps.forEach((step, index) => {
    const rest = tr.mapping.slice(index + 1);
    const map = (pos, assoc) => rest.mapResult(pos, assoc).pos;
    step.getMap().forEach((...range) => {
      const [, , newStart, newEnd] = range;
      ranges.push([map(newStart, -1), map(newEnd, 1)]);
    });
    if (typeof step.pos === 'number') ranges.push([map(step.pos, -1), map(step.pos, 1)]);
  });

  return ranges.some(([from, to]) => {
    let found = false;
    doc.nodesBetween(Math.max(0, from - 1), Math.min(doc.content.size, to + 1), (node) => {
      if (node.type.name === typeName) found = true;
      return !found;
    });
    return found;
  });
};

export const createRougeHighlightPlugin = ({ name, renderMarkdown, cache = new Map() }) => {
  const pluginKey = new PluginKey('rougeHighlight');
  const pending = new Set();
  let activeView = null;

  const isHighlightable = (block) =>
    Boolean(block.language && block.language !== 'plaintext' && block.text);

  const pruneCache = (doc) => {
    if (cache.size <= CACHE_LIMIT) return;

    const keysInDoc = new Set();
    doc.descendants((node) => {
      if (!node.type.spec.code) return true;
      keysInDoc.add(cacheKey({ language: node.attrs.language, text: node.textContent }));
      return false;
    });
    for (const key of cache.keys()) {
      if (cache.size <= CACHE_LIMIT) break;
      if (!keysInDoc.has(key)) cache.delete(key);
    }
  };

  const buildDecorations = (doc, previous) => {
    const decorations = findCodeBlocks(doc, name).flatMap((block) => {
      if (!isHighlightable(block)) return [];

      const key = cacheKey(block);
      // eslint-disable-next-line unicorn/no-array-callback-reference -- ProseMirror DecorationSet range.
      if (!cache.has(key)) return previous.find(block.pos, block.pos + block.node.nodeSize);

      return (cache.get(key) || []).map(({ from, to, className }) =>
        Decoration.inline(block.pos + 1 + from, block.pos + 1 + to, { class: className }),
      );
    });

    return DecorationSet.create(doc, decorations);
  };

  return new Plugin({
    key: pluginKey,
    state: {
      init: (_, { doc }) => buildDecorations(doc, DecorationSet.empty),
      apply: (tr, decorations) => {
        // eslint-disable-next-line unicorn/no-array-callback-reference -- ProseMirror maps document positions.
        const mapped = decorations.map(tr.mapping, tr.doc);
        return tr.getMeta(pluginKey) || (tr.docChanged && touchesCodeBlock(tr, name))
          ? buildDecorations(tr.doc, mapped)
          : mapped;
      },
    },
    props: {
      decorations(state) {
        return this.getState(state);
      },
    },
    view(editorView) {
      activeView = editorView;

      const highlightMissingBlocks = throttle(
        async () => {
          if (activeView !== editorView) return;

          const blocks = uniqBy(
            findCodeBlocks(editorView.state.doc, name).filter((block) => {
              const key = cacheKey(block);
              return isHighlightable(block) && !cache.has(key) && !pending.has(key);
            }),
            cacheKey,
          );
          if (!blocks.length) return;

          const keys = blocks.map((block) => cacheKey(block));
          keys.forEach((key) => pending.add(key));

          try {
            const { body } = await renderMarkdown(buildMarkdown(blocks));
            const results = parseRenderedBlocks(body, blocks.length);

            blocks.forEach((block, index) => {
              const result = results[index];
              const matches = result && normalizeText(result.text) === normalizeText(block.text);
              cache.set(keys[index], matches ? result.tokens : null);
            });
          } catch {
            return;
          } finally {
            keys.forEach((key) => pending.delete(key));
          }

          if (!activeView) return;
          pruneCache(activeView.state.doc);
          activeView.dispatch(activeView.state.tr.setMeta(pluginKey, true));
        },
        REQUEST_INTERVAL_MS,
        { leading: false },
      );

      highlightMissingBlocks();

      return {
        update: (view, prevState) => {
          if (view.state.doc !== prevState.doc) highlightMissingBlocks();
        },
        destroy: () => {
          if (activeView === editorView) activeView = null;
          highlightMissingBlocks.cancel();
        },
      };
    },
  });
};
