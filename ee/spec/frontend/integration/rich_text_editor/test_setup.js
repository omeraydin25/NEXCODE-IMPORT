import { ignoreConsoleMessages } from 'helpers/console_watcher';
import { initEmojiMock, clearEmojiMock } from 'helpers/emoji';
import waitForPromises from 'helpers/wait_for_promises';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import {
  findButtonByLabel,
  screen,
  setInputValue,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { setFeatureFlags } from 'ee_jest/integration/helpers/setup_utils';
import { createPortalElement } from 'ee_jest/integration/work_items/test_helpers';
import { mountWorkItemCreatePage } from 'ee_jest/integration/work_items/test_setup';
import { installRichTextEditorHandlers } from 'ee_jest/integration/rich_text_editor/handlers';
import { mountWikiEditPage } from 'ee_jest/integration/wikis/test_setup';

export const ignoreTiptapWarnings = () =>
  ignoreConsoleMessages([
    /^%ctippy\.js[\s\S]*(?:(?:hide|show|setProps)\(\) was called on a |destroy\(\) was called on an already-)destroyed instance/,
  ]);

let findEditorRoot = () => document.body;

const withinEditorRoot = () => {
  const root = findEditorRoot();
  return root ? within(root) : null;
};

export const scopeEditorTo = (finder) => {
  beforeEach(() => {
    findEditorRoot = finder;
  });

  afterEach(() => {
    findEditorRoot = () => document.body;
  });
};

export const bootWorkItemCreateHost = async () => {
  installRichTextEditorHandlers();
  setFeatureFlags({ markdownPlaceholders: true, richTextEditorRougeHighlighting: true });
  await initEmojiMock();
  await apolloProvider.defaultClient.cache.reset();
  await mountWorkItemCreatePage();
};

export const useWorkItemCreateHost = () => {
  ignoreTiptapWarnings();

  beforeAll(async () => {
    createPortalElement();
    await import('~/content_editor/components/content_editor.vue');
  });

  afterEach(() => {
    clearEmojiMock();
  });
};

export const useWikiEditHost = ({ page, autocompleteSources }) => {
  ignoreTiptapWarnings();
  scopeEditorTo(() => document.querySelector('.wiki-form'));

  beforeEach(async () => {
    installRichTextEditorHandlers();
    await initEmojiMock();
    mountWikiEditPage({ page, autocompleteSources });
  });

  afterEach(() => {
    clearEmojiMock();
  });
};

export const stubUnsupportedExecCommand = () => {
  beforeEach(() => {
    document.execCommand = () => false;
  });

  afterEach(() => {
    delete document.execCommand;
  });
};

export const findModeSwitcher = () =>
  withinEditorRoot()?.queryByTestId('editing-mode-switcher') ?? null;

export const findContentEditor = () =>
  withinEditorRoot()
    ?.queryByTestId('content-editor')
    ?.querySelector('.ProseMirror[contenteditable]') ?? null;

export const findMarkdownField = () => withinEditorRoot()?.queryByTestId('markdown-field') ?? null;

export const findFormattingToolbar = () =>
  withinEditorRoot()?.queryByTestId('formatting-toolbar') ?? null;

export const findMarkdownTextarea = () =>
  findMarkdownField()?.querySelector('textarea.markdown-area') ?? null;

export const findContentEditorAlert = () => {
  const container = withinEditorRoot()?.queryByTestId('content-editor')?.closest('.md-area');
  return container ? within(container).queryByRole('alert') : null;
};

export const findToolbarButton = (testId) =>
  findFormattingToolbar()?.querySelector(`[data-testid="${testId}"]`) ?? null;

export const findLinkBubbleMenu = () => screen.queryByTestId('link-bubble-menu');

export const findCodeBlockBubbleMenu = () => screen.queryByTestId('code-block-bubble-menu');

export const findSerializedMarkdown = () =>
  findEditorRoot()?.querySelector('.md-content-editor-wrapper > input[type="hidden"]') ?? null;

export const switchToRichText = async () => {
  await waitAndClick(findModeSwitcher);
  return waitForElement(findContentEditor);
};

export const switchToPlainText = async () => {
  await waitAndClick(findModeSwitcher);
  return waitForElement(findMarkdownTextarea);
};

export const attachFile = (file) => {
  const input = withinEditorRoot().queryByTestId('file-upload-field');
  Object.defineProperty(input, 'files', { value: [file], configurable: true });
  input.dispatchEvent(new Event('change', { bubbles: true }));
};

export const setPlainTextContent = async (markdown) => {
  setInputValue(await waitForElement(findMarkdownTextarea), markdown);
};

const expectFocus = (finder) => () => {
  expect(document.activeElement).toBe(finder());
};

export const waitForFocus = (finder) => waitForAssertion(expectFocus(finder));

export const insertTableFromToolbar = async (findToolbar, rows, cols) => {
  const toolbar = await waitForElement(findToolbar);
  findButtonByLabel('Insert table', toolbar).click();
  await waitForFocus(() => findButtonByLabel('Insert a 1×1 table', toolbar));

  const cell = findButtonByLabel(`Insert a ${rows}×${cols} table`, toolbar);
  cell.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
  cell.click();
};

export const waitForPendingRequests = async () => {
  await waitForAssertion(() => {
    expect(window.pendingRequests).toBe(0);
  });
  await waitForPromises();
};

const insertAtSelection = (character) => {
  const selection = document.getSelection();
  let { anchorNode: node, anchorOffset: offset } = selection;

  if (node.nodeType !== Node.TEXT_NODE) {
    const textNode = document.createTextNode('');
    const next = node.childNodes[offset] ?? null;

    if (next?.nodeName === 'BR') {
      next.replaceWith(textNode);
    } else {
      node.insertBefore(textNode, next);
    }

    node = textNode;
    offset = 0;
  }

  node.insertData(offset, character);
  selection.collapse(node, offset + character.length);
  document.dispatchEvent(new Event('selectionchange'));
};

const findTextPosition = (index) => {
  const walker = document.createTreeWalker(findContentEditor(), NodeFilter.SHOW_TEXT);
  let remaining = index;

  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (remaining <= node.data.length) return { node, offset: remaining };
    remaining -= node.data.length;
  }

  throw new Error(`Offset ${index} is past the end of the rich text editor`);
};

const setSelection = (text, { collapseToEnd }) => {
  expect(document.activeElement).toBe(findContentEditor());

  const start = findContentEditor().textContent.indexOf(text);
  expect(start).not.toBe(-1);

  const end = findTextPosition(start + text.length);
  const anchor = collapseToEnd ? end : findTextPosition(start);

  document.getSelection().setBaseAndExtent(anchor.node, anchor.offset, end.node, end.offset);
  document.dispatchEvent(new Event('selectionchange'));
};

export const selectText = (text) => setSelection(text, { collapseToEnd: false });

export const placeCursorAfter = (text) => setSelection(text, { collapseToEnd: true });

export const placeCursorAfterElement = (element) => {
  expect(document.activeElement).toBe(findContentEditor());
  expect(element.nextSibling?.nodeType).toBe(Node.TEXT_NODE);

  document.getSelection().collapse(element.nextSibling, 0);
  document.dispatchEvent(new Event('selectionchange'));
};

export const typeInContentEditor = (text) => {
  expect(document.activeElement).toBe(findContentEditor());

  [...text].forEach(insertAtSelection);
};

// The set of `keyCode`s actually needed by the frontend. Anything not listed here is handled by its `key` instead.
const KEY_CODES = { ArrowLeft: 37, ArrowRight: 39, b: 66, i: 73, k: 75, X: 88 };

export const pressKey = (key, modifiers = {}) => {
  document.activeElement.dispatchEvent(
    new KeyboardEvent('keydown', {
      key,
      keyCode: KEY_CODES[key],
      which: KEY_CODES[key],
      bubbles: true,
      cancelable: true,
      ...modifiers,
    }),
  );
};

const dispatchClipboardEvent = (type, clipboardData) => {
  findContentEditor().dispatchEvent(new ClipboardEvent(type, { clipboardData, cancelable: true }));
  return clipboardData;
};

export const cutSelection = () => dispatchClipboardEvent('cut', new DataTransfer());

export const copySelection = () => dispatchClipboardEvent('copy', new DataTransfer());

export const pasteClipboard = (clipboardData) => {
  pressKey('v', { ctrlKey: true });
  dispatchClipboardEvent('paste', clipboardData);
};

export const pasteClipboardAsPlainText = (clipboardData) => {
  const plainText = new DataTransfer();
  plainText.setData('text/plain', clipboardData.getData('text/plain'));

  pressKey('V', { ctrlKey: true, shiftKey: true });
  dispatchClipboardEvent('paste', plainText);
};

export const waitForSerializedMarkdown = (markdown) =>
  waitForAssertion(() => {
    expect(findSerializedMarkdown().value).toBe(markdown);
  });
